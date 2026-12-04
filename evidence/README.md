# Evidence: how each screenshot is produced

Run from the repo root. Screenshot the terminal or browser so the **command and its output** are both visible.
Never capture the Secret value (`kubectl get secret -o yaml` is not needed; `get secret` lists it safely).

| # | File | Command / page |
|---|---|---|
| 01 | `01-local-app.png` | `docker compose up --build -d` then `curl -X POST localhost:8080/api/links -H 'content-type: application/json' -d '{"url":"https://www.ou.edu/","code":"ou"}'` and `curl localhost:8080/api/links` |
| 02 | `02-tests-pass.png` | `docker compose up -d db && DB_HOST=localhost DB_PASSWORD=<pw> pytest -v` (13 passed) |
| 03 | `03-image-build.png` | `docker build -t shortly:1.0.0 . && docker images shortly` |
| 04 | `04-nonroot.png` | `docker compose exec app id` and `docker inspect --format '{{.Config.User}}' shortly:local` (or `kubectl -n shortly exec deploy/shortly -- id`) |
| 05 | `05-ci-pass.png` | GitHub → Actions → green run on `main` (all 4 jobs) |
| 06 | `06-ci-fail-gate.png` | `./scripts/demo-gate.sh security` → red Trivy gate step on the PR; publish not run |
| 07 | `07-security-scan.png` | Actions run → *Trivy vulnerability scan* job summary (severity table) |
| 08 | `08-registry-image.png` | GitHub → your profile → Packages → the image showing `sha-…` / `1.0.0` tags |
| 09 | `09-cluster-ready.png` | `kind version && kubectl version && kubectl get nodes -o wide` |
| 10 | `10-k8s-running.png` | `kubectl -n shortly get deploy,pods,svc -o wide` |
| 11 | `11-config-secret.png` | `kubectl -n shortly get configmap,secret` and `kubectl -n shortly describe secret shortly-db` (shows byte count only) |
| 12 | `12-probes-resources.png` | `kubectl -n shortly describe deploy shortly` (Liveness / Readiness / Limits / Requests) |
| 13 | `13-pvc-bound.png` | first half of `./scripts/demo-persistence.sh` (PVC `Bound` + record created) |
| 14 | `14-zero-downtime.png` | `./scripts/demo-availability.sh` (traffic loop, pod deleted, `0 failed`) |
| 15 | `15-self-healing.png` | end of the same script (Deployment back to 3/3, new pod, Events) |
| 16 | `16-data-persistence.png` | second half of `./scripts/demo-persistence.sh` (new postgres pod UID, same record) |
| 17 | `17-operations.png` | `./scripts/ops.sh` (logs, describe Events, `kubectl top pods`) |

> The course guide lists the filenames as `07-securityscan.png`, `12-probesresources.png`, etc. in one table
> and with hyphens in another; use whichever spelling your instructor confirms, but keep the numeric prefixes.
