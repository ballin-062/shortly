# Technical Report: Shortly, a Production-Ready Two-Tier Deployment

SDI 5213 DevOps CI/CD · Final Project · Colin · December 2026

## 1. System architecture

```mermaid
flowchart LR
  subgraph GH["GitHub"]
    PR["PR / push to main"] --> LT["1 · Lint + tests<br/>ruff, pytest + Postgres svc"]
    LT -->|pass| B["2 · Build once + smoke<br/>/healthz 200, /ready 503, uid≠0"]
    B -->|image.tar| S["3 · Trivy gate<br/>fail on fixable CRITICAL"]
    S -->|push only| P["4 · Publish same tarball"]
  end
  P --> REG[("ghcr.io<br/>sha-&lt;7&gt; · 1.0.0")]

  subgraph K["kind v0.33 · Kubernetes v1.37 · namespace shortly"]
    NP["Service shortly-nodeport<br/>NodePort 30080"] --> SVC["Service shortly<br/>ClusterIP :80"]
    SVC --> A1["shortly pod"] & A2["shortly pod"] & A3["shortly pod"]
    CM["ConfigMap<br/>shortly-config"] -.env.-> A1 & A2 & A3
    SEC["Secret shortly-db<br/>(created locally)"] -.env.-> A1 & A2 & A3
    A1 & A2 & A3 -->|"5432 (NetworkPolicy:<br/>app pods only)"| PGS["Service postgres<br/>ClusterIP"]
    PGS --> PG["postgres-0<br/>StatefulSet"]
    PG --- PVC[("PVC postgres-data 1Gi<br/>local-path")]
  end
  REG -->|pull| A1
  USER["host :8080"] --> NP
```

The application tier is a stateless FastAPI service (3 replicas, `maxUnavailable: 0`, PodDisruptionBudget
`minAvailable: 2`). The datastore tier is a single PostgreSQL 18.7 pod whose data lives on a PersistentVolumeClaim.
`/healthz` (liveness) never touches the database; `/ready` (readiness) runs `SELECT 1` and returns 503 when Postgres
is unreachable, so an outage removes pods from the Service without restarting them.

## 2. Engineering trade-offs

**Base image.** `python:3.13.18-slim-trixie`, pinned to an exact patch tag. *Slim* keeps glibc (psycopg's binary
wheel and most manylinux wheels just work) at ~⅓ the size of the full image. *Alpine* was rejected because musl
forces source builds for some wheels. *Distroless* would remove the shell and package manager (smaller attack
surface) but tracks the Debian system Python rather than an exact upstream patch release we can pin and test against,
and it complicates the shell-less `HEALTHCHECK`. That is a reasonable future hardening step, not worth the risk for this project. Dependabot proposes
base-image bumps weekly; pinning by digest is the next increment.

**Multi-stage build.** The builder stage creates a virtualenv and installs pinned dependencies. The runtime stage
copies only `/opt/venv` and `app/`, so no pip cache, tests, `.git` or build context reach production. The
`.dockerignore` is an allow-list (`*` then `!app/`, `!requirements.txt`): anything new in the repo, such as a
stray `.env`, is excluded by default. The container runs as UID 10001. In Kubernetes it also runs with
`readOnlyRootFilesystem`, all capabilities dropped, `allowPrivilegeEscalation: false`, the RuntimeDefault seccomp
profile and no service-account token.

**Persistent storage.** Postgres is a StatefulSet with `replicas: 1` that mounts a standalone, ReadWriteOnce
PVC. A StatefulSet guarantees at most one pod holds the volume, whereas a RollingUpdate Deployment could briefly
start two pods. Keeping the PVC as its own manifest means deleting the pod, or even the StatefulSet, leaves the
data intact. Single-replica Postgres is a deliberate scope limit: the datastore is a single point of failure.
Production would use a managed database or an operator such as CloudNativePG with streaming replicas. The PVC is
mounted at `/var/lib/postgresql` because PG 18+ images moved `PGDATA` to `/var/lib/postgresql/18/docker`;
mounting the volume at the old `…/data` path does not match the new layout.

**Secret handling.** The only secret, the DB password, is never in Git, not even Base64-encoded. That is encoding,
not encryption. `scripts/create-secret.sh` generates it with `openssl` and pipes it straight to the API server.
`k8s/secret-template.yaml` documents the shape with `REPLACE_ME` and is excluded from the kustomization, so
`kubectl apply -k` can never create a placeholder credential. `.gitignore` blocks `k8s/secret.yaml`, `.env`,
key files and Terraform state, which can contain secrets. CI uses a throwaway password for its ephemeral Postgres
container. A team would use External Secrets or Sealed Secrets, and enable etcd encryption at rest.

