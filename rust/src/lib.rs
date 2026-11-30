//! rhoella-cldr — the sealed CLDR data package for the rhoella fleet
//! (Rust leg).
//!
//! Pure data: the crate embeds the checksum-sealed JSON artifacts at
//! compile time (`include_bytes!` from the package's data/ directory —
//! in this repository a symlink to the single data/ tree, dereferenced
//! by `cargo package`, so the published crate carries the same bytes)
//! plus exactly one thing of code — a thin, verifying loader. Every
//! read is verified against `data/manifest.json` (the seal: sha256 per
//! artifact + the pinned unicode-org/cldr-json release); a corrupted
//! or stale artifact raises [`CldrDataError::SealMismatch`] naming the
//! artifact instead of silently serving wrong locale data.
//!
//! No business logic: rule evaluation, list composition and locale
//! fallback live in the engine (rhoella-rs). This crate serves
//! verified bytes and parsed artifacts, by exact key.

use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;

/// The sealed manifest, embedded at compile time. It is the trust root:
/// everything else verifies against it.
pub const MANIFEST_BYTES: &[u8] = include_bytes!("../data/manifest.json");

/// The sealed artifacts, embedded at compile time: `(manifest key, bytes)`.
pub const EMBEDDED: &[(&str, &[u8])] = &[
    ("plural-rules.json", include_bytes!("../data/plural-rules.json")),
    ("list-patterns.json", include_bytes!("../data/list-patterns.json")),
    ("calendars/ar.json", include_bytes!("../data/calendars/ar.json")),
    ("calendars/de.json", include_bytes!("../data/calendars/de.json")),
    ("calendars/en.json", include_bytes!("../data/calendars/en.json")),
    ("calendars/es.json", include_bytes!("../data/calendars/es.json")),
    ("calendars/fr.json", include_bytes!("../data/calendars/fr.json")),
    ("calendars/it.json", include_bytes!("../data/calendars/it.json")),
    ("calendars/ja.json", include_bytes!("../data/calendars/ja.json")),
    ("calendars/ko.json", include_bytes!("../data/calendars/ko.json")),
    ("calendars/pt.json", include_bytes!("../data/calendars/pt.json")),
    ("calendars/ru.json", include_bytes!("../data/calendars/ru.json")),
    ("calendars/zh.json", include_bytes!("../data/calendars/zh.json")),
    ("calendars/zh-Hant.json", include_bytes!("../data/calendars/zh-Hant.json")),
    ("rbnf/ar.json", include_bytes!("../data/rbnf/ar.json")),
    ("rbnf/de.json", include_bytes!("../data/rbnf/de.json")),
    ("rbnf/en.json", include_bytes!("../data/rbnf/en.json")),
    ("rbnf/es.json", include_bytes!("../data/rbnf/es.json")),
    ("rbnf/fr.json", include_bytes!("../data/rbnf/fr.json")),
    ("rbnf/it.json", include_bytes!("../data/rbnf/it.json")),
    ("rbnf/ja.json", include_bytes!("../data/rbnf/ja.json")),
    ("rbnf/ko.json", include_bytes!("../data/rbnf/ko.json")),
    ("rbnf/pt.json", include_bytes!("../data/rbnf/pt.json")),
    ("rbnf/ru.json", include_bytes!("../data/rbnf/ru.json")),
    ("rbnf/zh.json", include_bytes!("../data/rbnf/zh.json")),
    ("rbnf/zh-Hant.json", include_bytes!("../data/rbnf/zh-Hant.json")),
];

/// One manifest entry: the artifact's sha256 and byte size.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Seal {
    pub sha256: String,
    pub bytes: usize,
}

/// data/manifest.json — the seal: the release pin, the locale set and the per-artifact seals.
#[derive(Debug, Clone, Deserialize)]
pub struct Manifest {
    pub cldr_release: String,
    pub locales: Vec<String>,
    pub artifacts: BTreeMap<String, Seal>,
}

/// Raised for every way the sealed package can fail to serve: a
/// missing manifest, an artifact outside the manifest, a checksum or
/// byte-size mismatch. The message names the artifact — wrong locale
/// data must fail loudly, never silently serve.
#[derive(Debug)]
pub enum CldrDataError {
    MissingManifest,
    UnknownArtifact(String),
    SealMismatch {
        artifact: String,
        expected: String,
        actual: String,
    },
    SizeMismatch {
        artifact: String,
        expected: usize,
        actual: usize,
    },
    Json(serde_json::Error),
}

impl std::fmt::Display for CldrDataError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::MissingManifest => {
                write!(f, "the sealed package carries no parseable manifest.json")
            }
            Self::UnknownArtifact(name) => {
                write!(f, "artifact {:?} is not in the package manifest", name)
            }
            Self::SealMismatch { artifact, expected, actual } => write!(
                f,
                "checksum mismatch for {:?}: expected {}, got {} — the sealed package was \
                 modified; restore it from the rhoella-cldr release",
                artifact, expected, actual
            ),
            Self::SizeMismatch { artifact, expected, actual } => write!(
                f,
                "byte size mismatch for {:?}: manifest {}, got {}",
                artifact, expected, actual
            ),
            Self::Json(err) => write!(f, "the sealed package carries malformed JSON: {}", err),
        }
    }
}

