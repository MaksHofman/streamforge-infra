# Architecture

This document describes how StreamForge fits together, which component owns which responsibility, and
why the boundaries are drawn the way they are.

## 1. Context

StreamForge demonstrates a complete, pull-based delivery path for a containerised workload:

```text
source → tested image → versioned registry artifact → Helm release → GitOps reconciliation → running Pod
```

The workload is a small Python HTTP service. Everything else in the project exists to show how that
workload is built, validated, deployed, observed and operated.

## 2. Repository and artifact boundaries

```mermaid
flowchart TB
    subgraph App["streamforge-app (Git)"]
        CODE[app/server.py]
        TEST[tests/]
        DF[Dockerfile]
        ACI[CI: test → build → scan → push on tag]
    end

    subgraph Pipelines["pipeline-templates (Git)"]
        PY[python-app-pipe.yml]
        HL[helm-validate.yml]
        YL[yaml-lint.yml]
        TC[trivy-config-scan.yml]
    end

    subgraph Infra["streamforge-infra (Git)"]
        CHART[helm/streamforge-app]
        GITOPS[gitops/]
        OBS[observability/]
        SEC[security/]
        DOCS[docs/]
        ICI[CI: validation only]
    end

    REG[(GHCR<br/>ghcr.io/makshofman/streamforge-app)]

    CODE --> ACI
    TEST --> ACI
    DF --> ACI
    ACI --> REG
    ACI -.uses.-> PY
    ICI -.uses.-> HL
    ICI -.uses.-> YL
    ICI -.uses.-> TC
    CHART --> GITOPS
    REG --> K8S
    GITOPS --> K8S
    OBS --> K8S
    SEC --> K8S

    subgraph K8S["kind cluster"]
        ARGO[Argo CD]
        WORK[streamforge-app]
        MON[monitoring, optional]
        POL[Kyverno, optional]
        ARGO --> WORK
        MON --> WORK
        POL -.validates.-> WORK
    end
```

| Boundary | Rule |
|---|---|
| `streamforge-app` | Owns code, tests, the Dockerfile and image publication. Never contains Kubernetes manifests. |
| `streamforge-infra` | Owns deployment intent and platform configuration. Never builds or publishes the application image. |
| `pipeline-templates` | Owns reusable CI logic. Contains no application or environment specifics. |
| GHCR | Stores immutable, versioned image artifacts. Is not a Git repository. |

**Why:** each repository can be reasoned about, reviewed and versioned independently. Application changes
do not touch cluster configuration, and infrastructure changes cannot silently alter application code.
See [ADR-0002](decisions/0002-two-repositories-for-app-and-infra.md).

## 3. Runtime components

### 3.1 Application workload

| Resource | Purpose |
|---|---|
| `Deployment` | one replica, non-root, read-only root filesystem, dropped capabilities, resource requests/limits |
| `Service` (ClusterIP) | stable in-cluster address on port 8080 |
| readiness probe | `/health`, gates traffic |
| liveness probe | `/health`, restarts a wedged process |

The container runs as UID 10001, matching the chart's `runAsUser`. Probes point at the same endpoint the
application actually serves, so a probe can never pass against a path that does not exist.

Access from the host is intentionally a `kubectl port-forward`. No ingress controller is required for
the core demonstration; adding one would consume resources without adding a DevOps lesson that is not
already covered.

### 3.2 Helm chart

`helm/streamforge-app` is the single source of deployment intent. Image repository, tag, replicas,
resources, probe timing and service settings are values. Templates contain no environment-specific
literals.

The chart is rendered by Argo CD directly from Git — there is no separate chart repository and no
`helm repo` to keep in sync.

### 3.3 Argo CD and GitOps

```mermaid
flowchart LR
    ROOT[Root Application<br/>gitops/bootstrap/root-app.yaml]
    APPS[gitops/applications/*.yaml]
    APP[streamforge-app Application]
    OPT[optional: monitoring, kyverno]
    CHART[helm/streamforge-app]

    ROOT -->|app-of-apps| APPS
    APPS --> APP
    APPS -.not recursed.-> OPT
    APP -->|renders| CHART
```

