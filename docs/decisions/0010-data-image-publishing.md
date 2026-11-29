# ADR-0010: Publish data pipeline images on `data-v*` tags

- **Status:** Accepted
- **Date:** 2026-11-29

## Context

The data platform needs three custom images:

- `streamforge-data-events` — the synthetic event producer;
- `streamforge-data-spark` — Spark 4 plus pinned Kafka/S3 connector JARs;
- `streamforge-data-airflow` — a thin image pinned to the official Airflow base.

The existing project rule is that infrastructure CI validates configuration and does not build or
publish images. Application images are published from `streamforge-app` on version tags.

Building these images from scratch on every PR would be slow, duplicate the application pipeline, and
blur the repository boundaries.

## Decision

Add a separate workflow, `.github/workflows/data-images.yml`, triggered only by `data-v*` tags (and
manual dispatch). It builds the three images, scans each with Trivy (CRITICAL gate) **before** pushing,
then publishes to GHCR with the version tag and short SHA.

The regular Infrastructure CI (`.github/workflows/ci.yml`) remains validation-only and never builds an
image. The exception is scoped and documented here rather than silently changing the rule.

## Consequences

**Positive**

- Images are reproducible and tied to a Git tag.
- A vulnerable image never reaches GHCR because the scan precedes push.
- PR feedback stays fast; no multi-gigabyte Spark build per pull request.
- The image names and tags are visible in Git values (`data/airflow/values-local.yaml`,
  `data/spark-applications/`).

**Negative**

- Publishing is a deliberate extra step (`git tag data-v0.1.0 && git push origin data-v0.1.0`).
- The Spark image is large (Spark base plus connectors), so pushes take longer.
- A three-image matrix adds CI complexity that a single app image does not have.
- `.trivyignore` contains reviewed exceptions for upstream Spark 4.0.1 JARs and the Airflow 3.2.2 core
  CVE. The Airflow Dockerfile upgrades OS/Python packages and removes an unused nested `uv` tool env;
  the remaining Spark exceptions should be revisited when Spark is upgraded as a unit.

**Neutral**

- The workflow is independent of the reusable `pipeline-templates` workflows because those templates are
  intentionally scoped to the application pipeline.

## Alternatives rejected

- **Build in Infrastructure CI** — violates the validation-only rule and slows every PR.
- **A fourth repository** — clean, but the user chose to keep pipeline code in this repository.
- **Runtime `--packages`** — non-reproducible, requires Maven access from the cluster and fills an
  ephemeral Ivy cache on every run.
