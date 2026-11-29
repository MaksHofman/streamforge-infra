# Cloud design — **DESIGN ONLY / NOT DEPLOYED**

> **Warning**
> Nothing in this directory is provisioned. There is no Terraform state, no AWS account, no cloud
> credentials and no deployment workflow. The contents are an architecture exercise that shows how the
> local design would map to AWS if it were ever required.
>
> Do **not** run `terraform apply` from this directory. No runnable Terraform is stored here.

## Why a design-only section

The project deliberately runs locally: it needs no cloud account, no cost and no long-lived credentials.
A cloud section is useful for two reasons:

1. it documents how local components map to managed services;
2. it makes the operational and cost trade-offs explicit without pretending they have been tested.

## Contents

| Document | Topic |
|---|---|
| [architecture/aws-reference-architecture.md](architecture/aws-reference-architecture.md) | accounts, network, compute, registry, delivery, observability, identity |
| [terraform-plan/README.md](terraform-plan/README.md) | planned Terraform layout, state strategy, rollout order |
| [cost-estimate/README.md](cost-estimate/README.md) | illustrative monthly cost and teardown procedure |

## Mapping from the local environment

| Local (implemented) | AWS (proposed, not deployed) |
|---|---|
| kind single-node cluster | Amazon EKS with managed node groups across three AZs |
| GHCR | Amazon ECR (or keep GHCR and use IRSA-friendly pull credentials) |
| Argo CD in kind | Argo CD on EKS, or EKS Capabilities / Argo CD with AWS-managed add-ons |
| ClusterIP + `port-forward` | ALB Ingress or Gateway API behind Route 53 and ACM |
| Prometheus + Grafana in kind | Amazon Managed Service for Prometheus + Amazon Managed Grafana |
| Alertmanager | Amazon Managed Prometheus Alertmanager or an external receiver |
| GitHub Actions `GITHUB_TOKEN` | GitHub Actions OIDC → short-lived IAM role, no static keys |
| Kubernetes Secrets created manually | AWS Secrets Manager + External Secrets Operator |
| No persistent storage | Amazon EBS (gp3) for cluster workloads, S3 for artifacts |
| Local logs (`kubectl logs`) | CloudWatch Logs with a Fluent Bit DaemonSet |
| Kafka (Strimzi, single node) | Amazon MSK (multi-AZ) or MSK Serverless |
| Airflow (KubernetesExecutor) | Amazon MWAA, or self-managed Airflow on EKS |
| Spark Operator + Spark jobs | EMR on EKS or EMR Serverless |
| SeaweedFS S3 | Amazon S3 with IAM/IRSA and bucket policies |
| PostgreSQL (CloudNativePG) | Amazon RDS for PostgreSQL or Aurora PostgreSQL |
| Loki / Tempo / OTel Collector | CloudWatch Logs / X-Ray, or Grafana Cloud/AMP/AMG |
| Kubernetes metrics | Amazon Managed Service for Prometheus (AMP) |

The core workload is stateless. The local data platform is implemented, but the cloud mapping of Kafka,
Airflow, Spark, S3, PostgreSQL and logs/traces is **design only and not deployed**.

## Non-negotiables if this were implemented

- **No long-lived AWS access keys** in GitHub. Use OIDC federation and short-lived role sessions.
- **Private networking.** Worker nodes in private subnets; no public IPs on nodes.
- **Least privilege.** One IRSA role per workload; no shared administrator role.
- **Encrypted state.** Terraform state in S3 with SSE-KMS, versioning and DynamoDB locking.
- **No automatic apply.** Plan-only CI until a human approves; the local project stays local.
- **Documented teardown.** Every billable resource must be removable by one command or documented step.

## What this section is not

It is not a claim that the architecture is production-ready, cost-optimised or security-reviewed. It is a
documented starting point with explicit assumptions.