- The **root Application** manages the `gitops/applications` directory.
- Each **child Application** represents one deployable unit.
- `automated.prune` removes resources deleted from Git.
- `automated.selfHeal` reverts manual drift.
- `CreateNamespace=true` makes the child application self-sufficient; the namespace manifest remains in
  `infra/namespaces` for bootstrap and reference.

The optional monitoring and policy-engine Applications live in a non-recursed subdirectory, so
`make bootstrap` does not install several gigabytes of extra components unasked.

### 3.4 Observability

kube-state-metrics and cAdvisor are the data sources. The application does not expose `/metrics`, so the
first dashboard version deliberately focuses on workload health: desired vs available replicas,
restart counts, readiness, CPU throttling, memory pressure and network throughput.

Alerts use the same signals, which means they work for any workload packaged with this chart and do not
depend on application instrumentation.

### 3.5 Security layers

| Layer | Control |
|---|---|
| Image build | non-root user, minimal base image, no shell tooling added |
| Image publication | Trivy gate before push; immutable version tags |
| Kubernetes workload | `runAsNonRoot`, numeric UID, `readOnlyRootFilesystem`, `allowPrivilegeEscalation: false`, `drop: ALL`, `seccompProfile: RuntimeDefault` |
| Admission (optional) | Kyverno `ValidatingPolicy` (CEL) in audit mode for root, tags, resources and privileged containers |
| CI | least-privilege `permissions`, no cluster credentials, no image publication from infra CI |

## 4. Delivery sequence

```mermaid
sequenceDiagram
    participant D as Developer
    participant A as App CI
    participant R as GHCR
    participant I as Infra CI
    participant G as main
    participant C as Argo CD
    participant K as kind

    D->>A: git tag v0.1.0 && git push --tags
    A->>A: unit tests
    A->>A: docker build
    A->>A: Trivy CRITICAL gate
    A->>R: push 0.1.0 + short SHA
    D->>I: PR: bump image.tag in helm/streamforge-app/values.yaml
    I->>I: yamllint, helm lint/template, kubeconform, Trivy config
    I-->>D: checks pass
    D->>G: merge
    G-->>C: webhook / poll detects commit
    C->>K: render chart and apply
    K-->>C: health = Synced / Healthy
```

No CI job holds a kubeconfig or registry write permission beyond what its own repository needs.

## 5. Failure domains

| Failure | Blast radius | Recovery |
|---|---|---|
| Pod crashes | one replica | Deployment recreates it; liveness probe forces restart if wedged |
| Bad Helm value merged | workload configuration | revert commit, Argo CD reconciles back |
| Bad image tag | workload | pin previous tag in Git, sync |
| Argo CD deleted | delivery, not runtime | workload keeps running; reinstall and re-apply root app |
| kind cluster lost | everything local | rebuild with `make bootstrap`; Git remains source of truth |
| GHCR unavailable | new Pods cannot pull | existing Pods keep running; retry or use a cached image |

Detailed recovery procedures are in [disaster-recovery.md](disaster-recovery.md).

## 6. Deliberate simplifications

| Simplification | Reason | Production alternative |
|---|---|---|
| single-node kind cluster | laptop resources | managed multi-AZ Kubernetes (EKS) |
| ClusterIP + port-forward | no ingress resources needed | ingress controller + TLS |
| one environment | focus on the delivery flow | overlays per environment, promotion pipeline |
| no application metrics | keeps the app intentionally tiny | `/metrics` with a ServiceMonitor |
| Kyverno in audit mode | avoids blocking the demo during development | enforce mode after a clean audit period |
| no persistent storage | workload is stateless | managed database/object storage |

These are documented rather than hidden. The cloud design in [`cloud/`](../cloud/) describes how the same
components map to AWS, but it is **not deployed**.

## 7. Data platform (optional)

