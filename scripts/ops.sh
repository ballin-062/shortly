#!/usr/bin/env bash
# Evidence 17: operational inspection - logs, describe (Events), resource usage.
set -uo pipefail
NS=shortly
pod=$(kubectl -n $NS get pods -l app.kubernetes.io/name=shortly -o jsonpath='{.items[0].metadata.name}')

echo "=== kubectl logs $pod --tail=20"
kubectl -n $NS logs "$pod" --tail=20
echo
echo "=== kubectl describe pod $pod  (probes, limits, Events)"
kubectl -n $NS describe pod "$pod" | sed -n '/Liveness:/,/Readiness:/p;/Limits:/,/Requests:/p;/Events:/,$p'
echo
echo "=== kubectl top pods"
kubectl -n $NS top pods 2>/dev/null || echo "(metrics-server not ready yet - wait ~60s after install)"
