"""rhoella-cldr — the sealed CLDR data package for the rhoella fleet (Python leg).

Pure data: this package ships the checksum-sealed JSON artifacts plus
exactly one thing of code — a thin, verifying loader. Every read is
lazy and checksum-verified against ``data/manifest.json`` (the seal:
sha256 per artifact + the pinned unicode-org/cldr-json release); a
corrupted or stale artifact raises :class:`CldrDataError` naming the
artifact instead of silently serving wrong locale data.

No business logic: rule evaluation, list composition and locale
fallback live in the engine (rhoella-py). This module serves verified
bytes and parsed artifacts, by exact key — the Python mirror of the
Ruby leg's ``Rhoella::Cldr::Data::PATH`` plus the verifying reads.
"""

from __future__ import annotations

import hashlib
import json
import os
from importlib.resources import files as _resource_files
from typing import Any, Optional

__version__ = "0.2.1"

__all__ = [
    "PATH",
    "CldrDataError",
    "RemotePackage",
    "artifact_bytes",
    "calendar",
    "list_patterns",
    "load_artifact",
    "locales",
    "manifest",
    "number_symbols",
    "plural_rules",
    "remote",
    "rbnf",
    "verify",
]


class CldrDataError(Exception):
    """Raised for every way the sealed package can fail to serve.

    No data source resolved, a missing manifest, an artifact outside
    the manifest, a checksum or byte-size mismatch — the message names
    the artifact and the remedy. Wrong locale data must fail loudly,
    never silently serve.
    """


def _packaged_path() -> str:
    """The packaged data/ directory (importlib.resources-based, so it
    resolves inside wheels and installed trees)."""
    return str(_resource_files("rhoella_cldr").joinpath("data"))


#: The sealed package directory: ``data/`` inside this package
#: (manifest.json, plural-rules.json, list-patterns.json, calendars/,
#: rbnf/) — the Python mirror of ``Rhoella::Cldr::Data::PATH``. In an
#: editable/source checkout the wheel-only force-include has not run,
#: so the directory may be absent: point a call at the checkout's
#: ``data/`` via ``RHOELLA_CLDR_DATA`` or the explicit argument.
PATH = _packaged_path()

#: Cache keyed by the resolved data directory (the seal is immutable,
#: so a per-directory cache is sound).
_manifests: dict[str, Any] = {}
_artifacts: dict[str, dict[str, Any]] = {}


def _resolve(data_path: Optional[str]) -> str:
    """The data directory a call serves, in the fixed order: the
    explicit path, ``RHOELLA_CLDR_DATA``, the packaged default."""
    return data_path or os.environ.get("RHOELLA_CLDR_DATA") or PATH


def _assert_package(data_dir: str) -> None:
    """A source that exists but does not carry the seal is broken —
    loud CldrDataError naming it, never a silent substitution."""
    import pathlib

    if not (pathlib.Path(data_dir) / "manifest.json").is_file():
        raise CldrDataError(
            f"the CLDR data path {data_dir!r} carries no manifest.json — not a sealed package "
            "(point the loader at the package directory, or reinstall the rhoella-cldr distribution)"
        )


def manifest(data_path: Optional[str] = None) -> Any:
    """The parsed manifest (the seal) for a package directory."""
    data_dir = _resolve(data_path)
    _assert_package(data_dir)
    if data_dir not in _manifests:
        with open(os.path.join(data_dir, "manifest.json"), encoding="utf-8") as fh:
            _manifests[data_dir] = json.load(fh)
    return _manifests[data_dir]


def artifact_bytes(data_path: Optional[str], name: str) -> bytes:
    """Raw artifact bytes, seal-verified: manifest membership, sha256 and byte size."""
    data_dir = _resolve(data_path)
    entry = manifest(data_dir)["artifacts"].get(name)
    if entry is None:
        raise CldrDataError(f"artifact {name!r} is not in the package manifest")
    with open(os.path.join(data_dir, *name.split("/")), "rb") as fh:
        raw = fh.read()
    actual = hashlib.sha256(raw).hexdigest()
    if actual != entry["sha256"]:
        raise CldrDataError(
            f"checksum mismatch for {name!r}: expected {entry['sha256']}, got {actual} — "
            "the sealed package was modified; restore it from the rhoella-cldr release"
        )
    if len(raw) != entry["bytes"]:
        raise CldrDataError(
            f"byte size mismatch for {name!r}: manifest {entry['bytes']}, got {len(raw)}"
        )
    return raw


