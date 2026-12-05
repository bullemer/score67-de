"""Home-screen install: the manifest opens the page it was added from."""
from test_score67 import system  # noqa: F401  (fixture)


def test_manifest_keeps_the_page_and_refuses_foreign_urls(system):
    _, client = system
    r = client.get("/manifest.webmanifest", params={"start": "/s/abc123xyz9/control?lang=en"})
    assert r.status_code == 200 and r.headers["content-type"].startswith("application/manifest+json")
    m = r.json()
    assert m["start_url"] == "/s/abc123xyz9/control?lang=en" and m["display"] == "standalone" and m["scope"] == "/"
    assert {i["sizes"] for i in m["icons"]} == {"192x192", "512x512"}
    for icon in m["icons"]:
        assert client.get(icon["src"]).status_code == 200
    for bad in ("https://evil.example/", "//evil.example/x", "/s/abc/control?release=1", "/api/s/x", "/static/x"):
        assert client.get("/manifest.webmanifest", params={"start": bad}).json()["start_url"] == "/dashboard"
    assert client.get("/manifest.webmanifest").json()["start_url"] == "/dashboard"


def test_site_pages_have_the_icon(system):
    _, client = system
    html = client.get("/").text
    assert "/static/icons/favicon-32.png" in html and "apple-touch-icon" in html
