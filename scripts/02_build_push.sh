#!/usr/bin/env bash
set -euo pipefail
PROJECT_ID="${PROJECT_ID:-gke-hackathon-471016}"
REGION="${REGION:-asia-south1}"
REPO="${REPO:-hackathon-repo}"
TAG="${TAG:-0.9}"
IMAGE_PATH="${REGION}-docker.pkg.dev/${PROJECT_ID}/${REPO}/copilot:${TAG}"
cd "$(dirname "$0")/.."
cd copilot
docker build -t "${IMAGE_PATH}" .
docker push "${IMAGE_PATH}"
echo "IMAGE_PATH=${IMAGE_PATH}"