def load_artifact(name: str, data_path: Optional[str] = None) -> Any:
    """The parsed artifact for an exact manifest key, seal-verified and cached per directory."""
    data_dir = _resolve(data_path)
    cache = _artifacts.setdefault(data_dir, {})
    if name not in cache:
        raw = artifact_bytes(data_dir, name)
        cache[name] = json.loads(raw.decode("utf-8"))
    return cache[name]


def verify(data_path: Optional[str] = None) -> int:
    """Verify every artifact in the seal (the CI gate shape); returns the artifact count."""
    data_dir = _resolve(data_path)
    names = list(manifest(data_dir)["artifacts"])
    for name in names:
        artifact_bytes(data_dir, name)
    return len(names)


def locales(data_path: Optional[str] = None) -> Any:
    """The locale set the package carries."""
    return manifest(data_path)["locales"]


def calendar(locale: str, data_path: Optional[str] = None) -> Any:
    """The calendar artifact for a locale (exact key): the symbol tables of the gregorian
    and sixteen non-gregorian CLDR calendars, or None when absent."""
    name = f"calendars/{locale}.json"
    if name not in manifest(data_path)["artifacts"]:
        return None
    return load_artifact(name, data_path)


def rbnf(locale: str, data_path: Optional[str] = None) -> Any:
    """The RBNF artifact for a locale (exact key: roles + rule groups), or None when absent."""
    name = f"rbnf/{locale}.json"
    if name not in manifest(data_path)["artifacts"]:
        return None
    return load_artifact(name, data_path)


def plural_rules(data_path: Optional[str] = None) -> Any:
    """The whole plural-rules artifact (per-locale cardinal + ordinal rule strings, CLDR evaluation order)."""
    return load_artifact("plural-rules.json", data_path)


def list_patterns(data_path: Optional[str] = None) -> Any:
    """The whole list-patterns artifact (per-locale listPattern standard/or/unit types)."""
    return load_artifact("list-patterns.json", data_path)


def number_symbols(data_path: Optional[str] = None) -> Any:
    """The whole number-symbols artifact (rhoella-cldr#1): per locale the
    latn symbol set (decimal, group, plusSign, minusSign, percentSign),
    the locale's DEFAULT numbering-system id, minimumGroupingDigits and
    the standard decimal format pattern."""
    return load_artifact("number-symbols.json", data_path)


# ---------------------------------------------------------------------------
# The verified on-demand HTTP loader (rhoella/rhoella-cldr#169)
# ---------------------------------------------------------------------------


def _urllib_fetch(url: str) -> bytes:
    """The default fetch: an HTTP GET (urllib.request), returns the body bytes."""
    from urllib.request import Request, urlopen

    request = Request(url, headers={"User-Agent": "rhoella-cldr"})
    with urlopen(request, timeout=60) as response:
        return response.read()


