#!/bin/bash
set -e

# === Config ===
GITHUB_USER="ibrahim1520"
REPO_NAME="gke-online-boutique-ai"
EMAIL="ibrahimkhalilullah215@gmail.com"

# === Git setup ===
git config --global user.name "$GITHUB_USER"
git config --global user.email "$EMAIL"

# === Init repo ===
git init
git branch -M main
git remote add origin https://github.com/$GITHUB_USER/$REPO_NAME.git

# === Add & Push ===
git add .
git commit -m "Initial commit - GKE Online Boutique AI project"
git push -u origin main -f

