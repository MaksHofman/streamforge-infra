# Local verification log

Record of the core delivery path being exercised on a real local cluster, not just validated
statically.

**Date:** 2026-11-29
**Host:** Windows 11, Git Bash
**Cluster:** kind v0.33.0, Kubernetes v1.35.5 (single control-plane node)
**Tooling:** Docker 28.4.0, kubectl v1.34.1, Helm v4.2.4, Argo CD v3.6.1
**Data stack:** Strimzi 1.3.1 / Kafka 4.2.0, Airflow 1.22.0 / 3.2.2, Spark Operator 2.6.0 / Spark 4.0.1,
SeaweedFS 4.55.0, CloudNativePG 0.29.2 / PostgreSQL 17.6
**Observability+:** Loki 21.6.4, Tempo 3.2.1, OTel Collector 0.183.2, Fluent Bit 0.58.3, metrics-server 3.14.0

## 1. Bootstrap

```bash
bash scripts/bootstrap-local.sh
```

The script reused the existing `streamforge` cluster, applied the namespace, installed/updated Argo CD
with server-side apply, and applied the root Application.

Result:

```text
NAME               SYNC STATUS   HEALTH STATUS
streamforge-app    Synced        Progressing
streamforge-root   Synced        Healthy
```

The workload became Ready shortly afterwards:

```text
deployment.apps/streamforge-app   1/1   1   1
pod/streamforge-app-...           1/1   Running   0
```

## 2. Argo CD application health

```bash
kubectl -n argocd get applications
```

```text
NAME               SYNC STATUS   HEALTH STATUS
streamforge-app    Synced        Healthy
streamforge-root   Synced        Healthy
```

## 3. HTTP endpoints

```bash
make app-port-forward   # kubectl port-forward svc/streamforge-app 8080:8080
curl -sS http://127.0.0.1:8080/health
curl -sS http://127.0.0.1:8080/
```

```text
{"status": "ok"}
<h1>StreamForge</h1>
```

The readiness and liveness probes target the same `/health` endpoint, so a Ready Pod means the probe is
genuinely succeeding.

## 4. Kubernetes self-healing

```bash
kubectl -n streamforge delete pod -l app=streamforge-app
kubectl -n streamforge wait --for=condition=Ready pod -l app=streamforge-app --timeout=120s
```

Result: the deleted Pod was replaced by the Deployment controller and reached `1/1 Running`.

```text
pod "streamforge-app-...-gg7g4" deleted
pod/streamforge-app-...-crqhs condition met
```

## 5. GitOps drift correction

A manual change was made outside Git:

```bash
kubectl -n streamforge scale deploy streamforge-app --replicas=3
```

Argo CD detected the drift and restored the Git value (`replicaCount: 1`):

```text
deployment.apps/streamforge-app condition met
NAME                              READY   UP-TO-DATE   AVAILABLE
deployment.apps/streamforge-app   1/1     1            1
```

The two extra Pods were terminated. This confirms `automated.selfHeal: true` is effective.

## 6. Observability stack

Installed through the optional Argo CD Application:

```bash
kubectl apply -f gitops/applications/optional/kube-prometheus-stack.yaml
kubectl apply -f observability/alerts/streamforge-alerts.yaml
kubectl apply -f observability/grafana/dashboards/streamforge-dashboard.yaml
```

Result: the `kube-prometheus-stack` Application reached **Synced / Healthy**; Prometheus, Alertmanager,
Grafana, kube-state-metrics, node-exporter and the operator were all Running.

Grafana API check (v13.3.2):

```json
{
  "database": "ok",
  "version": "13.3.2"
}
```

Dashboard lookup:

```json
[{"uid":"streamforge-workload","title":"StreamForge / Workload Health","type":"dash-db"}]
```

