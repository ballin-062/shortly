#!/usr/bin/env bash
# Create the kind cluster and install metrics-server (for `kubectl top`).
# Alternative: `cd terraform && terraform apply` (bonus IaC path), then run with --skip-create.
set -euo pipefail
cd "$(dirname "$0")/.."

METRICS_SERVER_VERSION="v0.9.1"

if [[ "${1:-}" != "--skip-create" ]]; then
  if kind get clusters 2>/dev/null | grep -qx shortly; then
    echo "kind cluster 'shortly' already exists"
  else
    kind create cluster --config kind-config.yaml
  fi
fi
kubectl config use-context kind-shortly

echo "--- installing metrics-server ${METRICS_SERVER_VERSION}"
kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/${METRICS_SERVER_VERSION}/components.yaml"
# kind's kubelets use self-signed serving certs; allow metrics-server to scrape them.
kubectl -n kube-system patch deployment metrics-server --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' 2>/dev/null || true
kubectl -n kube-system rollout status deployment/metrics-server --timeout=120s

echo "--- cluster ready"
kind version
kubectl version
kubectl get nodes -o wide
kubectl get storageclass
