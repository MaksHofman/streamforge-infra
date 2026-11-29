# StreamForge — Kubernetes & GitOps Platform

[![Infrastructure CI](https://github.com/MaksHofman/streamforge-infra/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/MaksHofman/streamforge-infra/actions/workflows/ci.yml)
[![Application CI](https://github.com/MaksHofman/streamforge-app/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/MaksHofman/streamforge-app/actions/workflows/ci.yml)
![Kubernetes](https://img.shields.io/badge/Kubernetes-kind-326CE5?logo=kubernetes&logoColor=white)
![Helm](https://img.shields.io/badge/Packaging-Helm-0F1689?logo=helm&logoColor=white)
![Argo CD](https://img.shields.io/badge/GitOps-Argo%20CD-EF7B4D?logo=argo&logoColor=white)
![Trivy](https://img.shields.io/badge/Security-Trivy-1904DA?logo=aquasec&logoColor=white)
![License](https://img.shields.io/badge/license-MIT-blue)

**StreamForge** is a DevOps / Platform Engineering portfolio project: a small HTTP service packaged with
Docker, deployed to a local Kubernetes cluster with Helm, reconciled from Git by Argo CD, validated in CI,
and observed with Prometheus and Grafana.

The application is deliberately tiny. The point of the project is everything around it — the delivery
pipeline, the GitOps workflow, the security posture and the operational documentation.

> **Scope:** every component runs locally in [kind](https://kind.sigs.k8s.io/). The AWS architecture in
> [`cloud/`](cloud/) is a **design exercise only** — no cloud resources are provisioned.

---

## Table of contents

- [Architecture](#architecture)
- [What is implemented](#what-is-implemented)
- [Repository layout](#repository-layout)
- [Quick start](#quick-start)
- [Delivery workflow](#delivery-workflow)
- [CI pipelines](#ci-pipelines)
- [Observability and security](#observability-and-security)
- [Operational scenarios](#operational-scenarios)
- [Documentation](#documentation)
- [Resource requirements](#resource-requirements)
- [Related repositories](#related-repositories)
- [Non-goals](#non-goals)

---

## Architecture

```mermaid
flowchart LR
    subgraph Dev["Developer workflow"]
        DEV[Developer] --> APP[streamforge-app<br/>code + tests + Dockerfile]
        DEV --> INFRA[streamforge-infra<br/>Helm + GitOps + docs]
        APP --> APP_CI[App CI<br/>tests → build → Trivy scan]
        APP_CI -->|version tag v*| GHCR[(GHCR<br/>streamforge-app)]
        INFRA --> INFRA_CI[Infra CI<br/>yamllint · helm · kubeconform · Trivy config]
    end

    subgraph Cluster["Local kind cluster"]
        ARGO[Argo CD] -->|pulls desired state| INFRA
        ARGO -->|syncs| WORKLOAD[streamforge-app<br/>Deployment + Service]
        WORKLOAD -->|pulls image| GHCR
        ARGO -.optional.-> MON[Prometheus + Grafana]
        ARGO -.optional.-> KYV[Kyverno]
        ARGO -.optional.-> DATA[Data platform<br/>Kafka · Airflow · Spark · S3]
        ARGO -.optional.-> OBSP[Observability+<br/>Loki · Tempo · OTel · Fluent Bit]
        MON --> WORKLOAD
        MON --> DATA
        KYV -.admission.-> WORKLOAD
        DATA --> OBSP
    end

    INFRA_CI -->|required checks| Merge[Merge to main]
    Merge --> ARGO
```

**Flow in one sentence:** the app image is built, scanned and published from `streamforge-app` on a
version tag; `streamforge-infra` pins that image in a Helm chart; Argo CD pulls the chart from Git and
keeps the kind cluster in sync; CI validates every change to the infrastructure repository. The
optional data platform runs a full Airflow → Kafka → Spark → S3 pipeline on the same GitOps model.

The runtime request path is:

```text
Browser / curl → kubectl port-forward → Service (ClusterIP) → Deployment Pod → / or /health
```

---

## What is implemented

This table distinguishes what exists from what is planned. Nothing below is claimed as running unless it
is implemented as code in this repository.

**Legend:** ✅ implemented · ⚙️ optional, opt-in component · 📄 design documentation only ·
❌ not implemented. The core delivery path was verified live on 2026-11-29 — see below.

| Area | Component | Status |
|---|---|---|
| Application | Minimal HTTP service with `/` and `/health`, unit tests | ✅ In [`streamforge-app`](https://github.com/MaksHofman/streamforge-app) |
| Container | Non-root Dockerfile (`python:3.12-slim`, UID 10001) | ✅ In `streamforge-app` |
| Image registry | GHCR image published on version tags after a Trivy gate | ✅ In `streamforge-app` |
| Local cluster | kind single-node cluster configuration | ✅ [`infra/kind`](infra/kind/kind-config.yaml) |
| Packaging | Helm chart with probes, resources, security context | ✅ [`helm/streamforge-app`](helm/streamforge-app) |
| GitOps | Argo CD app-of-apps, automated sync, self-heal, prune | ✅ [`gitops/`](gitops/) |
| Bootstrap | One-command local bootstrap and teardown scripts | ✅ [`scripts/`](scripts/) |
| Infrastructure CI | YAML lint, Helm lint/render, kubeconform, Trivy config | ✅ [`.github/workflows/ci.yml`](.github/workflows/ci.yml) |
| Shared CI | Reusable workflows used by both repositories | ✅ [`pipeline-templates`](https://github.com/MaksHofman/pipeline-templates) |
| Observability | Prometheus alerts and a Grafana dashboard definition | ✅ [`observability/`](observability/) |
| Security | Kyverno ValidatingPolicy (CEL) in audit mode and scanning documentation | ✅ [`security/`](security/) |
| Operations | Runbooks, troubleshooting, disaster recovery, ADRs | ✅ [`docs/`](docs/) |
| Cloud design | AWS/EKS reference architecture, **not deployed** | 📄 [`cloud/`](cloud/) |
| Monitoring stack install | Optional Argo CD Application for kube-prometheus-stack | ⚙️ verified live [`gitops/applications/optional`](gitops/applications/optional) |
| Policy engine install | Optional Argo CD Application for Kyverno | ⚙️ verified live [`gitops/applications/optional`](gitops/applications/optional) |
| Data platform core | Kafka (Strimzi KRaft), Airflow, Spark Operator, SeaweedFS S3, CloudNativePG, Kafka UI | ⚙️ verified live [`data/`](data/) |
| Event pipeline | Airflow DAG → Kafka → Spark → S3 Parquet | ⚙️ verified live [`data/airflow`](data/airflow) |
| Observability+ | Loki, Tempo, OpenTelemetry Collector, Fluent Bit, metrics-server, exporters | ⚙️ verified live [`observability/`](observability/) |
| Data governance | Schema registry, lineage, data quality | ❌ Future extension |
| Platform+ | KEDA, ingress, cert-manager, External Secrets, Velero, Chaos Mesh | ❌ Future extension |

### Live verification (2026-11-29)

The core path was exercised on a real local kind cluster, not only validated statically:

- Argo CD reported `streamforge-root` and `streamforge-app` as **Synced / Healthy**;
- the workload reached `1/1 Running` and `curl /health` returned `{"status": "ok"}`;
- deleting a Pod triggered Kubernetes self-healing;
- scaling the Deployment to 3 outside Git was reverted to the committed value by Argo CD;
- kube-prometheus-stack reached **Synced / Healthy**, Grafana loaded the
  `StreamForge / Workload Health` dashboard and Prometheus loaded all eight StreamForge alert rules;
- Kyverno `ValidatingPolicy` (CEL) resources loaded; the app passed 4/4 checks and a deliberately
  non-compliant Pod produced the three expected violations;
- the data platform reached **Synced / Healthy**; the Airflow DAG `orders_pipeline` completed
  **success → success → success**, the SparkApplication reached **COMPLETED**, and
  `s3://streamforge/_runs/run_id=.../_SUCCESS` plus Parquet output were verified;
- Observability+ reached **Synced / Healthy**; Prometheus scraped Kafka, PostgreSQL, Airflow
  statsd, Loki, Tempo and Fluent Bit; Grafana loaded the Loki/Tempo datasources and both
  `StreamForge / Workload Health` and `StreamForge / Data Platform` dashboards;
- Loki returned Airflow log entries and Tempo returned `produce_order` traces from the producer.

Full commands and outputs: [docs/verification.md](docs/verification.md).

---

## Repository layout

```text
streamforge-infra/
├── infra/
│   ├── kind/kind-config.yaml          # single-node kind cluster
│   └── namespaces/streamforge.yaml    # application namespace
├── helm/streamforge-app/              # Helm chart (Deployment, Service, values)
├── data/                              # optional data platform (opt-in)
│   ├── producer/                      # synthetic order generator + tests
│   ├── spark/                         # Kafka → Parquet job + tests
│   ├── airflow/                       # DAG, SparkApplication template, RBAC
│   ├── kafka/                         # Strimzi KRaft node pool, topic, metrics
│   ├── postgres/                      # CloudNativePG cluster
│   └── */values-local.yaml            # Helm values for upstream charts
├── gitops/
│   ├── bootstrap/root-app.yaml        # core app-of-apps entry point
│   └── applications/
│       ├── data-platform/             # optional data stack child apps
│       ├── observability-plus/        # optional Loki/Tempo/OTel apps
│       └── optional/                  # opt-in umbrellas (data, observability, Kyverno)
├── observability/
│   ├── kube-prometheus-stack/         # resource-conscious values for kind
│   ├── alerts/                        # core + data platform PrometheusRules
│   ├── grafana/dashboards/            # core + data platform dashboard ConfigMaps
│   ├── grafana/datasources/           # Loki/Tempo datasource ConfigMap
│   ├── loki|tempo|otel-collector|fluent-bit|metrics-server/  # values
│   └── service-monitors/              # Kafka/Postgres/Airflow/Loki/Tempo/Fluent Bit
├── security/
│   ├── policies/                      # Kyverno ClusterPolicies (audit mode)
│   └── scanning/                      # scanning strategy and scope
├── cloud/                             # DESIGN ONLY — nothing deployed
│   ├── architecture/
│   ├── terraform-plan/
│   └── cost-estimate/
├── docs/
│   ├── architecture.md
│   ├── deployment-local.md
│   ├── troubleshooting.md
│   ├── disaster-recovery.md
│   └── decisions/                     # Architecture Decision Records
├── scripts/                           # bootstrap and teardown helpers
├── .github/workflows/ci.yml           # infrastructure validation only
├── Makefile
└── README.md
```

Only directories with real content are kept in the repository — the tree above is what exists, not a wish
list.

---

## Quick start

### Prerequisites

| Tool | Why |
|---|---|
| Docker | kind runs Kubernetes nodes as containers |
| [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) | local Kubernetes cluster |
| kubectl | cluster access |
| Helm 3 | chart linting and rendering |
| `make` and `bash` | convenience targets (Git Bash works on Windows) |

The application image must be available in GHCR. Publish it from the app repository first:

```bash
git clone https://github.com/MaksHofman/streamforge-app.git
cd streamforge-app
git tag v0.1.0
git push origin v0.1.0
```

### One command

```bash
make bootstrap
```

No `make`? Run the script directly: `bash scripts/bootstrap-local.sh`.

The script creates the kind cluster, installs Argo CD, applies the namespace and the root Application,
and waits for Argo CD to become available. Then:

```bash
make argocd-port-forward   # https://localhost:8081  (user: admin)
make app-port-forward      # http://localhost:8080   (the demo service)
```

Get the initial Argo CD password:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d && echo
```

### Step by step

The same flow is documented command-by-command in
[docs/deployment-local.md](docs/deployment-local.md). The short version:

```bash
make cluster-up           # kind create cluster
make argocd-install       # install Argo CD
make bootstrap            # apply namespace + root Application
make status               # Argo CD applications and workload state
make teardown             # delete the whole cluster
```

> If the GHCR package is private, create an image pull secret and reference it from the chart. The
> documented setup assumes a public package, which is the simplest option for a local demo. See
> [docs/deployment-local.md](docs/deployment-local.md#private-ghcr-packages).

### Optional data platform

The data stack is opt-in. It needs the three data images published from this repository and roughly
16 GB of Docker memory (20–24 GB with Observability+).

```bash
# Publish the data images from this repository (tag-gated, Trivy-scanned)
git tag data-v0.1.0
git push origin data-v0.1.0

make data-up        # Kafka, PostgreSQL, SeaweedFS, Spark Operator, Airflow, Kafka UI
make data-run       # trigger one Airflow → Kafka → Spark → S3 run
make obs-plus-up    # Loki, Tempo, OTel Collector, Fluent Bit, metrics-server
make data-full-up   # data + Observability+
```

No `make`? Use `bash scripts/data-up.sh`, `bash scripts/observability-plus-up.sh`.

| UI | Address | Notes |
|---|---|---|
| Airflow | http://localhost:8082 | local-only admin / admin |
| Kafka UI | http://localhost:8083 | topics, messages, partitions |
| Grafana | http://localhost:3000 | password from the Grafana Secret |
| SeaweedFS S3 | http://localhost:8333 | `streamforge` bucket |

`make data-down` removes the Applications but keeps PVCs; `CONFIRM=streamforge make data-nuke` deletes
the data namespaces and PVCs. See [docs/data-platform.md](docs/data-platform.md) for the design,
secrets flow and teardown.

---

## Delivery workflow

```mermaid
sequenceDiagram
    participant Dev as Developer
    participant AppCI as streamforge-app CI
    participant GHCR as GHCR
    participant InfraCI as streamforge-infra CI
    participant Git as Git (main)
    participant Argo as Argo CD
    participant K8s as kind cluster

    Dev->>AppCI: push tag v0.1.0
    AppCI->>AppCI: tests → build → Trivy gate
    AppCI->>GHCR: push image 0.1.0 + sha
    Dev->>InfraCI: pull request with image tag change
    InfraCI->>InfraCI: yamllint · helm lint/render · kubeconform · Trivy
    InfraCI-->>Dev: required checks pass
    Dev->>Git: merge
    Git-->>Argo: Argo CD observes commit
    Argo->>K8s: reconcile Helm release
    K8s-->>Dev: workload healthy
```

Key properties:

- **Pull-based delivery.** The cluster pulls desired state from Git; CI never deploys and never holds
  cluster credentials.
- **Validated before merge.** An invalid chart, manifest or insecure configuration fails CI.
- **Immutable images.** Deployments reference a version tag, never `latest`.
- **Separated repositories.** Application CI and infrastructure CI are independent workflows with
  least-privilege permissions.

---

## CI pipelines

### `streamforge-app` (application)

Runs on pull requests, pushes to `main` and version tags. It tests, builds and Trivy-scans the image.
The image is pushed to GHCR **only** for a `v*` tag, and only after the scan gate passes.

### `streamforge-infra` (this repository)

Runs on pull requests and pushes to `main`. It never builds an image, never publishes one and never
touches a cluster.

| Job | Tool | What it catches |
|---|---|---|
| `yaml-lint` | yamllint | malformed YAML, inconsistent formatting |
| `helm-validate` | `helm lint`, `helm template`, kubeconform | invalid chart changes and Kubernetes schema errors |
| `gitops-validate` | kubeconform | invalid Argo CD, alerting, policy, dashboard and scrape manifests |
| `data-tests` | pytest + pyspark | producer schema and Spark transform regressions |
| `data-charts-validation` | Helm + kubeconform | invalid upstream data/observability chart values |
| `trivy-config` | Trivy config | insecure Kubernetes/Helm/Docker configuration (HIGH, CRITICAL) |

Both repositories call reusable workflows from
[`pipeline-templates`](https://github.com/MaksHofman/pipeline-templates), so the pipeline logic is
maintained once and versioned with a Git tag (`@v1`).

---

## Observability and security

| Capability | Implementation | Details |
|---|---|---|
| Availability alerting | `PrometheusRule` for replicas, restarts, throttling, memory pressure, unschedulable pods | [observability/alerts](observability/alerts/streamforge-alerts.yaml) |
| Dashboard | Grafana dashboard built from kube-state-metrics and cAdvisor | [observability/grafana](observability/grafana/dashboards/streamforge-dashboard.yaml) |
| Local stack | kube-prometheus-stack values tuned for a laptop | [observability/kube-prometheus-stack](observability/kube-prometheus-stack/values-local.yaml) |
| Admission policies | Kyverno: no `latest` tag, no root, resource limits required, no privileged containers | [security/policies](security/policies/) |
| Scanning | Image scan in app CI; config scan in infra CI | [security/scanning](security/scanning/README.md) |
| Data platform metrics | Kafka broker/exporter, PostgreSQL, Airflow statsd Pod/ServiceMonitors | [observability/service-monitors](observability/service-monitors/data-platform.yaml) |
| Data platform alerts | Kafka, Airflow, SeaweedFS, PostgreSQL and data Pod restarts | [observability/alerts](observability/alerts/data-platform-alerts.yaml) |
| Logs and traces | Fluent Bit → Loki, producer OTLP → OTel Collector → Tempo | [observability/README.md](observability/README.md) |

The observability and policy-engine installations are **optional** and deliberately not part of the
default bootstrap: they are resource-heavy and the core GitOps flow is demonstrable without them. See
[observability/README.md](observability/README.md) and [security/README.md](security/README.md) for the
opt-in procedure.

The application does not expose a `/metrics` endpoint. The dashboard therefore uses
kube-state-metrics (desired/available replicas, restarts, readiness) and cAdvisor (CPU, memory, network)
— it describes workload health, not application-internal business metrics.

---

## Operational scenarios

Deliberately reproducible exercises, documented in [docs/troubleshooting.md](docs/troubleshooting.md):

| # | Exercise | What it demonstrates |
|---|---|---|
| 1 | Delete a Pod | Kubernetes self-healing |
| 2 | Break the readiness probe | probe behaviour and rollout recovery |
| 3 | Submit an invalid Helm value | CI quality gate |
| 4 | Lower a memory limit until the Pod is OOM-killed | resource management and diagnosis |
| 5 | Change `replicaCount` in Git | GitOps reconciliation |
| 6 | Edit a live resource manually | drift detection and self-heal |
| 7 | Revert a bad configuration commit | Git-based rollback |
| 8 | Apply a policy-violating Pod | Kyverno audit findings |
| 9 | Exhaust the Grafana memory limit | OOM diagnosis and resource tuning |
| 10 | Break the Kafka node pool or PVC | KRaft/PVC troubleshooting |
| 11 | Point Airflow at the wrong metadata database | migration and connection debugging |
| 12 | Run a Spark job with a missing connector or too little memory | SparkApplication diagnosis |
| 13 | Use a wrong S3 endpoint or bucket | object-store debugging |
| 14 | Trigger the pipeline with an empty topic | fail-on-empty validation |
| 15 | Pull a missing data image tag | image publication and provenance |
| 16 | Run a manual DAG with `ts_nodash` | Airflow templating and executor state |

Each runbook follows the same structure: **Symptom → Detection → Diagnosis → Resolution → Prevention**.

---

## Documentation

| Document | Contents |
|---|---|
| [docs/architecture.md](docs/architecture.md) | components, boundaries, data flow, design rationale |
| [docs/deployment-local.md](docs/deployment-local.md) | prerequisites, bootstrap, access, teardown, private registry |
| [docs/troubleshooting.md](docs/troubleshooting.md) | operational scenarios and diagnostic commands |
| [docs/disaster-recovery.md](docs/disaster-recovery.md) | cluster loss, rollback, registry outage, rebuild |
| [docs/verification.md](docs/verification.md) | live verification log with commands and outputs |
| [docs/data-platform.md](docs/data-platform.md) | Kafka/Airflow/Spark/S3 design, profiles, secrets, teardown |
| [docs/decisions/](docs/decisions/) | Architecture Decision Records (ADRs) |
| [gitops/README.md](gitops/README.md) | app-of-apps model, sync policy, adding an environment |
| [observability/README.md](observability/README.md) | core + data platform stack install, dashboards, alerts |
| [security/README.md](security/README.md) | policy catalogue, audit mode, scanning scope |
| [cloud/README.md](cloud/README.md) | design-only AWS reference architecture |

---

## Resource requirements

The core stack is intentionally small:

| Component | Approximate footprint |
|---|---|
| kind control-plane node | 2 vCPU, 2–4 GiB RAM |
| Argo CD (default install) | ~500 mCPU, ~1 GiB RAM |
| streamforge-app | 50 mCPU / 64 MiB requested, 200 mCPU / 128 MiB limit |
| kube-prometheus-stack (optional) | ~1.5 vCPU, ~2–3 GiB RAM |
| Kyverno (optional) | ~500 mCPU, ~1 GiB RAM |
| Data core (Kafka, Airflow, Spark, S3, Postgres, Kafka UI) | ~3–4 GiB idle; one Spark job adds ~1.5–2 GiB |
| Observability+ (Loki, Tempo, OTel, Fluent Bit, metrics-server) | ~1–1.5 GiB |

Docker Desktop on Windows/macOS should be given **6 GB RAM** for the core stack, **16 GB** for the data
platform and **20–24 GB** for data + Observability+. A 15 GB Docker VM can run the data core with low
limits and serialized Spark jobs, but it is tight. Observability values reduce retention and disable
components that do not exist in kind (etcd, scheduler, controller-manager, kube-proxy). Kafka is a
single broker with replication factor 1; this is a demo, not an HA design.

---

## Related repositories

| Repository | Responsibility |
|---|---|
| [`streamforge-app`](https://github.com/MaksHofman/streamforge-app) | application code, tests, Dockerfile, image CI and GHCR publishing |
| [`streamforge-infra`](https://github.com/MaksHofman/streamforge-infra) | Kubernetes, Helm, Argo CD, observability, security, documentation (this repo) |
| [`pipeline-templates`](https://github.com/MaksHofman/pipeline-templates) | reusable GitHub Actions workflows shared by both projects |

---

## Non-goals

- Building a full e-commerce or event-processing application.
- Provisioning cloud infrastructure. The AWS design is documentation only and is clearly marked
  **not deployed**.
- Production multi-region or high-availability deployment; Kafka is a single broker and Airflow runs on
  a single scheduler.
- Schema registry, data lineage, data quality frameworks, KEDA, ingress, cert-manager or secret
  operators. These are listed as future extensions in the ADRs.
- Running every optional platform component at once on a 15 GB laptop; use the documented profiles and
  limits.

## License

MIT — see [LICENSE](LICENSE).
