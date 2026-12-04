"""Datastore layer.

`LinkStore` is the interface the API depends on. `PostgresLinkStore` is the
production implementation; `InMemoryLinkStore` is used by unit tests so they
run without a database.
"""

from __future__ import annotations

import logging
import threading
from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Protocol

import psycopg
from psycopg.rows import dict_row

from app.config import Settings

log = logging.getLogger(__name__)

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS links (
    code        VARCHAR(32)  PRIMARY KEY,
    target_url  TEXT         NOT NULL,
    hits        BIGINT       NOT NULL DEFAULT 0,
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);
"""


class StoreUnavailableError(RuntimeError):
    """Raised when the datastore cannot be reached."""


class DuplicateCodeError(ValueError):
    """Raised when a short code already exists."""


@dataclass
class Link:
    code: str
    target_url: str
    hits: int
    created_at: datetime


class LinkStore(Protocol):
    def ping(self) -> None: ...
    def create(self, code: str, target_url: str) -> Link: ...
    def get(self, code: str) -> Link | None: ...
    def resolve(self, code: str) -> Link | None: ...
    def list(self, limit: int = 50) -> list[Link]: ...


class PostgresLinkStore:
    """One short-lived connection per operation.

    Deliberate trade-off: for a low-traffic service this is simpler than a pool
    and recovers automatically when the database pod is replaced (no stale
    pooled connections to evict).
    """

    def __init__(self, settings: Settings) -> None:
        self._s = settings
        self._schema_ready = False
        self._lock = threading.Lock()

    def _connect(self) -> psycopg.Connection:
        try:
            return psycopg.connect(
                host=self._s.db_host,
                port=self._s.db_port,
                dbname=self._s.db_name,
                user=self._s.db_user,
                password=self._s.db_password,
                connect_timeout=self._s.db_connect_timeout,
                row_factory=dict_row,
                autocommit=True,
            )
        except psycopg.OperationalError as exc:
            raise StoreUnavailableError(f"database unreachable at {self._s.db_host}:{self._s.db_port}") from exc

    def _ensure_schema(self, conn: psycopg.Connection) -> None:
        if self._schema_ready:
            return
        with self._lock:
            if not self._schema_ready:
                conn.execute(SCHEMA_SQL)
                self._schema_ready = True
                log.info("schema verified")

    def ping(self) -> None:
        with self._connect() as conn:
            conn.execute("SELECT 1")
            self._ensure_schema(conn)

    def create(self, code: str, target_url: str) -> Link:
        with self._connect() as conn:
            self._ensure_schema(conn)
            try:
                row = conn.execute(
                    "INSERT INTO links (code, target_url) VALUES (%s, %s) RETURNING *",
                    (code, target_url),
                ).fetchone()
            except psycopg.errors.UniqueViolation as exc:
                raise DuplicateCodeError(code) from exc
        return Link(**row)

    def get(self, code: str) -> Link | None:
        with self._connect() as conn:
            self._ensure_schema(conn)
            row = conn.execute("SELECT * FROM links WHERE code = %s", (code,)).fetchone()
        return Link(**row) if row else None

    def resolve(self, code: str) -> Link | None:
        with self._connect() as conn:
            self._ensure_schema(conn)
            row = conn.execute("UPDATE links SET hits = hits + 1 WHERE code = %s RETURNING *", (code,)).fetchone()
        return Link(**row) if row else None

    def list(self, limit: int = 50) -> list[Link]:
        with self._connect() as conn:
            self._ensure_schema(conn)
            rows = conn.execute("SELECT * FROM links ORDER BY created_at DESC LIMIT %s", (limit,)).fetchall()
        return [Link(**r) for r in rows]


class InMemoryLinkStore:
    """Test double. `available=False` simulates a datastore outage."""

    def __init__(self) -> None:
        self.available = True
        self._links: dict[str, Link] = {}

    def _check(self) -> None:
        if not self.available:
            raise StoreUnavailableError("simulated outage")

    def ping(self) -> None:
        self._check()

    def create(self, code: str, target_url: str) -> Link:
        self._check()
        if code in self._links:
            raise DuplicateCodeError(code)
        link = Link(code=code, target_url=target_url, hits=0, created_at=datetime.now(UTC))
        self._links[code] = link
        return link

    def get(self, code: str) -> Link | None:
        self._check()
        return self._links.get(code)

    def resolve(self, code: str) -> Link | None:
        self._check()
        link = self._links.get(code)
        if link:
            link.hits += 1
        return link

    def list(self, limit: int = 50) -> list[Link]:
        self._check()
        return sorted(self._links.values(), key=lambda link: link.created_at, reverse=True)[:limit]
