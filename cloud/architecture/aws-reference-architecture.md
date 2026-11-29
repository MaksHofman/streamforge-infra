# AWS reference architecture — design only, not deployed

> This is a proposal. No AWS resources exist. Prices and service features must be verified against
> current AWS documentation before any implementation.

## 1. Goals

- Run the same workload and delivery model as the local environment on managed AWS services.
- Keep the GitOps contract: Argo CD pulls desired state from Git; CI never deploys.
- Use short-lived credentials everywhere.
- Keep the blast radius small and the cost predictable.

## 2. Account and network layout

```mermaid
flowchart TB
    subgraph AWS["AWS account (single, non-production)"]
        subgraph VPC["VPC 10.20.0.0/16"]
            subgraph AZ1["us-east-1a"]
                PUB1[Public subnet<br/>ALB / NAT]
                PRIV1[Private subnet<br/>EKS nodes]
            end
            subgraph AZ2["us-east-1b"]
                PUB2[Public subnet<br/>ALB / NAT]
                PRIV2[Private subnet<br/>EKS nodes]
            end
            subgraph AZ3["us-east-1c"]
                PUB3[Public subnet<br/>ALB / NAT]
                PRIV3[Private subnet<br/>EKS nodes]
            end
        end

        subgraph EKS["Amazon EKS"]
            CP[Managed control plane]
            NG[Managed node group<br/>2–3 × t3.medium]
            ARGO[Argo CD]
            APP[streamforge-app]
            OBS[Prometheus / Grafana<br/>or managed services]
            CP --- NG
            NG --- ARGO
            NG --- APP
            NG --- OBS
        end

        ECR[(ECR<br/>streamforge-app)]
        SM[Secrets Manager]
        KMS[KMS]
        S3[(S3<br/>Terraform state / artifacts)]
        CW[CloudWatch Logs]
    end

    GH[GitHub Actions] -->|OIDC| IAM[IAM role]
    IAM -->|push image| ECR
    ECR -->|image pull via IRSA| APP
    R53[Route 53] --> ALB[ALB Ingress]
    ALB --> APP
    ARGO -->|Git pull| REPO[(GitHub repository)]
    SM --> APP
    KMS --- S3
    EKS --> CW
```

## 3. Components

### 3.1 Network

| Item | Design |
|---|---|
| VPC | `10.20.0.0/16` |
| Public subnets | one per AZ, for ALB and NAT gateways only |
| Private subnets | one per AZ, EKS nodes; no public IPs |
| NAT | one NAT gateway per AZ for high availability (cost trade-off below) |
| VPC endpoints | S3 gateway endpoint; interface endpoints for ECR, STS, CloudWatch if NAT traffic is costly |
| Security groups | nodes accept only cluster traffic; ALB to nodes on the app port |

**Trade-off:** three NAT gateways are highly available but cost roughly 3× one NAT gateway. A
non-production environment can use a single NAT gateway in one AZ and accept the availability risk.

### 3.2 Compute

| Item | Design |
|---|---|
| EKS control plane | managed, Kubernetes version within standard support |
| Node group | managed, 2–3 × `t3.medium`, private subnets, one node per AZ |
| Autoscaling | Cluster Autoscaler or Karpenter; not needed for the demo footprint |
| Namespaces | `argocd`, `streamforge`, `monitoring`, `kyverno` |
| Workload | same Helm chart, `replicaCount: 2`, pod anti-affinity across nodes |

The local chart is reused without changes; only values differ (image registry, replicas, resources,
ingress).

### 3.3 Registry

Options:

1. **Amazon ECR** — native IAM/IRSA pull, image scanning, lifecycle policies.
2. **Keep GHCR** — no migration, but private pulls need an image pull secret or a credential helper.

The design prefers ECR for a single-cloud deployment: node role or IRSA grants pull access, and no
long-lived registry credential is stored in the cluster. Migrating means changing `image.repository` in
the chart values and adding an ECR push step to the application pipeline.

### 3.4 Delivery

```mermaid
sequenceDiagram
    participant GH as GitHub Actions
    participant STS as AWS STS
    participant ECR as Amazon ECR
    participant Git as Git (main)
    participant Argo as Argo CD on EKS
    participant EKS as EKS

    GH->>STS: OIDC token → AssumeRoleWithWebIdentity
    STS-->>GH: short-lived credentials
    GH->>ECR: push image (tag = Git tag)
    GH->>Git: infrastructure PR bumps image tag
    Git-->>Argo: Argo CD observes commit
    Argo->>EKS: sync Helm release
```

Key points:

- no static AWS keys; GitHub OIDC trust policy restricted to `repo:MaksHofman/streamforge-app:ref:refs/tags/v*`;
- the image is built and scanned before push, as in the local pipeline;
- Argo CD on EKS pulls from Git, so CI still does not hold cluster credentials.

### 3.5 Identity and secrets

| Need | Mechanism |
|---|---|
| CI pushes images | IAM role assumable via GitHub OIDC, ECR push/pull only |
| Pods pull images | node instance role or IRSA with ECR read |
| Application secrets | Secrets Manager + External Secrets Operator → Kubernetes Secret |
| Encryption | KMS customer-managed key for state, secrets and EBS |
| Human access | AWS IAM Identity Center, no shared root account |

### 3.6 Observability

| Local | AWS option |
|---|---|
| Prometheus | Amazon Managed Service for Prometheus (AMP) |
| Grafana | Amazon Managed Grafana |
| Alertmanager | AMP alert manager or Grafana alerting |
| Logs | CloudWatch Logs via Fluent Bit |
| Tracing | OpenTelemetry → AWS X-Ray or a third-party backend (not implemented) |

Managed services remove the need to run and scale the monitoring stack, at the cost of per-metric and
per-workspace pricing.

### 3.7 Ingress and DNS

- Route 53 hosted zone for the demo domain.
- ACM certificate in the same region as the ALB.
- AWS Load Balancer Controller with an `Ingress` (or Gateway API) mapping host → Service.
- WAF optional, not implemented in the design.

## 4. Availability and failure domains

| Failure | Impact | Mitigation |
|---|---|---|
| one AZ unavailable | ALB, nodes and NAT in that AZ fail | nodes spread across three AZs; `replicaCount: 2` with anti-affinity |
| node failure | Pods rescheduled | managed node group + replica count |
| ECR unavailable | new Pods cannot pull; running Pods unaffected | images cached on nodes; retry |
| Argo CD unavailable | delivery pauses, runtime continues | reinstall; Git remains source of truth |
| region failure | full outage | out of scope; would require multi-region design |

## 5. Security boundaries

- public: ALB and Route 53 only;
- private: nodes, control plane ENIs, pods, ECR endpoint;
- no SSH into nodes; use SSM Session Manager if access is ever required;
- no cluster-admin for human users by default; use EKS access entries with scoped roles;
- Kyverno policies promoted to Enforce before exposing a workload publicly.

## 6. Explicit non-goals

- Multi-region active/active.
- Migrating the implemented local data platform (Strimzi Kafka, Airflow, Spark, SeaweedFS S3,
  CloudNativePG) to MSK/MWAA/EMR/S3/RDS. The local implementation is real; this migration is design
  only.
- Production SLA, on-call rotation or DR testing.
- Cost optimisation beyond the illustrative estimate.

## 7. If this were implemented

1. Write Terraform modules for network, EKS, ECR, IAM and observability.
2. Store state in S3 with locking; plan-only CI, manual apply.
3. Reuse the Helm chart with cloud-specific values.
4. Point Argo CD at the cluster with a read-only deploy key.
5. Load-test and review cost before leaving the environment running.

None of these steps has been performed.
