"""The seal tests for the Python leg (pytest): verification passes
against the real data/ tree, a tampered byte raises the named error
naming the artifact, and the disk inventory matches the manifest.

In a source checkout the wheel-only force-include has not run, so the
packaged data/ directory is absent — the tests point the loader at the
checkout's data/ via RHOELLA_CLDR_DATA (set in CI and Development) or
fall back to the checkout layout relative to this file.
"""

import os
import shutil
import tempfile
from pathlib import Path

import pytest

import rhoella_cldr
from rhoella_cldr import (
    CldrDataError,
    artifact_bytes,
    calendar,
    list_patterns,
    load_artifact,
    locales,
    manifest,
    plural_rules,
    rbnf,
    verify,
)

HERE = Path(__file__).resolve().parent
CHECKOUT_DATA = HERE.parent.parent / "data"


@pytest.fixture()
def data_dir() -> str:
    """The sealed package directory under test: RHOELLA_CLDR_DATA when
    set, else the checkout's data/ tree."""
    override = os.environ.get("RHOELLA_CLDR_DATA")
    resolved = Path(override) if override else CHECKOUT_DATA
    assert (resolved / "manifest.json").is_file(), f"no sealed package at {resolved}"
    return str(resolved)


def test_seal_verification_passes(data_dir):
    seal = manifest(data_dir)
    assert seal["cldr_release"] == "49.0.0"
    assert verify(data_dir) == len(seal["artifacts"]) == 26
    assert len(locales(data_dir)) == 12
    assert "en" in locales(data_dir) and "zh-Hant" in locales(data_dir)


def test_disk_inventory_matches_the_manifest(data_dir):
    seal = manifest(data_dir)
    on_disk = sorted(
        str(p.relative_to(data_dir)) for p in Path(data_dir).rglob("*.json") if p.name != "manifest.json"
    )
    assert on_disk == sorted(seal["artifacts"])
    for locale in seal["locales"]:
        assert f"calendars/{locale}.json" in seal["artifacts"]
        assert f"rbnf/{locale}.json" in seal["artifacts"]


def test_exact_key_accessors_serve_verified_artifacts(data_dir):
    assert calendar("en", data_dir)["gregorian"]["months"]["format"]["wide"]["1"] == "January"
    assert rbnf("en", data_dir)["roles"]["cardinal"] == "SpelloutRules/spellout-cardinal"
    assert plural_rules(data_dir)["cardinal"]["en"]["one"] == "i = 1 and v = 0"
    assert list_patterns(data_dir)["locales"]["en"]["types"]["standard"]["end"] == "{0}, and {1}"
    assert load_artifact("calendars/ja.json", data_dir)["locale"] == "ja"


def test_artifact_outside_the_manifest_raises_the_named_error(data_dir):
    with pytest.raises(CldrDataError, match=r"calendars/xx\.json.*not in the package manifest"):
        artifact_bytes(data_dir, "calendars/xx.json")
    assert calendar("xx", data_dir) is None
    assert rbnf("xx", data_dir) is None


def test_tampered_byte_raises_the_named_checksum_error(data_dir):
    scratch = tempfile.mkdtemp(prefix="rhoella-cldr-tamper-")
    try:
        shutil.copytree(data_dir, scratch, dirs_exist_ok=True)
        victim = Path(scratch, "calendars", "en.json")
        raw = bytearray(victim.read_bytes())
        raw[20] ^= 0x01  # flip one bit: same length, different seal
        victim.write_bytes(bytes(raw))
        with pytest.raises(CldrDataError, match=r"checksum mismatch.*calendars/en\.json"):
            verify(scratch)
        # And the un-tampered tree still verifies (the caches are per directory).
        assert verify(data_dir) == 26
    finally:
        shutil.rmtree(scratch)


def test_directory_without_a_manifest_is_broken_loudly(tmp_path):
    with pytest.raises(CldrDataError, match=r"carries no manifest\.json"):
        manifest(str(tmp_path))


def test_environment_override_resolves(data_dir, monkeypatch):
    monkeypatch.setenv("RHOELLA_CLDR_DATA", data_dir)
    assert rhoella_cldr._resolve(None) == data_dir
    assert verify() == 26


def test_packaged_default_and_version():
    # PATH mirrors Rhoella::Cldr::Data::PATH: the packaged data/ dir.
    assert rhoella_cldr.PATH.endswith("data")
    assert rhoella_cldr.__version__ == "0.1.0"
