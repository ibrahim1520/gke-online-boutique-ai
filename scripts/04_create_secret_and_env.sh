#!/usr/bin/env bash
set -euo pipefail
NS="${NS:-default}"
DEPLOY="${DEPLOY:-copilot}"
# Secret
kubectl -n "$NS" delete secret gemini --ignore-not-found
read -rsp 'Paste Gemini API key: ' API_KEY; echo
API_KEY="$(printf '%s' "$API_KEY" | tr -d '\r\n\t ')"
printf 'prefix=%s len=%d\n' "${API_KEY:0:4}" "${#API_KEY}"
kubectl -n "$NS" create secret generic gemini --from-literal=key="$API_KEY"
unset API_KEY
# Boutique URL env
kubectl -n "$NS" set env deploy/"$DEPLOY" BOUTIQUE_URL="http://frontend:80" || true
echo "✅ Secret + env set."
