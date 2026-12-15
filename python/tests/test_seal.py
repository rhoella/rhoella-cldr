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
    number_symbols,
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
    assert verify(data_dir) == len(seal["artifacts"])
    assert len(locales(data_dir)) == 96
    assert "en" in locales(data_dir) and "zh-Hant" in locales(data_dir)
    # The plurimath migration set (rhoella-cldr#1) is baked.
    for locale in ["sr-Cyrl-ME", "en-001", "en-IN", "en-US", "es-419", "pt-PT", "fr-CH"]:
        assert locale in locales(data_dir), f"consumer locale {locale} not baked"


def test_disk_inventory_matches_the_manifest(data_dir):
    seal = manifest(data_dir)
    on_disk = sorted(
        str(p.relative_to(data_dir)) for p in Path(data_dir).rglob("*.json") if str(p.relative_to(data_dir)) != "manifest.json"
    )
    assert on_disk == sorted(seal["artifacts"])
    for locale in seal["locales"]:
        assert f"calendars/{locale}.json" in seal["artifacts"]
        # rbnf is optional per locale (CLDR 49 lacks it for bo, eu,
        # gl, nb, xh, zu — SPELLOUT fails loudly there).



def test_exact_key_accessors_serve_verified_artifacts(data_dir):
    assert calendar("en", data_dir)["gregorian"]["months"]["format"]["wide"]["1"] == "January"
    assert calendar("en", data_dir)["buddhist"]["months"]["format"]["wide"]["1"] == "January"
    assert calendar("en", data_dir)["hebrew"]["months"]["format"]["wide"]["1"] == "Tishri"
    assert calendar("en", data_dir)["japanese"]["eras"]["abbreviated"]["236"] == "Reiwa"
    assert rbnf("en", data_dir)["roles"]["cardinal"] == "SpelloutRules/spellout-cardinal"
    assert plural_rules(data_dir)["cardinal"]["en"]["one"] == "i = 1 and v = 0"
    assert list_patterns(data_dir)["locales"]["en"]["types"]["standard"]["end"] == "{0}, and {1}"
    assert load_artifact("calendars/ja.json", data_dir)["locale"] == "ja"


def test_number_symbols_accessor_serves_the_sealed_symbol_set(data_dir):
    symbols = number_symbols(data_dir)["locales"]
    assert symbols["en"]["symbols"]["decimal"] == "."
    assert symbols["en"]["symbols"]["group"] == ","
    assert symbols["en"]["minimum_grouping_digits"] == "1"
    assert symbols["en"]["decimal_pattern"] == "#,##0.###"
    # de: comma decimal, dot group; de-CH: ASCII apostrophe group (the CLDR 49 value).
    assert symbols["de"]["symbols"]["decimal"] == ","
    assert symbols["de-CH"]["symbols"]["group"] == "'"
    # en-US is baked from its parent (CLDR's en IS US English).
    assert symbols["en-US"]["symbols"]["decimal"] == "."
    assert symbols["en-US"]["inherited_from"] == "en"
    # One record per baked locale.
    assert len(symbols) == 96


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
        assert verify(data_dir) == len(manifest(data_dir)["artifacts"])
    finally:
        shutil.rmtree(scratch)


def test_directory_without_a_manifest_is_broken_loudly(tmp_path):
    with pytest.raises(CldrDataError, match=r"carries no manifest\.json"):
        manifest(str(tmp_path))


def test_environment_override_resolves(data_dir, monkeypatch):
    monkeypatch.setenv("RHOELLA_CLDR_DATA", data_dir)
    assert rhoella_cldr._resolve(None) == data_dir
    assert verify() == len(manifest(data_dir)["artifacts"])


def test_packaged_default_and_version():
    # PATH mirrors Rhoella::Cldr::Data::PATH: the packaged data/ dir.
    assert rhoella_cldr.PATH.endswith("data")
    assert rhoella_cldr.__version__ == "0.2.1"
