#!/usr/bin/env bash
# fix-incluster-ai-svc-one.sh — open pod→ai-svc paths and prove it works

set -euo pipefail

NS="${NS:-default}"
APP_LABEL_KEY="${APP_LABEL_KEY:-app}"
APP_LABEL_VAL="${APP_LABEL_VAL:-ai-svc}"
SVC_NAME="${SVC_NAME:-ai-svc}"         # ClusterIP Service name used in-cluster
APP_PORT="${APP_PORT:-8080}"
HEALTH_PATH="${HEALTH_PATH:-/healthz}"
TIMEOUT="${TIMEOUT:-8}"
ALLOW_EGRESS="${ALLOW_EGRESS:-1}"      # 1 = also add egress + DNS rule for all pods; 0 = skip

echo "📝 ns=$NS label=${APP_LABEL_KEY}=${APP_LABEL_VAL} svc=$SVC_NAME port=$APP_PORT path=$HEALTH_PATH"

command -v kubectl >/dev/null 2>&1 || { echo "❌ kubectl required"; exit 2; }

# 0) Sanity: Service + Endpoints (+ backup policies)
echo "🔎 Service detail:"
kubectl -n "$NS" get svc "$SVC_NAME" -o wide
echo "🔎 Endpoints:"
kubectl -n "$NS" get endpoints "$SVC_NAME" -o wide || true

BACKUP="/tmp/netpol-backup-${NS}-$(date +%s).yaml"
echo "🗂  Backing up current NetworkPolicies → $BACKUP"
kubectl -n "$NS" get networkpolicy -oyaml > "$BACKUP" || echo "  (none)"

# 1) Ingress allow for app=ai-svc (same-namespace pods + GCLB ranges)
echo "🛠  Ensuring ingress policy allow-internal-and-google-lb"
cat <<EOF | kubectl apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-internal-and-google-lb
  namespace: ${NS}
spec:
  podSelector:
    matchLabels:
      ${APP_LABEL_KEY}: ${APP_LABEL_VAL}
  policyTypes:
  - Ingress
  ingress:
  # Allow any pod in the same namespace to call ai-svc on 8080
  - from:
    - podSelector: {}
    ports:
    - protocol: TCP
      port: ${APP_PORT}
  # Allow Google LB health checks (safe, optional)
  - from:
    - ipBlock: { cidr: 35.191.0.0/16 }
    - ipBlock: { cidr: 130.211.0.0/22 }
    ports:
    - protocol: TCP
      port: ${APP_PORT}
EOF
echo "✅ Ingress open to namespace pods (+ GCLB checks)"

# 2) (Optional) Egress allow for all pods → ai-svc + DNS (covers clusters with default-deny egress)
if [[ "$ALLOW_EGRESS" = "1" ]]; then
  echo "🛠  Ensuring egress policy allow-egress-to-ai-svc-and-dns (podSelector: {})"
  cat <<EOF | kubectl apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-egress-to-ai-svc-and-dns
  namespace: ${NS}
spec:
  podSelector: {}       # applies to all pods in this namespace
  policyTypes:
  - Egress
  egress:
  # allow egress to ai-svc pods on 8080
  - to:
    - podSelector:
        matchLabels:
          ${APP_LABEL_KEY}: ${APP_LABEL_VAL}
    ports:
    - protocol: TCP
      port: ${APP_PORT}
  # allow DNS to kube-dns (both UDP and TCP 53)
  - to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: kube-system
      podSelector:
        matchLabels:
          k8s-app: kube-dns
    ports:
    - protocol: UDP
      port: 53
    - protocol: TCP
      port: 53
EOF
  echo "✅ Egress open to ai-svc and DNS"
else
  echo "ℹ️  Skipping egress policy (ALLOW_EGRESS=0)."
fi

# 3) Discover ClusterIP (for direct test)
CLUSTER_IP="$(kubectl -n "$NS" get svc "$SVC_NAME" -o jsonpath='{.spec.clusterIP}')"

# Helper to run a one-shot curl pod and capture exit code
run_curl_test () {
  local url="$1"
  local name="$2"
  kubectl -n "$NS" delete pod "$name" --ignore-not-found >/dev/null 2>&1 || true
  kubectl -n "$NS" run "$name" --restart=Never --image=curlimages/curl:8.8.0 --command -- \
    sh -c "curl -sS --max-time ${TIMEOUT} -o - -w '\nHTTP_CODE=%{http_code}\n' '$url'"
  # Wait for completion and print logs
  kubectl -n "$NS" wait --for=condition=PodCompleted "pod/$name" --timeout=60s >/dev/null 2>&1 || true
  kubectl -n "$NS" logs "$name" || true
  # Get container exit code
  local code
  code="$(kubectl -n "$NS" get pod "$name" -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}' 2>/dev/null || echo 1)"
  kubectl -n "$NS" delete pod "$name" --ignore-not-found >/dev/null 2>&1 || true
  echo "$code"
}

echo "🧪 In-cluster test via DNS: http://${SVC_NAME}:${APP_PORT}${HEALTH_PATH}"
RC_DNS="$(run_curl_test "http://${SVC_NAME}:${APP_PORT}${HEALTH_PATH}" "netcheck-dns")"

echo "🧪 In-cluster test via ClusterIP: http://${CLUSTER_IP}:${APP_PORT}${HEALTH_PATH}"
RC_IP="$(run_curl_test "http://${CLUSTER_IP}:${APP_PORT}${HEALTH_PATH}" "netcheck-ip")"

echo
echo "===== In-cluster summary ====="
[[ "$RC_DNS" -eq 0 ]] && echo "✅ DNS → ${SVC_NAME}:${APP_PORT}${HEALTH_PATH}" || echo "❌ DNS path failed (exit $RC_DNS)"
[[ "$RC_IP"  -eq 0 ]] && echo "✅ ClusterIP → ${CLUSTER_IP}:${APP_PORT}${HEALTH_PATH}" || echo "❌ ClusterIP path failed (exit $RC_IP)"

# Exit non-zero only if both paths failed
if [[ "$RC_DNS" -ne 0 && "$RC_IP" -ne 0 ]]; then
  echo "⚠️ Both paths failed. Next checks:"
  echo "   kubectl -n $NS get networkpolicy -oyaml | sed -n '1,200p'"
  echo "   kubectl -n $NS describe svc $SVC_NAME"
  echo "   kubectl -n $NS logs -l ${APP_LABEL_KEY}=${APP_LABEL_VAL} --tail=120 --all-containers"
  exit 4
fi

echo "🎉 In-cluster connectivity looks good."
