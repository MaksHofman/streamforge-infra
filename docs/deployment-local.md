# Local deployment

Step-by-step instructions for reproducing the full environment on a developer machine.

The one-command path is `make bootstrap`. This document explains what that command does, how to verify
each step, and how to tear everything down.

## 1. Prerequisites

| Tool | Version used | Check |
|---|---|---|
| Docker Engine / Docker Desktop | 24+ | `docker version` |
| kind | 0.20+ | `kind version` |
| kubectl | 1.28+ | `kubectl version --client` |
| Helm | 3.12+ | `helm version` |
| Git | any recent | `git --version` |
| bash + make | Git Bash on Windows | `make --version` |

The kind node image is pinned to **Kubernetes v1.35.5** for Airflow/CloudNativePG compatibility; the
cluster must be recreated after changing `infra/kind/kind-config.yaml`.

Give Docker Desktop at least **6 GB RAM** for the core stack, **16 GB** for the data platform and
**20–24 GB** for data + Observability+. The kind node is a container; it needs room for the control
plane, Argo CD and the workload.

> On Windows, run the commands from **Git Bash**, not PowerShell, so `make` and the shell scripts work.

## 2. Prepare the application image

The chart references:

```yaml
image:
  repository: ghcr.io/makshofman/streamforge-app
  tag: "0.1.0"
```

That image is produced by the `streamforge-app` repository. To publish it:

```bash
git clone https://github.com/MaksHofman/streamforge-app.git
cd streamforge-app

# CI runs tests, builds the image, scans it, then pushes because the ref is a version tag.
git tag v0.1.0
git push origin v0.1.0
```

Watch the **Application CI** workflow. When it finishes, verify the package:

```bash
docker pull ghcr.io/makshofman/streamforge-app:0.1.0
```

The package must be **public** for the cluster to pull it without credentials. To change visibility:
GitHub → your profile → Packages → `streamforge-app` → Package settings → Change visibility.

### Private GHCR packages

If the package stays private, create a pull secret in the `streamforge` namespace and enable it in the
chart values.

```bash
# Uses the same PAT or fine-grained token you use for docker login.
kubectl create namespace streamforge --dry-run=client -o yaml | kubectl apply -f -

kubectl -n streamforge create secret docker-registry ghcr-pull \
  --docker-server=ghcr.io \
  --docker-username=<github-username> \
  --docker-password=<token-with-read:packages> \
  --dry-run=client -o yaml | kubectl apply -f -
```

Then in `helm/streamforge-app/values.yaml`:

```yaml
imagePullSecrets:
  - name: ghcr-pull
```

Commit that change so Argo CD applies it. Never commit the token itself.

## 3. Bootstrap

```bash
git clone https://github.com/MaksHofman/streamforge-infra.git
cd streamforge-infra
make bootstrap
```

`make bootstrap` runs `scripts/bootstrap-local.sh`, which performs:

1. **Cluster creation** — `kind create cluster --config infra/kind/kind-config.yaml` unless the cluster
   already exists.
2. **Node readiness** — waits for the node to report `Ready`.
3. **Namespace** — applies `infra/namespaces/streamforge.yaml`.
4. **Argo CD installation** — creates the `argocd` namespace and applies the upstream `stable`
   manifest, then waits for the server and application controller.
5. **Root Application** — applies `gitops/bootstrap/root-app.yaml`, which makes Argo CD manage
   `gitops/applications`.
6. **Status** — prints the current sync state and the admin password command.

### Doing it manually

```bash
# 1. Cluster
kind create cluster --config infra/kind/kind-config.yaml

# 2. Namespace
kubectl apply -f infra/namespaces/streamforge.yaml

# 3. Argo CD
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply --server-side --force-conflicts -n argocd \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd rollout status deploy/argocd-server --timeout=180s
kubectl -n argocd rollout status deploy/argocd-applicationset-controller --timeout=180s || true

# 4. Root Application
kubectl apply -f gitops/bootstrap/root-app.yaml

# 5. Watch reconciliation
kubectl -n argocd get applications -w
```

## 4. Verify

### Argo CD

```bash
make argocd-port-forward
# open https://localhost:8081  (self-signed certificate warning is expected)

kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d && echo
# user: admin
```

Expected state:

| Application | Sync | Health |
|---|---|---|
| `streamforge-root` | Synced | Healthy |
| `streamforge-app` | Synced | Healthy |

### Workload