class RemotePackage:
    """The verified on-demand HTTP loader for a sealed package served over HTTP.

    Fetches ``manifest.json`` (the seal) once, then only the artifacts a
    call needs — every artifact is verified against the manifest's sha256
    and byte size BEFORE it is parsed or served, and a mismatch raises
    :class:`CldrDataError` naming the artifact. Verified artifacts are
    cached per loader instance (the seal is immutable). Lazy per locale:
    ``calendar("en")`` fetches only ``calendars/en.json``.

    ``base_url`` is the directory serving ``manifest.json`` and the
    artifacts (e.g. a subset package written by ``tools/subset_package.rb``
    or the full package on a static host). ``fetch`` is an injectable
    ``(url) -> bytes`` callable (default: :func:`_urllib_fetch`); the
    manifest is the trust root — pin it with ``manifest_sha256`` when the
    URL is not version-pinned.
    """

    def __init__(
        self,
        base_url: str,
        *,
        fetch: Optional[Any] = None,
        manifest_sha256: Optional[str] = None,
    ) -> None:
        if not base_url:
            raise CldrDataError("remote: base_url must not be empty")
        self._base_url = base_url.rstrip("/")
        self._fetch = fetch or _urllib_fetch
        self._manifest_sha256 = manifest_sha256
        self._manifest: Optional[dict[str, Any]] = None
        self._bytes: dict[str, bytes] = {}
        self._artifacts: dict[str, Any] = {}

    def _get(self, name: str) -> bytes:
        url = f"{self._base_url}/{name}"
        try:
            raw = self._fetch(url)
        except CldrDataError:
            raise
        except Exception as exc:  # noqa: BLE001 — every transport failure is a CldrDataError
            raise CldrDataError(f"failed to fetch {url}: {exc}") from exc
        return bytes(raw)

    def manifest(self) -> Any:
        """The parsed manifest (the seal), fetched once."""
        if self._manifest is None:
            raw = self._get("manifest.json")
            if self._manifest_sha256 is not None:
                actual = hashlib.sha256(raw).hexdigest()
                if actual != self._manifest_sha256:
                    raise CldrDataError(
                        f"manifest checksum mismatch: expected {self._manifest_sha256}, got {actual} — "
                        "refusing to trust the fetched manifest"
                    )
            try:
                parsed = json.loads(raw.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError) as exc:
                raise CldrDataError(f"manifest.json is malformed JSON: {exc}") from exc
            if (
                not isinstance(parsed, dict)
                or not isinstance(parsed.get("artifacts"), dict)
                or not isinstance(parsed.get("locales"), list)
            ):
                raise CldrDataError(
                    "manifest.json carries no artifacts map/locales — not a sealed package manifest"
                )
            self._manifest = parsed
        return self._manifest

    def locales(self) -> Any:
        """The locale set the remote package carries."""
        return self.manifest()["locales"]

    def artifact_bytes(self, name: str) -> bytes:
        """Raw artifact bytes, fetched on demand and seal-verified before being served."""
        cached = self._bytes.get(name)
        if cached is not None:
            return cached
        entry = self.manifest()["artifacts"].get(name)
        if entry is None:
            raise CldrDataError(f"artifact {name!r} is not in the package manifest")
        raw = self._get(name)
        actual = hashlib.sha256(raw).hexdigest()
        if actual != entry["sha256"]:
            raise CldrDataError(
                f"checksum mismatch for {name!r}: expected {entry['sha256']}, got {actual} — "
                "the fetched artifact does not match the manifest seal; refusing to serve it"
            )
        if len(raw) != entry["bytes"]:
            raise CldrDataError(
                f"byte size mismatch for {name!r}: manifest {entry['bytes']}, got {len(raw)}"
            )
        self._bytes[name] = raw
        return raw

    def load_artifact(self, name: str) -> Any:
        """The parsed artifact for an exact manifest key, seal-verified before parsing."""
        if name not in self._artifacts:
            raw = self.artifact_bytes(name)
            try:
                self._artifacts[name] = json.loads(raw.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError) as exc:
                raise CldrDataError(f"artifact {name!r} is malformed JSON: {exc}") from exc
        return self._artifacts[name]

    def verify(self) -> int:
        """Fetch and verify every artifact in the seal; returns the artifact count."""
        names = list(self.manifest()["artifacts"])
        for name in names:
            self.artifact_bytes(name)
        return len(names)

    def calendar(self, locale: str) -> Any:
        """The calendar artifact for a locale (exact key), or None when absent (not fetched)."""
        name = f"calendars/{locale}.json"
        if name not in self.manifest()["artifacts"]:
            return None
        return self.load_artifact(name)

    def rbnf(self, locale: str) -> Any:
        """The RBNF artifact for a locale (exact key), or None when absent (not fetched)."""
        name = f"rbnf/{locale}.json"
        if name not in self.manifest()["artifacts"]:
            return None
        return self.load_artifact(name)

    def plural_rules(self) -> Any:
        """The whole plural-rules artifact."""
        return self.load_artifact("plural-rules.json")

    def list_patterns(self) -> Any:
        """The whole list-patterns artifact."""
        return self.load_artifact("list-patterns.json")

    def number_symbols(self) -> Any:
        """The whole number-symbols artifact."""
        return self.load_artifact("number-symbols.json")


def remote(
    base_url: str,
    *,
    fetch: Optional[Any] = None,
    manifest_sha256: Optional[str] = None,
) -> RemotePackage:
    """Create a verified on-demand HTTP loader for the sealed package served at ``base_url``."""
    return RemotePackage(base_url, fetch=fetch, manifest_sha256=manifest_sha256)
