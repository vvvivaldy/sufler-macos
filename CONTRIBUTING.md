# Contributing to Sufler

**English** · [Русский](CONTRIBUTING.ru.md) · [Home](README.md)

## Before you start

Use the [source build instructions](README.md#build-from-source) on an Apple Silicon Mac. The [porting guide](Docs/porting.md) maps the platform-specific pieces for contributors targeting Windows.

When reporting a problem, include the app version, macOS version, relevant settings, and a minimal example of the expected and actual behavior. Use invented dialogue and documents. Remove private names, meeting URLs, account details, and tokens from logs and screenshots.

For a pull request, describe the change, how you tested it, and any checks you could not run. Keep English and Russian documentation in sync. The app’s labels, voice examples, and language-specific tests use Russian.

## Testing changes

Run `swift test` after `./script/prepare.sh`. The default suite makes no model requests. Opt-in tests are skipped unless you set their environment variables. Keep live tests separate from routine offline work.

| Check | How to run |
| --- | --- |
| Voice commands and pause behavior | `swift test --filter 'ReadingCueTests|PauseTests|ScreenLogicTests'` |
| Restricted child process access to temporary files | `SUFLER_SANDBOX_TEST=1 swift test --filter PermissionTests` |
| SwiftUI snapshots | `SUFLER_SNAPSHOTS=1 swift test --filter 'LayoutTests|WikiViewTests|ReadingCueTests|ProviderViewTests'`. Use a graphical session. Temporary windows may appear. Images go to `.build/`. |
| Capture and OCR | `SUFLER_STREAM_TEST=1 swift test --filter 'ScreenStreamTests|LiveBoardTests'`. Uses test windows in the current process. Covers typing, moving tiles, lists, corrections, disappearance, and pause. |
| Wiki quality and local speed | Follow the [two benchmark steps](README.md#wiki-benchmark) in order. The first uses quota. The second runs offline. |

### Synthetic speech

On macOS with the Russian Milena voice installed, generate the following audio files from the repository root. The command at the end tests two-channel transcription, echo cancellation, overlapping speech, follow-ups, the reading cue, negative examples, and rewind. The files stay in the ignored build directory.

```bash
mkdir -p .build/voices
say -v Milena -o .build/voices/user.aiff 'Я уже отправил коллегам план обучения. Мы можем начать в понедельник.'
say -v Milena -o .build/voices/sample.aiff 'Подскажите, сколько времени занимает внедрение системы и что входит в стоимость?'
say -v Milena -o .build/voices/remote.aiff 'Тест звука. Сколько времени займёт подключение команды?'
say -v Milena -r 195 -o .build/voices/local.aiff 'Я отправил договор в пятницу.'
say -v Milena -o .build/voices/request.aiff 'Прям по порядку назовите.'
say -v Milena -o .build/voices/correction.aiff 'А по порядку, и вы пропустили какую-то.'
say -v Milena -r 165 -o .build/voices/read.aiff 'Так, вопрос. В чём заключается категорический императив Канта?'
say -v Milena -r 175 -o .build/voices/recover.aiff 'Сколько дней займёт внедрение нашей системы?'
say -v Milena -r 170 -o .build/voices/paused.aiff 'Кто сегодня хочет выпить кофе?'
say -v Milena -r 165 -o .build/voices/ending.aiff 'Как называется столица Италии?'
say -v Milena -o .build/voices/intro.aiff 'Так, я зачитываю вопрос. Как называется столица Италии?'
say -v Milena -o .build/voices/preface.aiff 'Что ж, зачитываю вопрос. Как называется столица Италии?'
say -v Milena -o .build/voices/insert.aiff 'Зачитываю наш вопрос. Как называется столица Италии?'
say -v Milena -o .build/voices/custom.aiff 'Ну, я читаю наше задание. Как называется столица Италии?'
say -v Milena -o .build/voices/negative.aiff 'Я не зачитываю вопрос, я только его обсуждаю.'
SUFLER_TRIGGER_DIR="$PWD/.build/voices" SUFLER_SPEECH_FIXTURE="$PWD/.build/voices/ending.aiff" SUFLER_CUE_DIR="$PWD/.build/voices" SUFLER_SAMPLE_DIR="$PWD/.build/voices" SUFLER_ECHO_DIR="$PWD/.build/voices" SUFLER_FOLLOWUP_AUDIO="$PWD/.build/voices" swift test
```

Set `SUFLER_REALTIME=1` alongside the fixture variables to feed audio at conversation speed. To test custom triggers alone, run `SUFLER_TRIGGER_DIR="$PWD/.build/voices" swift test --filter ReadingCueTests.testSpokenCues`.

### Model providers

`swift test --filter PlanTests` uses temporary signed-out fixtures. It covers framed Copilot messages, both streaming JSON formats, source routing, account checks, interruption, limits and profile persistence. It uses Xcode’s `/usr/bin/python3` and no real credentials.

For an optional signed-out smoke test, place unmodified `agy`, `copilot` and `claude` binaries and an empty `home/` in a temporary directory outside Documents, Desktop and Downloads. Set `SUFLER_UNSIGNED_CLI_DIR` to that directory. The test only checks sign-in failure. Record real authenticated checks separately and never commit client state, logs or credentials.

The default `BrowserLoginTests` simulate client responses, cancellation and retention of the selected service. Run `SUFLER_FETCH_TEST=1 swift test --filter BrowserLoginTests.testPinnedDownloads` to download all five signed packages into a temporary directory (about 770 MB). To test signature verification and startup separately, point `SUFLER_INSTALL_FIXTURES` at a directory containing the pinned archives from `SubscriptionClient.release`, named `codex.tar.gz`, `agy.tar.gz`, `copilot-cli.tar.gz`, `claude.tar.gz` and `ollama.tar.gz`. That test stops before opening a browser. `SUFLER_LIVE_SWITCH=1` requires an existing ChatGPT login and sends one synthetic question.

`swift test --filter ProviderTests` checks request and stream formats without network access. To try real generation, start a local chat model that understands Russian. Replace the ID with the name returned by your server. Only 127.0.0.1 endpoints without credentials are allowed in these tests.

```bash
SUFLER_LOCAL_API=http://127.0.0.1:11434/v1 SUFLER_LOCAL_MODEL=qwen3:4b-instruct swift test --filter ProviderLiveTests.testLocal
```

With the same two variables, set `SUFLER_STREAM_TEST=1` and `SUFLER_SAMPLE_DIR="$PWD/.build/voices"` to run `swift test --filter 'SoundTests.testSimulatedCall|ScreenStreamTests.testNativeStream'` using the fixtures above. A llama.cpp server supporting both Messages and Chat Completions also accepts `SUFLER_LLAMA_FORMATS=1` for the local wire-format check. This exercises the clients without contacting the vendors. To test synthetic key storage and deletion in an isolated Keychain service, run `SUFLER_KEYCHAIN_TEST=1 swift test --filter ProviderLiveTests.testKeychainLifecycle`.

`SUFLER_REDIRECT_TEST=1` exercises a temporary loopback HTTP redirect using a dummy key. `SUFLER_CATALOG_TEST=1` reads the public OpenRouter catalog without credentials. Both are part of `ProviderLiveTests`.

### Live model checks

The following flags use your ChatGPT quota. Use synthetic data only.

- `./script/benchmark-voice.sh` sends nine synthetic Russian questions in a temporary session using the Milena voice, the current ChatGPT subscription, and Fast. It checks each answer and measures time from the last sample above 0.01 amplitude to the first non-excerpt answer text. This excludes panel rendering and pacing. Run on an idle Mac after `./script/prepare.sh`.
- `SUFLER_LIVE_TEST=1` enables subscription checks. `SUFLER_LIVE_SWITCH=1 swift test --filter ProviderLiveTests.testSwitchBackToSubscription` requests one answer after switching back to ChatGPT.
- `SUFLER_LIVE_FOLLOWUP=1 swift test --filter FollowUpTests.testLiveFollowUp` checks two follow-ups, a neutral statement, and a topic change in up to four requests. Set `SUFLER_TEST_MODEL` to choose a model.
- `SUFLER_LIVE_STREAM=1` enables live slide answers. Combine it with `SUFLER_STREAM_TEST=1` for the stream tests. Provide `SUFLER_SPEECH_FIXTURE` to include a recorded synthetic question.
- `SUFLER_LIVE_CHART=1` checks a chart and `SUFLER_LIVE_CUES=1` checks reading, rewind, and topic changes. Combine the latter with `SUFLER_TRIGGER_DIR` to check a real answer after a custom voice trigger.

## Publishing a stable update

Increment both version strings in `Resources/Info.plist` (the numeric build must strictly increase) and the fallback in `Types.swift`. Run the app tests, build the release, then place the verified `Sufler-X.Y.Z.dmg` and its SHA-256 file in a clean release directory. Use the [Sparkle 2.11.1 release tools](https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-2.11.1.tar.xz). Verify the tarball's SHA-256 against `d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98` before extracting it.

```bash
export SPARKLE_TOOLS="/absolute/path/to/Sparkle-2.11.1/bin"
./script/sign-update.sh /absolute/path/to/release-directory
```

The script mounts the DMG read-only, checks the app signature and bundled metadata, and signs the image and feed using the existing Sufler update key in the release Mac’s Keychain. Keep a secure backup of that key outside the repo. Do not generate a replacement for an existing channel. A fork needs its own key, bundle ID and release URLs before distribution.

Publish `appcast.xml`, the unmodified DMG and its SHA-256 file **together** in the latest stable GitHub release. Check that `https://github.com/vvvivaldy/sufler-macos/releases/latest/download/appcast.xml` matches the signed file byte for byte. Run a manual check and confirm that the current version reports no updates. Never edit a signed asset in place.
