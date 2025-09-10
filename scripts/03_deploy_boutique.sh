#!/usr/bin/env bash
set -euo pipefail
kubectl apply -f https://raw.githubusercontent.com/GoogleCloudPlatform/microservices-demo/main/release/kubernetes-manifests.yaml
# quiet the loadgenerator
kubectl scale deploy/loadgenerator --replicas=0 || true
echo "✅ Online Boutique applied. In-cluster URL: http://frontend:80"
