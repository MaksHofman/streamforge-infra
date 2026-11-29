"""Read the orders topic in batch mode and write Parquet to S3-compatible storage.

This job is submitted as a SparkApplication by Airflow (or manually for a
smoke test). A successful run writes a _SUCCESS marker under
``s3a://<bucket>/_runs/run_id=<run_id>/`` so the orchestrator can validate the
exact run instead of guessing from object timestamps.
"""

from __future__ import annotations

import argparse
import json
import os

from pyspark.sql import SparkSession

from transforms import parse_orders


def _configure_s3(spark: SparkSession, endpoint: str) -> None:
    access_key = os.environ.get("AWS_ACCESS_KEY_ID", "streamforge")
    secret_key = os.environ.get("AWS_SECRET_ACCESS_KEY", "streamforge-local-secret")
    conf = {
        "spark.hadoop.fs.s3a.endpoint": endpoint,
        "spark.hadoop.fs.s3a.path.style.access": "true",
        "spark.hadoop.fs.s3a.connection.ssl.enabled": "false",
        "spark.hadoop.fs.s3a.impl": "org.apache.hadoop.fs.s3a.S3AFileSystem",
        "spark.hadoop.fs.s3a.access.key": access_key,
        "spark.hadoop.fs.s3a.secret.key": secret_key,
        "spark.hadoop.fs.s3a.aws.credentials.provider": (
            "org.apache.hadoop.fs.s3a.SimpleAWSCredentialsProvider"
        ),
        "spark.hadoop.mapreduce.fileoutputcommitter.algorithm.version": "2",
        "spark.sql.sources.partitionOverwriteMode": "dynamic",
    }
    for key, value in conf.items():
        spark.conf.set(key, value)


def _write_success_marker(spark: SparkSession, bucket: str, run_id: str) -> None:
    jvm = spark._jvm
    path = jvm.org.apache.hadoop.fs.Path(
        f"s3a://{bucket}/_runs/run_id={run_id}/_SUCCESS"
    )
    # Resolve the filesystem from the URI; FileSystem.get(conf) would return
    # the default (local) filesystem because fs.defaultFS is not S3A.
    fs = path.getFileSystem(spark._jsc.hadoopConfiguration())
    stream = fs.create(path, True)
    stream.close()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Kafka orders -> Parquet on S3")
    parser.add_argument("--bootstrap", default=os.getenv("KAFKA_BOOTSTRAP", "localhost:9092"))
    parser.add_argument("--topic", default=os.getenv("KAFKA_TOPIC", "orders"))
    parser.add_argument("--s3-endpoint", default=os.getenv("S3_ENDPOINT", ""))
    parser.add_argument("--bucket", default=os.getenv("S3_BUCKET", "streamforge"))
    parser.add_argument("--run-id", required=True)
    args = parser.parse_args(argv)

    if not args.s3_endpoint:
        parser.error("--s3-endpoint is required")

    spark = (
        SparkSession.builder.appName(f"orders-kafka-to-s3-{args.run_id}")
        .config("spark.sql.shuffle.partitions", "2")
        .getOrCreate()
    )
    _configure_s3(spark, args.s3_endpoint)

    raw = (
        spark.read.format("kafka")
        .option("kafka.bootstrap.servers", args.bootstrap)
        .option("subscribe", args.topic)
        .option("startingOffsets", "earliest")
        .option("endingOffsets", "latest")
        .load()
    )
    orders = parse_orders(raw)
    row_count = orders.count()
    if row_count == 0:
        spark.stop()
        raise SystemExit(f"No Kafka messages found for topic {args.topic}")

    output = f"s3a://{args.bucket}/orders/"
    (
        orders.write.mode("overwrite")
        .option("partitionOverwriteMode", "dynamic")
        .partitionBy("dt")
        .parquet(output)
    )
    _write_success_marker(spark, args.bucket, args.run_id)

    summary = {
        "run_id": args.run_id,
        "topic": args.topic,
        "rows": row_count,
        "output": output,
    }
    print(json.dumps(summary), flush=True)
    spark.stop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
