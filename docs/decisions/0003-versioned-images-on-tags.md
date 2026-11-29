# ADR-0003: Publish immutable images on version tags

- **Status:** Accepted
- **Date:** 2026-11-08

## Context

Kubernetes must pull a known, reproducible image. Options:

- build and push on every push to `main`;
- build on every commit but publish only on tags;
- publish on a schedule or manually.

## Decision

The application pipeline runs tests, builds the image and scans it on pull requests and pushes to
`main`. It publishes to GHCR **only when the ref is a `v*` tag**, and only after the Trivy CRITICAL gate
passes.

The chart pins a version tag (for example `0.1.0`) — never `latest`. Published tags are immutable by
convention.

## Consequences

**Positive**

- Every deployed image maps to a reviewed, tagged commit.
- A failing scan never reaches the registry.
- Rollbacks are explicit tag changes in Git.
- No credentials are stored in either repository; CI uses the scoped `GITHUB_TOKEN`.

**Negative**

- Publishing requires creating and pushing a tag.
- The image built during PR validation is not the identical artifact that is pushed later (both are built
  from the same commit, with layer caching, but they are separate builds).

**Neutral**

- `latest` is intentionally not maintained, so consumers must choose a version.

## Alternatives rejected

- **Push on every `main` commit** — produces untraceable images and makes rollback ambiguous.
- **`latest` only** — breaks reproducibility and causes `ImagePullBackOff` surprises when the tag is not
  refreshed.
- **Manual local builds only** — works, but loses the automated scan gate and the provenance link between
  commit and artifact.