The data platform is a separate, opt-in profile. It does not change the core bootstrap and is not
required to demonstrate Kubernetes, Helm or Argo CD.

```mermaid
flowchart LR
    AF[Airflow DAG] -->|producer Job| K[(Kafka topic orders)]
    AF -->|SparkApplication| SO[Spark Operator]
    SO --> SP[Spark driver + executor]
    K --> SP
    SP -->|Parquet| S3[(SeaweedFS S3)]
    AF -->|validate _SUCCESS| S3
    AF --> PG[(PostgreSQL)]
    S3 --> OBS[Loki / Tempo / Prometheus]
    K --> OBS
    AF --> OBS
```

### Boundaries

| Concern | Location |
|---|---|
| Pipeline code (producer, Spark job, DAG, tests) | `data/` |
| Upstream chart values | `data/<component>/values-local.yaml`, `observability/<component>/values-local.yaml` |
| Argo CD child Applications | `gitops/applications/data-platform/`, `gitops/applications/observability-plus/` |
| Opt-in umbrella Applications | `gitops/applications/optional/data-platform.yaml`, `.../observability-plus.yaml` |
| Local secrets | created by `scripts/data-secrets.sh`, never committed |
| Verification evidence | `docs/verification.md` |

### Delivery flow

1. `make data-up` runs the preflight, creates secrets, applies the umbrella Application and waits for
   Kafka, PostgreSQL, SeaweedFS, Spark Operator and Kafka UI.
2. Airflow's git-sync sidecar mounts `data/airflow/dags`; the DAG is therefore Git-owned without
   rebuilding the Airflow image.
3. `make data-run` triggers `orders_pipeline`: producer → Kafka → SparkApplication → S3 marker → S3
   validation.
4. `make obs-plus-up` adds metrics-server, Loki, Tempo, OTel Collector and Fluent Bit; Prometheus
   scrapes Kafka, PostgreSQL, Airflow statsd, Loki, Tempo and Fluent Bit.

### Stateful data

Kafka, PostgreSQL and SeaweedFS use local-path PVCs. Data Applications intentionally omit the Argo CD
`resources-finalizer`, so `make data-down` removes Applications without cascading PVC deletion;
`CONFIRM=streamforge make data-nuke` is the explicit destructive operation. This is documented in
[ADR-0011](decisions/0011-local-secrets-bootstrap.md) and the data platform guide.

### Honest scope

Single-node Kafka (RF=1), one Spark executor, one Airflow scheduler and no schema registry/lineage.
These are explicit demo constraints, not accidental omissions. See
[docs/data-platform.md](data-platform.md).

## 8. Decision records

- [0001 — Use kind for local Kubernetes](decisions/0001-kind-for-local-kubernetes.md)
- [0002 — Separate application and infrastructure repositories](decisions/0002-two-repositories-for-app-and-infra.md)
- [0003 — Versioned images published on Git tags](decisions/0003-versioned-images-on-tags.md)
- [0004 — Helm as the packaging layer](decisions/0004-helm-for-packaging.md)
- [0005 — Argo CD with app-of-apps](decisions/0005-argocd-app-of-apps.md)
- [0006 — Shared reusable CI workflows](decisions/0006-shared-ci-workflows.md)
- [0007 — kube-state-metrics based observability](decisions/0007-kube-state-metrics-observability.md)
- [0008 — Optional Kafka/Airflow/Spark data platform](decisions/0008-event-pipeline-kafka-spark-airflow.md)
- [0009 — Pin Kubernetes 1.35.5](decisions/0009-pin-kubernetes-1-35.md)
- [0010 — Publish data images on data-v* tags](decisions/0010-data-image-publishing.md)
- [0011 — Local secret bootstrap for stateful data](decisions/0011-local-secrets-bootstrap.md)
- [0012 — SeaweedFS instead of MinIO](decisions/0012-seaweedfs-instead-of-minio.md)
- [0013 — Observability+ with Loki, Tempo and OTel](decisions/0013-observability-plus.md)
