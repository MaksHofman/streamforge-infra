# ADR-0001: Use kind for the local Kubernetes cluster

- **Status:** Accepted
- **Date:** 2026-11-08

## Context

The project needs a Kubernetes cluster that runs entirely on a developer machine. The cluster should be
fast to create and delete, behave like upstream Kubernetes, and work on Windows, macOS and Linux without
a paid cloud account.

Candidates considered:

- **kind** — Kubernetes nodes run as Docker containers.
- **minikube** — VM or container driver, broader add-on catalogue.
- **k3d** — k3s in Docker, lightweight, slightly different distribution.
- **Docker Desktop Kubernetes** — built in, but tied to Docker Desktop settings.

## Decision

Use **kind** with a single control-plane node defined in `infra/kind/kind-config.yaml`.

## Consequences

**Positive**

- The whole cluster is a disposable Docker container; `make teardown` removes everything.
- Multi-node topologies are possible later by editing the kind config.
- Upstream Kubernetes components, so manifests behave the same as on a managed cluster.
- No cloud account or cost.

**Negative**

- LoadBalancer Services stay `<pending>`; access uses `port-forward` (documented).
- Some managed-cluster features (cloud controller, CSI, managed add-ons) are absent.
- Docker Desktop must be running and given enough memory.

**Neutral**

- Cluster creation is slower than k3d on first run because the node image is pulled.

## Alternatives rejected

- **minikube** — heavier VM driver on Windows and a larger add-on surface than this project needs.
- **k3d** — viable, but k3s-specific behaviour adds a variable when the goal is upstream Kubernetes.
- **Docker Desktop Kubernetes** — less reproducible; configuration is not fully declarative in Git.
