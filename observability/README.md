# Observability

Prometheus, Alertmanager and Grafana run as an **optional** stack on top of the core GitOps
demonstration. The manifests are kept here, but they are not installed by the default bootstrap because
kube-prometheus-stack needs roughly 2–3 GiB of RAM.

## What is provided

| Artifact | Purpose |
|---|---|
| [`kube-prometheus-stack/values-local.yaml`](kube-prometheus-stack/values-local.yaml) | laptop-sized Prometheus/Grafana/Alertmanager, control-plane scrapes disabled |
| [`alerts/streamforge-alerts.yaml`](alerts/streamforge-alerts.yaml) | eight workload alerts (availability, readiness, restarts, memory, throttling, scheduling) |
| [`grafana/dashboards/streamforge-dashboard.yaml`](grafana/dashboards/streamforge-dashboard.yaml) | Grafana dashboard as a sidecar-discovered ConfigMap |
| [`../gitops/applications/optional/kube-prometheus-stack.yaml`](../gitops/applications/optional/kube-prometheus-stack.yaml) | Argo CD Application that installs the chart and reads the values from this repository |

## Install

```bash
# 1. Install the stack (Argo CD creates the monitoring namespace)
kubectl apply -f gitops/applications/optional/kube-prometheus-stack.yaml

# 2. Wait for the operator and CRDs
kubectl -n monitoring rollout status deploy/kube-prometheus-stack-operator --timeout=300s
kubectl get crd prometheusrules.monitoring.coreos.com

# 3. Apply alerts and the dashboard
kubectl apply -f observability/alerts/streamforge-alerts.yaml
kubectl apply -f observability/grafana/dashboards/streamforge-dashboard.yaml

# 4. Access Grafana
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
kubectl -n monitoring get secret kube-prometheus-stack-grafana \
  -o jsonpath='{.data.admin-password}' | base64 -d && echo
# http://localhost:3000  user: admin
```

The dashboard is labeled `grafana_dashboard: "1"` and the sidecar searches all namespaces, so it appears
under **Dashboards → StreamForge / Workload Health** without a Grafana restart.

## What the dashboard shows

The application deliberately does not expose `/metrics`, so every panel is based on cluster-level
signals:

| Panel | Source | Question it answers |
|---|---|---|
| Available / desired replicas | kube-state-metrics | is the Deployment at its intended size? |
| Ready containers | kube-state-metrics | is the Pod passing its readiness probe? |
| Restarts (15m), restarts by Pod | kube-state-metrics | is the container crash-looping? |
| CPU usage | cAdvisor | how much CPU is the container using? |
| Memory working set | cAdvisor | how close is it to the limit? |
| Network received | cAdvisor | is traffic reaching the Pod? |
| CPU throttling ratio | cAdvisor | is the CPU limit too tight? |

Application-level request rate, latency and error rate are explicitly **not** shown because they are not
instrumented. Adding them is a future extension: a `/metrics` endpoint in the app, a ServiceMonitor in
this repository, and additional panels. See
[ADR-0007](../docs/decisions/0007-kube-state-metrics-observability.md).

## Alert reference

| Alert | Severity | Condition | First response |
|---|---|---|---|
| `StreamForgeDeploymentUnavailable` | critical | 0 available replicas for 5m | `kubectl describe pod`; check image pull and scheduling |
| `StreamForgeReplicasMismatch` | warning | desired ≠ available for 10m | `kubectl rollout status`; check pending Pods |
| `StreamForgePodNotReady` | warning | readiness false for 5m | probe path, application logs |
| `StreamForgePodPending` | warning | Pending for 10m | requests vs node capacity, image pull |
| `StreamForgePodUnschedulable` | critical | scheduler cannot place the Pod | node allocatable resources |
| `StreamForgePodRestarting` | warning | >3 restarts in 15m | previous logs, termination reason |
| `StreamForgeHighMemoryUsage` | warning | working set >90% of limit for 10m | raise limit or reduce usage |
| `StreamForgeCPUThrottling` | warning | >50% throttled periods for 10m | raise CPU limit or investigate load |

All alerts carry `service: streamforge-app`. There is no alert delivery integration configured
(Slack, email) — the demonstration is Prometheus → Alertmanager → UI. Adding a receiver is a local,
secret-bearing configuration step and is deliberately out of Git.

## Verify alerts are loaded

```bash
kubectl -n monitoring get prometheusrule streamforge-workload
curl -s localhost:9090/api/v1/rules | jq '.data.groups[].rules[] | {name, state}'
# Prometheus UI:
kubectl -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090:9090
```

Trigger an alert deliberately by scaling the Deployment to zero — do **not** commit the change; Argo CD
self-heal will restore it, which is itself a useful demonstration:

```bash
kubectl -n streamforge scale deploy streamforge-app --replicas=0
# after ~5 minutes: StreamForgeDeploymentUnavailable → pending/firing
# Argo CD restores the replica count on its next reconciliation
```

## Resource tuning

The values file reduces retention to 24 hours and disables scrape targets that do not exist in kind
(etcd, controller-manager, scheduler, kube-proxy). If the cluster is still tight on memory:

1. set `prometheus.prometheusSpec.resources.limits.memory` to `768Mi`;
2. reduce `retention` to `6h`;
3. disable Alertmanager (`alertmanager.enabled: false`) and rely on Prometheus rules/UI.

Grafana persistence is disabled on purpose: dashboards are provisioned from Git, so there is nothing to
persist.
