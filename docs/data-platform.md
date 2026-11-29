# Data platform

The optional data platform turns the StreamForge repository into a small, end-to-end data engineering
demo. It is deliberately opt-in: `make bootstrap` keeps the core GitOps demo lean, while `make data-up`
adds the data components and `make data-full-up` adds observability as well.

## Architecture

```mermaid
flowchart LR
    AF[Airflow<br/>KubernetesExecutor] -->|KubernetesPodOperator| PROD[streamforge-data-events]
    PROD -->|JSON orders| KAFKA[(Kafka<br/>Strimzi KRaft)]
    AF -->|SparkApplication| SPOP[Spark Operator]
    SPOP --> SPARK[Spark driver + executor]
    KAFKA --> SPARK
    SPARK -->|Parquet + _SUCCESS| S3[(SeaweedFS S3)]
    AF -->|validate marker| S3
    AF --> PG[(PostgreSQL<br/>CloudNativePG)]
    KAFKA --> KUI[Kafka UI]
    KAFKA --> PROM[Prometheus]
    AF --> PROM
    SPARK --> PROM
    PROD -->|OTLP| OTEL[OTel Collector]
    OTEL --> TEMPO[Tempo]
    FLUENT[Fluent Bit] --> LOKI[Loki]
    LOKI --> GRAF[Grafana]
    TEMPO --> GRAF
    PROM --> GRAF
```

Kubernetes is pinned to **v1.35.5** (`infra/kind/kind-config.yaml`) because the Airflow 1.22 chart is
tested to 1.35 and CloudNativePG supports `<1.37`.

## Components

| Component | Chart / image | Namespace | Purpose |
|---|---|---|---|
| Strimzi Kafka Operator | `1.3.1`, Kafka `4.2.0` | `kafka` | KRaft broker/controller and topic operator |
| Kafka UI (Kafbat) | `1.6.6` | `kafka` | topic/message browser |
| SeaweedFS | `4.55.0` all-in-one | `storage` | S3-compatible object storage (MinIO CE is retired) |
| CloudNativePG | `0.29.2`, PostgreSQL `17.6` | `database` | Airflow metadata database |
| Spark Operator | `2.6.0`, Spark `4.0.1` | `spark` | runs the batch job |
| Airflow | `1.22.0`, Airflow `3.2.2` | `airflow` | orchestration and validation |
| metrics-server | `3.14.0` | `kube-system` | `kubectl top` |
| Loki / Tempo / OTel / Fluent Bit | `21.6.4` / `3.2.1` / `0.183.2` / `0.58.3` | `monitoring` | logs, traces and log shipping |

## Pipeline contract

- Topic: `orders` (3 partitions, replication factor 1).
- Event: `order_id`, `customer_id`, `product_id`, `quantity`, `unit_price`, `currency`, `status`,
  `event_time` (ISO-8601 UTC), `run_id`, `source`.
- Output: `s3://streamforge/orders/dt=<yyyy-mm-dd>/*.parquet`.
- Run marker: `s3://streamforge/_runs/run_id=<sanitized-run-id>/_SUCCESS`.

The Airflow DAG `orders_pipeline` has three steps:

1. `generate_orders` — `KubernetesPodOperator` runs `streamforge-data-events` with `--count 500`.
2. `spark_process` — `PythonOperator` renders `spark_application_template.yaml`, creates a
   `SparkApplication` through the Kubernetes API and polls until `COMPLETED` or `FAILED`.
3. `validate_output` — `PythonOperator` checks the `_SUCCESS` marker and that Parquet objects exist;
   it fails the DAG if the output is empty.

The Spark job uses a batch read (`startingOffsets=earliest`, `endingOffsets=latest`), deduplicates by
`order_id`, partitions by `dt`, and writes a marker for the exact run. The batch choice avoids
checkpoint lifecycle complexity across ephemeral SparkApplications.

## Profiles and commands

