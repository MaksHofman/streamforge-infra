# ADR-0013: Observability+ with single-binary Loki, Tempo and OTel

- **Status:** Accepted
- **Date:** 2026-11-29

## Context

The core observability stack (Prometheus, Alertmanager, Grafana) covers metrics. The data platform also
needs logs and traces, and the user asked for a broad observability toolset. A full Loki/Tempo cluster
with object storage and caches would not fit a 15–24 GB laptop.

## Decision

Add an opt-in Observability+ profile:

- **Loki** chart 21.6.4 in `SingleBinary` mode, filesystem storage, 2 GiB PVC, gateway and caches
  disabled, 24h retention.
- **Tempo** chart 3.2.1, single binary, 2 GiB PVC, 24h retention.
- **OpenTelemetry Collector** chart 0.183.2 in deployment mode: OTLP receiver → Tempo exporter.
- **Fluent Bit** chart 0.58.3 DaemonSet: container logs → Loki.
- **metrics-server** chart 3.14.0 for `kubectl top`.
- Central ServiceMonitors/PodMonitors for Kafka, PostgreSQL, Airflow statsd, Loki, Tempo and Fluent Bit.
- Grafana datasources via a sidecar ConfigMap; a data-platform dashboard and PrometheusRule.

The profile is opt-in (`make obs-plus-up` / `make data-full-up`) and has no `resources-finalizer` on its
umbrella Application so deleting it does not cascade-delete Loki/Tempo PVCs.

## Consequences

**Positive**

- Logs and traces are real and queryable in Grafana.
- No object store or memcached cluster is required.
- The core Grafana does not reference missing datasources when Observability+ is not installed.
- The producer is instrumented with OTLP; traces reach Tempo without application framework changes.

**Negative**

- Single-binary Loki/Tempo are not HA.
- Filesystem storage is node-local; cluster loss loses logs/traces.
- Fluent Bit DaemonSet and OTel add ~1–1.5 GiB.
- Spark application metrics are not instrumented; alerts use kube-state-metrics/Pod signals.

**Neutral**

- The full profile is documented as 20–24 GB of Docker memory.

## Alternatives rejected

- **Full Loki/Tempo distributed stacks** — too heavy for a laptop and unnecessary for a demo.
- **Managed Grafana Cloud** — violates the local/no-cost scope in this phase.
- **No logs/traces** — would leave the data platform observability story incomplete.
