"""HTTP API for Shortly.

Endpoints
---------
GET  /              service info (includes which pod served the request)
GET  /healthz       liveness  - process is up; never touches the database
GET  /ready         readiness - 200 only if the database answers
POST /api/links     create a short link            {"url": "...", "code": "optional"}
GET  /api/links     list recent links
GET  /api/links/{c} link details incl. hit count (does not count a hit)
GET  /{code}        307 redirect to the target URL and increment hits
"""

from __future__ import annotations

import logging
import re
import secrets
import socket
import string
from datetime import datetime
from typing import Annotated

from fastapi import Depends, FastAPI, HTTPException, Request, Response
from fastapi.responses import JSONResponse, RedirectResponse
from pydantic import BaseModel, Field, HttpUrl

from app import __version__
from app.config import Settings, load_settings
from app.store import (
    DuplicateCodeError,
    Link,
    LinkStore,
    PostgresLinkStore,
    StoreUnavailableError,
)

ALPHABET = string.ascii_letters + string.digits
CODE_RE = re.compile(r"^[A-Za-z0-9_-]{3,32}$")
RESERVED = {"api", "healthz", "ready", "docs", "openapi.json", "redoc"}
HOSTNAME = socket.gethostname()

settings: Settings = load_settings()
logging.basicConfig(
    level=settings.log_level,
    format="%(asctime)s %(levelname)s %(name)s pod=" + HOSTNAME + " %(message)s",
)
log = logging.getLogger("shortly")

app = FastAPI(title="Shortly", version=__version__)
_store: LinkStore = PostgresLinkStore(settings)


def get_store() -> LinkStore:
    return _store


StoreDep = Annotated[LinkStore, Depends(get_store)]


class LinkIn(BaseModel):
    url: HttpUrl
    code: str | None = Field(default=None, description="Optional custom short code")


class LinkOut(BaseModel):
    code: str
    target_url: str
    short_url: str
    hits: int
    created_at: datetime


def _out(link: Link) -> LinkOut:
    return LinkOut(
        code=link.code,
        target_url=link.target_url,
        short_url=f"{settings.base_url}/{link.code}",
        hits=link.hits,
        created_at=link.created_at,
    )


@app.middleware("http")
async def served_by_header(request: Request, call_next):
    response: Response = await call_next(request)
    # Lets the availability demo show requests being spread across replicas.
    response.headers["X-Served-By"] = HOSTNAME
    return response


@app.exception_handler(StoreUnavailableError)
async def store_unavailable(_: Request, exc: StoreUnavailableError):
    log.error("datastore unavailable: %s", exc)
    return JSONResponse(status_code=503, content={"detail": "datastore unavailable"})


@app.get("/")
def root() -> dict:
    return {"service": "shortly", "version": __version__, "env": settings.app_env, "pod": HOSTNAME}


@app.get("/healthz")
def healthz() -> dict:
    # Liveness must not depend on the database: a DB outage should make pods
    # NotReady (removed from the Service), not restart them in a loop.
    return {"status": "ok"}


@app.get("/ready")
def ready(store: StoreDep):
    try:
        store.ping()
    except StoreUnavailableError as exc:
        log.warning("readiness check failed: %s", exc)
        return JSONResponse(status_code=503, content={"status": "not ready", "datastore": "down"})
    return {"status": "ready", "datastore": "up"}


@app.post("/api/links", status_code=201, response_model=LinkOut)
def create_link(body: LinkIn, store: StoreDep) -> LinkOut:
    target = str(body.url)
    if body.code is not None:
        if not CODE_RE.match(body.code) or body.code.lower() in RESERVED:
            raise HTTPException(422, "code must be 3-32 chars of [A-Za-z0-9_-] and not reserved")
        try:
            link = store.create(body.code, target)
        except DuplicateCodeError:
            raise HTTPException(409, f"code '{body.code}' already exists") from None
    else:
        for _ in range(5):
            code = "".join(secrets.choice(ALPHABET) for _ in range(settings.code_length))
            try:
                link = store.create(code, target)
                break
            except DuplicateCodeError:
                continue
        else:
            raise HTTPException(500, "could not allocate a unique code")
    log.info("created code=%s", link.code)
    return _out(link)


@app.get("/api/links", response_model=list[LinkOut])
def list_links(store: StoreDep, limit: int = 50) -> list[LinkOut]:
    limit = max(1, min(limit, 200))
    return [_out(link) for link in store.list(limit)]


@app.get("/api/links/{code}", response_model=LinkOut)
def get_link(code: str, store: StoreDep) -> LinkOut:
    link = store.get(code)
    if link is None:
        raise HTTPException(404, "not found")
    return _out(link)


@app.get("/{code}")
def redirect(code: str, store: StoreDep):
    link = store.resolve(code)
    if link is None:
        raise HTTPException(404, "not found")
    return RedirectResponse(link.target_url, status_code=307)
