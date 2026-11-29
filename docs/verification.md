# Local verification log

Record of the core delivery path being exercised on a real local cluster, not just validated
statically.

**Date:** 2026-11-29
**Host:** Windows 11, Git Bash
**Cluster:** kind v0.33.0, Kubernetes v1.37.0 (single control-plane node)
**Tooling:** Docker 28.4.0, kubectl v1.34.1, Helm v4.2.4, Argo CD v3.6.1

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

## 6. Not exercised in this run

The following are implemented as manifests but were not installed during this verification:

- kube-prometheus-stack (Prometheus, Alertmanager, Grafana) and the dashboard,
- Kyverno and the audit policies,
- all troubleshooting scenarios in [troubleshooting.md](troubleshooting.md).

They are opt-in by design (resource footprint) and documented separately. This log only claims what was
actually run.

## Reproducing

```bash
make bootstrap
make status
make app-port-forward
```

See [deployment-local.md](deployment-local.md) for prerequisites and teardown.
