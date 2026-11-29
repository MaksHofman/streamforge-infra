"""End-to-end StreamForge orders pipeline.

Flow:
    generate_orders (KubernetesPodOperator)  ->  Kafka topic orders
    spark_process (PythonOperator)           ->  SparkApplication, wait
    validate_output (PythonOperator)         ->  S3 marker + Parquet check

The DAG is intentionally manual (schedule=None). Trigger it with:
    make data-run
"""

from __future__ import annotations

import os
import re
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import boto3
import yaml
from airflow import DAG
from airflow.exceptions import AirflowException
from airflow.providers.cncf.kubernetes.operators.pod import KubernetesPodOperator
from botocore.config import Config
from kubernetes import client as k8s_client
from kubernetes import config as k8s_config
from kubernetes.client.rest import ApiException

try:
    from airflow.providers.standard.operators.python import PythonOperator
except ImportError:  # Airflow 2 compatibility fallback
    from airflow.operators.python import PythonOperator

EVENTS_IMAGE = os.getenv(
    "EVENTS_IMAGE", "ghcr.io/makshofman/streamforge-data-events:0.1.0"
)
SPARK_NAMESPACE = os.getenv("SPARK_NAMESPACE", "spark")
KAFKA_BOOTSTRAP = os.getenv(
    "KAFKA_BOOTSTRAP",
    "streamforge-kafka-kafka-bootstrap.kafka.svc.cluster.local:9092",
)
S3_ENDPOINT = os.getenv(
    "S3_ENDPOINT", "http://seaweedfs-all-in-one.storage.svc.cluster.local:8333"
)
S3_BUCKET = os.getenv("S3_BUCKET", "streamforge")

TEMPLATE_PATH = Path(__file__).with_name("spark_application_template.yaml")


def sanitize_run_id(run_id: str) -> str:
    """Make an Airflow run id safe for Kubernetes names and S3 prefixes."""
    cleaned = re.sub(r"[^a-z0-9-]+", "-", run_id.lower()).strip("-")
    return cleaned[:40]


def _spark_api():
    k8s_config.load_incluster_config()
    return k8s_client.CustomObjectsApi()


def _get_application(api, name: str) -> dict:
    return api.get_namespaced_custom_object(
        group="sparkoperator.k8s.io",
        version="v1beta2",
        namespace=SPARK_NAMESPACE,
        plural="sparkapplications",
        name=name,
    )


def submit_spark(**context) -> None:
    run_id = sanitize_run_id(context["run_id"])
    name = f"orders-to-s3-{run_id}".lower()
    manifest = yaml.safe_load(TEMPLATE_PATH.read_text().replace("{{ run_id }}", run_id))
    manifest["metadata"]["name"] = name

    api = _spark_api()
    try:
        api.create_namespaced_custom_object(
            group="sparkoperator.k8s.io",
            version="v1beta2",
            namespace=SPARK_NAMESPACE,
            plural="sparkapplications",
            body=manifest,
        )
    except ApiException as exc:
        if exc.status != 409:
            raise
        # A retry of the same task reuses the existing SparkApplication.

    deadline = time.monotonic() + 900
    while time.monotonic() < deadline:
        state = (
            _get_application(api, name)
            .get("status", {})
            .get("applicationState", {})
            .get("state")
        )
        if state == "COMPLETED":
            return
        if state == "FAILED":
            raise AirflowException(f"SparkApplication {name} failed")
        time.sleep(10)

    raise AirflowException(f"SparkApplication {name} did not finish within 15 minutes")


def validate_s3(**context) -> None:
    run_id = sanitize_run_id(context["run_id"])
    s3 = boto3.client(
        "s3",
        endpoint_url=S3_ENDPOINT,
        region_name="us-east-1",
        aws_access_key_id=os.environ.get("AWS_ACCESS_KEY_ID", "streamforge"),
        aws_secret_access_key=os.environ.get(
            "AWS_SECRET_ACCESS_KEY", "streamforge-local-secret"
        ),
        config=Config(s3={"addressing_style": "path"}),
    )
    marker = f"_runs/run_id={run_id}/_SUCCESS"
    try:
        s3.head_object(Bucket=S3_BUCKET, Key=marker)
    except Exception as exc:  # noqa: BLE001 - convert any S3 client error
        raise AirflowException(f"Missing success marker s3://{S3_BUCKET}/{marker}") from exc

    listing = s3.list_objects_v2(Bucket=S3_BUCKET, Prefix="orders/")
    count = listing.get("KeyCount", 0)
    if count == 0:
        raise AirflowException("No Parquet objects under s3://streamforge/orders/")
    print(f"Validated run {run_id}: {count} Parquet object(s) under orders/")


with DAG(
    dag_id="orders_pipeline",
    description="Generate orders, process them with Spark and validate S3 output",
    start_date=datetime(2026, 1, 1, tzinfo=timezone.utc),
    schedule=None,
    catchup=False,
    max_active_runs=1,
    is_paused_upon_creation=False,
    default_args={
        "retries": 1,
        "retry_delay": timedelta(minutes=1),
    },
    user_defined_macros={"sanitize_run_id": sanitize_run_id},
    tags=["streamforge", "data"],
) as dag:
    generate_orders = KubernetesPodOperator(
        task_id="generate_orders",
        name="generate-orders-{{ sanitize_run_id(run_id) }}",
        namespace="airflow",
        image=EVENTS_IMAGE,
        image_pull_policy="IfNotPresent",
        cmds=["python", "/app/producer.py"],
        arguments=[
            "--bootstrap",
            KAFKA_BOOTSTRAP,
            "--topic",
            "orders",
            "--count",
            "500",
            "--rate",
            "100",
            "--run-id",
            "{{ sanitize_run_id(run_id) }}",
        ],
        service_account_name="airflow-worker",
        env_vars={
            "OTEL_EXPORTER_OTLP_ENDPOINT": (
                "http://otel-collector.monitoring.svc.cluster.local:4317"
            ),
            "OTEL_SERVICE_NAME": "streamforge-producer",
        },
        container_resources=k8s_client.V1ResourceRequirements(
            requests={"cpu": "50m", "memory": "64Mi"},
            limits={"cpu": "500m", "memory": "256Mi"},
        ),
        get_logs=True,
        on_finish_action="delete_pod",
        startup_timeout_seconds=300,
    )

    spark_process = PythonOperator(
        task_id="spark_process",
        python_callable=submit_spark,
    )

    validate_output = PythonOperator(
        task_id="validate_output",
        python_callable=validate_s3,
    )

    generate_orders >> spark_process >> validate_output
