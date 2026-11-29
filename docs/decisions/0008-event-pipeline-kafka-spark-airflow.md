# ADR-0008: Add an optional Kafka/Airflow/Spark data platform

- **Status:** Accepted
- **Date:** 2026-11-29

## Context

The core project demonstrates Kubernetes delivery, GitOps and observability for a tiny HTTP workload.
A CV-focused extension should show data engineering around the same platform without turning the core
demo into a heavy monolith or pretending that the event-processing platform is production ready.

Candidate shapes:

- a full e-commerce application with Kafka, Spark, PostgreSQL and object storage;
- only manifests for the data tools, with no real data flow;
- an opt-in, working pipeline with explicit laptop limits.

## Decision

Add an **optional data platform** as a separate Argo CD profile:

- Kafka (Strimzi, KRaft), Airflow `KubernetesExecutor`, Spark Operator, SeaweedFS S3 and CloudNativePG;
- a complete pipeline: Airflow generates events → Kafka → Spark batch → Parquet in S3 → validation;
- code in `data/`, deployment intent in `gitops/applications/data-platform/`;
- `make bootstrap` stays core-only; `make data-up` and `make data-full-up` opt in;
- one Kafka broker, one Spark executor, one Airflow scheduler and short retention.

## Consequences

**Positive**

- The repository shows a real, testable data flow rather than a list of tools.
- The core demo remains fast and small; a reviewer can stop at any profile.
- The same GitOps, security and observability patterns apply to data workloads.
- Pipeline code has unit tests and the upstream charts are rendered in CI.

**Negative**

- The full profile needs 20–24 GB of Docker memory; 15–16 GB is tight.
- Stateful data introduces PVC lifecycle and teardown risks.
- Airflow and Spark versions must be kept inside supported Kubernetes/stack ranges.
- More charts and CRDs mean more upgrade surface.

**Neutral**

- The data platform is explicitly a demo, not an HA reference architecture.

## Alternatives rejected

- **Full e-commerce platform** — far beyond the DevOps learning objective.
- **Manifests only** — would not prove that Kafka, Spark and S3 work together.
- **Default-on full stack** — would make the basic kind demo unusable on many laptops.
