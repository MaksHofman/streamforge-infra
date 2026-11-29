# ADR-0006: Share CI logic through reusable workflows

- **Status:** Accepted
- **Date:** 2026-11-08

## Context

The application and infrastructure repositories need CI, and both use the same building blocks:
YAML linting, Helm validation, Trivy scanning and a Python test/build pipeline. Duplicating workflow YAML
in both repositories creates drift and makes every fix a multi-repository change.

GitHub offers composite actions and reusable workflows (`workflow_call`).

## Decision

Keep reusable workflows in the `pipeline-templates` repository and call them with `uses:
MaksHofman/pipeline-templates/.github/workflows/<name>.yml@v1`.

The tag `v1` is the contract. Breaking changes require a new major tag.

## Consequences

**Positive**

- CI logic is written and reviewed once.
- Fixing a scanner version or a lint rule updates every consumer on the next run.
- Consumer workflows stay short and readable.
- The `@v1` tag makes the shared contract explicit and auditable.

**Negative**

- A change to `v1` affects both repositories immediately; it must be tested deliberately.
- Debugging spans two repositories.
- There is a single point of failure for CI logic.

**Neutral**

- Pin to a commit SHA instead of a tag if stricter supply-chain control is required; the tag is kept for
  readability in a portfolio context.

## Alternatives rejected

- **Duplicate YAML in each repository** — simple initially, but guarantees divergence.
- **Composite actions** — suitable for steps, not for whole jobs with their own runners and permissions.
- **A single monorepo** — rejected in ADR-0002 for permission and ownership reasons.
