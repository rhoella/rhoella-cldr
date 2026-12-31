"""The verified on-demand HTTP loader tests (RemotePackage, rhoella/rhoella-cldr#169).

An injected fetch serves the real data/ tree with no network: laziness
(only the manifest and the requested artifact are fetched), tamper
rejection (a byte flipped in transit -> CldrDataError, never parsed,
served or cached), unknown artifacts and locales, transport failures, the
manifest pin, a subset package manifest, and one end-to-end pass through
the default urllib fetch over a loopback HTTP server.
"""

import hashlib
import json
import os
import threading
import urllib.error
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest

from rhoella_cldr import CldrDataError, RemotePackage, remote

HERE = Path(__file__).resolve().parent
CHECKOUT_DATA = HERE.parent.parent / "data"
BASE = "https://cldr.example/v0.2.50"
MANIFEST_BYTES = Path(
    os.environ.get("RHOELLA_CLDR_DATA") or CHECKOUT_DATA, "manifest.json"
).read_bytes()
SEAL = json.loads(MANIFEST_BYTES.decode("utf-8"))


def data_dir() -> Path:
    override = os.environ.get("RHOELLA_CLDR_DATA")
    return Path(override) if override else CHECKOUT_DATA


class FakeHTTP:
    """An HTTP-free fetch: serves ``directory`` under ``base`` (records every URL).

    ``overrides`` replaces an artifact's bytes (a tampered transfer);
    ``fail`` makes a name raise a transport error.
    """

    def __init__(self, directory=None, base=BASE, overrides=None, fail=None):
        self.directory = Path(directory) if directory else data_dir()
        self.base = base
        self.overrides = overrides or {}
        self.fail = fail or {}
        self.requests = []

    def __call__(self, url):
        self.requests.append(url)
        prefix = self.base + "/"
        if not url.startswith(prefix):
            raise urllib.error.HTTPError(url, 404, "Not Found", None, None)
        name = url[len(prefix):]
        if name in self.fail:
            raise OSError(self.fail[name])
        original = self.overrides.get(name)
        if original is None:
            path = self.directory.joinpath(*name.split("/"))
            if not path.is_file():
                raise urllib.error.HTTPError(url, 404, "Not Found", None, None)
            return path.read_bytes()
        return original


def tampered(raw: bytes, offset: int = 20) -> bytes:
    copy = bytearray(raw)
    copy[offset] ^= 0x01
    return bytes(copy)


def test_remote_is_lazy_only_manifest_and_requested_artifact_are_fetched():
    http = FakeHTTP()
    cldr = remote(BASE, fetch=http)
    assert http.requests == [], "constructing the loader must not fetch anything"

    en = cldr.calendar("en")
    assert en["gregorian"]["months"]["format"]["wide"]["1"] == "January"
    assert http.requests == [f"{BASE}/manifest.json", f"{BASE}/calendars/en.json"]

    # Verified artifacts are cached per loader instance; an absent locale is None without a request.
    cldr.calendar("en")
    assert cldr.calendar("xx") is None
    assert http.requests == [f"{BASE}/manifest.json", f"{BASE}/calendars/en.json"]

    # Each exact-key accessor fetches only its own artifact.
    assert cldr.rbnf("en")["roles"]["cardinal"] == "SpelloutRules/spellout-cardinal"
    assert cldr.plural_rules()["cardinal"]["en"]["one"] == "i = 1 and v = 0"
    assert cldr.list_patterns()["locales"]["en"]["types"]["standard"]["end"] == "{0}, and {1}"
    assert cldr.number_symbols()["locales"]["en"]["symbols"]["decimal"] == "."
    assert http.requests == [
        f"{BASE}/manifest.json",
        f"{BASE}/calendars/en.json",
        f"{BASE}/rbnf/en.json",
        f"{BASE}/plural-rules.json",
        f"{BASE}/list-patterns.json",
        f"{BASE}/number-symbols.json",
    ]

    assert cldr.manifest()["cldr_release"] == "49.1.0"
    assert len(cldr.locales()) == 96
    assert len(http.requests) == 6, "manifest() and locales() reuse the fetched manifest"


def test_a_tampered_artifact_is_rejected_before_parsing_and_never_cached():
    good = (data_dir() / "calendars" / "en.json").read_bytes()
    http = FakeHTTP(overrides={"calendars/en.json": tampered(good)})
    cldr = remote(BASE, fetch=http)

    with pytest.raises(CldrDataError, match=r"checksum mismatch for 'calendars/en\.json'"):
        cldr.calendar("en")
    after_first = sum(1 for u in http.requests if u.endswith("/calendars/en.json"))
    with pytest.raises(CldrDataError, match=r"checksum mismatch for 'calendars/en\.json'"):
        cldr.calendar("en")
    after_second = sum(1 for u in http.requests if u.endswith("/calendars/en.json"))
    assert after_second == after_first + 1, "a rejected artifact must be fetched again, never cached"

    # A byte-size mismatch (the sha256 matches, the declared size does not) refuses as loudly.
    entry = dict(SEAL["artifacts"]["calendars/en.json"], bytes=7)
    tainted = {
        "cldr_release": SEAL["cldr_release"],
        "locales": SEAL["locales"],
        "artifacts": {"calendars/en.json": entry},
    }
    manifest_bytes = json.dumps(tainted).encode("utf-8")
    http = FakeHTTP(overrides={"manifest.json": manifest_bytes})
    cldr = remote(BASE, fetch=http)
    with pytest.raises(CldrDataError, match=r"byte size mismatch for 'calendars/en\.json': manifest 7"):
        cldr.calendar("en")


