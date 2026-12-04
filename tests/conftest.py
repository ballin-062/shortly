import pytest
from fastapi.testclient import TestClient

from app.main import app, get_store
from app.store import InMemoryLinkStore


@pytest.fixture
def store() -> InMemoryLinkStore:
    return InMemoryLinkStore()


@pytest.fixture
def client(store: InMemoryLinkStore):
    app.dependency_overrides[get_store] = lambda: store
    with TestClient(app, follow_redirects=False) as c:
        yield c
    app.dependency_overrides.clear()
