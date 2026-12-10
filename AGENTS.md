# AGENTS.md

Commands are in the README's Development section. Rules that are easy to break:

- This repository is public. Commits, comments, changelog and release notes
  never name a private app, repository, bundle id or local path; say "a
  consumer app".
- LTO stays off in `[profile.release]`: it embeds LLVM bitcode that Xcode's
  previews JIT cannot parse. `script/build-ios.sh` fails on any `__LLVM`
  segment.
- The framework slices are dynamic, never static archives: the previews JIT
  cannot load symbols out of archive members.
- Add or change a platform in the `SLICES` table of `script/build-ios.sh`,
  in `rust-toolchain.toml` for a stable target, and in both `Package.swift`
  manifests.
- `swift test` cannot load the dynamic framework without the
  `PackageFrameworks` symlink; run Swift tests through `script/test_fast`
  (`script/check` is lint and the Rust suite; `script/test` is everything).
- Never edit `swift/Sudachi/Sources/Sudachi/Sudachi.swift` by hand;
  `script/build-ios.sh` regenerates it.
- Releases come only from the Release workflow, which rewrites the root
  `Package.swift` url and checksum. Consumer apps pin an exact version, so
  bump their pins after a release.
- sudachi.rs is pinned by `rev` in `crates/sudachi-swift-uniffi/Cargo.toml`.
  When bumping it, refresh `char.def` and `unk.def` beside
  `default_config.json` from the same upstream commit.
