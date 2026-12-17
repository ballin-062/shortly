# Shortly: production-ready deployment of a two-tier URL shortener

SDI 4213/5213 DevOps CI/CD final project. The application is intentionally small (a FastAPI URL shortener backed by
PostgreSQL); the work is in the pipeline, container, Kubernetes deployment and recovery behaviour.

```
client ──► NodePort :30080 / port-forward ──► Service "shortly" ──► 3 × shortly pods (FastAPI, non-root)
                                                                          │  ConfigMap + Secret
                                                                          ▼
                                              Service "postgres" ──► postgres-0 (StatefulSet) ──► PVC postgres-data
```

| Endpoint | Purpose |
|---|---|
| `GET /healthz` | Liveness: process is up (does **not** touch the DB) |
| `GET /ready` | Readiness: `200` only if PostgreSQL answers, else `503` |
| `POST /api/links` | Create a short link `{"url": "...", "code": "optional"}` (writes to DB) |
| `GET /api/links`, `GET /api/links/{code}` | List / inspect links incl. hit counts (reads DB) |
| `GET /{code}` | `307` redirect + increment hit counter |

Every response carries an `X-Served-By: <pod-name>` header so load-balancing across replicas is visible.

See [REPORT.md](REPORT.md) for architecture, trade-offs and recovery results.

---

## 1. Prerequisites (versions used)

| Tool | Version used | Check |
|---|---|---|
| Docker (Desktop or Engine) | 27+ | `docker version` |
| **kind** (local cluster) | **v0.33.0** → Kubernetes **v1.37.0** (`kindest/node:v1.37.0`, pinned by digest) | `kind version` |
| kubectl | v1.37.x (client within ±1 minor of server) | `kubectl version --client` |
| Python (only for running tests locally) | 3.13 | `python3 --version` |
| curl ≥ 7.84, openssl | any recent | |
| *Optional:* Terraform ≥ 1.6 or OpenTofu ≥ 1.6 | Terraform 1.17.3 | `terraform version` |

Give Docker at least **2 CPUs / 4 GB RAM**.

## 2. Clone

```bash
git clone https://github.com/ballin-062/shortly.git
cd shortly
```

## 3. Run the tests

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
ruff check . && ruff format --check .
pytest -v                              # 12 unit tests; integration test skipped without a DB
```

Integration test against a real PostgreSQL (what CI runs):

```bash
cp .env.example .env                   # edit: set POSTGRES_PASSWORD to anything
docker compose up -d db
DB_HOST=localhost DB_PASSWORD=<same value> pytest -v      # 13 tests
```

## 4. Run locally without Kubernetes (optional)

```bash
docker compose up --build              # app on http://localhost:8080
curl -X POST localhost:8080/api/links -H 'content-type: application/json' \
     -d '{"url":"https://www.ou.edu/","code":"ou-home"}'