def test_the_manifest_pin_is_enforced_before_the_manifest_is_trusted():
    pinned = remote(BASE, fetch=FakeHTTP(), manifest_sha256=hashlib.sha256(MANIFEST_BYTES).hexdigest())
    assert pinned.calendar("en")["locale"] == "en"

    wrong = remote(BASE, fetch=FakeHTTP(), manifest_sha256="0" * 64)
    with pytest.raises(CldrDataError, match=r"manifest checksum mismatch: expected 0{64}"):
        wrong.locales()


def test_unknown_artifacts_transport_failures_and_malformed_manifests_raise():
    http = FakeHTTP()
    cldr = remote(BASE, fetch=http)
    with pytest.raises(CldrDataError, match=r"calendars/xx\.json.*not in the package manifest"):
        cldr.load_artifact("calendars/xx.json")
    assert http.requests == [f"{BASE}/manifest.json"], "an unknown artifact is refused without fetching"

    failing = remote(BASE, fetch=FakeHTTP(fail={"manifest.json": "connection refused"}))
    with pytest.raises(CldrDataError, match=r"failed to fetch .*/manifest\.json: connection refused"):
        failing.locales()

    missing = remote("https://cldr.example/nowhere", fetch=FakeHTTP())
    with pytest.raises(CldrDataError, match=r"failed to fetch .*: HTTP Error 404"):
        missing.locales()

    malformed = remote(BASE, fetch=lambda url: b"{not json")
    with pytest.raises(CldrDataError, match=r"manifest\.json is malformed JSON"):
        malformed.locales()

    shapeless = remote(BASE, fetch=lambda url: b"{}")
    with pytest.raises(CldrDataError, match=r"not a sealed package manifest"):
        shapeless.locales()

    with pytest.raises(CldrDataError, match=r"base_url must not be empty"):
        RemotePackage("")


def test_a_subset_package_manifest_is_served_end_to_end(tmp_path):
    artifacts = ["plural-rules.json", "rbnf/en.json", "calendars/en.json"]
    for name in artifacts:
        dest = tmp_path.joinpath(*name.split("/"))
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data_dir().joinpath(*name.split("/")).read_bytes())
    subset_manifest = {
        "cldr_release": SEAL["cldr_release"],
        "locales": ["en"],
        "artifacts": {name: SEAL["artifacts"][name] for name in artifacts},
        "baked": {},
    }
    (tmp_path / "manifest.json").write_text(json.dumps(subset_manifest, indent=2) + "\n", encoding="utf-8")

    http = FakeHTTP(directory=tmp_path, base="https://subset.example")
    cldr = remote("https://subset.example/", fetch=http)
    assert cldr.locales() == ["en"]
    assert cldr.calendar("en")["locale"] == "en"
    assert cldr.calendar("ja") is None, "a locale outside the subset is None, not a fetch"
    assert cldr.plural_rules()["cardinal"]["en"]["one"] == "i = 1 and v = 0"
    cldr.rbnf("en")
    assert cldr.verify() == 3
    assert http.requests == [
        "https://subset.example/manifest.json",
        "https://subset.example/calendars/en.json",
        "https://subset.example/plural-rules.json",
        "https://subset.example/rbnf/en.json",
    ]


def test_the_default_urllib_fetch_verifies_over_a_loopback_http_server(tmp_path, monkeypatch):
    # Serve the real data/ tree over loopback HTTP and fetch through the default urllib path.
    for proxy in ("http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY"):
        monkeypatch.delenv(proxy, raising=False)
    monkeypatch.setenv("NO_PROXY", "127.0.0.1,localhost")

    def serve(directory):
        class Quiet(SimpleHTTPRequestHandler):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, directory=directory, **kwargs)

            def log_message(self, *args):  # silence the test server
                pass

        server = ThreadingHTTPServer(("127.0.0.1", 0), Quiet)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        return server, thread

    server, thread = serve(str(data_dir()))
    try:
        cldr = remote(f"http://127.0.0.1:{server.server_address[1]}")
        assert cldr.calendar("en")["gregorian"]["months"]["format"]["wide"]["1"] == "January"
        assert cldr.plural_rules()["cardinal"]["en"]["one"] == "i = 1 and v = 0"
        assert cldr.manifest()["cldr_release"] == "49.1.0"
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=5)

    # An artifact the manifest seals but the server lacks is a loud HTTP failure.
    (tmp_path / "manifest.json").write_bytes(MANIFEST_BYTES)
    server, thread = serve(str(tmp_path))
    try:
        cldr = remote(f"http://127.0.0.1:{server.server_address[1]}")
        with pytest.raises(CldrDataError, match=r"failed to fetch .*/calendars/en\.json: HTTP Error 404"):
            cldr.calendar("en")
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=5)
