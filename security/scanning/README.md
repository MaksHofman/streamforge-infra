# Scanning strategy

Two scans run in two different pipelines. They cover different artifacts and have different failure
semantics.

## 1. Application image — `streamforge-app` CI

| Property | Value |
|---|---|
| Tool | Trivy `0.76.1` (pinned Docker image) |
| Target | locally built image `local/scan-candidate:<sha>` |
| Failure gate | CRITICAL, exit code 1 |
| Unfixed CVEs | ignored by the gate (`--ignore-unfixed`) |
| Report | SARIF artifact, 30-day retention |
| Order | scan **before** push, so a vulnerable image never reaches GHCR |

The gate is intentionally narrow: a portfolio project should not be blocked forever by a CRITICAL CVE in
a base-image package that has no fix. The gate blocks when a fix exists; the SARIF report still lists
unfixed findings for review.

## 2. Infrastructure configuration — `streamforge-infra` CI

| Property | Value |
|---|---|
| Tool | Trivy config (`aquasec/trivy:0.76.1`) |
| Target | repository root: Kubernetes manifests, Helm templates, Dockerfile |
| Failure gate | HIGH and CRITICAL, exit code 1 |
| Scope | configuration mistakes, not runtime state |

Typical findings: missing security context, privileged containers, missing resource limits, writable root
filesystem, unsafe defaults in rendered manifests.

## Run locally

```bash
# Configuration scan (same severity gate as CI)
docker run --rm -v "$PWD:/src:ro" aquasec/trivy:0.76.1 config \
  --severity HIGH,CRITICAL --exit-code 1 /src

# Image scan
docker build -t streamforge-app:local ../streamforge-app
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
  aquasec/trivy:0.76.1 image --severity HIGH,CRITICAL streamforge-app:local

# Human-readable report, all severities
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
  aquasec/trivy:0.76.1 image --severity UNKNOWN,LOW,MEDIUM,HIGH,CRITICAL streamforge-app:local
```

## 3. Data pipeline images — `data-v*` tags

`.github/workflows/data-images.yml` builds the three optional data images and scans each **before**
pushing to GHCR:

| Image | Base | Notes |
|---|---|---|
| `streamforge-data-events` | `python:3.12-slim` | application code owned by this repo |
| `streamforge-data-spark` | `apache/spark:4.0.1` | upstream Spark JARs plus Kafka/S3 connectors |
| `streamforge-data-airflow` | `apache/airflow:3.2.2` | OS/Python packages upgraded in the Dockerfile |

The gate is CRITICAL with `--ignore-unfixed`, same as the app pipeline. `.trivyignore` contains reviewed
exceptions for upstream Spark 4.0.1 JARs and the Airflow 3.2.2 core CVE; every exception has a
justification and is tracked in [ADR-0010](../../docs/decisions/0010-data-image-publishing.md). A new
CRITICAL CVE is not silently ignored — it fails the build until it is either fixed or explicitly
reviewed.

## What the scans do not cover

- **No application dependency audit beyond the image.** The app has no third-party dependencies, so this
  is currently equivalent. Adding dependencies would require `pip-audit` or Trivy's filesystem scan.
- **No secret scanning.** Add gitleaks or GitHub secret scanning as a separate check.
- **No IaC policy-as-code evaluation** (OPA/Conftest). Kyverno covers admission, not pre-merge intent.
- **No SBOM, signing or attestation.** A production pipeline would generate an SBOM, sign the image and
  verify at admission.
- **No scheduled re-scan.** A CVE published after the image was built is not detected until the next run.
  GitHub's dependency/container scanning or a scheduled Trivy job closes that gap.

## Improving the gate later

1. Generate an SBOM (`--format cyclonedx`) and attach it to the release.
2. Sign the image with cosign and store the signature in GHCR.
3. Add a Kyverno `ImageValidatingPolicy` in `Deny` mode.
4. Run a scheduled scan of published tags and open an issue automatically when a new CRITICAL appears.
