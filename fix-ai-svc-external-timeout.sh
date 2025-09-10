#!/usr/bin/env bash
# fix-ai-svc-external-timeout.sh
# Purpose: eliminate External LB timeouts for ai-svc by handling externalTrafficPolicy + endpoints.
# Deps: kubectl (and curl on your shell). Works on GKE Autopilot/Standard.

set -e

# --- Config (override via env if needed) ---
NS="${NS:-default}"
SVC="${SVC:-ai-svc-external}"
DEPLOY="${DEPLOY:-ai-svc}"
HEALTH_PATH="${HEALTH_PATH:-/healthz}"
KEEP_LOCAL="${KEEP_LOCAL:-0}"           # 0 = switch to Cluster, 1 = keep Local and spread pods
MIN_REPLICAS_FOR_LOCAL="${MIN_REPLICAS_FOR_LOCAL:-3}"
CURL_TIMEOUT="${CURL_TIMEOUT:-10}"

echo "📝 Namespace=$NS  Service=$SVC  Deployment=$DEPLOY  HEALTH_PATH=$HEALTH_PATH  KEEP_LOCAL=$KEEP_LOCAL"

command -v kubectl >/dev/null 2>&1 || { echo "❌ kubectl not found"; exit 2; }

# --- Gather Service info ---
kubectl -n "$NS" get svc "$SVC" >/dev/null
ETP="$(kubectl -n "$NS" get svc "$SVC" -o jsonpath='{.spec.externalTrafficPolicy}')"
SVC_PORT="$(kubectl -n "$NS" get svc "$SVC" -o jsonpath='{.spec.ports[0].port}')"
EXT_IP="$(kubectl -n "$NS" get svc "$SVC" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')"
[ -z "$EXT_IP" ] && EXT_IP="$(kubectl -n "$NS" get svc "$SVC" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"

echo "✅ Service $SVC: port=$SVC_PORT  externalTrafficPolicy=${ETP:-<unset>}  ExternalIP/Host=${EXT_IP:-<pending>}"

# --- Endpoint distribution: which nodes have ready endpoints for this Service ---
# Use EndpointSlice (modern API). If not present, fall back to Endpoints.
ES_LABEL="kubernetes.io/service-name=$SVC"
NODE_LIST="$(kubectl -n "$NS" get endpointslices -l "$ES_LABEL" -o jsonpath='{range .items[*].endpoints[*]}{.nodeName}{"\n"}{end}' 2>/dev/null || true)"
if [ -z "$NODE_LIST" ]; then
  NODE_LIST="$(kubectl -n "$NS" get endpoints "$SVC" -o jsonpath='{range .subsets[*].addresses[*]}{.nodeName}{"\n"}{end}' 2>/dev/null || true)"
fi
# Unique nodes
readarray -t UNIQUE_NODES < <(printf "%s\n" "$NODE_LIST" | awk 'NF{a[$0]++}END{for(k in a)print k}' | sort)
EP_NODE_COUNT="${#UNIQUE_NODES[@]}"
TOTAL_NODE_COUNT="$(kubectl get nodes --no-headers 2>/dev/null | wc -l | tr -d ' ')"

echo "🔎 Endpoint nodes ($EP_NODE_COUNT/$TOTAL_NODE_COUNT): ${UNIQUE_NODES[*]:-<none>}"

# --- Optional: quick internal sanity via port-forward (best effort) ---
# (No failure exit; just a quick check)
if [ -n "$EXT_IP" ]; then
  echo "🧪 External check before fix: curl http://$EXT_IP:$SVC_PORT$HEALTH_PATH (timeout ${CURL_TIMEOUT}s)"
  if curl -fsS --max-time "$CURL_TIMEOUT" "http://$EXT_IP:$SVC_PORT$HEALTH_PATH" >/dev/null 2>&1; then
    echo "✅ External currently responding"
  else
    echo "⚠️  External currently failing (will attempt fix)"
  fi
fi

FIX_APPLIED=0

# --- Decide & apply fix ---
if [ "${ETP:-Cluster}" = "Local" ] && [ "$KEEP_LOCAL" -eq 0 ]; then
  echo "🛠  Switching externalTrafficPolicy: Local → Cluster (recommended quick fix)"
  kubectl -n "$NS" patch svc "$SVC" -p '{"spec":{"externalTrafficPolicy":"Cluster"}}' >/dev/null
  FIX_APPLIED=1
elif [ "${ETP:-}" = "Local" ] && [ "$KEEP_LOCAL" -eq 1 ]; then
  echo "🛠  Keeping Local; ensuring pods are spread across nodes"
  # 1) Scale up if too few replicas
  CURRENT_REP="$(kubectl -n "$NS" get deploy "$DEPLOY" -o jsonpath='{.spec.replicas}')"
  WANT_REP="$MIN_REPLICAS_FOR_LOCAL"
  if [ "${CURRENT_REP:-0}" -lt "$WANT_REP" ]; then
    echo "   ↳ Scaling $DEPLOY from ${CURRENT_REP:-0} to $WANT_REP"
    kubectl -n "$NS" scale deploy "$DEPLOY" --replicas="$WANT_REP" >/dev/null
  fi
  # 2) Add a topology spread constraint so pods land on different nodes
  echo "   ↳ Applying topologySpreadConstraints for host-level spreading"
  kubectl -n "$NS" patch deploy "$DEPLOY" --type='json' -p='[
    {"op":"add","path":"/spec/template/spec/topologySpreadConstraints","value":[
      {"maxSkew":1,"topologyKey":"kubernetes.io/hostname","whenUnsatisfiable":"ScheduleAnyway",
       "labelSelector":{"matchLabels":{"app":"ai-svc"}}}
    ]}
  ]' >/dev/null || true  # ignore if already present
  echo "   ↳ Waiting for rollout…"
  kubectl -n "$NS" rollout status deploy/"$DEPLOY"
  FIX_APPLIED=1
else
  echo "ℹ️  externalTrafficPolicy already Cluster (or unset). No policy change needed."
fi

# --- Re-fetch endpoints after any change ---
if [ "$FIX_APPLIED" -eq 1 ]; then
  sleep 5
  NODE_LIST="$(kubectl -n "$NS" get endpointslices -l "$ES_LABEL" -o jsonpath='{range .items[*].endpoints[*]}{.nodeName}{"\n"}{end}' 2>/dev/null || true)"
  readarray -t UNIQUE_NODES < <(printf "%s\n" "$NODE_LIST" | awk 'NF{a[$0]++}END{for(k in a)print k}' | sort)
  EP_NODE_COUNT="${#UNIQUE_NODES[@]}"
  echo "🔁 Endpoint nodes after change: ${UNIQUE_NODES[*]:-<none>}"
fi

# --- Final external test ---
if [ -z "$EXT_IP" ]; then
  echo "❌ External IP/Host is not ready on Service $SVC. Try again in ~30s."
  exit 4
fi

echo "🧪 Final External test: curl http://$EXT_IP:$SVC_PORT$HEALTH_PATH"
if curl -fsS --max-time "$CURL_TIMEOUT" "http://$EXT_IP:$SVC_PORT$HEALTH_PATH" >/dev/null 2>&1; then
  echo "✅ External responds OK"
  exit 0
else
  echo "❌ External still failing."
  echo "   Next checks:"
  echo "   - kubectl -n $NS get networkpolicy -oyaml   # ensure no policy blocks node→pod traffic"
  echo "   - kubectl -n $NS describe svc $SVC | sed -n '1,200p'  # LB events"
  echo "   - kubectl -n $NS logs -l app=ai-svc --tail=200 --all-containers"
  exit 5
fi
