#!/usr/bin/env bash
set -euo pipefail

NS="${NS:-default}"
SVC="${SVC_NAME:-frontend-external}"
APP="${APP_LABEL:-frontend}"
DEP="${DEPLOY_NAME:-frontend}"

log(){ echo -e "\n=== $* ==="; }
ok(){ echo "✓ $*"; }
warn(){ echo "! $*" >&2; }

# 0) Sanity
kubectl -n "$NS" get svc "$SVC" >/dev/null
kubectl -n "$NS" get deploy "$DEP" >/dev/null
ok "Found Service '$SVC' and Deployment '$DEP' in ns '$NS'"

# 1) Make sure Service looks right (LB on :80 -> pod :8080)
log "Patching Service to type=LoadBalancer, port 80 -> targetPort 8080, selector app=${APP}"
kubectl -n "$NS" patch svc "$SVC" --type=merge -p "{
  \"spec\": {
    \"type\": \"LoadBalancer\",
    \"selector\": {\"app\": \"${APP}\"},
    \"ports\": [{\"name\":\"http\",\"port\":80,\"targetPort\":8080,\"protocol\":\"TCP\"}]
  }
}" >/dev/null || true

# 2) Endpoints present?
log "Checking endpoints"
kubectl -n "$NS" get svc "$SVC" -o wide
if kubectl -n "$NS" get endpoints "$SVC" -o jsonpath='{.subsets[0].addresses[0].ip}' >/dev/null 2>&1; then
  ok "Service has endpoints"
else
  warn "Service has NO endpoints. Check labels on pods vs selector."
  kubectl -n "$NS" get pod -l app="$APP" --show-labels
fi

# 3) Confirm pod is listening and health endpoint responds
POD="$(kubectl -n "$NS" get pod -l app="$APP" -o jsonpath='{.items[0].metadata.name}')"
log "Checking in-pod listener and /healthz"
kubectl -n "$NS" exec "$POD" -- sh -lc 'command -v ss >/dev/null 2>&1 || command -v netstat >/dev/null 2>&1 || (apk add --no-cache iproute2 2>/dev/null || apt-get update && apt-get install -y net-tools 2>/dev/null) >/dev/null 2>&1'
kubectl -n "$NS" exec "$POD" -- sh -lc '(ss -ltnp || netstat -ltnp || true) | sed -n "1,120p"'
kubectl -n "$NS" exec "$POD" -- sh -lc 'curl -sS -m3 http://127.0.0.1:8080/healthz || curl -sS -m3 http://127.0.0.1:8080/health' || warn "Health endpoint did not respond locally"

# 4) Allow GCLB health checks through NetworkPolicy (only to app=frontend, tcp/8080)
#    GCLB health check source ranges: 35.191.0.0/16 and 130.211.0.0/22
log "Applying NetworkPolicy to allow GCLB health checks to app=${APP} on tcp/8080"
cat <<YAML | kubectl apply -f -
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-frontend-gclb
  namespace: ${NS}
spec:
  podSelector:
    matchLabels:
      app: ${APP}
  policyTypes: ["Ingress"]
  ingress:
    - from:
        - ipBlock:
            cidr: 35.191.0.0/16
        - ipBlock:
            cidr: 130.211.0.0/22
        - namespaceSelector: {}   # also allow in-cluster traffic (optional but helpful)
        - podSelector: {}         # from any pod
      ports:
        - protocol: TCP
          port: 8080
YAML

# 5) Show status and give curl hints
log "Service & Endpoints"
kubectl -n "$NS" get svc "$SVC" -o wide
kubectl -n "$NS" get endpoints "$SVC" -o yaml | sed -n '1,80p' || true

EXT_IP="$(kubectl -n "$NS" get svc "$SVC" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
echo
if [ -n "$EXT_IP" ]; then
  ok "External IP: $EXT_IP"
  echo "Try:"
  echo "  curl -sS -m 8 http://$EXT_IP/healthz || curl -sS -m 8 http://$EXT_IP/health"
else
  warn "No external IP yet; watch with: kubectl -n $NS get svc $SVC -w"
fi

# 6) In-cluster quick check (ClusterIP on port 80)
log "In-cluster curl test"
set +e
kubectl -n "$NS" run curl-test --image=curlimages/curl:8.8.0 --restart=Never --rm -it --command -- \
  sh -lc "curl -sS -m 5 http://${SVC}.${NS}.svc/healthz || curl -sS -m 5 http://${SVC}.${NS}.svc/health"
set -e

echo
echo "Done."
