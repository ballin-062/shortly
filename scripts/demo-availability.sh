#!/usr/bin/env bash
# Evidence 14 + 15: availability during app-pod failure, then self-healing.
#
# Sends a request every 0.2s through the NodePort Service (which load-balances
# across ALL ready replicas), deletes one app pod mid-stream, and reports how
# many requests failed. Then shows the Deployment back at its desired count.
#
# NOTE: do not use `kubectl port-forward svc/...` for this test - port-forward
# pins to a single pod, so deleting that pod breaks the tunnel, not the Service.
set -uo pipefail

URL="${URL:-http://localhost:8080}"
NS=shortly
DURATION="${DURATION:-30}"   # seconds of traffic

victim=$(kubectl -n $NS get pods -l app.kubernetes.io/name=shortly -o jsonpath='{.items[0].metadata.name}')
echo "=== replicas before:"
kubectl -n $NS get deploy shortly
kubectl -n $NS get pods -l app.kubernetes.io/name=shortly -o wide
echo
echo "=== sending traffic to $URL/ready for ${DURATION}s; deleting pod $victim after 5s"

ok=0; fail=0
end=$((SECONDS + DURATION))
deleted=0
while (( SECONDS < end )); do
  if (( !deleted && SECONDS >= end - DURATION + 5 )); then
    echo ">>> $(date +%T) kubectl delete pod $victim"
    kubectl -n $NS delete pod "$victim" --wait=false
    deleted=1
  fi
  out=$(curl -s -m 2 -o /dev/null -w '%{http_code} %header{x-served-by}' "$URL/ready")
  code=${out%% *}
  if [[ "$code" == "200" ]]; then ok=$((ok+1)); else fail=$((fail+1)); fi
  printf '%s  HTTP %s  served-by=%s\n' "$(date +%T)" "$code" "${out#* }"
  sleep 0.2
done

echo
echo "=== RESULT: $ok successful, $fail failed requests while pod $victim was deleted"
echo
echo "=== self-healing (evidence 15):"
kubectl -n $NS rollout status deployment/shortly --timeout=120s
kubectl -n $NS get deploy shortly
kubectl -n $NS get pods -l app.kubernetes.io/name=shortly -o wide
kubectl -n $NS get events --sort-by=.lastTimestamp | grep -E "Killing|SuccessfulCreate|Scheduled|Started" | tail -8
