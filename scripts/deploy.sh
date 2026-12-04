#!/usr/bin/env bash
# Create the Secret (if missing), apply all manifests, wait for rollouts.
set -euo pipefail
cd "$(dirname "$0")/.."

if grep -q "REPLACE_" k8s/kustomization.yaml; then
  echo "k8s/kustomization.yaml still has placeholder image values."
  echo "Run: ./scripts/set-image.sh ghcr.io/<owner>/<repo> <tag>"
  exit 1
fi

./scripts/create-secret.sh
kubectl apply -k k8s/

echo "--- waiting for rollouts"
kubectl -n shortly rollout status statefulset/postgres --timeout=180s
kubectl -n shortly rollout status deployment/shortly --timeout=180s

kubectl -n shortly get pods,svc,pvc -o wide
echo
echo "App:  http://localhost:8080   (kind NodePort mapping)"
echo "  or: kubectl -n shortly port-forward svc/shortly 8080:80"
