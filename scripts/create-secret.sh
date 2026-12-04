#!/usr/bin/env bash
# Create the `shortly-db` Secret with a random password.
# The value is generated in-memory and piped straight to the API server:
# it is never printed, never written to disk, never committed.
set -euo pipefail

NS="${NS:-shortly}"

kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f - >/dev/null

if kubectl -n "$NS" get secret shortly-db >/dev/null 2>&1; then
  echo "secret/shortly-db already exists in namespace $NS (left unchanged)."
  echo "To rotate: kubectl -n $NS delete secret shortly-db && $0"
  echo "  (note: Postgres only reads POSTGRES_PASSWORD on first init of an empty volume)"
  exit 0
fi

kubectl -n "$NS" create secret generic shortly-db \
  --from-literal=password="$(openssl rand -base64 32 | tr -d '\n/+=' | cut -c1-32)" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl -n "$NS" label secret shortly-db app.kubernetes.io/part-of=shortly --overwrite >/dev/null
echo "secret/shortly-db created in namespace $NS (value not shown)."
