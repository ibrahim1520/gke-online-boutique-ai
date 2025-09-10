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

# 1) Service: LB :80 -> pod :8080, selector app=frontend
log "Ensuring Service type=LoadBalancer, port 80 -> targetPort 8080, selector app=${APP}"
kubectl -n "$NS" patch svc "$SVC" --type=merge -p "{
  \"spec\": {
    \"type\": \"LoadBalancer\",
    \"selector\": {\"app\": \"${APP}\"},
    \"ports\": [{\"name\":\"http\",\"port\":80,\"targetPort\":8080,\"protocol\":\"TCP\"}]
  }
}" >/dev/null || true

# 2) Endpoints present?
log "Service / Endpoints"
kubectl -n "$NS" get svc "$SVC" -o wide
if kubectl -n "$NS" get endpoints "$SVC" -o jsonpath='{.subsets[0].addresses[0].ip}' >/dev/null 2>&1; then
  ok "Service has endpoints"
else
  warn "Service has NO endpoints. Check labels on pods vs selector."
  kubectl -n "$NS" get pod -l app="$APP" --show-labels
fi

# 3) NetworkPolicy: allow GCLB health checks + in-cluster traffic to app=frontend on tcp/8080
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
        # GCLB health check ranges
        - ipBlock: { cidr: 35.191.0.0/16 }
        - ipBlock: { cidr: 130.211.0.0/22 }
        # Also permit in-cluster traffic (useful for service-to-service and quick tests)
        - namespaceSelector: {}
        - podSelector: {}
      ports:
        - protocol: TCP
          port: 8080
YAML

# 4) Wait briefly for LB reconcile and print describe/events
log "Describe Service and recent events"
kubectl -n "$NS" describe svc "$SVC" | sed -n '1,200p'
kubectl -n "$NS" get events -n "$NS" --sort-by=.lastTimestamp | tail -n 20 || true

# 5) In-cluster curl test via temporary pod to Service on port 80
log "In-cluster curl test -> http://${SVC}.${NS}.svc/"
set +e
kubectl -n "$NS" run curl-test --image=curlimages/curl:8.8.0 --restart=Never --rm -it --command -- \
  sh -lc "
    echo '--- /healthz ---';
    curl -sS -m 5 http://${SVC}.${NS}.svc/healthz || curl -sS -m 5 http://${SVC}.${NS}.svc/health || true;
    echo '\n--- / ---';
    curl -sS -m 8 http://${SVC}.${NS}.svc/ || true
  "
IC_STATUS=$?
set -e

# 6) Optional: local port-forward to test without exec (background for ~10s)
log "Optional local test: port-forward Service 18080->80 and curl / and /healthz"
( kubectl -n "$NS" port-forward svc/"$SVC" 18080:80 >/tmp/pf.log 2>&1 & echo $! > /tmp/pf.pid )
sleep 2 || true
set +e
echo '--- /healthz ---'
curl -sS -m 5 http://127.0.0.1:18080/healthz || curl -sS -m 5 http://127.0.0.1:18080/health || true
echo -e '\n--- / ---'
curl -sS -m 8 http://127.0.0.1:18080/ || true
set -e
kill $(cat /tmp/pf.pid) >/dev/null 2>&1 || true

# 7) External hint + logs
log "External IP hint"
EXT_IP="$(kubectl -n "$NS" get svc "$SVC" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
if [ -n "$EXT_IP" ]; then
  echo "Try:"
  echo "  curl -sS -m 8 http://${EXT_IP}/healthz || curl -sS -m 8 http://${EXT_IP}/health"
  echo "  curl -sS -m 10 http://${EXT_IP}/"
else
  warn "No external IP yet; watch with: kubectl -n $NS get svc $SVC -w"
fi

log "Frontend logs (last 200 lines)"
kubectl -n "$NS" logs deploy/"$DEP" --tail=200 || true

echo -e "\nDone."
