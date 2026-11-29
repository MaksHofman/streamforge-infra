# Cost estimate — design only, nothing deployed

> **Illustrative estimate.** Prices change and vary by region, commitment and usage. Verify every line in
> the [AWS Pricing Calculator](https://calculator.aws/) before making a decision. This table exists to
> show awareness of cost drivers, not to quote a price.

**Assumptions**

- region `us-east-1`, on-demand pricing, no Savings Plans or credits;
- 730 hours per month;
- 3 availability zones, one NAT gateway per AZ;
- EKS managed node group with 3 × `t3.medium`;
- self-managed Prometheus/Grafana on the nodes (managed observability priced separately);
- low traffic; no data transfer beyond image pulls and log shipping.

## Monthly estimate

| Resource | Assumption | Approx. monthly |
|---|---|---|
| EKS control plane | $0.10/hour | **$73** |
| EC2 nodes | 3 × `t3.medium` @ ~$0.0416/hour | **$91** |
| EBS for nodes | 3 × 20 GiB gp3 @ ~$0.08/GiB-month | **$5** |
| NAT gateways | 3 × $0.045/hour | **$99** |
| NAT data processing | ~50 GB @ ~$0.045/GB | **$2** |
| Application Load Balancer | ~$0.0225/hour + LCU | **$18** |
| Route 53 hosted zone | $0.50/month | **$1** |
| ECR storage | ~5 GB @ ~$0.10/GiB-month | **$1** |
| CloudWatch Logs | ~5 GB ingested + storage | **$5** |
| Data transfer out | low | **$5** |
| **Total (approximate)** | | **~$300/month** |

Managed observability would add roughly **$50–150/month** depending on metric volume and Grafana
editors. A single NAT gateway instead of three saves about **$66/month** at the cost of an AZ failure
domain.

## Cost drivers, ranked

1. **NAT gateways** — hourly charge dominates at low traffic. One per AZ is an availability choice, not
   a requirement.
2. **EKS control plane** — fixed $73/month regardless of workload size.
3. **EC2 nodes** — right-size; `t3.small` may be enough for a demo but monitor memory pressure.
4. **Load balancer** — one ALB is fine; avoid one per service.
5. **Observability** — managed metrics are priced per sample; cardinality is the hidden cost.

## Cheaper alternatives

| Option | Trade-off |
|---|---|
| Single NAT gateway | saves ~$66/month, one AZ becomes a single point of failure |
| 2 × `t3.small` nodes | saves ~$60/month, less headroom for monitoring |
| Self-managed Prometheus/Grafana | no managed-service fee, consumes node capacity |
| EKS Spot node group | large savings, interruptions acceptable only for the demo workload |
| Keep everything local | **$0**, which is why the project runs on kind |

## Teardown checklist

If this were ever deployed, teardown must remove every billable resource:

1. delete Kubernetes workloads and the Argo CD Applications (or destroy the cluster);
2. `terraform destroy` the environment stack;
3. verify in the console: EKS cluster, node group, EC2 instances, NAT gateways, elastic IPs, ALB,
   EBS volumes, ECR repository, CloudWatch log groups, AMP workspace, Grafana workspace;
4. check for orphaned EBS snapshots and unattached elastic IPs;
5. remove the Route 53 record but keep the hosted zone only if it is still needed;
6. confirm the Billing dashboard shows no remaining hourly resources;
7. keep the Terraform state bucket until the environment is definitively retired (it is cheap and
   contains the audit trail).

> The local project requires none of this: `make teardown` deletes the kind cluster and the cost stays
> at zero.
