# syntax=docker/dockerfile:1.7
#
# Multi-stage build:
#   builder  - has pip/build tooling, installs deps into an isolated venv
#   runtime  - copies only the venv + app source; no pip cache, no tests, no build tools
#
# Base image is pinned to an exact patch tag (never `latest`). For stronger
# immutability, append the digest:  python:3.13.18-slim-trixie@sha256:<digest>
ARG PYTHON_IMAGE=python:3.13.18-slim-trixie

############################
# Stage 1: build dependencies
############################
FROM ${PYTHON_IMAGE} AS builder

ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PYTHONDONTWRITEBYTECODE=1

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY requirements.txt /tmp/requirements.txt
RUN pip install --require-virtualenv -r /tmp/requirements.txt

############################
# Stage 2: minimal runtime
############################
FROM ${PYTHON_IMAGE} AS runtime

ARG VERSION=dev
ARG GIT_SHA=unknown
LABEL org.opencontainers.image.title="shortly" \
      org.opencontainers.image.description="Minimal URL shortener (FastAPI + PostgreSQL) for SDI 4213 final project" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.licenses="MIT"

ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=8080

# Dedicated unprivileged user with a fixed numeric UID so Kubernetes
# `runAsNonRoot: true` can verify it.
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app

WORKDIR /srv
COPY --from=builder /opt/venv /opt/venv
COPY --chown=root:root app/ ./app/

USER 10001:10001
EXPOSE 8080

# Docker-level health check (Kubernetes uses its own probes from k8s/deployment.yaml).
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/healthz', timeout=2).status == 200 else 1)"]

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8080", "--proxy-headers", "--no-server-header"]
