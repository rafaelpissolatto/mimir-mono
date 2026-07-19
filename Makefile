CLUSTER_NAME ?= mimir-mono
NAMESPACE   ?= monitoring

.PHONY: cluster minio minio-manifest minio-helm chart grafana setup clean test logs port-grafana port-mimir all \
        deploy-prom-operator deploy-alloy-operator deploy-alloy validate-alloy logs-alloy logs-prom-operator \
        deploy-kubelet-service metrics-server deploy-beyla clean-beyla

all: setup

# --- Cluster ---
cluster:
	@if kind get clusters 2>/dev/null | grep -q "^$(CLUSTER_NAME)$$"; then \
		echo "Cluster '$(CLUSTER_NAME)' already exists, skipping creation."; \
	else \
		kind create cluster --name $(CLUSTER_NAME) --config kind/kind-config.yaml; \
	fi

# --- Metrics Server ---
metrics-server:
	kubectl apply -f metric-server/components.yaml
	kubectl wait --for=condition=ready pod -n kube-system -l k8s-app=metrics-server --timeout=120s

# --- MinIO ---
minio: minio-manifest

minio-manifest:
	kubectl create namespace $(NAMESPACE) 2>/dev/null || true
	kubectl apply -n $(NAMESPACE) -f minio/manifest.yaml
	kubectl wait --for=condition=ready pod -l app=minio -n $(NAMESPACE) --timeout=120s
	kubectl wait --for=condition=complete job/minio-create-buckets -n $(NAMESPACE) --timeout=120s

minio-helm:
	helm repo add minio https://charts.min.io/ --force-update || true
	helm repo update
	helm upgrade --install minio minio/minio \
		--namespace $(NAMESPACE) --create-namespace \
		--values minio/values.yaml \
		--wait

# --- Mimir (monolithic) ---
chart:
	helm upgrade --install mimir-monolithic ./charts/mimir-monolithic \
		--namespace $(NAMESPACE) --create-namespace

# --- Grafana ---
grafana:
	helm repo add grafana-community https://grafana-community.github.io/helm-charts --force-update || true
	helm repo update
	helm upgrade --install grafana grafana-community/grafana \
		--namespace $(NAMESPACE) --create-namespace \
		--values grafana/values.yaml \
		--wait

# --- Prometheus Operator ---
deploy-prom-operator:
	helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update || true
	helm repo update
	helm dependency update ./charts/prometheus-operator
	# Extract and install CRDs first (required before templates using them can be applied)
	rm -rf /tmp/kube-prometheus-stack-crds
	mkdir -p /tmp/kube-prometheus-stack-crds
	tar xzf charts/prometheus-operator/charts/kube-prometheus-stack-*.tgz \
		-C /tmp/kube-prometheus-stack-crds \
		--strip-components=4 \
		--wildcards \
		'kube-prometheus-stack/charts/crds/crds/crd-*.yaml'
	kubectl apply --server-side -f /tmp/kube-prometheus-stack-crds/ 2>&1 || true
	sleep 5
	rm -rf /tmp/kube-prometheus-stack-crds
	helm upgrade --install prometheus-operator ./charts/prometheus-operator \
		--namespace $(NAMESPACE) --create-namespace \
		--wait

# --- Alloy Operator ---
deploy-alloy-operator:
	helm repo add grafana https://grafana.github.io/helm-charts --force-update || true
	helm repo update
	helm dependency update ./charts/alloy-operator
	helm upgrade --install alloy-operator ./charts/alloy-operator \
		--namespace $(NAMESPACE) --create-namespace \
		--wait

# --- Alloy Instances ---
deploy-alloy:
	kubectl wait --for=condition=available deployment/alloy-operator -n $(NAMESPACE) --timeout=120s
	kubectl apply -f manifests/alloy/
	kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=alloy -n $(NAMESPACE) --timeout=300s

# --- Kubelet Service (for Alloy to scrape via ServiceMonitor) ---
deploy-kubelet-service:
	kubectl apply -f manifests/kubelet/
	./scripts/update-kubelet-endpoints.sh

# --- Beyla (eBPF traffic source) ---
# Not part of `setup`: Beyla runs privileged with hostPID/hostNetwork and is
# only needed when exercising traffic tooling against this cluster. Scraped by
# the existing self-monitor Alloy via ServiceMonitor, so it lands in Mimir.
deploy-beyla:
	kubectl apply -f manifests/beyla/
	kubectl rollout status ds/beyla -n $(NAMESPACE) --timeout=180s

clean-beyla:
	kubectl delete -f manifests/beyla/ --ignore-not-found

# --- Monitoring Setup ---
setup-monitoring: deploy-prom-operator deploy-alloy-operator deploy-alloy deploy-kubelet-service
	@echo "Monitoring stack deployed successfully"

# --- Full setup ---
setup: cluster metrics-server minio chart grafana setup-monitoring
	kubectl wait --for=condition=ready pod \
		-l app.kubernetes.io/name=mimir-monolithic \
		-n $(NAMESPACE) --timeout=300s
	@echo ""
	@echo "Setup complete."
	@echo "Grafana:  kubectl port-forward -n $(NAMESPACE) svc/grafana 3000:80"
	@echo "Mimir:    kubectl port-forward -n $(NAMESPACE) svc/mimir-monolithic 8080:8080"

# --- Test ---
test:
	NAMESPACE=$(NAMESPACE) ./scripts/test-scaling.sh

# --- Validation ---
validate-alloy:
	./scripts/test-alloy.sh

# --- Utilities ---
logs:
	kubectl -n $(NAMESPACE) logs -l app.kubernetes.io/name=mimir-monolithic -f

logs-alloy:
	kubectl logs -n $(NAMESPACE) -l app=alloy -f

logs-prom-operator:
	kubectl logs -n $(NAMESPACE) -l app.kubernetes.io/name=prometheus-operator -f

port-grafana:
	kubectl port-forward -n $(NAMESPACE) svc/grafana 3000:80

port-mimir:
	kubectl port-forward -n $(NAMESPACE) svc/mimir-monolithic 8080:8080

# --- Cleanup ---
clean:
	kind delete cluster --name $(CLUSTER_NAME)
