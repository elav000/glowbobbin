# AGENTS.md

Instructions for coding agents working in GlowBobbin. Keep this file short and
operational. Put system design in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md),
repeatable QA commands in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md), and
subsystem caveats in the focused notes below. User-facing behavior and controls
belong in [README.md](README.md).

## Before changing code

- Read the relevant documentation and source. Do not infer classic sprite
  coordinates: use Webamp's `packages/webamp/js/skinSprites.ts` as the reference.
- Check the current worktree before editing. Preserve unrelated user changes.
- The repo is `elav000/glowbobbin`; the product is GlowBobbin; bundle ID is
  `io.github.elav000.glowbobbin`. The backlog is in GitHub issues (`gh`). Reference
  `Closes #N` only for a commit that actually closes that issue. Credit actual
  contributors only; do not add a Copilot co-author trailer to Codex work.
- Keep new UI functional in both the procedural default skin and real `.wsz`
  skins. For nontrivial scope questions, use the user's stated intent and ask
  only when a choice materially changes the result.

## Implementation rules

- Never block the audio render thread. Move slow file and network work away
  from it; visualizer writes may drop frames rather than wait on a lock.
- Keep Jellyfin tokens in Keychain. Queue and playlist references use stable
  source/item IDs, not stream URLs or credentials. Playing and dragging remote
  tracks must not import them into the local Library; only explicit Add does.
- Preserve unavailable network-root rows during Library scans. Migrate SQLite
  additively and backfill newly indexed metadata. The current schema is v7.
- Make AppKit behavior testable through small protocols or pure geometry/model
  helpers. Inject `UserDefaults` into persistence tests. SwiftPM deliberately
  uses Swift language mode v5; avoid broad actor annotations for isolated
  closure warnings.
- When adding a classic sprite, update `WinampSprites`, `SpriteID`, `WSZSkin`,
  `DefaultSkin`, and `Layout` together. Preserve logical Winamp coordinates in
  double-size mode through `SkinWindow.setLogicalSize`.

## Verification

- Use `rg` for repo searches. Build with `swift build`; run focused tests for
  behavior changes. Run `./bundle.sh release` for app-bundle checks.
- For UI changes, render and inspect both the default and a local `.wsz`
  skin, including controls adjacent to the change. Force the procedural skin with
  `GLOWBOBBIN_SKIN=/tmp/no-such-glowbobbin-skin.wsz` if a saved skin would override it.
- For Jellyfin or Keychain QA, use the signed app bundle, not the bare SwiftPM
  executable. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for render,
  capture, probe, and signing instructions.
- Use temporary output paths for render checks. Use the built-in skin and
  sample tracks for public screenshots.

## Reference notes

- [Architecture](docs/ARCHITECTURE.md): component boundaries and data flow.
- [Development and visual QA](docs/DEVELOPMENT.md): preview hooks, test assets,
  signing, and local machine gotchas.
- [Skin, windows, and audio](docs/SKIN_AND_AUDIO_NOTES.md): sprite, EQ, cursor,
  playlist, scaling, and realtime audio constraints.
- [Library and Jellyfin](docs/LIBRARY_AND_JELLYFIN_NOTES.md): indexing,
  artwork, remote catalog, streaming, and AppKit gallery constraints.

Update the relevant document after a session when a new hook or durable gotcha
is discovered. Remove superseded guidance rather than accumulating history.
