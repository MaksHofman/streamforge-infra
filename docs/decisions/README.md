# Architecture Decision Records

An ADR records a decision that is hard to reverse, the context in which it was made, and its
consequences. Status values:

- **Accepted** — in effect.
- **Superseded** — replaced by a later ADR (link provided).
- **Proposed** — under consideration, not implemented.

| ADR | Decision | Status |
|---|---|---|
| [0001](0001-kind-for-local-kubernetes.md) | Use kind for the local Kubernetes cluster | Accepted |
| [0002](0002-two-repositories-for-app-and-infra.md) | Separate application and infrastructure repositories | Accepted |
| [0003](0003-versioned-images-on-tags.md) | Publish immutable images on version tags | Accepted |
| [0004](0004-helm-for-packaging.md) | Package the workload with Helm | Accepted |
| [0005](0005-argocd-app-of-apps.md) | Use Argo CD with an app-of-apps model | Accepted |
| [0006](0006-shared-ci-workflows.md) | Share CI logic through reusable workflows | Accepted |
| [0007](0007-kube-state-metrics-observability.md) | Observe workload health through kube-state-metrics | Accepted |
| [0008](0008-event-pipeline-kafka-spark-airflow.md) | Add an optional Kafka/Airflow/Spark data platform | Accepted |
| [0009](0009-pin-kubernetes-1-35.md) | Pin the local cluster to Kubernetes 1.35.5 | Accepted |
| [0010](0010-data-image-publishing.md) | Publish data pipeline images on `data-v*` tags | Accepted |
| [0011](0011-local-secrets-bootstrap.md) | Bootstrap stateful data secrets locally | Accepted |
| [0012](0012-seaweedfs-instead-of-minio.md) | Use SeaweedFS instead of MinIO for local S3 | Accepted |
| [0013](0013-observability-plus.md) | Observability+ with single-binary Loki, Tempo and OTel | Accepted |
