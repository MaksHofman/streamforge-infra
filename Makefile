SHELL := bash
.SHELLFLAGS := -eu -o pipefail -c

CLUSTER_NAME ?= streamforge
NAMESPACE ?= streamforge
ARGOCD_NAMESPACE ?= argocd
KUBECONFORM_IMAGE ?= ghcr.io/yannh/kubeconform:v0.6.7
CHART ?= helm/streamforge-app
RELEASE ?= streamforge-app
PROFILE ?= data

.DEFAULT_GOAL := help

.PHONY: help bootstrap cluster-recreate cluster-up cluster-down argocd-install status logs \
	app-port-forward argocd-port-forward lint template validate validate-data teardown \
	data-preflight data-secrets data-up data-down data-nuke data-status data-port-forward data-logs \
	data-run data-full-up data-full-down obs-plus-up obs-plus-down obs-plus-status

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2}'

bootstrap: ## Create cluster, install Argo CD and apply the root Application
	bash ./scripts/bootstrap-local.sh

cluster-up: ## Create the kind cluster only
	kind create cluster --config infra/kind/kind-config.yaml

cluster-down: ## Delete the kind cluster
	kind delete cluster --name $(CLUSTER_NAME)

cluster-recreate: ## Recreate the cluster on the pinned Kubernetes version
	$(MAKE) cluster-down
	$(MAKE) cluster-up
	$(MAKE) bootstrap

argocd-install: ## Install Argo CD into an existing cluster
	kubectl create namespace $(ARGOCD_NAMESPACE) --dry-run=client -o yaml | kubectl apply -f -
	kubectl apply --server-side --force-conflicts -n $(ARGOCD_NAMESPACE) -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
	kubectl -n $(ARGOCD_NAMESPACE) rollout status deploy/argocd-server --timeout=300s

status: ## Show Argo CD applications, workload state and recent events
	kubectl -n $(ARGOCD_NAMESPACE) get applications || true
	@echo ""
	kubectl -n $(NAMESPACE) get deploy,pods,svc || true
	@echo ""
	kubectl -n $(NAMESPACE) get events --sort-by=.lastTimestamp | tail -n 10 || true

logs: ## Follow the application logs
	kubectl -n $(NAMESPACE) logs -l app=$(RELEASE) -f --tail=100

app-port-forward: ## Forward the demo service to http://localhost:8080
	kubectl -n $(NAMESPACE) port-forward svc/$(RELEASE) 8080:8080

argocd-port-forward: ## Forward the Argo CD UI to https://localhost:8081
	kubectl -n $(ARGOCD_NAMESPACE) port-forward svc/argocd-server 8081:443

lint: ## Lint the Helm chart and YAML files
	helm lint $(CHART)
	@if command -v yamllint >/dev/null 2>&1; then \
		yamllint -d '{extends: default, rules: {line-length: disable, document-start: disable, truthy: {check-keys: false}, new-line-at-end-of-file: {level: warning}}}' \
			infra helm/streamforge-app/Chart.yaml helm/streamforge-app/values.yaml gitops observability security data .github; \
	else \
		echo "yamllint not installed; skipping YAML lint (CI still runs it)."; \
	fi

template: ## Render the chart locally
	helm template $(RELEASE) $(CHART) --namespace $(NAMESPACE)

validate: ## Render the chart and validate Kubernetes manifests with kubeconform
	helm template $(RELEASE) $(CHART) --namespace $(NAMESPACE) | \
		docker run --rm -i $(KUBECONFORM_IMAGE) -strict -summary -
	@for f in infra/namespaces/*.yaml; do echo '---'; cat "$$f"; done | \
		docker run --rm -i $(KUBECONFORM_IMAGE) -strict -summary -
	@for f in gitops/bootstrap/*.yaml gitops/applications/*.yaml gitops/applications/optional/*.yaml gitops/applications/data-platform/*.yaml gitops/applications/observability-plus/*.yaml; do echo '---'; cat "$$f"; done | \
		docker run --rm -i $(KUBECONFORM_IMAGE) -strict -summary -ignore-missing-schemas -
	@for f in data/kafka/*.yaml data/postgres/*.yaml data/airflow/rbac/*.yaml data/spark-applications/*.yaml security/policies/*.yaml observability/alerts/*.yaml observability/grafana/dashboards/*.yaml observability/grafana/datasources/*.yaml observability/service-monitors/*.yaml; do echo '---'; cat "$$f"; done | \
		docker run --rm -i $(KUBECONFORM_IMAGE) -strict -summary -ignore-missing-schemas -

validate-data: ## Render upstream data/observability charts and validate them
	bash ./scripts/validate-data-charts.sh

data-preflight: ## Check memory, disk, Kubernetes version and data images
	PROFILE=$(PROFILE) bash ./scripts/data-preflight.sh

data-secrets: ## Create local data-platform secrets (never in Git)
	bash ./scripts/data-secrets.sh

data-up: ## Bring up Kafka, PostgreSQL, S3, Spark Operator and Kafka UI
	PROFILE=$(PROFILE) bash ./scripts/data-up.sh

data-down: ## Remove data Applications but keep PVCs/namespaces
	bash ./scripts/data-down.sh

data-nuke: ## Destructive: remove data Applications, namespaces and PVCs
	CONFIRM=$${CONFIRM:-} bash ./scripts/data-nuke.sh

data-status: ## Show data platform components
	kubectl -n kafka get kafka,kafkanodepool,kafkatopic,pods || true
	@echo ""
	kubectl -n database get cluster,pods,pvc || true
	@echo ""
	kubectl -n storage get pods,svc,pvc || true
	@echo ""
	kubectl -n spark get deploy,pods || true
	@echo ""
	kubectl -n airflow get deploy,pods || true

data-port-forward: ## Forward Airflow, Kafka UI, SeaweedFS S3 and Grafana
	bash ./scripts/data-port-forward.sh

data-logs: ## Follow data platform logs (Kafka/Airflow/Spark)
	kubectl -n kafka logs -l strimzi.io/name=streamforge-kafka-kafka --tail=50 -f || true

data-run: ## Trigger one end-to-end Airflow DAG run
	kubectl -n airflow exec deploy/airflow-api-server -c api-server -- airflow dags trigger orders_pipeline

obs-plus-up: ## Install metrics-server, Loki, Tempo, OTel, Fluent Bit and dashboards
	bash ./scripts/observability-plus-up.sh

obs-plus-down: ## Remove Observability+ Applications (keeps PVCs)
	bash ./scripts/observability-plus-down.sh

obs-plus-status: ## Show Observability+ components
	kubectl -n argocd get applications | grep -E 'loki|tempo|otel|fluent|metrics|observability' || true
	@echo ""
	kubectl -n monitoring get pods,svc || true
	@echo ""
	kubectl -n kube-system get deploy/metrics-server || true

data-full-up: data-up obs-plus-up ## Data platform + Observability+

data-full-down: data-down obs-plus-down ## Remove both optional stacks (keeps PVCs)

teardown: ## Delete the kind cluster
	bash ./scripts/teardown-local.sh
