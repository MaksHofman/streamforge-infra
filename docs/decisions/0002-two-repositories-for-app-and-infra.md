# ADR-0002: Separate application and infrastructure repositories

- **Status:** Accepted
- **Date:** 2026-11-08

## Context

The project contains application code and the platform that runs it. Both change, but for different
reasons and at different speeds. The CI pipelines, permissions and reviewers also differ.

Options:

- one repository with application and infrastructure directories;
- two repositories with a pinned image artifact;
- three repositories, adding a dedicated GitOps repository.

## Decision

Use two repositories:

1. `streamforge-app` — code, tests, Dockerfile, image CI and GHCR publication.
2. `streamforge-infra` — Kubernetes, Helm, GitOps, observability, security and documentation.

A third repository, `pipeline-templates`, holds reusable CI workflows shared by both. It contains no
application or environment specifics.

## Consequences

**Positive**

- Clear ownership: application CI can push packages; infrastructure CI can only read.
- Image version is an explicit contract (`image.tag`), not an implicit "latest build".
- Infrastructure history stays readable and independent of application commits.
- CI permissions follow the boundary instead of being granted to a monorepo.

**Negative**

- A release requires a change in two repositories (publish image, then bump the tag).
- Local development needs both repositories checked out for a full rebuild.
- Cross-repository changes need coordinated PRs.

**Neutral**

- The extra coordination is deliberate: it demonstrates a realistic platform/application split.

## Alternatives rejected

- **Monorepo** — simpler locally, but couples unrelated CI permissions and hides the artifact boundary.
- **Separate GitOps repository** — would add a third deploy layer before there is a second environment to
  justify it. The Helm chart in `streamforge-infra` is already declarative.
