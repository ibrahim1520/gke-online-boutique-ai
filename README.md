# GKE Hackathon — Copilot (Gemini) for Online Boutique

This project adds a **containerized AI copilot** to the Online Boutique app running on **GKE Autopilot** — no changes to Boutique code. The Copilot calls **Gemini** and reads Boutique's **existing frontend** to curate product recommendations.

## Features
- Endpoints: `/healthz`, `/chat`, `/recs`, `/debug/boutique`
- `/recs`: fetch Boutique products (JSON or HTML scrape) → ask **Gemini** to pick the best 3 for a user context → return `source: "boutique+gemini"`
- Browser UI at `/` to demo quickly
- Kubernetes: Deployment + LoadBalancer Service
- Secrets via `kubectl create secret`

## Quick start (Cloud Shell)
```bash
unzip gke-copilot-hackathon-starter.zip -d ~/ && cd ~/gke-copilot-hackathon

# (optional) customize
export PROJECT_ID=gke-hackathon-471016
export REGION=asia-south1
export REPO=hackathon-repo
export TAG=0.9

chmod +x scripts/*.sh
scripts/00_all_in_one.sh          # builds, deploys Boutique, creates Secret, deploys Copilot
# If asked, paste a fresh AI Studio key (starts with AIza..., ~39-45 chars)
```

Re-run verification anytime:
```bash
scripts/06_verify.sh
```

## Architecture (Mermaid)
```mermaid
flowchart LR
  User((User)) --> LB[Copilot Service (LB :80)]
  LB --> Pod[Copilot Pod :8080]
  Pod -- x-goog-api-key --> Gemini[(Google AI Studio : v1beta)]
  Pod -- HTTP --> Frontend[Online Boutique frontend:80]
  subgraph GKE Autopilot
    Pod
    Frontend
  end
```

## Submit
- Hosted URL: the Copilot LoadBalancer IP (http://<ip>/)
- Repo: include this source + Dockerfile + k8s
- 3‑min demo: show `/` UI, `/chat`, `/recs` (ideally shows `boutique+gemini`)
