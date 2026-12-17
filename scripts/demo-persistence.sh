#!/usr/bin/env bash
# Evidence 13 + 16: create identifiable data, kill the datastore pod, prove the data survived.
set -euo pipefail

URL="${URL:-http://localhost:8080}"
NS=shortly
CODE="${CODE:-evidence-$(date +%H%M%S)}"

echo "=== PVC status (evidence 13)"
kubectl -n $NS get pvc postgres-data
echo
echo "=== creating record code=$CODE"
curl -fsS -X POST "$URL/api/links" -H 'content-type: application/json' \
  -d "{\"url\":\"https://www.ou.edu/\",\"code\":\"$CODE\"}"
echo; echo
curl -fsS "$URL/api/links/$CODE"; echo
echo
echo "=== postgres pod BEFORE:"
kubectl -n $NS get pod postgres-0 -o custom-columns=NAME:.metadata.name,UID:.metadata.uid,STARTED:.status.startTime
old_uid=$(kubectl -n $NS get pod postgres-0 -o jsonpath='{.metadata.uid}')

echo
echo ">>> $(date +%T) deleting datastore pod postgres-0"
kubectl -n $NS delete pod postgres-0
echo "app readiness while the DB is gone (expect 503 / not ready):"
curl -s -m 3 "$URL/ready" || true; echo

# The StatefulSet controller recreates postgres-0 asynchronously; `kubectl wait`
# fails immediately with NotFound if it runs before the new pod object exists.
for _ in $(seq 1 60); do
  new_uid=$(kubectl -n $NS get pod postgres-0 -o jsonpath='{.metadata.uid}' 2>/dev/null || true)
  [[ -n "$new_uid" && "$new_uid" != "$old_uid" ]] && break
  sleep 1
done
kubectl -n $NS wait --for=condition=Ready pod/postgres-0 --timeout=180s
kubectl -n $NS rollout status deployment/shortly --timeout=120s

echo
echo "=== postgres pod AFTER (new UID = brand-new pod):"
kubectl -n $NS get pod postgres-0 -o custom-columns=NAME:.metadata.name,UID:.metadata.uid,STARTED:.status.startTime
echo
echo "=== record after datastore restart (evidence 16):"
for _ in $(seq 1 15); do
  if curl -fsS "$URL/api/links/$CODE"; then echo; break; fi
  sleep 2
done
kubectl -n $NS get pvc postgres-data