```bash
kubectl -n streamforge get deploy,po,svc -l app=streamforge-app
kubectl -n streamforge rollout status deploy/streamforge-app --timeout=120s
```

Expected: one Pod `Running` and `1/1 Ready`, Deployment `1/1` available.

### HTTP endpoints

```bash
make app-port-forward   # http://localhost:8080
```

In another terminal:

```bash
curl -i http://localhost:8080/health
# HTTP/1.1 200 OK
# {"status": "ok"}

curl http://localhost:8080/ | grep StreamForge
```

A 404 for any other path is expected and is covered by the application tests.

## 5. Optional components

### Monitoring stack

```bash
kubectl apply -f gitops/applications/optional/kube-prometheus-stack.yaml
kubectl apply -f observability/grafana/dashboards/streamforge-dashboard.yaml

# wait for the operator and CRDs, then:
kubectl apply -f observability/alerts/streamforge-alerts.yaml

# Grafana
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
# http://localhost:3000  (admin / see the command below)
kubectl -n monitoring get secret kube-prometheus-stack-grafana \
  -o jsonpath='{.data.admin-password}' | base64 -d && echo
```

The dashboard is labeled for the Grafana sidecar and appears in the **StreamForge** folder after the
sidecar reloads. Alerts appear in Prometheus → Alerts.

### Kyverno

```bash
kubectl apply -f gitops/applications/optional/kyverno.yaml
kubectl -n kyverno rollout status deploy/kyverno-admission-controller --timeout=180s

kubectl apply -f security/policies/
```

Policies are in **Audit** mode: violations are reported in `PolicyReport` resources but nothing is
blocked. See [security/README.md](../security/README.md) for how to read reports and promote a policy to
Enforce.

## 6. Data platform (optional)

The data platform is a separate profile and requires the data images to be published first:

```bash
git tag data-v0.1.0
git push origin data-v0.1.0      # builds and scans the three data images
make data-up                     # Kafka, PostgreSQL, SeaweedFS, Spark Operator, Airflow, Kafka UI
make data-run                    # trigger Airflow → Kafka → Spark → S3
make obs-plus-up                 # Loki, Tempo, OTel Collector, Fluent Bit, metrics-server
make data-full-up                # data + Observability+
```

No `make`? Use `bash scripts/data-up.sh` and `bash scripts/observability-plus-up.sh`.

| UI | URL after `make data-port-forward` | Notes |
|---|---|---|
| Airflow | http://localhost:8082 | local admin / admin (never use in a shared environment) |
| Kafka UI | http://localhost:8083 | topic `orders` |
| Grafana | http://localhost:3000 | password from `kube-prometheus-stack-grafana` Secret |
| SeaweedFS S3 | http://localhost:8333 | bucket `streamforge` |

`make data-up` runs `scripts/data-secrets.sh` and creates the local secrets (never committed). The
Airflow metadata database is CloudNativePG; the object store is SeaweedFS; the Spark job writes Parquet
to `s3://streamforge/orders/`.

Teardown:

```bash
make data-down                    # remove Applications, keep PVCs
CONFIRM=streamforge make data-nuke  # destructive: namespaces + PVCs + data
make teardown                     # delete the whole cluster
```

Full design, limits and troubleshooting: [docs/data-platform.md](data-platform.md).

## 7. Common operations

```bash
make status               # Argo CD apps + workload + recent events
make logs                 # follow application logs
make app-port-forward     # local access to the service
make argocd-port-forward  # local access to the Argo CD UI
```

## 8. Teardown

```bash
make teardown
```

This deletes the `streamforge` kind cluster. Argo CD, the workload and all optional components live
inside that cluster, so nothing else is left behind. Docker images pulled by the node are removed with
the cluster containers.

To keep the cluster but remove the workload: delete the child Application in Argo CD (with cascade) or
`kubectl delete -f gitops/applications/streamforge-app.yaml`. Pruning then removes the Deployment and
Service. The namespace is bootstrap-owned and remains.

## 9. Troubleshooting

If a step fails, start with [troubleshooting.md](troubleshooting.md). The most common causes are:

- the image tag in `values.yaml` does not exist in GHCR (`ImagePullBackOff`);
- the GHCR package is private and no pull secret is configured;
- Docker Desktop does not have enough memory (`Pending` Pods, Argo CD CrashLoopBackOff);
- port 8080 or 8081 is already in use (`port-forward` fails to bind).
