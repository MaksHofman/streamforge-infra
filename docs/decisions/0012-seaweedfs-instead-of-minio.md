# ADR-0012: Use SeaweedFS instead of MinIO for local S3

- **Status:** Accepted
- **Date:** 2026-11-29

## Context

Spark writes Parquet to an S3-compatible object store. MinIO was the obvious local choice, but MinIO
Community Edition was retired (images stopped in late 2025 and the charts repository is frozen). Using
it in a new project would add an abandoned dependency.

Options:

- MinIO — familiar, but unmaintained CE and frozen charts;
- SeaweedFS — maintained, S3 gateway, single all-in-one pod;
- Garage — lightweight S3-compatible store, smaller ecosystem/chart coverage;
- LocalStack — a development emulator, not a storage service;
- a cloud S3 bucket — outside the local/no-cost scope.

## Decision

Use **SeaweedFS 4.55.0** in all-in-one mode (`master`, `volume`, `filer` and S3 gateway in one pod) with
a 5 GiB local-path PVC and a `streamforge` bucket created by the chart's bucket hook.

The Spark and Airflow clients use path-style access to
`http://seaweedfs-all-in-one.storage.svc.cluster.local:8333`. S3 auth is disabled locally; the
`seaweedfs-s3-credentials` secret supplies a stable dummy contract for boto3 and Spark. The cloud design
maps this component to Amazon S3 with IAM/IRSA.

## Consequences

**Positive**

- One pod and one PVC instead of a distributed object-store stack.
- A maintained, actively released project with an S3 API usable by Hadoop/Spark.
- Bucket lifecycle is part of the chart; no separate console/operator.
- No MinIO licensing/retirement risk.

**Negative**

- SeaweedFS is less familiar than MinIO to some reviewers.
- All-in-one mode is not HA; it is a laptop demo.
- Auth is off locally, so the S3 credentials are placeholders.

**Neutral**

- The S3 endpoint is configuration, not application code; switching to MinIO/Garage/S3 is a values
  change for the clients.

## Alternatives rejected

- **MinIO CE** — retired; unacceptable for a new repository.
- **Garage** — viable, but less mature chart/documentation coverage for this kind demo.
- **LocalStack** — an emulator, not a storage service; weaker fit for Spark Parquet output.
- **Cloud S3** — violates the local-only, no-cost policy.
