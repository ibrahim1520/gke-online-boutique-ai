#!/usr/bin/env bash
set -Eeuo pipefail
NS="${NS:-default}"
DEPLOY="${DEPLOY:-copilot}"
SVC="${SVC:-copilot}"
SECRET="${SECRET:-gemini}"
echo "▶ Pods:"
kubectl -n "$NS" get pods -l app="$DEPLOY" -o wide
echo "▶ Service:"
kubectl -n "$NS" get svc "$SVC" -o wide
IP=$(kubectl -n "$NS" get svc "$SVC" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
echo "IP=${IP:-<none>}"
echo "▶ Secret sanity:"
kubectl -n "$NS" get secret "$SECRET" -o jsonpath='{.data.key}' 2>/dev/null | base64 -d | awk '{printf "prefix=%s, len=%d\n", substr($0,1,4), length($0)}'
if [[ -n "${IP:-}" ]]; then
  echo "▶ /healthz"; curl -s "http://$IP/healthz"; echo
  echo "▶ /chat"; curl -s -X POST "http://$IP/chat" -H 'Content-Type: application/json' -d '{"message":"Say hi in 3 words"}'; echo
  echo "▶ /recs"; curl -s -X POST "http://$IP/recs" -H 'Content-Type: application/json' -d '{"context":"electronics fan"}'; echo
  echo "▶ /debug/boutique (sample)"; curl -s "http://$IP/debug/boutique" | head -c 800; echo
fi
echo "✅ Verify done."
