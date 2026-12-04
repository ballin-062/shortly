"""Integration test against a real PostgreSQL.

Skipped unless DB_HOST is set. CI runs it with a postgres service container;
locally: `docker compose up -d db` then `DB_HOST=localhost DB_PASSWORD=... pytest`.
"""

import os
import uuid

import pytest

from app.config import load_settings
from app.store import DuplicateCodeError, PostgresLinkStore

pytestmark = pytest.mark.skipif(not os.getenv("DB_HOST"), reason="DB_HOST not set; no database available")


def test_round_trip_against_postgres():
    store = PostgresLinkStore(load_settings())
    store.ping()

    code = "it-" + uuid.uuid4().hex[:8]
    created = store.create(code, "https://example.com/integration")
    assert created.hits == 0

    with pytest.raises(DuplicateCodeError):
        store.create(code, "https://example.com/other")

    assert store.resolve(code).hits == 1
    assert store.get(code).target_url == "https://example.com/integration"
    assert any(link.code == code for link in store.list(200))
