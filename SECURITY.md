# Security policy

## Supported versions

This is a portfolio project with a single active branch.

| Version | Supported |
|---|---|
| `main` | ✅ |
| older commits | ❌ |

## Reporting a vulnerability

Please **do not open a public issue** for a security problem.

Use GitHub's private vulnerability reporting:
**Security → Advisories → Report a vulnerability** in this repository.

Include:

- affected file, manifest or workflow;
- a short description and impact;
- reproduction steps or a proof of concept;
- a suggested fix, if you have one.

This is a personal learning project, so there is no formal SLA. Reports will be acknowledged as soon as
practical and fixed on `main`.

## Security model

| Control | Implementation |
|---|---|
| No committed secrets | tokens are never stored in Git; CI uses scoped `GITHUB_TOKEN` |
| Least-privilege CI | `contents: read` by default; `packages: write` only for image publishing |
| Non-root workload | numeric UID, `runAsNonRoot`, read-only root filesystem, dropped capabilities |
| Image scanning | Trivy CRITICAL gate before push to GHCR |
| Configuration scanning | Trivy config HIGH/CRITICAL gate in infrastructure CI |
| Admission policies | Kyverno `ValidatingPolicy` (CEL) in audit mode for tags, root, limits and privileged mode |
| Supply chain | immutable image tags; no `latest` in deployments |

Known limitations are listed in [security/README.md](security/README.md) and
[security/scanning/README.md](security/scanning/README.md). They are documented rather than implied to
be solved.

## Out of scope

- The local kind cluster is not hardened as a production environment.
- Cloud design documents under `cloud/` describe a proposal; no cloud resources exist.
- Denial-of-service testing against public infrastructure.
