"""Pure, unit-testable Spark transformations for the orders pipeline."""

from __future__ import annotations

from pyspark.sql import DataFrame
from pyspark.sql import functions as F
from pyspark.sql.types import (
    DoubleType,
    IntegerType,
    StringType,
    StructField,
    StructType,
)

ORDER_SCHEMA = StructType(
    [
        StructField("order_id", StringType(), False),
        StructField("customer_id", StringType(), True),
        StructField("product_id", StringType(), True),
        StructField("quantity", IntegerType(), True),
        StructField("unit_price", DoubleType(), True),
        StructField("currency", StringType(), True),
        StructField("status", StringType(), True),
        StructField("event_time", StringType(), True),
        StructField("run_id", StringType(), True),
        StructField("source", StringType(), True),
    ]
)


def parse_orders(raw: DataFrame) -> DataFrame:
    """Parse Kafka JSON values, deduplicate by order_id and add date columns.

    Malformed JSON produces a null order_id and is dropped. The result is
    partitioned by ``dt`` so repeated runs overwrite the same logical day.
    """
    parsed = (
        raw.select(F.from_json(F.col("value").cast("string"), ORDER_SCHEMA).alias("o"))
        .select("o.*")
        .filter(F.col("order_id").isNotNull())
        .dropDuplicates(["order_id"])
    )
    return (
        parsed.withColumn(
            "event_ts",
            # Spark 4 enables ANSI mode by default; try_to_timestamp returns
            # NULL for malformed input instead of aborting the whole job.
            F.try_to_timestamp("event_time"),
        )
        .withColumn("dt", F.to_date("event_ts"))
        .filter(F.col("dt").isNotNull())
        .withColumn("ingested_at", F.current_timestamp())
    )
