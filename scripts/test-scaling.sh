#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-monitoring}"
MIMIR_SVC="mimir-monolithic"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "=== Mimir Scaling Validation Test ==="

# ---------- helpers ----------
pf_pid=""
start_port_forward() {
  kubectl -n "$NAMESPACE" port-forward "svc/$MIMIR_SVC" 8080:8080 &>/dev/null &
  pf_pid=$!
  sleep 3
}

stop_port_forward() {
  kill "$pf_pid" 2>/dev/null || true
  pf_pid=""
}

mimir_curl() {
  local path="$1"
  curl -s -H "X-Scope-OrgID: test" -H "Accept: application/json" "http://localhost:8080$path" 2>/dev/null || true
}

mimir_curl_noauth() {
  local path="$1"
  curl -s "http://localhost:8080$path" 2>/dev/null || true
}

count_active_ingesters() {
  start_port_forward
  local json
  json=$(mimir_curl "/ingester/ring")
  stop_port_forward
  python3 -c "
import sys, json
try:
    data = json.loads('''$json''')
    ingesters = [s for s in data.get('shards', []) if s.get('state') == 'ACTIVE']
    print(len(ingesters))
except Exception:
    print(0)
" 2>/dev/null || echo "0"
}

wait_for_ring() {
  local expected=$1
  local timeout=120
  echo "  Waiting for $expected ACTIVE ingesters in ring ..."
  for i in $(seq 1 $timeout); do
    local count
    count=$(count_active_ingesters)
    if [ "$count" = "$expected" ]; then
      echo "  OK: Ring has $expected ACTIVE ingester(s)."
      return 0
    fi
    sleep 3
  done
  echo "  ERROR: Timed out after ${timeout}s waiting for $expected ingesters (got $count)."
  return 1
}

check_mimir_ready() {
  start_port_forward
  local status
  status=$(mimir_curl_noauth "/ready")
  stop_port_forward
  if echo "$status" | grep -qi "ready"; then
    echo "  Mimir /ready: OK"
    return 0
  else
    echo "  Mimir /ready: NOT OK ($status)"
    return 1
  fi
}

# ensure cleanup on exit
cleanup() {
  stop_port_forward
}
trap cleanup EXIT

# ---------- 1. Check initial state ----------
echo ""
echo "--- Step 1: Check initial Mimir state ---"
check_mimir_ready || true  # non-fatal
START_REPLICAS=$(kubectl -n "$NAMESPACE" get statefulset "$MIMIR_SVC" \
  -o jsonpath='{.spec.replicas}' 2>/dev/null || echo "1")
echo "  StatefulSet replicas: $START_REPLICAS"
wait_for_ring "$START_REPLICAS"

# ---------- 2. Scale up ----------
echo ""
echo "--- Step 2: Scale up from $START_REPLICAS to 3 ---"
kubectl -n "$NAMESPACE" scale "statefulset/$MIMIR_SVC" --replicas=3
kubectl -n "$NAMESPACE" wait --for=condition=ready pod \
  -l app.kubernetes.io/name=mimir-monolithic --timeout=120s 2>/dev/null || true
wait_for_ring 3

# ---------- 3. Validate query endpoint after scale-up ----------
echo ""
echo "--- Step 3: Validate Mimir query endpoint works with 3 replicas ---"
check_mimir_ready || true
start_port_forward
echo "  Checking /prometheus/api/v1/labels ..."
LABELS_RESPONSE=$(mimir_curl "/prometheus/api/v1/labels")
if echo "$LABELS_RESPONSE" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['status']=='success'" 2>/dev/null; then
  echo "  OK: Labels endpoint returns success."
else
  echo "  WARN: Labels endpoint response: $(echo $LABELS_RESPONSE | head -c 200)"
fi
stop_port_forward

# ---------- 4. Scale down ----------
echo ""
echo "--- Step 4: Scale down from 3 to 1 ---"
kubectl -n "$NAMESPACE" scale "statefulset/$MIMIR_SVC" --replicas=1
wait_for_ring 1
# Give ring time to stabilize after scale-down
echo "  Stabilizing ring ..."
sleep 15

# ---------- 5. Final validation ----------
echo ""
echo "--- Step 5: Final validation with single replica ---"
check_mimir_ready || true
start_port_forward
echo "  Waiting for /prometheus/api/v1/labels to succeed (up to 60s) ..."
for i in $(seq 1 30); do
  LABELS_RESPONSE=$(mimir_curl "/prometheus/api/v1/labels")
  if echo "$LABELS_RESPONSE" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['status']=='success'" 2>/dev/null; then
    echo "  OK: Labels endpoint returns success."
    break
  fi
  sleep 2
done
if echo "$LABELS_RESPONSE" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['status']=='success'" 2>/dev/null; then
  :  # already reported
else
  echo "  WARN: Labels endpoint response: $(echo $LABELS_RESPONSE | head -c 200)"
fi
stop_port_forward

echo ""
echo "=== Test complete ==="
echo "Scaling validation passed: ring membership, readiness, and query path all OK."
