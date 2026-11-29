# ADR-0004: Package the workload with Helm

- **Status:** Accepted
- **Date:** 2026-11-08

## Context

The Deployment and Service need to be parameterised (image tag, replicas, resources, probes) and
validated before they reach the cluster. Options:

- plain Kubernetes manifests with Kustomize overlays;
- a Helm chart;
- raw manifests with `envsubst` or `sed`.

## Decision

Use a Helm chart at `helm/streamforge-app`. Values hold every environment-specific setting; templates
contain only structure.

The chart is rendered directly by Argo CD from Git. No separate chart repository is used.

## Consequences

**Positive**

- Image tag, replicas, resources and probe timing are one-line value changes.
- `helm lint` and `helm template` provide fast local feedback.
- kubeconform can validate the rendered output in CI.
- Argo CD natively understands Helm sources and handles upgrades.

**Negative**

- Templates add a layer of indirection compared with plain YAML.
- Values and templates can drift if a value is added but not consumed.
- Helm's release state is a second source of truth; with Argo CD `ServerSideApply` and automated sync,
  this is contained, but troubleshooting must consider both.

**Neutral**

- The chart is intentionally minimal — no library chart or shared dependencies.

## Alternatives rejected

- **Kustomize only** — excellent for plain overlays, but less natural for passing typed runtime values
  and for `helm lint`/render validation of a reusable package.
- **Raw manifests + templating scripts** — no schema, no linting, poor readability.
- **Both Helm and Kustomize** — unnecessary complexity for one environment.