impl std::error::Error for CldrDataError {}

impl From<serde_json::Error> for CldrDataError {
    fn from(err: serde_json::Error) -> Self {
        Self::Json(err)
    }
}

/// The raw artifact bytes for an exact manifest key, or None when absent.
pub fn artifact_bytes(name: &str) -> Option<&'static [u8]> {
    EMBEDDED.iter().find(|(key, _)| *key == name).map(|(_, bytes)| *bytes)
}

/// The embedded artifact keys.
pub fn artifact_names() -> impl Iterator<Item = &'static str> {
    EMBEDDED.iter().map(|(key, _)| *key)
}

/// The parsed manifest (the seal). The manifest itself is the trust
/// root — its parse is the only unverified read in the package.
pub fn manifest() -> Result<Manifest, CldrDataError> {
    serde_json::from_slice(MANIFEST_BYTES).map_err(Into::into)
}

/// Verify raw bytes against one seal (manifest membership, sha256 and
/// byte size). The pure primitive behind every read — and behind the
/// tamper tests.
pub fn verify_bytes(name: &str, bytes: &[u8], seal: &Seal) -> Result<(), CldrDataError> {
    if bytes.len() != seal.bytes {
        return Err(CldrDataError::SizeMismatch {
            artifact: name.to_string(),
            expected: seal.bytes,
            actual: bytes.len(),
        });
    }
    let actual = hex(&Sha256::digest(bytes));
    if actual != seal.sha256 {
        return Err(CldrDataError::SealMismatch {
            artifact: name.to_string(),
            expected: seal.sha256.clone(),
            actual,
        });
    }
    Ok(())
}

/// The parsed artifact for an exact manifest key, seal-verified.
pub fn load(name: &str) -> Result<serde_json::Value, CldrDataError> {
    let seal = manifest()?.artifacts.get(name).cloned();
    let Some(seal) = seal else {
        return Err(CldrDataError::UnknownArtifact(name.to_string()));
    };
    let bytes = artifact_bytes(name).ok_or_else(|| CldrDataError::UnknownArtifact(name.to_string()))?;
    verify_bytes(name, bytes, &seal)?;
    Ok(serde_json::from_slice(bytes)?)
}

/// Verify every artifact in the seal AND the inventory (the embedded
/// set matches the manifest exactly); returns the artifact count.
pub fn verify() -> Result<usize, CldrDataError> {
    let seal = manifest()?;
    for (name, entry) in &seal.artifacts {
        let bytes = artifact_bytes(name)
            .ok_or_else(|| CldrDataError::UnknownArtifact(name.clone()))?;
        verify_bytes(name, bytes, entry)?;
    }
    let embedded: BTreeMap<&str, usize> =
        EMBEDDED.iter().map(|(name, bytes)| (*name, bytes.len())).collect();
    let sealed: BTreeMap<&str, usize> = seal
        .artifacts
        .iter()
        .map(|(name, entry)| (name.as_str(), entry.bytes))
        .collect();
    if embedded != sealed {
        return Err(CldrDataError::UnknownArtifact(format!(
            "the inventory diverges from the manifest: embedded {:?}, sealed {:?}",
            embedded.keys().collect::<Vec<_>>(),
            sealed.keys().collect::<Vec<_>>()
        )));
    }
    Ok(seal.artifacts.len())
}

/// The locale set the package carries.
pub fn locales() -> Result<Vec<String>, CldrDataError> {
    Ok(manifest()?.locales)
}

fn calendar_name(locale: &str) -> String {
    format!("calendars/{}.json", locale)
}

/// The gregorian calendar artifact for a locale (exact key), or None when absent.
pub fn calendar(locale: &str) -> Result<Option<serde_json::Value>, CldrDataError> {
    let name = calendar_name(locale);
    if manifest()?.artifacts.contains_key(&name) {
        Ok(Some(load(&name)?))
    } else {
        Ok(None)
    }
}

fn rbnf_name(locale: &str) -> String {
    format!("rbnf/{}.json", locale)
}

/// The RBNF artifact for a locale (exact key: roles + rule groups), or None when absent.
pub fn rbnf(locale: &str) -> Result<Option<serde_json::Value>, CldrDataError> {
    let name = rbnf_name(locale);
    if manifest()?.artifacts.contains_key(&name) {
        Ok(Some(load(&name)?))
    } else {
        Ok(None)
    }
}

/// The whole plural-rules artifact (per-locale cardinal + ordinal rule strings, CLDR evaluation order).
pub fn plural_rules() -> Result<serde_json::Value, CldrDataError> {
    load("plural-rules.json")
}

/// The whole list-patterns artifact (per-locale listPattern standard/or/unit types).
pub fn list_patterns() -> Result<serde_json::Value, CldrDataError> {
    load("list-patterns.json")
}

fn hex(digest: &[u8]) -> String {
    let mut out = String::with_capacity(digest.len() * 2);
    for byte in digest {
        out.push_str(&format!("{:02x}", byte));
    }
    out
}
