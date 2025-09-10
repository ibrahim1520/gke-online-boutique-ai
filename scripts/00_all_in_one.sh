#!/usr/bin/env bash
set -euo pipefail
# Configure these or export before running
PROJECT_ID="${PROJECT_ID:-gke-hackathon-471016}"
REGION="${REGION:-asia-south1}"
REPO="${REPO:-hackathon-repo}"
TAG="${TAG:-0.9}"
IMAGE_PATH="${REGION}-docker.pkg.dev/${PROJECT_ID}/${REPO}/copilot:${TAG}"
DIR="$(cd "$(dirname "$0")/.." && pwd)"
export PROJECT_ID REGION REPO
bash "$DIR/scripts/01_setup_artifact_registry.sh"
export IMAGE_PATH
bash "$DIR/scripts/02_build_push.sh"
bash "$DIR/scripts/03_deploy_boutique.sh"
bash "$DIR/scripts/04_create_secret_and_env.sh"
bash "$DIR/scripts/05_deploy_copilot.sh"
bash "$DIR/scripts/06_verify.sh"
echo "🎉 All done. If LB IP is pending, wait a minute and re-run 06_verify.sh"
