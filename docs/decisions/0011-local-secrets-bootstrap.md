# ADR-0011: Bootstrap stateful data secrets locally

- **Status:** Accepted
- **Date:** 2026-11-29

## Context

Kafka, PostgreSQL, Airflow and S3 need credentials. The repository has no secret manager: the core
project creates its pull secrets imperatively and documents that tokens are never committed.

Options:

- commit example passwords in values files (unacceptable);
- add External Secrets Operator or Sealed Secrets (extra component and cluster setup);
- generate secrets in a local bootstrap script and reference only their names from Git.

## Decision

`scripts/data-secrets.sh` creates the local secrets idempotently before the data umbrella is applied:

| Secret | Namespace | Purpose |
|---|---|---|
| `airflow-fernet-key`, `airflow-api-secret-key`, `airflow-jwt-secret` | `airflow` | Airflow 3 encryption and API auth |
| `airflow-pg-credentials` | `database` | CloudNativePG initdb user/password |
| `airflow-metadata` | `airflow` | SQLAlchemy connection string |
| `seaweedfs-s3-credentials` | `storage`, `spark`, `airflow` | S3 client contract (dummy values while auth is off) |

Values are generated with Python/`os.urandom`, never echoed, and never written to Git. `.gitignore`
also excludes `*.secret.yaml` and `data/**/*.secret.yaml`.

## Consequences

**Positive**

- No credentials in Git history.
- Airflow 3 secrets (`api-secret-key`, `jwt-secret`) are created correctly for the 3.2.2 chart; it no
  longer uses the `webserver-secret-key` path.
- The script is idempotent and reuses existing values on re-run.

**Negative**

- Secrets are not GitOps-reconciled; they are a documented bootstrap exception.
- Recreating the cluster requires running `make data-up` (which runs the script) again.
- Rotating secrets is manual and must be coordinated with the consumers.

**Neutral**

- External Secrets/Vault is listed as a future extension for a real environment.

## Alternatives rejected

- **Sealed Secrets / External Secrets in this phase** — extra CRDs and bootstrap complexity for a local
  demo; deferred.
- **Static passwords in values** — leaks credentials and is not acceptable even for a portfolio repo.
- **Relying on CloudNativePG-generated app secret only** — workable, but creates a startup ordering
  dependency between CNPG and Airflow. A pre-created initdb secret is deterministic.
