# ADR-0005: Use Argo CD with an app-of-apps model

- **Status:** Accepted
- **Date:** 2026-11-29

## Context

The cluster should reconcile its desired state from Git without CI holding cluster credentials. The
project also needs a structure that can grow from one workload to several platform components without
turning the bootstrap into a long `kubectl apply` script.

Options:

- imperative `kubectl apply` from CI;
- Flux CD;
- Argo CD with one Application per workload;
- Argo CD with an app-of-apps root Application.

## Decision

Use **Argo CD**. A root Application manages the `gitops/applications` directory; each child Application
deploys one unit (the workload, and optionally monitoring or Kyverno).

Child Applications use:

```yaml
syncPolicy:
  automated:
    prune: true
    selfHeal: true
  syncOptions:
    - CreateNamespace=true
```

## Consequences

**Positive**

- Pull-based delivery; no cluster credentials in GitHub Actions.
- Adding a component means adding one Application manifest.
- Drift is reverted automatically; deleted-from-Git resources are pruned.
- Argo CD shows sync, health and a resource diff — a useful operational surface.
- The root Application makes bootstrap one `kubectl apply`.

**Negative**

- Argo CD itself must be installed imperatively (documented in `scripts/bootstrap-local.sh`).
- App-of-apps adds indirection for a single-workload project.
- `selfHeal` can surprise someone editing live resources; this is intentional and documented.
- Automated prune can delete resources removed from Git; the `finalizer` on Applications makes cascading
  deletion explicit.

**Neutral**

- Optional platform components live in a non-recursed subdirectory so they are opt-in.

## Alternatives rejected

- **CI deploys with kubectl** — requires cluster credentials in CI and gives no continuous reconciliation.
- **Flux CD** — a strong alternative; Argo CD was chosen for its UI and diff visibility in a portfolio
  context.
- **One flat Application** — cannot express optional components or independent sync lifecycles.
