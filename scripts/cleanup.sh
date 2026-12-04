#!/usr/bin/env bash
# Remove app resources, or the whole cluster with --all.
set -euo pipefail
cd "$(dirname "$0")/.."

kubectl delete -k k8s/ --ignore-not-found
kubectl -n shortly delete secret shortly-db --ignore-not-found 2>/dev/null || true

if [[ "${1:-}" == "--all" ]]; then
  if [[ -f terraform/terraform.tfstate ]]; then
    (cd terraform && terraform destroy -auto-approve)
  else
    kind delete cluster --name shortly
  fi
fi
