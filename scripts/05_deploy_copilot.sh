#!/usr/bin/env bash
set -euo pipefail
NS="${NS:-default}"
IMAGE_PATH="${IMAGE_PATH:-}"
if [[ -z "${IMAGE_PATH}" ]]; then
  echo "Set IMAGE_PATH to your pushed image, e.g."
  echo "export IMAGE_PATH=asia-south1-docker.pkg.dev/PROJECT/REPO/copilot:0.9"
  exit 1
fi
cd "$(dirname "$0")/.."
kubectl -n "$NS" apply -f k8s/copilot-service.yaml
# inject image into deployment manifest on the fly
TMP=$(mktemp)
sed "s|REPLACE_WITH_IMAGE|${IMAGE_PATH}|g" k8s/copilot-deployment.yaml > "$TMP"
kubectl -n "$NS" apply -f "$TMP"
rm -f "$TMP"
kubectl -n "$NS" rollout status deploy/copilot
IP=$(kubectl -n "$NS" get svc copilot -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
echo "LB IP: ${IP:-<pending>}"
echo "✅ Copilot deployed."