**Pipeline security policy.** The pipeline blocks on any CRITICAL vulnerability that has a fixed version
(`ignore-unfixed: true`). Unfixed CRITICALs and all other severities are still reported (job summary and the
SARIF report in the Security tab) but cannot be remediated by us. An exception requires a `.trivyignore` entry
with an owner, a reason and a review date. The image is built once, and that exact tarball is smoke-tested,
scanned and pushed, so nothing unscanned is ever published. Workflow permissions default to `contents: read`;
only the publish job gets `packages: write`. **Every action is pinned to a full commit SHA.** This is not
theoretical: in March 2026, attackers force-pushed 76 of 77 version tags of `aquasecurity/trivy-action` to a
credential stealer, so any pipeline referencing it by tag ran malware with access to its secrets. For the same
reason, the zizmor workflow auditor's cache-poisoning finding led us to remove PR-writable build caches from a
pipeline that publishes images.

## 3. Failure and recovery verification

| Test | Procedure | Result | Evidence |
|---|---|---|---|
| Pipeline gate (security) | PR adds `django==2.2.0` (CVE-2019-14234, CRITICAL, fixed in 2.2.4) via `scripts/demo-gate.sh security` | PR #7, CI/CD run #9: *Lint & test* and *Build & smoke* passed; *GATE - fail on fixable CRITICAL vulnerabilities* failed; *Publish to GHCR* skipped, so nothing was pushed | 06, 07 |
| Availability + self-healing | 3 replicas behind NodePort Service; request every 0.2 s for 30 s; one app pod deleted at t=5 s | **84 / 84 requests succeeded, 0 failed.** `shortly-78f9584557-7fhm8` deleted at 03:46:18; the ReplicaSet created `shortly-78f9584557-t4g4x` immediately, and it was serving traffic by 03:46:37 (~19 s). Deployment back to 3/3 | 14, 15 |
| Datastore persistence | Created `evidence-HHMMSS`; `kubectl delete pod postgres-0`; waited for the new pod | Record `evidence-034810` created; pod UID `e17bbdf6…` replaced by `b7575c74…` (started 09:48:13Z). App `/ready` returned 503 during the gap. The same record (identical `created_at`) was returned afterwards; PVC `postgres-data` stayed `Bound` | 13, 16 |

Zero-downtime pod deletion depends on three settings working together: (1) readiness gates traffic; (2) a 5 s
`preStop` sleep keeps the terminating pod serving until kube-proxy removes it from the Service endpoints;
(3) the client goes through the Service, not `kubectl port-forward`, which pins to one pod.

During the datastore test, the app pods correctly became **NotReady but were not restarted**: liveness stayed
200 while readiness returned 503. When Postgres returned, all replicas became Ready again with no intervention,
because the app opens a short-lived connection per request and holds no stale pooled connections.

## 4. Operational note

While `postgres-0` was being replaced, `kubectl -n shortly describe pod shortly-…` showed Events
`Warning Unhealthy … Readiness probe failed: HTTP probe failed with statuscode: 503`. Meanwhile,
`kubectl logs` on the same pod showed `WARNING shortly pod=shortly-78f9584557-9b2c9 readiness check failed: database
unreachable at postgres:5432` followed by `GET /ready 503`, then `200` once Postgres returned. The pod's `RESTARTS`
did not change during the test. Read together, the Events and logs identify the cause as a downstream
dependency, not an application crash. This is the intended liveness/readiness split: the probes contained the
blast radius by removing pods from the Service instead of restart-looping them.
`kubectl top pods` showed each API pod at 13–18m CPU / 42–46Mi memory (Postgres: 75m / 23Mi), well inside the 96Mi request and 256Mi
limit, so the requests are sized for scheduling on a laptop-class node without over-reservation.
A second observation: every pod showed `RESTARTS 1 (43h ago)` and the `Unhealthy` event read `x7 over 43h`. That
restart was not caused by the app. It coincided with the Docker host restarting (unrelated containers on the same
host also showed 43 h uptime). The kubelet restarted the containers, readiness held them out of the Service until
Postgres was back, and no manual intervention was needed.

## 5. Bonus: Infrastructure as Code

`terraform/main.tf` (provider `tehcyx/kind ~> 0.13`) declares the kind cluster: the node image pinned by digest
and the host-port mapping 8080→30080 that the NodePort Service relies on. `terraform apply` and `terraform destroy`
create and remove the whole environment reproducibly at no cost, and the configuration also works with OpenTofu.
