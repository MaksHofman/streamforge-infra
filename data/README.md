# Data pipeline assets

Code and configuration for the optional data platform. The deployment intent lives in
`gitops/applications/data-platform/`; this directory owns the pipeline itself.

## Layout

| Path | Purpose |
|---|---|
| `producer/` | synthetic order event generator (`kafka-python`) and its unit tests |
| `spark/jobs/` | batch Kafka → Parquet job and pure, testable transforms |
| `spark-applications/` | reference `SparkApplication` for a manual smoke test |
| `airflow/` | DAGs, SparkApplication template, RBAC, custom image |
| `kafka/` | Strimzi `KafkaNodePool`, `Kafka`, `KafkaTopic`, JMX metrics ConfigMap |
| `postgres/` | CloudNativePG `Cluster` for the Airflow metadata database |
| `seaweedfs/`, `cnpg/`, `strimzi/`, `spark-operator/`, `kafka-ui/` | Helm values for local installs |

## Contract

- Kafka topic: `orders`, 3 partitions, replication factor 1 (single-node demo).
- Event schema: `order_id`, `customer_id`, `product_id`, `quantity`, `unit_price`,
  `currency`, `status`, `event_time` (ISO-8601 UTC), `run_id`, `source`.
- Output: `s3://streamforge/orders/dt=<yyyy-mm-dd>/*.parquet`
- Success marker: `s3://streamforge/_runs/run_id=<run_id>/_SUCCESS`
- Airflow DAG: `orders_pipeline`; trigger with `make data-run`.

## Run

```bash
make data-up        # install the data stack
make data-run       # trigger the Airflow orders_pipeline DAG
make data-status
make data-port-forward
```

Airflow UI (after port-forward): http://localhost:8082 — local-only `admin` / `admin`. Kafka UI:
http://localhost:8083. Grafana: http://localhost:3000. SeaweedFS S3: http://localhost:8333.

The full design and resource limits are in [docs/data-platform.md](../docs/data-platform.md).

## Tests

```bash
# Producer (no broker required)
python -m pytest -q data/producer/tests

# Spark transforms (Java 17 + pyspark 4.0.1)
pip install -r data/spark/requirements-dev.txt
python -m pytest -q data/spark/tests
```

## Images

Published only on `data-v*` tags by `.github/workflows/data-images.yml`:

- `ghcr.io/makshofman/streamforge-data-events:0.1.0`
- `ghcr.io/makshofman/streamforge-data-spark:0.1.0`
- `ghcr.io/makshofman/streamforge-data-airflow:0.1.0`

The regular Infrastructure CI stays validation-only and never builds images.