curl -i localhost:8080/ou-home              # 307 -> https://www.ou.edu/
docker compose exec app id             # uid=10001(app): not root
docker compose down                    # add -v to delete the local DB volume
```

## 5. Create the local Kubernetes cluster

**Option A: kind CLI**

```bash
./scripts/cluster-up.sh                # kind create cluster --config kind-config.yaml + metrics-server
```

**Option B: Terraform (bonus IaC)**: same cluster, declared in `terraform/main.tf`:

```bash
cd terraform && terraform init && terraform apply && cd ..
./scripts/cluster-up.sh --skip-create  # installs metrics-server only
```

Verify:

```bash
kubectl get nodes                      # shortly-control-plane   Ready
kubectl get storageclass               # standard (default)   rancher.io/local-path
```

`kind-config.yaml` maps **host `127.0.0.1:8080` → node port `30080`**, so the app is reachable without port-forward.

## 6. Create the Secret (never committed)

The database password is the only secret. It is **not** in the repo, not even Base64-encoded.
`k8s/secret-template.yaml` shows its shape with a `REPLACE_ME` placeholder and is deliberately **not** part of
`kustomization.yaml`.

```bash
./scripts/create-secret.sh
```

This generates a random 32-char password with `openssl` and sends it straight to the API server (never printed,
never written to disk). Equivalent manual command:

```bash
kubectl create namespace shortly
kubectl -n shortly create secret generic shortly-db --from-literal=password="$(openssl rand -base64 24)"
```

## 7. Get the published image

CI publishes to GitHub Container Registry on every merge to `main`:

| Tag | Meaning |
|---|---|
| `sha-<7-char-sha>` | **immutable**, one per commit; use this for deployments |
| `1.0.0`, `1.0` | semantic version, created by pushing a git tag `v1.0.0` |
| `main` | moving pointer to latest `main` build (do not deploy) |

```bash
docker pull ghcr.io/ballin-062/shortly:sha-279b6c3   # the tag pinned in k8s/kustomization.yaml
```

The tag deployed is set once in `k8s/kustomization.yaml` (`images:`). The committed value is the release used for
grading; to change it:

```bash
./scripts/set-image.sh ghcr.io/ballin-062/shortly sha-<7-char-sha>
```

> The GHCR package is public, so no `imagePullSecret` is needed.

## 8. Deploy

```bash
./scripts/deploy.sh                    # create-secret + kubectl apply -k k8s/ + wait for rollouts
```

or step by step:

```bash
kubectl apply -k k8s/
kubectl -n shortly rollout status statefulset/postgres
kubectl -n shortly rollout status deployment/shortly
```

## 9. Verify

```bash
kubectl -n shortly get pods,svc,pvc            # 3 shortly pods + postgres-0 Running; PVC Bound
kubectl -n shortly get configmap,secret        # shortly-config, shortly-db
kubectl -n shortly describe deployment shortly # probes + requests/limits
```

## 10. Reach the application from the host

```bash
curl localhost:8080/ready                      # via kind NodePort mapping
# or, on any cluster:
kubectl -n shortly port-forward svc/shortly 8080:80
```

```bash
curl -X POST localhost:8080/api/links -H 'content-type: application/json' -d '{"url":"https://example.com"}'
curl localhost:8080/api/links
```

## 11. Failure and recovery demos

```bash
./scripts/demo-availability.sh   # traffic loop, deletes an app pod, counts failures, shows self-healing
./scripts/demo-persistence.sh    # writes a record, deletes postgres-0, reads the record back
./scripts/ops.sh                 # kubectl logs / describe (Events) / top
```

Use the NodePort URL (default) for the availability demo: `kubectl port-forward` pins to one pod and is not a
fair test of Service load-balancing.

## 12. Clean up

```bash
./scripts/cleanup.sh             # delete app resources (namespace, PVC and data included)
./scripts/cleanup.sh --all       # ...and delete the cluster (kind or terraform destroy)
```

---

## CI/CD pipeline (`.github/workflows/ci.yml`)

Runs on every pull request to `main`, every push to `main`, release tags `v*.*.*`, and manual dispatch.

1. **Lint & test**: ruff (lint + format + security rules) and pytest, including a real-PostgreSQL integration test
   via a service container. Any failure stops the pipeline.
2. **Build & smoke test**: builds the image once, runs it, asserts `/healthz`=200, `/ready`=503 (no DB) and
   **uid ≠ 0**; exports the image as an artifact.
3. **Trivy scan (gate)**: full severity report in the job summary + SARIF to the Security tab, then **fails on any
   fixable CRITICAL** vulnerability (policy and exception process in REPORT.md / `.trivyignore`).
4. **Publish**: only on push to `main`/tags: pushes the *same scanned tarball* to GHCR with the tags above.

Least privilege: workflow default `contents: read`; `security-events: write` only on the scan job;
`packages: write` only on the publish job. Every action is pinned to a full commit SHA, and Dependabot
(`.github/dependabot.yml`) keeps those pins, the base image and Python dependencies current.

**Demonstrating the gates** (`scripts/demo-gate.sh`, needs the GitHub CLI `gh`):

```bash
./scripts/demo-gate.sh security   # PR adds django==2.2.0 (CVE-2019-14234, CRITICAL, fix available) -> Trivy gate fails
./scripts/demo-gate.sh test       # PR breaks a unit test -> lint-test fails, build/scan/publish never run
```

Each opens a PR from a throwaway branch; screenshot the red run, then close the PR (the script prints the command).

## Repository layout

```
app/                 FastAPI application (main.py, store.py, config.py)
tests/               unit tests (in-memory store) + PostgreSQL integration test
Dockerfile           multi-stage, pinned base, non-root uid 10001
.dockerignore        allow-list: only app/ and requirements.txt enter the build context
.gitignore           secrets, venvs, caches, terraform state, scan output
.github/workflows/   ci.yml
k8s/                 namespace, configmap, secret-template, pvc, postgres, deployment, service, pdb,
                     networkpolicy, kustomization
terraform/           bonus: kind cluster as code
scripts/             cluster-up, create-secret, set-image, deploy, demo-*, ops, cleanup
evidence/            milestone screenshots 01-17
kind-config.yaml     cluster definition (CLI path)
docker-compose.yml   local non-Kubernetes run
```

## Troubleshooting

| Symptom | Check |
|---|---|
| `ImagePullBackOff` | GHCR package visibility is Public; `newName` is lowercase; tag exists |
| `CreateContainerConfigError` | Secret missing → `./scripts/create-secret.sh` |
| PVC `Pending` | `kubectl get storageclass` shows a `(default)` class |
| Pods `0/1 Ready` | `kubectl -n shortly logs deploy/shortly`: readiness fails until postgres-0 is Ready |
| Pods `Pending` | give Docker more CPU/RAM; see Events in `kubectl describe pod` |
| `localhost:8080` refused | cluster created without `kind-config.yaml` → use port-forward |
| Changed the Secret but DB rejects the password | Postgres only reads `POSTGRES_PASSWORD` when initialising an empty volume; `./scripts/cleanup.sh` then redeploy |
