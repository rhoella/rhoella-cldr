//! The seal tests for the Rust leg: verification passes against the
//! embedded artifacts, tampered bytes raise the named error, and the
//! inventory matches the manifest.

use rhoella_cldr::{
    artifact_bytes, artifact_names, calendar, list_patterns, load, locales, manifest,
    number_symbols, parse_manifest, plural_rules, rbnf, verify, verify_artifact, verify_bytes,
    CldrDataError, MANIFEST_BYTES,
};

#[test]
fn seal_verification_passes() {
    let seal = manifest().expect("the manifest parses");
    assert_eq!(seal.cldr_release, "49.1.0");
    assert_eq!(seal.locales.len(), 96);
    assert!(seal.locales.contains(&"en".to_string()));
    assert!(seal.locales.contains(&"zh-Hant".to_string()));
    // The plurimath migration set (rhoella-cldr#1) is baked.
    for locale in ["sr-Cyrl-ME", "en-001", "en-IN", "en-US", "es-419", "pt-PT", "fr-CH"] {
        assert!(
            seal.locales.contains(&locale.to_string()),
            "consumer locale {} not baked",
            locale
        );
    }
    let count = verify().expect("every artifact verifies");
    assert_eq!(count, seal.artifacts.len());
    assert!(count >= 255);
    assert_eq!(locales().expect("locales").len(), 96);
}

#[test]
fn inventory_matches_the_manifest_exactly() {
    let seal = manifest().expect("the manifest parses");
    let mut embedded: Vec<&str> = artifact_names().collect();
    embedded.sort_unstable();
    let mut sealed: Vec<&String> = seal.artifacts.keys().collect();
    sealed.sort_unstable();
    assert_eq!(embedded.len(), sealed.len());
    for (key, name) in embedded.iter().zip(sealed.iter()) {
        assert_eq!(key, *name);
        assert!(artifact_bytes(key).is_some(), "{} embedded", key);
    }
    // Every baked locale carries its calendar artifact; rbnf is
    // optional per locale (CLDR 49 has no RBNF for bo, eu, gl, nb,
    // xh, zu — SPELLOUT fails loudly there).
    for locale in &seal.locales {
        assert!(
            seal.artifacts.contains_key(&format!("calendars/{}.json", locale)),
            "no calendar for {}",
            locale
        );
    }
}

#[test]
fn exact_key_accessors_serve_verified_artifacts() {
    let en = calendar("en").expect("verified").expect("present");
    assert_eq!(en["gregorian"]["months"]["format"]["wide"]["1"], "January");
    assert_eq!(en["buddhist"]["months"]["format"]["wide"]["1"], "January");
    assert_eq!(en["hebrew"]["months"]["format"]["wide"]["1"], "Tishri");
    assert_eq!(en["japanese"]["eras"]["abbreviated"]["236"], "Reiwa");
    let en = rbnf("en").expect("verified").expect("present");
    assert_eq!(en["roles"]["cardinal"], "SpelloutRules/spellout-cardinal");
    let rules = plural_rules().expect("verified");
    assert_eq!(rules["cardinal"]["en"]["one"], "i = 1 and v = 0");
    let lists = list_patterns().expect("verified");
    assert_eq!(lists["locales"]["en"]["types"]["standard"]["end"], "{0}, and {1}");
    let ja = load("calendars/ja.json").expect("verified");
    assert_eq!(ja["locale"], "ja");
}

#[test]
fn number_symbols_accessor_serves_the_sealed_symbol_set() {
    let symbols = number_symbols().expect("verified");
    let locales = symbols["locales"].as_object().expect("per-locale records");
    assert_eq!(locales.len(), 96);
    assert_eq!(symbols["locales"]["en"]["symbols"]["decimal"], ".");
    assert_eq!(symbols["locales"]["en"]["symbols"]["group"], ",");
    assert_eq!(symbols["locales"]["en"]["minimum_grouping_digits"], "1");
    assert_eq!(symbols["locales"]["en"]["decimal_pattern"], "#,##0.###");
    // de: comma decimal, dot group; de-CH: ASCII apostrophe group (the CLDR 49 value).
    assert_eq!(symbols["locales"]["de"]["symbols"]["decimal"], ",");
    assert_eq!(symbols["locales"]["de-CH"]["symbols"]["group"], "'");
    // en-US is baked from its parent (CLDR's en IS US English).
    assert_eq!(symbols["locales"]["en-US"]["symbols"]["decimal"], ".");
    assert_eq!(symbols["locales"]["en-US"]["inherited_from"], "en");
}

#[test]
fn artifact_outside_the_manifest_raises_the_named_error() {
    let err = load("calendars/xx.json").expect_err("unknown artifact");
    assert!(
        matches!(err, CldrDataError::UnknownArtifact(ref name) if name == "calendars/xx.json"),
        "unexpected error: {:?}",
        err
    );
    assert!(calendar("xx").expect("verified").is_none());
    assert!(rbnf("xx").expect("verified").is_none());
}

