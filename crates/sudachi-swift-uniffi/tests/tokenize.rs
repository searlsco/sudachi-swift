//! Dictionary-backed integration tests for the Rust FFI wrapper.
//!
//! These exercise the tokenizer hot paths that the pure unit tests in `lib.rs`
//! cannot reach without a dictionary (`run_full` and
//! `tokenize`, including its error path). They are gated on the core
//! dictionary being present at `dictionaries/system_core.dic` — fetch it with
//! `scripts/fetch-dictionary.sh core`, or point `SUDACHI_DICT_DIR` elsewhere.
//! When the dictionary is absent each test is a no-op, mirroring the Swift
//! suite's `.enabled(if:)` skip so the run is honest rather than red.

use std::path::PathBuf;
use std::sync::Arc;

use sudachi_swift::{
    katakana_to_hiragana, SplitMode, SudachiDictionary, SudachiError, SudachiTokenizer,
};

fn resource_dir() -> String {
    if let Ok(dir) = std::env::var("SUDACHI_DICT_DIR") {
        return dir;
    }
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../dictionaries")
        .canonicalize()
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_else(|_| "../../dictionaries".to_string())
}

fn dict_available() -> bool {
    PathBuf::from(resource_dir())
        .join("system_core.dic")
        .is_file()
}

fn make_tokenizer(mode: SplitMode) -> SudachiTokenizer {
    let dir = resource_dir();
    let dict = SudachiDictionary::new(format!("{dir}/system_core.dic"), vec![], dir)
        .expect("core dictionary should load");
    SudachiTokenizer::new(Arc::new(dict), mode).expect("tokenizer should build")
}

/// Skip (no-op pass) when the core dictionary is not present.
macro_rules! require_dict {
    () => {
        if !dict_available() {
            eprintln!(
                "skipping: core dictionary not present at {}",
                resource_dir()
            );
            return;
        }
    };
}

#[test]
fn loads_and_tokenizes_full_morphemes() {
    require_dict!();
    let tok = make_tokenizer(SplitMode::C);
    let ms = tok.tokenize("今日は良い天気ですね。".to_string()).unwrap();
    assert!(!ms.is_empty());
    let joined: String = ms.iter().map(|m| m.surface.as_str()).collect();
    assert_eq!(joined, "今日は良い天気ですね。");

    // Touch every full-morpheme field so `run_full`'s mapping is fully exercised.
    let m = &ms[0];
    assert!(m.begin <= m.end);
    let _ = (
        &m.reading_form,
        &m.dictionary_form,
        &m.normalized_form,
        &m.part_of_speech,
        &m.synonym_group_ids,
        m.is_oov,
        m.word_id,
    );
    assert_eq!(katakana_to_hiragana("テンキ".to_string()), "てんき");
}

#[test]
fn overlong_input_errors() {
    require_dict!();
    let tok = make_tokenizer(SplitMode::C);
    // > MAX_LENGTH (u16::MAX / 4 * 3 = 49_149 bytes) -> InputTooLong, which
    // classifies as SudachiError::Tokenization.
    let huge = "a".repeat(60_000);

    assert!(matches!(
        tok.tokenize(huge),
        Err(SudachiError::Tokenization { .. })
    ));
    // The tokenizer stays usable after the error.
    assert!(tok.tokenize("今日".to_string()).is_ok());
}
