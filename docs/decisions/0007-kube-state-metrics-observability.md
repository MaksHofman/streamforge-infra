# ADR-0007: Observe workload health through kube-state-metrics

- **Status:** Accepted
- **Date:** 2026-11-29

## Context

The demo application intentionally has no `/metrics` endpoint. Observability still has to show whether
the workload is healthy and whether Kubernetes is doing its job.

Options:

- instrument the application with a Prometheus client and add a ServiceMonitor;
- use kube-state-metrics and cAdvisor, which are already part of kube-prometheus-stack;
- rely only on logs.

## Decision

Build the first dashboards and alerts on **kube-state-metrics** (desired vs available replicas, restart
counts, readiness, unschedulable pods, resource limits) and **cAdvisor** (CPU, memory working set,
throttling, network).

The application is not instrumented in this stage. This is documented explicitly rather than implied.

## Consequences

**Positive**

- The signals work for any workload using the chart; no application change is required.
- Alerts cover real failure modes: crash loops, OOM pressure, unschedulable Pods, missing replicas.
- No dependency on application framework or exporter sidecar.
- Keeps the demo application genuinely minimal.

**Negative**

- No request rate, latency, error rate or business metrics.
- `container_*` metrics come from cAdvisor and are node-local; their labels differ between runtimes.
- Some questions (is the app serving correct responses?) require logs or synthetic probes.

**Neutral**

- Adding `/metrics` later is additive: a ServiceMonitor plus application instrumentation, with no change
  to the existing alerts.

## Alternatives rejected

- **Instrument the app now** — expands application scope, which the project deliberately avoids at this
  stage.
- **Logs only** — no trend data, no alerting thresholds, poor at catching resource pressure early.
- **Synthetic probing only** — useful complement, but does not show restart or scheduling behaviour.
