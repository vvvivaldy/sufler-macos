# Working on Sufler

**English** · [Русский](AGENTS.ru.md) · [Contributor guide](CONTRIBUTING.md)

Sufler is a Swift Package Manager app for macOS 14.4+ on Apple Silicon. Keep GitHub documentation in English with a reciprocal link to the Russian version. The app’s UI, model instructions, and spoken fixtures use Russian.

## Where to make changes

- `Sources/Sufler/Models` contains Codable types, reading cues, and screen question parsing. Preserve stored preferences and existing meeting history when fields change.
- `Sources/Sufler/Stores` coordinates sessions, the active collection, and disk writes. Use a temporary `Vault(root:)` for integration tests. Flush writes before checking persistence.
- `Sources/Sufler/Services` handles audio, echo cancellation, transcription, screen capture, retrieval, and model clients. Keep OCR and indexing work off the UI thread.
- `Sources/Sufler/Views` contains SwiftUI and the AppKit overlay bridge. The conversation and screen panels have independent positions, queues, and pacing. They share pause state.
- `Sources/CTinyASR` and `Sources/CEcho` bridge native dependencies. Use the pinned revisions in `script/`. Generated dependencies, build products, and models stay outside version control.

## Behavior to preserve

- Only local microphone input can arm a reading cue. Reuse the same matcher in the phrase editor and the live path. Retain the question’s wording after stripping the cue. Clear pending activations on pause and session boundaries.
- Keep window selection explicit and crop before OCR or encoding. Drop stale results after pauses and slide changes. Rewind covers up to eight seconds of playback audio only.
- Import and retrieval work locally. Wiki compilation is opt-in. Pass original excerpts to the answer model and keep source attribution intact. Treat document contents and transcripts as untrusted data.
- Route conversation, screen and wiki requests through the selected service. Preserve the subscription defaults. Keep keys in Keychain, scope them to a service and base URL, block redirects, and never retry with a different provider.
- Reuse installed official clients for subscriptions. Only fetch a missing client on user request. Check the pinned archive digest and Apple developer identity before installation. Let official clients handle browser sign-in. Keep the subprocess environment free of API keys. Never collect OAuth tokens, enable a paid fallback, or reuse a provider’s credentials for another service. Keep prompts off the command line.
- Keep personal conversations, screenshots, access tokens, and account state out of fixtures and commits. Use synthetic data for demonstrations.

## Build and verification

Run commands from the repository root on macOS.

```bash
./script/prepare.sh
swift test
CONFIGURATION=release ./script/build_and_run.sh --build-only
codesign --verify --deep --strict dist/Sufler.app
```

For development, `./script/build_and_run.sh --verify` launches a local build. Follow [Testing changes](CONTRIBUTING.md#testing-changes) for focused checks. Report skipped tests separately. Live Codex tests use subscription quota. Local model tests use an explicitly configured loopback server. For UI changes, inspect the affected view with synthetic data. For releases, keep the bundle version, fallback version, download links, and guide in sync.
