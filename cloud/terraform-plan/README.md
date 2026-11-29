# Terraform plan — design only, not implemented

> **No Terraform code is stored here and no state exists.** This document describes how the cloud design
> would be implemented safely. Do not treat it as runnable configuration.

## Why no `.tf` files in this repository

1. **Nothing should be applied by accident.** A `.tf` file in a CI-scanned repository invites a
   well-meaning `terraform apply`.
2. **No state backend exists.** Terraform without a remote backend and locking is not a safe starting
   point.
3. **The local project is the deliverable.** The cloud section is architecture documentation, and the
   README must not imply otherwise.

Terraform work for AWS already lives in separate projects (`aks-terraform-infra`,
`gcp-terraform-infra`); this repository stays focused on Kubernetes delivery.

## Planned layout

```text
cloud/terraform-plan/
├── modules/
│   ├── network/        # VPC, subnets, NAT, route tables, endpoints
│   ├── eks/            # cluster, managed node group, add-ons, access entries
│   ├── ecr/            # repository, lifecycle policy, scanning
│   ├── iam/            # GitHub OIDC provider, CI role, IRSA roles
│   └── observability/  # AMP, AMG, CloudWatch log groups
├── envs/
│   └── dev/            # composition of modules, dev-sized values
├── backend.tf          # S3 + DynamoDB backend (per environment)
├── versions.tf         # provider and Terraform version pins
└── README.md
```

## State strategy

| Concern | Design |
|---|---|
| Backend | S3 bucket, versioned, SSE-KMS encrypted |
| Locking | DynamoDB table or S3 native locking |
| Separation | one state per environment; no shared state between dev and future environments |
| Access | CI plan role has read-only state access; apply is manual and separately authorised |
| Recovery | versioning + MFA delete; documented restore of a previous object version |

## Rollout order

1. **Bootstrap** — S3 bucket, DynamoDB table, KMS key, GitHub OIDC provider (created once, manually or
   with a minimal bootstrap stack).
2. **Network** — VPC, subnets, NAT, endpoints.
3. **ECR** — repository with image scanning and lifecycle rules.
4. **EKS** — cluster, node group, core add-ons, access entries.
5. **IAM** — CI role restricted to pushes from `streamforge-app` tags; IRSA roles for cluster add-ons.
6. **Observability** — log groups, AMP workspace, Grafana workspace.
7. **Cluster configuration** — install Argo CD and point it at this repository.

Steps 2–6 are `terraform plan` only until reviewed. Step 7 is a cluster operation, not Terraform.

## Guardrails

- `prevent_destroy` on the ECR repository and state bucket.
- `deletion_protection` on the EKS cluster for any environment that is not explicitly ephemeral.
- No `0.0.0.0/0` ingress except 443 on the ALB.
- No IAM `*` actions or resources in workload roles.
- `terraform fmt -check`, `terraform validate` and a policy scan (Trivy/Checkov) in CI **if** code is
  ever added.
- Plan output reviewed before apply; apply only from an approved pipeline or a named operator.

## Cost and teardown

See [../cost-estimate/README.md](../cost-estimate/README.md). A destroy plan must be run and reviewed
before any apply, so the teardown path is known in advance.

## Status

| Item | Status |
|---|---|
| Architecture documented | ✅ |
| Module layout designed | ✅ |
| Terraform code written | ❌ |
| State backend created | ❌ |
| Any resource applied | ❌ |
