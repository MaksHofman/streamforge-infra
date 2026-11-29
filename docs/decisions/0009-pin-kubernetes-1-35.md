# ADR-0009: Pin the local cluster to Kubernetes 1.35.5

- **Status:** Accepted
- **Date:** 2026-11-29

## Context

The data platform adds Apache Airflow 3.2.2 and CloudNativePG 1.30.2 to the local kind
cluster. Their upstream support matrices do not include the Kubernetes version previously
used by kind (`v1.37.0`):

- the Apache Airflow Helm chart `1.22.0` (Airflow 3.2.2) is tested on Kubernetes 1.30–1.35;
- CloudNativePG 1.30 supports Kubernetes `>=1.34 <1.37`;
- Strimzi 1.3.1 supports 1.32–1.37, and the Spark Operator has no documented ceiling.

The choice is between running unsupported software on 1.37 and pinning the local cluster to
a version covered by every data-platform component.

## Decision

Pin the kind node image in `infra/kind/kind-config.yaml` to `kindest/node:v1.35.5`.

The existing cluster must be recreated with:

```bash
make cluster-recreate
```

Git and GHCR remain the source of truth; the cluster is disposable.

## Consequences

**Positive**

- Airflow, CloudNativePG and the observability stack run inside their tested Kubernetes ranges.
- One documented Kubernetes version for the whole project; fewer “works on my machine” variables.
- `make cluster-recreate` makes the version explicit and reproducible.

**Negative**

- Recreating the cluster destroys local PVCs and running Pods; this is acceptable because the
  core demo is stateless and rebuilt from Git.
- The pinned node image must be bumped deliberately when upstream support moves.

**Neutral**

- Kubernetes 1.35.5 is still supported upstream at the time of writing; the pin is a
  compatibility choice, not a freeze for its own sake.

## Alternatives rejected

- **Stay on Kubernetes 1.37** — Airflow 3.2.2 is outside its tested range and CloudNativePG
  explicitly excludes 1.37. Would require a plain PostgreSQL StatefulSet and accepting an
  untested Airflow chart.
- **Pin to 1.36** — CloudNativePG supports 1.36, but Airflow 1.22 is still tested only to 1.35,
  so it does not solve the main incompatibility.