During verification the first Grafana pod was **OOMKilled** at the original 256 Mi memory limit
(`exitCode: 137`). The limit was raised to 512 Mi, committed, and Argo CD rolled the Deployment; the new
pod reached `3/3 Running` and the dashboard remained available. The incident is documented as
[troubleshooting scenario 9](troubleshooting.md#9-grafana-oomkilled-after-enabling-the-dashboard).

Prometheus checks:

- all eight `StreamForge*` rules are loaded and `inactive` (`health: ok`) on a healthy workload;
- live query `kube_deployment_status_replicas_available{namespace="streamforge",deployment="streamforge-app"}`
  returns `1`;
- `Watchdog` and `InfoInhibitor` fire by design; transient pending alerts appeared during the Grafana
  rollout and resolved.

The application was not modified to expose `/metrics`; the observability stack uses kube-state-metrics
and cAdvisor as documented in [ADR-0007](decisions/0007-kube-state-metrics-observability.md).

## 7. Kyverno policy audit

Kyverno chart `3.10.0` (Kyverno v1.20) was installed through the optional Application, followed by the
policies:

```bash
kubectl apply -f gitops/applications/optional/kyverno.yaml
kubectl apply -f gitops/applications/optional/kyverno-policies.yaml
```

Both Applications reached **Synced / Healthy**. The policies use the CEL-based `ValidatingPolicy` API,
because Kyverno v1.20 rejects the legacy `kyverno.io/v1` `ClusterPolicy` type.

Compliance baseline:

```text
Deployment streamforge-app    4 pass / 0 fail
ReplicaSet streamforge-app-*  4 pass / 0 fail
Pod streamforge-app-*         4 pass / 0 fail
```

A deliberately non-compliant test Pod (`nginx:latest`, no security context, no resources) produced
exactly the expected failures:

```text
disallow-latest-tag | Image must not use the mutable :latest tag.
require-resource-requests-and-limits | Every container must set resources.requests and resources.limits for cpu and memory.
require-run-as-non-root | Pods must set spec.securityContext.runAsNonRoot: true.
```

The test Pod was deleted afterwards; the remaining reports show `4 pass / 0 fail`.

## 8. Data platform E2E

The data platform was installed with the umbrella Application after the core stack was recreated on
Kubernetes v1.35.5.

```bash
bash scripts/data-secrets.sh
kubectl apply -f gitops/applications/optional/data-platform.yaml
bash scripts/wait-data-platform.sh
```

Foundation checks:

```text
kafka.kafka.strimzi.io/streamforge-kafka   READY=True   Kafka 4.2.0
kafkatopic orders                          3 partitions, replication factor 1, READY
cluster.postgresql.cnpg.io/streamforge-pg  Cluster in healthy state, primary streamforge-pg-1
seaweedfs-all-in-one                       1/1 Running, bucket `streamforge` present
spark-operator-controller                  1/1 Running
airflow-api-server / scheduler / dag-processor / statsd   Running
```

The DAG was loaded from git-sync and triggered manually:

```bash
kubectl -n airflow exec deploy/airflow-api-server -c api-server -- \
  airflow dags trigger orders_pipeline
```

Observed task states for the successful run:

```text
generate_orders   success
spark_process     success
validate_output   success
```

The producer log reported `produced: 500`; the SparkApplication reached:

```text
NAME                                                        STATUS
orders-to-s3-manual-2026-11-29t21-35-13-442785-00-00        COMPLETED
```

The S3 marker returned HTTP 200 and the object listing contained:

```text
orders/dt=2026-11-29/part-00000-...c000.snappy.parquet
```

A second run after enabling OpenTelemetry transmitted `produce_order` spans to OTel Collector → Tempo;
Tempo's `/api/search` returned traces. The pipeline was verified from Airflow through Kafka, Spark and
S3, not just at the manifest level.

## 9. Observability+

```bash
bash scripts/observability-plus-up.sh
```

The Observability+ Applications reached **Synced / Healthy**. Prometheus active targets included:

```text
up | monitoring/streamforge-kafka              | kafka
up | monitoring/streamforge-kafka-exporter     | kafka
up | monitoring/streamforge-postgres           | database
up | airflow-statsd                            | airflow
up | fluent-bit                                | monitoring
up | loki / loki-headless                      | monitoring
up | tempo / tempo-headless                    | monitoring
```

The data platform PrometheusRule loaded all ten rules (`KafkaBrokerNotReady`, `KafkaExporterNotReady`,
`AirflowSchedulerUnavailable`, `AirflowDagProcessorUnavailable`, `SeaweedFSNotReady`,
`PostgresNotReady`, `DataPlatformPodRestarting`, `KafkaConsumerLagHigh`, `LokiTargetDown`,
`TempoTargetDown`); all were inactive on the healthy stack (a transient `LokiTargetDown` pending state
cleared after the rollout).

Grafana API checks:

```text
datasources: Alertmanager, Loki, Prometheus, Tempo
dashboards:  StreamForge / Data Platform, StreamForge / Workload Health
```

Loki accepted Fluent Bit logs (`{namespace="airflow"}` returned entries) and Tempo returned producer
traces with root span `produce_order`. The producer was later assigned
`OTEL_SERVICE_NAME=streamforge-producer` for readable service names.

## 10. Not exercised in this run

- The full set of failure scenarios in [troubleshooting.md](troubleshooting.md).
- Alert delivery to an external receiver (no Slack/email integration is configured).
- Grafana dashboard visual screenshots; datasources, dashboards, logs and traces were verified through
  the APIs.
- Multi-broker Kafka, Spark History Server, schema registry, lineage, KEDA, ingress/TLS, external
  secrets and the cloud design.

This log only claims what was actually run.

## Reproducing

```bash
make bootstrap
make status
make app-port-forward

make data-up
make data-run
make data-status
make obs-plus-up
```

See [deployment-local.md](deployment-local.md) for prerequisites and teardown.