| Command | What it installs | Approx. Docker memory |
|---|---|---|
| `make bootstrap` | core GitOps demo only | 6 GB |
| `make data-up` | data core | 16 GB |
| `make obs-plus-up` | Loki/Tempo/OTel/Fluent Bit/metrics-server | 20–24 GB with data |
| `make data-full-up` | data + Observability+ | 20–24 GB |
| `make data-run` | triggers one Airflow DAG run | — |
| `make data-status` | Argo apps and data Pods | — |
| `make data-port-forward` | Airflow, Kafka UI, SeaweedFS, Grafana | — |

No `make`? Use `bash scripts/data-up.sh` and `bash scripts/observability-plus-up.sh`.

## Secrets

Secrets are **never committed**. `scripts/data-secrets.sh` creates them idempotently:

| Secret | Namespace | Keys | Consumer |
|---|---|---|---|
| `airflow-fernet-key` | `airflow` | `fernet-key` | Airflow |
| `airflow-api-secret-key` | `airflow` | `api-secret-key` | Airflow 3 API |
| `airflow-jwt-secret` | `airflow` | `jwt-secret` | Airflow 3 JWT |
| `airflow-pg-credentials` | `database` | `username`, `password` | CloudNativePG initdb |
| `airflow-metadata` | `airflow` | `connection` | Airflow metadata DB |
| `seaweedfs-s3-credentials` | `storage`, `spark`, `airflow` | `accessKey`, `secretKey` | Spark/boto3 |

SeaweedFS auth is disabled locally; the S3 keys are a stable contract with dummy values. A production
deployment should use a managed secret store (External Secrets/Vault) and S3 auth.

## Images and CI

Published on `data-v*` tags by `.github/workflows/data-images.yml`:

- `ghcr.io/makshofman/streamforge-data-events:0.1.0`
- `ghcr.io/makshofman/streamforge-data-spark:0.1.0`
- `ghcr.io/makshofman/streamforge-data-airflow:0.1.0`

Each image is built locally on the runner, scanned by Trivy (CRITICAL gate) before push, then published
with the version tag and short SHA. The regular Infrastructure CI remains validation-only.

The Spark image bakes the Kafka and S3 connector JARs (including `kafka-clients`, the token provider and
the AWS SDK bundle) so jobs do not download Maven artifacts at runtime.

## Tests

```bash
# Producer schema (no broker)
python -m pytest -q data/producer/tests

# Spark transforms (Java 17 + pyspark 4.0.1)
python -m pytest -q data/spark/tests

# Render every upstream chart and validate with kubeconform
bash scripts/validate-data-charts.sh
```

CI runs the producer/Spark tests in `data-tests` and chart rendering in `Data charts validation`.

## Operations

```bash
make data-status
make data-run
kubectl -n airflow get pods
kubectl -n spark get sparkapplication
kubectl -n kafka get kafka,kafkanodepool,kafkatopic
kubectl -n database get cluster,pvc
kubectl -n storage get pods,pvc

# S3 check (port-forward is part of make data-port-forward)
curl -s 'http://localhost:8333/streamforge?list-type=2&prefix=orders/'
```

### Teardown semantics

- `make data-down` deletes the data Applications but **does not** delete namespaces or PVCs. Data
  platform Applications intentionally have no `resources-finalizer` for this reason.
- `CONFIRM=streamforge make data-nuke` deletes `kafka`, `storage`, `database`, `spark`, `airflow` and
  `cnpg-system`, including PVCs. This is destructive.
- `make teardown` deletes the entire kind cluster; Git and GHCR remain the source of truth.

## Limitations

- Single Kafka broker, replication factor 1; no HA or multi-AZ story.
- One Spark executor and serialized jobs (laptop budget).
- No schema registry, lineage (OpenLineage/Marquez) or data-quality framework; listed as future work.
- No image signing/SBOM or external secret store in this phase.
- Local S3 has auth disabled; cloud design maps the object store to S3 with IAM/IRSA.

See [troubleshooting.md](troubleshooting.md) for Kafka, Airflow, Spark and S3 failure scenarios and
[verification.md](verification.md) for the live run evidence.
