#!/usr/bin/env bash
set -euo pipefail
PROJECT_ID="${PROJECT_ID:-gke-hackathon-471016}"
REGION="${REGION:-asia-south1}"
REPO="${REPO:-hackathon-repo}"
gcloud config set project "$PROJECT_ID"
gcloud services enable artifactregistry.googleapis.com
# Create repo if missing
if ! gcloud artifacts repositories describe "$REPO" --location="$REGION" >/dev/null 2>&1; then
  gcloud artifacts repositories create "$REPO" --repository-format=docker --location="$REGION"
fi
gcloud auth configure-docker "${REGION}-docker.pkg.dev" -q
echo "✅ Artifact Registry ready: ${REGION}-docker.pkg.dev/${PROJECT_ID}/${REPO}"
