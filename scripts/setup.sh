#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-mimir-mono}"
NAMESPACE="${NAMESPACE:-monitoring}"

echo "=== Creating Kind cluster: ${CLUSTER_NAME} ==="
kind create cluster --name "$CLUSTER_NAME" --config kind/kind-config.yaml

echo "=== Installing Metrics Server ==="
kubectl apply -f metric-server/components.yaml
kubectl wait --for=condition=ready pod -n kube-system -l k8s-app=metrics-server --timeout=120s
echo "  Metrics Server ready."

echo "=== Adding Helm repositories ==="
helm repo add grafana-community https://grafana-community.github.io/helm-charts --force-update || true
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update || true
helm repo add grafana https://grafana.github.io/helm-charts --force-update || true
helm repo update

echo "=== Creating namespace: ${NAMESPACE} ==="
kubectl create namespace "$NAMESPACE" 2>/dev/null || true

echo "=== Installing Prometheus Operator ==="
helm dependency update ./charts/prometheus-operator
helm upgrade --install prometheus-operator ./charts/prometheus-operator \
  --namespace "$NAMESPACE" \
  --wait
echo "  Prometheus Operator ready."

echo "=== Installing Alloy Operator ==="
helm dependency update ./charts/alloy-operator
helm upgrade --install alloy-operator ./charts/alloy-operator \
  --namespace "$NAMESPACE" \
  --wait
echo "  Alloy Operator ready."

echo "=== Installing MinIO ==="
kubectl create namespace "$NAMESPACE" 2>/dev/null || true
kubectl apply -n "$NAMESPACE" -f minio/manifest.yaml
kubectl wait --for=condition=ready pod -l app=minio -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=complete job/minio-create-buckets -n "$NAMESPACE" --timeout=120s
echo "  MinIO ready."

echo "=== Installing Mimir (monolithic) ==="
helm upgrade --install mimir-monolithic ./charts/mimir-monolithic \
  --namespace "$NAMESPACE" --create-namespace

echo "=== Installing Grafana ==="
helm upgrade --install grafana grafana-community/grafana \
  --namespace "$NAMESPACE" \
  --values grafana/values.yaml \
  --wait
echo "  Grafana ready."

echo "=== Deploying Alloy Instances ==="
kubectl apply -f manifests/alloy/
kubectl wait --for=condition=ready pod -l app=alloy -n "$NAMESPACE" --timeout=300s
echo "  Alloy instances ready."

echo "=== Waiting for all core pods ==="
kubectl wait --for=condition=ready pod \
  -l app.kubernetes.io/name=mimir-monolithic \
  -n "$NAMESPACE" --timeout=300s

echo ""
echo "╔════════════════════════════════════════════════════════════╗"
echo "║            Setup complete!                                  ║"
echo "╚════════════════════════════════════════════════════════════╝"
echo ""
echo "Port forwarding:"
echo "  Grafana: kubectl port-forward -n $NAMESPACE svc/grafana 3000:80"
echo "  Mimir:   kubectl port-forward -n $NAMESPACE svc/mimir-monolithic 8080:8080"
echo ""
echo "Access:"
echo "  Grafana URL:   http://localhost:3000 (admin/admin)"
echo "  Mimir HTTP:    http://localhost:8080"
echo ""
echo "Verification:"
echo "  make validate-alloy    # Run validation tests"
echo "  make test              # Run scaling tests"
echo ""
echo "Monitoring:"
echo "  make logs-alloy        # View Alloy logs"
echo "  make logs-prom-operator # View Prometheus Operator logs"
echo ""
echo "Cleanup:"
echo "  make clean             # Delete the Kind cluster"