#[test]
fn tampered_bytes_raise_the_named_checksum_error() {
    let seal = manifest().expect("the manifest parses");
    let entry = seal.artifacts.get("calendars/en.json").expect("sealed");
    let mut bytes = artifact_bytes("calendars/en.json").expect("embedded").to_vec();
    bytes[20] ^= 0x01; // flip one bit: same length, different seal
    match verify_bytes("calendars/en.json", &bytes, entry) {
        Err(CldrDataError::SealMismatch { artifact, expected, actual }) => {
            assert_eq!(artifact, "calendars/en.json");
            assert_eq!(expected, entry.sha256);
            assert_ne!(actual, entry.sha256);
        }
        other => panic!("expected SealMismatch, got {:?}", other.map(|_| ())),
    }
    // The untouched bytes still verify.
    let original = artifact_bytes("calendars/en.json").expect("embedded");
    verify_bytes("calendars/en.json", original, entry).expect("untouched bytes verify");
}

#[test]
fn truncated_bytes_raise_the_named_size_error() {
    let seal = manifest().expect("the manifest parses");
    let entry = seal.artifacts.get("plural-rules.json").expect("sealed");
    let bytes = &artifact_bytes("plural-rules.json").expect("embedded")[..10];
    match verify_bytes("plural-rules.json", bytes, entry) {
        Err(CldrDataError::SizeMismatch { artifact, expected, actual }) => {
            assert_eq!(artifact, "plural-rules.json");
            assert_eq!(expected, entry.bytes);
            assert_eq!(actual, 10);
        }
        other => panic!("expected SizeMismatch, got {:?}", other.map(|_| ())),
    }
}

#[test]
fn fetched_manifest_and_artifacts_verify_in_memory() {
    // The on-demand HTTP seam (rhoella/rhoella-cldr#169): a host fetches
    // manifest.json + only the artifacts a locale needs, then verifies
    // each one against the manifest seal before parsing it.
    let fetched = parse_manifest(MANIFEST_BYTES).expect("the embedded manifest parses");
    let entry = fetched.artifacts.get("calendars/en.json").expect("sealed").clone();
    let bytes = artifact_bytes("calendars/en.json").expect("embedded");

    let parsed = verify_artifact(&fetched, "calendars/en.json", bytes).expect("verified");
    assert_eq!(parsed["locale"], "en");
    assert_eq!(parsed["gregorian"]["months"]["format"]["wide"]["1"], "January");

    // Tampered bytes refuse loudly (the checksum names the artifact).
    let mut tampered = bytes.to_vec();
    tampered[20] ^= 0x01;
    match verify_artifact(&fetched, "calendars/en.json", &tampered) {
        Err(CldrDataError::SealMismatch { artifact, expected, actual }) => {
            assert_eq!(artifact, "calendars/en.json");
            assert_eq!(expected, entry.sha256);
            assert_ne!(actual, entry.sha256);
        }
        other => panic!("expected SealMismatch, got {:?}", other.map(|_| ())),
    }

    // Truncated bytes fail the byte-size seal.
    match verify_artifact(&fetched, "calendars/en.json", &bytes[..10]) {
        Err(CldrDataError::SizeMismatch { artifact, expected, actual }) => {
            assert_eq!(artifact, "calendars/en.json");
            assert_eq!(expected, entry.bytes);
            assert_eq!(actual, 10);
        }
        other => panic!("expected SizeMismatch, got {:?}", other.map(|_| ())),
    }

    // A key outside the manifest is refused before parsing.
    let err = verify_artifact(&fetched, "calendars/xx.json", b"{}").expect_err("unknown artifact");
    assert!(matches!(err, CldrDataError::UnknownArtifact(ref name) if name == "calendars/xx.json"));

    // A subset package manifest — the same four keys tools/subset_package.rb
    // writes (cldr_release, locales, artifacts, baked) — parses and seals.
    let subset = format!(
        r#"{{"cldr_release":"{}","locales":["en"],"artifacts":{{"calendars/en.json":{{"sha256":"{}","bytes":{}}}}},"baked":{{}}}}"#,
        fetched.cldr_release, entry.sha256, entry.bytes
    );
    let subset_manifest = parse_manifest(subset.as_bytes()).expect("a subset manifest parses");
    assert_eq!(subset_manifest.locales, vec!["en".to_string()]);
    assert_eq!(subset_manifest.artifacts.len(), 1);
    let parsed = verify_artifact(&subset_manifest, "calendars/en.json", bytes).expect("verified");
    assert_eq!(parsed["locale"], "en");
    // The subset manifest does not seal a locale it excludes.
    let err = verify_artifact(&subset_manifest, "calendars/ja.json", bytes).expect_err("not sealed");
    assert!(matches!(err, CldrDataError::UnknownArtifact(ref name) if name == "calendars/ja.json"));

    // A manifest that is not JSON is a Json error, not a panic.
    let err = parse_manifest(b"{not json").expect_err("malformed manifest");
    assert!(matches!(err, CldrDataError::Json(_)));
}
