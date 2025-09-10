#!/usr/bin/env bash
set -Eeuo pipefail

# ===== Settings (override via env if needed) =====
NS="${NS:-default}"
DEPLOY="${DEPLOY:-copilot}"
SVC="${SVC:-copilot}"
SECRET="${SECRET:-gemini}"

# ===== Helpers =====
g(){ printf "\033[32m%s\033[0m\n" "$*"; }
y(){ printf "\033[33m%s\033[0m\n" "$*"; }
r(){ printf "\033[31m%s\033[0m\n" "$*"; }
need(){ command -v "$1" >/dev/null 2>&1 || { r "Missing: $1"; exit 1; }; }

for c in kubectl awk base64 curl; do need "$c"; done
JQ_OK=1; command -v jq >/dev/null 2>&1 || JQ_OK=0

echo
g "▶ Context & namespace"
kubectl config current-context || true
kubectl get ns "$NS" >/dev/null || { r "Namespace $NS not found"; exit 1; }

echo
g "▶ Deployment status"
kubectl -n "$NS" get deploy "$DEPLOY" -o wide || { r "No Deployment $DEPLOY"; exit 1; }
kubectl -n "$NS" rollout status deploy/"$DEPLOY" --timeout=90s || y "rollout not complete (may still converge)"

echo
g "▶ Pod(s) → image"
kubectl -n "$NS" get pods -l app="$DEPLOY" \
  -o jsonpath='{range .items[*]}{.metadata.name}{" -> "}{.spec.containers[0].image}{" | Ready="}{.status.containerStatuses[0].ready}{"\n"}{end}'

echo
g "▶ Service / External IP"
IP="$(kubectl -n "$NS" get svc "$SVC" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
echo "External IP: ${IP:-<none>}"
if [[ -z "$IP" ]]; then y "Service has no external IP yet (still provisioning?)"; fi

echo
g "▶ Secret prefix/len (sanity; keep the key itself hidden)"
KEY_DEC="$(kubectl -n "$NS" get secret "$SECRET" -o jsonpath='{.data.key}' 2>/dev/null | base64 -d || true)"
printf "GEMINI: prefix=%s, len=%d\n" "${KEY_DEC:0:4}" "${#KEY_DEC}"
if [[ "${KEY_DEC:0:4}" != "AIza" || ${#KEY_DEC} -lt 39 || ${#KEY_DEC} -gt 45 ]]; then
  y "Gemini key looks suspicious (should start AIza and be ~39–45 chars)"
fi

echo
g "▶ Env wiring in Deployment"
kubectl -n "$NS" get deploy "$DEPLOY" -o jsonpath='{range .spec.template.spec.containers[0].env[*]}{.name}={.value} {.valueFrom.secretKeyRef.name}/{.valueFrom.secretKeyRef.key}{"\n"}{end}' \
  | grep -E "GEMINI_API_KEY|BOUTIQUE_URL" || y "No envs found?"

echo
g "▶ In-pod env value (prefix/len only)"
POD="$(kubectl -n "$NS" get pods -l app="$DEPLOY" \
  -o jsonpath='{range .items[?(@.status.containerStatuses[0].ready==true)]}{.metadata.name}{"\n"}{end}' | head -n1)"
if [[ -n "$POD" ]]; then
  CONT="$(kubectl -n "$NS" get pod "$POD" -o jsonpath='{.spec.containers[0].name}')"
  kubectl -n "$NS" exec "$POD" -c "$CONT" -- sh -lc \
    'echo -n "$GEMINI_API_KEY" | awk "{printf \"prefix=%s, len=%d\n\", substr(\$0,1,4), length(\$0)}"' || y "exec failed (pod rotating?)"
else
  y "No Ready pod yet; skipping in-pod check"
fi

echo
g "▶ Direct Gemini API sanity (should NOT be API_KEY_INVALID)"
API_KEY="$(kubectl -n "$NS" get secret "$SECRET" -o jsonpath='{.data.key}' 2>/dev/null | base64 -d || true)"
if [[ -n "$API_KEY" ]]; then
  OUT="$(curl -sS -X POST "https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent" \
    -H "Content-Type: application/json" -H "x-goog-api-key: $API_KEY" \
    -d '{"contents":[{"role":"user","parts":[{"text":"Say hi in 3 words"}]}]}')"
  if (( JQ_OK )); then echo "$OUT" | jq -r '.error?.status // .candidates[0].content.parts[0].text'; else echo "$OUT"; fi
else
  y "Secret not found; skipping direct Gemini call"
fi

echo
g "▶ Boutique reachability (from cluster)"
BURL="$(kubectl -n "$NS" get deploy "$DEPLOY" -o jsonpath='{range .spec.template.spec.containers[0].env[*]}{.name}={.value}{"\n"}{end}' | awk -F= '/^BOUTIQUE_URL=/{print $2}')"
echo "BOUTIQUE_URL=${BURL:-<not set>}"
if [[ -n "${BURL:-}" ]]; then
  kubectl -n "$NS" run -i --rm --restart=Never netcheck-$$ --image=curlimages/curl:8.8.0 -- \
    sh -lc "curl -sSI '${BURL}' | head -n1" || y "Boutique not reachable (fallback to Gemini is expected)"
else
  y "No BOUTIQUE_URL set; /recs will use Gemini fallback"
fi

if [[ -n "$IP" ]]; then
  echo
  g "▶ Public endpoint checks (via LoadBalancer)"
  echo -n "GET /healthz -> "; curl -sS "http://$IP/healthz" || true; echo
  echo "POST /chat ->"
  CHAT="$(curl -sS -X POST "http://$IP/chat" -H 'Content-Type: application/json' \
    -d '{"message":"Give me 2 gift ideas for a tech lover"}')"
  if (( JQ_OK )); then echo "$CHAT" | jq .; else echo "$CHAT"; fi

  echo "POST /recs ->"
  RECS="$(curl -sS -X POST "http://$IP/recs" -H 'Content-Type: application/json' \
    -d '{"context":"Online Boutique user likes electronics"}')"
  if (( JQ_OK )); then echo "$RECS" | jq .; else echo "$RECS"; fi

  echo
  g "▶ Root page (should be HTML)"
  curl -sS "http://$IP/" | head -n 5
else
  y "Skipping public checks (no external IP)"
fi

echo
g "✅ Verification finished"
