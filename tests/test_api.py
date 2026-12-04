"""Unit tests. Run without a database via InMemoryLinkStore."""


def test_root_reports_service_and_pod(client):
    r = client.get("/")
    assert r.status_code == 200
    body = r.json()
    assert body["service"] == "shortly"
    assert body["pod"]
    assert r.headers["X-Served-By"] == body["pod"]


def test_liveness_ok_even_when_datastore_down(client, store):
    store.available = False
    r = client.get("/healthz")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


def test_readiness_ok_when_datastore_up(client):
    r = client.get("/ready")
    assert r.status_code == 200
    assert r.json()["datastore"] == "up"


def test_readiness_fails_when_datastore_down(client, store):
    store.available = False
    r = client.get("/ready")
    assert r.status_code == 503
    assert r.json()["datastore"] == "down"


def test_create_and_redirect_counts_hits(client):
    r = client.post("/api/links", json={"url": "https://example.com/docs"})
    assert r.status_code == 201
    code = r.json()["code"]
    assert len(code) == 7
    assert r.json()["short_url"].endswith("/" + code)

    r = client.get(f"/{code}")
    assert r.status_code == 307
    assert r.headers["location"] == "https://example.com/docs"

    assert client.get(f"/api/links/{code}").json()["hits"] == 1


def test_custom_code(client):
    r = client.post("/api/links", json={"url": "https://ou.edu", "code": "ou-home"})
    assert r.status_code == 201
    assert r.json()["code"] == "ou-home"


def test_duplicate_custom_code_conflicts(client):
    client.post("/api/links", json={"url": "https://a.example", "code": "dup"})
    r = client.post("/api/links", json={"url": "https://b.example", "code": "dup"})
    assert r.status_code == 409


def test_reserved_or_invalid_code_rejected(client):
    assert client.post("/api/links", json={"url": "https://a.example", "code": "healthz"}).status_code == 422
    assert client.post("/api/links", json={"url": "https://a.example", "code": "a b"}).status_code == 422


def test_invalid_url_rejected(client):
    r = client.post("/api/links", json={"url": "not-a-url"})
    assert r.status_code == 422


def test_unknown_code_404(client):
    assert client.get("/nope123").status_code == 404
    assert client.get("/api/links/nope123").status_code == 404


def test_list_links_newest_first(client):
    client.post("/api/links", json={"url": "https://one.example", "code": "one"})
    client.post("/api/links", json={"url": "https://two.example", "code": "two"})
    codes = [link["code"] for link in client.get("/api/links").json()]
    assert codes[:2] == ["two", "one"]


def test_datastore_outage_returns_503_not_500(client, store):
    store.available = False
    r = client.post("/api/links", json={"url": "https://example.com"})
    assert r.status_code == 503
