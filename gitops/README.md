# GitOps with Argo CD

Argo CD watches this repository and reconciles the desired state with the local kind cluster. Git is the
only deployment interface: nobody runs `kubectl apply` against the workload in normal operation.

## Layout

```text
gitops/
├── bootstrap/
│   └── root-app.yaml          # applied once by bootstrap; manages applications/
└── applications/
    ├── streamforge-app.yaml   # the demo workload
    └── optional/              # resource-heavy components, opt-in
        ├── kube-prometheus-stack.yaml
        ├── kyverno.yaml
        └── kyverno-policies.yaml
```

The root Application uses `directory.recurse: false`, so `optional/` is not installed automatically.

## App-of-apps

```text
streamforge-root (root-app.yaml)
        └── manages directory gitops/applications
                └── streamforge-app
                        └── Helm chart helm/streamforge-app
```

Why an app-of-apps:

- bootstrap is one `kubectl apply -f gitops/bootstrap/root-app.yaml`;
- adding a component is one new Application file;
- every component has an independent sync and health status.

The trade-off is noted in [ADR-0005](../docs/decisions/0005-argocd-app-of-apps.md).

## Sync policy

| Setting | Value | Effect |
|---|---|---|
| `automated.prune` | `true` | resources removed from Git are deleted from the cluster |
| `automated.selfHeal` | `true` | manual changes to managed resources are reverted |
| `CreateNamespace=true` | — | the Application creates its destination namespace if missing |
| `PrunePropagationPolicy` | `foreground` | deletions wait for dependants |
| `PruneLast` | `true` | new resources are healthy before old ones are pruned |
| `retry` | exponential | transient API errors are retried instead of staying failed |

`selfHeal` means that `kubectl edit` and `kubectl scale` are temporary on managed resources. Change Git
instead.

## Bootstrap

```bash
# Prerequisites: kind cluster running and Argo CD installed.
kubectl apply -f gitops/bootstrap/root-app.yaml
kubectl -n argocd get applications -w
```

`make bootstrap` performs the cluster, namespace, Argo CD installation and this step in one command.

## Verify

```bash
kubectl -n argocd get applications
# NAME               SYNC STATUS   HEALTH STATUS
# streamforge-app    Synced        Healthy
# streamforge-root   Synced        Healthy
```

In the UI: **Applications → streamforge-app → App Diff** shows the rendered chart against live state.

## Demonstrating reconciliation

**Change desired state through Git.**

```bash
# edit helm/streamforge-app/values.yaml: replicaCount: 2
git commit -am "scale demo workload to two replicas"
git push
kubectl -n streamforge get pods -w
```

**Show self-heal.**

```bash
kubectl -n streamforge scale deploy streamforge-app --replicas=3
kubectl -n argocd get application streamforge-app -w
# OutOfSync → Synced; replicas return to the Git value
```

**Show rollback.**

```bash
git revert <bad-commit>
git push
# Argo CD applies the reverted commit
```

## Optional profiles

Two additional app-of-apps profiles are opt-in and are **not** managed by `streamforge-root`:

| Profile | Umbrella | Commands | Contents |
|---|---|---|---|
| Data platform | `gitops/applications/optional/data-platform.yaml` | `make data-up` | Kafka, PostgreSQL, SeaweedFS, Spark Operator, Airflow, Kafka UI |
| Observability+ | `gitops/applications/optional/observability-plus.yaml` | `make obs-plus-up` | metrics-server, Loki, Tempo, OTel Collector, Fluent Bit |

`make data-full-up` applies both. Their child Applications live in
`gitops/applications/data-platform/` and `gitops/applications/observability-plus/`. The data Applications
intentionally omit the `resources-finalizer` so `make data-down` does not cascade-delete PVCs. See
[docs/data-platform.md](../docs/data-platform.md) for the full workflow.

## Optional components

Apply these only when the machine has capacity. They are deliberately outside the root Application.

```bash
# Prometheus + Grafana (heaviest)
kubectl apply -f gitops/applications/optional/kube-prometheus-stack.yaml

# Kyverno, then the policies (the policy Application retries until the CRD exists)
kubectl apply -f gitops/applications/optional/kyverno.yaml
kubectl apply -f gitops/applications/optional/kyverno-policies.yaml
```

Remove them by deleting the Application with cascade:

```bash
kubectl -n argocd delete application kube-prometheus-stack --cascade=foreground
kubectl -n argocd delete application kyverno-policies --cascade=foreground
kubectl -n argocd delete application kyverno --cascade=foreground
```

## Adding a component

1. Create `gitops/applications/<name>.yaml` with `metadata.namespace: argocd`.
2. Point `source.path` at a chart or manifest directory in this repository.
3. Set a destination namespace and `CreateNamespace=true` if it is new.
4. Commit. The root Application creates the new Application on its next sync.

Use `argocd.argoproj.io/sync-wave` only when ordering matters (for example, Kyverno before its policies).

## Repository access

This repository is public, so Argo CD reads it anonymously over HTTPS. For a private repository, register
it with a read-only deploy key or a GitHub App — never with a personal token committed to Git.

## Environments

The project currently has one environment (`local`). The chart values are the environment configuration.
To add an environment later:

1. add a values file (for example `gitops/environments/staging/values.yaml`);
2. create an Application per environment with the appropriate `valueFiles` and destination;
3. keep the shared defaults in `helm/streamforge-app/values.yaml` and override only what differs.

A second environment is intentionally out of scope until there is a real cluster to deploy it to.
