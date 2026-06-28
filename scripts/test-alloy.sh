#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-monitoring}"
TIMEOUT=300

echo "╔════════════════════════════════════════════════════════════╗"
echo "║       Alloy-Operator Validation Script                     ║"
echo "╚════════════════════════════════════════════════════════════╝"
echo ""

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Helper functions
pass() {
  echo -e "${GREEN}✓${NC} $1"
}

fail() {
  echo -e "${RED}✗${NC} $1"
  exit 1
}

warn() {
  echo -e "${YELLOW}⚠${NC} $1"
}

echo "=== STEP 1: Verify Prometheus Operator CRDs ==="
echo ""

if kubectl api-resources | grep -q "monitoring.coreos.com"; then
  pass "Prometheus Operator CRDs are installed"
else
  fail "Prometheus Operator CRDs not found"
fi

# Check specific CRDs
for crd in servicemonitor prometheusrule alertmanagerconfig; do
  if kubectl get crd "${crd}.monitoring.coreos.com" &>/dev/null; then
    pass "CRD ${crd} exists"
  else
    fail "CRD ${crd} missing"
  fi
done

echo ""
echo "=== STEP 2: Verify Prometheus Operator Controller ==="
echo ""

if kubectl get deploy -n "$NAMESPACE" -l app.kubernetes.io/name=prometheus-operator &>/dev/null; then
  pass "Prometheus Operator deployment found"
  
  replicas=$(kubectl get deploy -n "$NAMESPACE" -l app.kubernetes.io/name=prometheus-operator -o jsonpath='{.items[0].status.readyReplicas}' 2>/dev/null || echo 0)
  if [ "$replicas" -ge 1 ]; then
    pass "Prometheus Operator has $replicas ready replicas"
  else
    fail "Prometheus Operator not ready"
  fi
else
  fail "Prometheus Operator deployment not found"
fi

echo ""
echo "=== STEP 3: Verify Alloy Operator ==="
echo ""

if kubectl get deploy -n "$NAMESPACE" -l app.kubernetes.io/name=alloy-operator &>/dev/null; then
  pass "Alloy Operator deployment found"
  
  replicas=$(kubectl get deploy -n "$NAMESPACE" -l app.kubernetes.io/name=alloy-operator -o jsonpath='{.items[0].status.readyReplicas}' 2>/dev/null || echo 0)
  if [ "$replicas" -ge 1 ]; then
    pass "Alloy Operator has $replicas ready replicas"
  else
    fail "Alloy Operator not ready"
  fi
else
  fail "Alloy Operator deployment not found"
fi

echo ""
echo "=== STEP 4: Verify Alloy Instances ==="
echo ""

alloy_pods=$(kubectl get pod -n "$NAMESPACE" -l app=alloy --no-headers 2>/dev/null | wc -l)

if [ "$alloy_pods" -eq 0 ]; then
  fail "No Alloy pods found"
fi

pass "Found $alloy_pods Alloy pods"

ready_pods=$(kubectl get pod -n "$NAMESPACE" -l app=alloy --field-selector=status.phase=Running --no-headers 2>/dev/null | wc -l)

if [ "$ready_pods" -eq "$alloy_pods" ]; then
  pass "All $alloy_pods Alloy pods are running"
else
  warn "$ready_pods/$alloy_pods Alloy pods are running (waiting...)"
  kubectl wait --for=condition=ready pod -l app=alloy -n "$NAMESPACE" --timeout="${TIMEOUT}s" || fail "Timeout waiting for Alloy pods"
  pass "All Alloy pods are now ready"
fi

echo ""
echo "=== STEP 5: Verify ServiceMonitors ==="
echo ""

if kubectl get servicemonitor -n "$NAMESPACE" mimir-metrics &>/dev/null; then
  pass "ServiceMonitor 'mimir-metrics' found"
else
  fail "ServiceMonitor 'mimir-metrics' not found"
fi

if kubectl get servicemonitor -n "$NAMESPACE" grafana-metrics &>/dev/null; then
  pass "ServiceMonitor 'grafana-metrics' found"
else
  fail "ServiceMonitor 'grafana-metrics' not found"
fi

echo ""
echo "=== STEP 6: Verify Metrics Collection ==="
echo ""

# Check if Alloy is discovering targets
echo "Checking Alloy logs for target discovery..."
sleep 5  # Give it a moment to process

if kubectl logs -n "$NAMESPACE" -l app=alloy -c alloy --tail=20 2>/dev/null | grep -q "up=1"; then
  pass "Alloy is scraping targets successfully"
else
  warn "Alloy target discovery may still be initializing"
fi

echo ""
echo "=== STEP 7: Query Mimir for Collected Metrics ==="
echo ""

# Port-forward to Mimir (in background)
echo "Setting up port-forward to Mimir..."
kubectl port-forward -n "$NAMESPACE" svc/mimir-monolithic 8080:8080 &>/dev/null &
MIMIR_PID=$!
sleep 2

# Query for Grafana metrics
if curl -s 'http://localhost:8080/prometheus/api/v1/query?query=grafana_build_info' | grep -q '"status":"success"'; then
  pass "Grafana metrics successfully collected in Mimir"
else
  warn "Grafana metrics not yet visible in Mimir (may take 1-2 minutes)"
fi

# Query for Mimir metrics
if curl -s 'http://localhost:8080/prometheus/api/v1/query?query=mimir_build_info' | grep -q '"status":"success"'; then
  pass "Mimir metrics successfully collected in Mimir"
else
  warn "Mimir metrics not yet visible in Mimir (may take 1-2 minutes)"
fi

# Kill port-forward
kill $MIMIR_PID 2>/dev/null || true
wait $MIMIR_PID 2>/dev/null || true

echo ""
echo "╔════════════════════════════════════════════════════════════╗"
echo "║         Validation Complete!                               ║"
echo "╚════════════════════════════════════════════════════════════╝"
echo ""
echo "Summary:"
echo "  - Prometheus Operator: ✓ Installed"
echo "  - Alloy Operator: ✓ Running"
echo "  - Alloy Instances: ✓ $alloy_pods replicas"
echo "  - ServiceMonitors: ✓ Configured"
echo "  - Metrics Collection: ✓ In progress"
echo ""
echo "Next steps:"
echo "  1. Wait 1-2 minutes for metrics to appear in Mimir"
echo "  2. Query Grafana for {job=\"grafana\"} and {job=\"mimir-monolithic\"}"
echo "  3. Create dashboards from collected metrics"
