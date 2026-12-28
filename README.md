# Sufler for macOS

**English** · [Русский](README.ru.md) · [Website and demo](https://sufler-mac.vercel.app/)

[Download v2.6.0 for Apple Silicon](https://github.com/vvvivaldy/sufler-macos/releases/download/v2.6.0/Sufler-2.6.0.dmg) · [Release notes](https://github.com/vvvivaldy/sufler-macos/releases/tag/v2.6.0) · [Install](#install) · [Choose a model service](#choose-a-model-service) · [Materials and LLM Wiki](#materials-and-llm-wiki) · [Build from source](#build-from-source)

Sufler (Суфлёр) is a live AI teleprompter for Russian-language calls. It listens to system audio, follows questions in a window you select, and streams suggested answers into two floating panels. It runs on your Mac without joining the meeting as a participant.

**The app interface, voice commands, and answers are in Russian.** This guide keeps the Russian button labels so you can find them on screen.

![Screen panel with the first of three questions selected, a pause button, and answers about revenue and profit](Docs/screen-answers.png)

Speech recognition, OCR, and document search run on your Mac. Use your ChatGPT subscription through [Codex App Server](https://learn.chatgpt.com/docs/app-server), connect another subscription or API, or run a local model. Before a call, get the participants’ consent and check [what Sufler sends and stores](#privacy-and-storage). Share a single application window if you present. Sharing your whole display can reveal the panels.

## Install

You need a Mac with Apple Silicon and macOS 14.4 or later. The speech model ships with Sufler. Choose one service for generating answers. For offline use, install and start a local model separately.

1. Download the [disk image](https://github.com/vvvivaldy/sufler-macos/releases/download/v2.6.0/Sufler-2.6.0.dmg) and its [SHA-256 checksum](https://github.com/vvvivaldy/sufler-macos/releases/download/v2.6.0/Sufler-2.6.0.dmg.sha256). To verify the download, run `shasum -a 256 -c Sufler-2.6.0.dmg.sha256` in the folder containing both files.
2. Quit the old version, open the DMG, and drag **Sufler.app** to **Applications**. Launch the copy in Applications, then eject the disk image. Replacing the app preserves collections, settings, and history.
3. In **Разрешения Суфлёра** (Permissions), allow system audio and the microphone if enabled. Wait for the checks, then click **Готово** (Done). This step generates no answers. You can finish setup without Codex.
4. Open **Подключение** (Connection) and [choose a model service](#choose-a-model-service). An existing ChatGPT setup stays selected after the upgrade.

> The distributed app is ad hoc signed and has no Apple notarization. If macOS blocks it, [build from source](#build-from-source) on your Mac. Leave Gatekeeper enabled.

The permission check runs once per build. Repeat it under **Подключение → Разрешения**. If audio is unavailable, check **System Settings → Privacy & Security → Microphone** and **Screen & System Audio Recording**. Restart the app if macOS asks. Full Disk Access is unnecessary. Imported text is stored locally, so you can revoke access to removable volumes in [Files & Folders](https://support.apple.com/guide/mac-help/control-access-to-files-and-folders-on-mac-mchld5a35146/mac).

### Update Sufler

From version 2.6.0, end the session and click **Проверить обновления** (Check for updates) at the bottom of the sidebar or in the **Суфлёр** application menu. Click **Установить обновление**, then **Установить и перезапустить**. The updater contacts GitHub only when you request a check, verifies the signed feed and disk image, and offers the latest compatible stable release. You can close the dialog without installing.

To upgrade from 2.5.1 or earlier, replace the app in Applications once using the DMG above. Keep your existing settings and account. macOS may ask you to confirm permissions after a build changes.

## Choose a model service

Open **Подключение → Сменить сервис** before the call. One selection handles conversation, screen questions, rehearsal, and optional wiki compilation. Finish any active session or wiki job before switching.

| Option | How to connect | Usage |
| --- | --- | --- |
| ChatGPT · подписка (default) | Click **Войти через ChatGPT** during setup or under **Подключение**. If ChatGPT is connected, you are ready. | Uses your ChatGPT/Codex quota. No API key required. |
| [Gemini via Google Antigravity](https://antigravity.google/docs/getting-started/?app=antigravity&tab=cli) | Click **Войти через Google** and choose a personal account with Antigravity access. | Uses the Gemini allowance available in Antigravity. Sufler sets `useG1Credits` to false for its requests. |
| [GitHub Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli) | Click **Войти через GitHub** and approve Copilot access in your browser. | Uses Copilot, including when you select a Claude, Gemini or GPT model there. Check your [GitHub budget](https://github.com/settings/billing/usage). |
| [Claude Code](https://code.claude.com/docs/en/setup) | Click **Открыть Claude Code**. Sign in personally in the official client with your Claude subscription, subject to [Anthropic’s terms](https://code.claude.com/docs/en/legal-and-compliance). | Uses your own Claude Code allowance. Check [usage and extra spending](https://claude.ai/settings/usage). |
| [Ollama Cloud](https://docs.ollama.com/api/openai-compatibility) | Click **Войти в Ollama** to link your Mac. Sufler starts the local service for cloud models such as `gemma4:cloud` when needed. | Inference runs in the cloud. The service can use [purchased credits](https://ollama.com/settings) as well as your plan. |
| [DeepSeek](https://api-docs.deepseek.com/), [Google Gemini](https://ai.google.dev/gemini-api/docs/openai), [Claude](https://platform.claude.com/docs/en/api/overview), [OpenRouter](https://openrouter.ai/docs/quickstart), [OpenAI API](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create/) | Enter that service’s API key. Pick a chat model from **Список моделей** or type its exact ID. | Each provider has its own billing and rate limits. [OpenAI API usage is separate from ChatGPT](https://help.openai.com/en/articles/9039756-billing-settings-in-chatgpt-vs-platform). |
| [Ollama](https://docs.ollama.com/api/openai-compatibility) or [LM Studio](https://lmstudio.ai/docs/developer/openai-compat) | Start the local server with a downloaded chat model. Choose its name from the list. Sufler uses ports 11434 and 1234 respectively on this Mac. | Fully local inference uses no cloud quota. Avoid cloud-backed model IDs when working offline. |
| Другой · OpenAI-совместимый | Enter a trusted base URL such as `http://127.0.0.1:8080/v1`, model ID, and optional key. Servers must support Chat Completions. | Use HTTPS except on loopback. Redirects are blocked. The server operator controls costs and data handling. |

Choose **Подписка**, pick a service and click its sign-in button. Sufler checks for an existing session. If prompted, approve access on the provider’s page in your browser. You can connect without Terminal or a manual install. Each service needs its own account. ChatGPT quota applies only to Codex.

If the client is missing, Sufler downloads it directly from the vendor on demand (about 114–199 MB depending on the service), checks SHA-256 and the developer signature and saves it in `~/Library/Application Support/Sufler/Clients.noindex`. Existing applications and system settings stay unchanged. The official client manages the login and credentials.

Sufler checks your ChatGPT account and model list. Other subscriptions get one short test question with no personal data. Cancelling or failing the check keeps the previous connection selected. If you close the browser tab, click **Отмена** and try again. API keys and local models remain under **API и локальные → Проверить и подключить**.

![GitHub Copilot browser sign-in](Docs/subscriptions.png)

**Spending controls.** Sufler never retries a subscription request with an API key. Check your provider’s overage and credit settings before testing if you want to avoid extra charges. A displayed percentage is the latest remaining allowance reported by the client. Hover to see reset times where available. Codex, Antigravity and Copilot support account checks. Claude Code may supply limits during a response. For Ollama Cloud, check your account. Missing numbers do not imply unlimited usage.

**When does a call use quota?** Speech recognition, OCR, document search, and the sound check run locally. Rehearsal, answers, and wiki compilation use the selected model. In the default conversation mode, the model also evaluates whether a response is needed. A request can count even when the model chooses to stay silent.

**Try a local model without a subscription.** Install and open [Ollama for Mac](https://ollama.com/download/mac). In Terminal, run `ollama pull qwen3:4b-instruct` to download [Qwen3 4B Instruct (about 2.5 GB)](https://ollama.com/library/qwen3:4b-instruct). Select **Ollama → Список моделей → qwen3:4b-instruct → Проверить и подключить**. Keep Ollama running during the call. Try your own questions before relying on a small model.

![Ollama model selection and optional image sharing](Docs/providers.png)

- **Проверить и подключить** sends a short arithmetic question to the selected service. It contains no call data, images, or materials. Sufler checks the sum for new subscription clients and requires a text response for API profiles. A failed test leaves the previous selection active. Listing models uses a catalog request. You can browse OpenRouter’s catalog before entering a key. Opening the app does not generate a test answer.
- **Передавать изображения выбранной области** is off by default for new API connections. OCR still supplies text from slides. Enable it only for a model that accepts images. A text probe cannot verify image support. Small models can miss source tags or struggle with complex slides and wiki output.
- API keys are stored in macOS Keychain per service and address. Use **Удалить ключ** to remove a saved key. Other settings, including the server address, are saved in preferences. Never paste secrets into the URL or model name. If an active service fails, Sufler does not automatically forward the request to another service.
- To return to your subscription, choose **Подписка → ChatGPT · Codex → Выбрать ChatGPT**. Your previous Codex model and Fast setting are retained when supported.

## Your first call

1. Open **Сеанс** (Session). Choose a scenario and, optionally, a collection. Add your role, goals, names, and terminology. Check these settings when switching topics because they persist.
2. Try **Проверить звук** (Test audio). Then use **Проверить ответ** (Test answer) to try a real question. The answer test sends a real request to the selected service. Neither test creates a history entry.
3. Open **Суфлёр** (Teleprompter) and use **Показать на экране** (Preview) to position the two panels. The preview uses examples and works offline.
4. For slides, click **Выбрать окно** (Select window), choose the meeting window, drag around the presentation, and click **Подключить область** (Use region). Skip this step for audio only.
5. Click **Начать сеанс** (Start session). You can minimize the main window. The green panel follows speech and the blue panel follows slides. They can answer at the same time.
6. Click **Завершить** (End) or **Остановить** (Stop) in the menu bar. **Closing either the meeting window or the main Sufler window leaves capture running.** Press ⌘Q to quit completely.

![Session setup with a collection, microphone, and Fast mode](Docs/session.png)

### Screen questions and voice commands

You can start with a blank slide. When questions appear, Sufler reads them automatically. It waits briefly while someone types, groups multiple-choice options with their prompt, and processes up to five questions per request. The first answer stays visible as later answers arrive.

| What you want to do | How to do it |
| --- | --- |
| Read a question aloud yourself | Enable **Учитывать мой микрофон** (Include my microphone). Say **«Так, вопрос»** or **«Так, вот вопрос»**, then read the question. You can wait up to 10 seconds before reading. Screen capture is optional. |
| Pick a question in a list | Click the arrows or say **«Второй вопрос»** (second question) or **«Следующий»** (next). A completed answer opens immediately. You can also pick a numbered topic by voice. |
| Ask about an unlabeled chart | Say **«Так, вопрос. Что изменилось на графике?»** (What changed in the chart?). Keep the chart inside the selection. |
| Change the captured area | Click **Область** (Region) after the meeting layout changes. The adjacent × disconnects the window. Choose a new window if the presentation moves. |

### Custom trigger phrases

Before starting a call, open **Сеанс → Фразы** (Session → Phrases) next to the window picker. Enter one phrase per line, try an example in **Проверить фразу** (Test phrase), then click **Сохранить** (Save). The text preview runs locally without the microphone or a model request. The list persists between sessions. Clear it to disable reading cues or click **Вернуть стандартные** to restore defaults.

By default, you can say **«Зачитываю вопрос»** (“I’m reading the question”). These variations also work.

| What you say | What happens |
| --- | --- |
| «Так, я зачитываю вопрос. Где находится Байкал?» | Sufler asks “Где находится Байкал?” |
| «Что ж, зачитываю вопрос» or «Чтож зачитываю вопрос» | Sufler waits up to 10 seconds for your next phrase. |
| «Зачитываю наш вопрос» | The extra word «наш» is accepted. |
| «Я не зачитываю вопрос» | The negation prevents activation. |

Use two or three distinctive words. The matcher checks the beginning of your microphone turn, ignores case and punctuation, treats ё and е alike, and allows short introductions and common insertions. Keep the trigger words in order. Arbitrary synonyms may need their own line. List navigation and automatic screen answers work independently of the trigger list.

![Editor for custom voice triggers with a local text preview](Docs/triggers.png)

### Reading a slide

A spoken topic can identify the right numbered question even when the speaker opens with “следующее задание” (next task). If there is no topic, “следующий вопрос” still advances by one. Sufler holds the last readable slide under recognized call notifications and can re-read a missing line in a heading locally.

When a single question changes, Sufler tries to update just that answer. Editing a shared condition can change every answer. A slide that briefly disappears can reuse completed answers. If text is small, zoom the document and select the question block, including its conditions and options. Exclude chat, toolbars, and video tiles. Handwriting, multiple columns, motion, and protected video can cause missed questions. Check important numbers and names against the original.

![Selecting a region of a test window](Docs/region.png)

### Pause and catch up

Click **Пауза** (Pause) in either panel to pause both. Sufler retains the conversation and the two feeds, interrupts pending requests, clears captured images, and stops recognition, new requests, and transcript updates. Submitted requests can still count toward quota. Unfinished visible tasks may restart on resume.

While paused, Sufler keeps up to **eight seconds of system audio from all apps** in memory. The buffer excludes microphone audio and video. Capture devices may remain connected and macOS may still show their indicators. End the session to disconnect them.

- **Продолжить** (Resume) discards the buffer and starts from now.
- **↶ 8 с** transcribes the buffer and resumes. Recovered speech enters history. Sufler sends it separately from the earlier dialogue so the model can address the last missed question.

Both options recheck the current slide.

![Paused panel with resume and eight-second rewind controls](Docs/pause.png)

### Audio through built-in speakers

Sufler checks recent transcript fragments for residual echo in either arrival order. It retains the playback wording for a close match. Short simultaneous replies can be ambiguous. Check the [timing measurements and test conditions](https://sufler-mac.vercel.app/#speed).

In **Проверить звук**, wait for **Эхоподавление включено** (Echo cancellation on). Click **Произнести тестовую фразу** (Play test phrase) and stay silent. The text should appear only under **Собеседник** (Other speaker). Repeat and talk over the test voice. Your words should appear under **Микрофон** (Microphone). A moving level meter alone is normal. If you see duplicate text, lower the speaker volume and retry.

WebRTC AEC3 uses system output as an echo reference before [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) transcribes the microphone. Sufler buffers about 80 ms of microphone audio for alignment and applies an additional filter for residual playback. Other voices in the room and loud reflections can still leak through. This processing affects only Sufler. Your meeting app handles its own outgoing audio.

![Separate system audio and microphone transcripts during a sound check](Docs/sound.png)

Sufler treats all app audio as one remote speaker. Close unrelated media and silence spoken alerts. The microphone supplies your side of the dialogue. **Muting your meeting does not mute Sufler’s microphone.**

## Materials and LLM Wiki

In **Материалы** (Materials), choose **Новая подборка** (New collection). Paste text, drag files in, or click **Файлы и папки** (Files and folders). Use ⌘ to select several documents or choose a folder to include subfolders.

Sufler supports TXT, Markdown, searchable PDF, RTF, DOCX, PPTX, CSV, and TSV. Each document can contain up to 2 million characters and occupy up to 64 MB. Run OCR on scans first. Sufler copies the extracted text. Changes to the original file do not sync automatically.

Hidden files, symlinks, and app bundles are skipped. Entries with the same name and text are imported once. Different documents sharing a name get numbers in search results. A name filter appears above eight documents.

![Collection with imported files and the optional wiki action](Docs/wiki.png)

### Build and use a wiki

1. **Import.** Sufler prepares a local search index immediately. Import alone makes no model requests.
2. **Build.** Review the collection, then click **Собрать вики** (Build wiki). This sends **file names and the full extracted text of new or changed documents** to the selected model service in batches. The interface shows the number of reading batches. Cross-document summaries and retries for omitted pages can use additional requests. Preparation uses the selected service with Fast off.
3. **Resume.** Stopping, starting a call, or switching collections interrupts preparation. Completed pages remain available alongside the original texts. Use **Дополнить** (Continue) to process missing or changed content. Unchanged completed pages are reused.
4. **Inspect.** Click **Открыть** (Open), select a topic, and expand a source name to read the original excerpt. **Файлы Markdown** (Markdown files) reveals the index in Finder. Edit source texts in Sufler. The app regenerates exported pages and does not import external edits.
5. **Use.** Select the collection in **Сеанс**. Speech, follow-ups, test questions, and slide questions all use the same prepared collection.

![Wiki reader with topics, summaries, and expandable source excerpts](Docs/wiki-reader.png)

The design follows [Andrej Karpathy’s LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f). The model prepares source pages, related concepts, alternative questions, and topic summaries. It can flag disagreements. Large documents are split into parts. Each collection has its own wiki. Editing or removing text invalidates its old pages and dependent summaries.

During calls, a local BM25 inverted index matches the original text, generated vocabulary, and page links. Retrieval requires no extra model call. Sufler passes **original excerpts** to the answering model and labels the sources. Check conditions, prices, and exceptions in the original documents.

## Conversation and reading controls

### Follow-up questions

Under **Подключение → Когда подсказывать** (Connection → When to suggest), choose a mode before starting a session.

- **По смыслу разговора** (Use conversation context) is the default. After discussing monthly savings, a request like “What about a whole year?” can use the earlier topic. Sufler keeps your own words separate from its suggestions, retains the initial question, and searches for both the original topic and the follow-up. New sessions start with fresh dialogue.
- **Только явные вопросы** (Explicit questions only) relies on question marks and can miss requests.
- **Также возражения** (Include objections) also covers indirect objections.

The default mode asks the model to decide whether to reply and to generate the answer in one request. A decision to skip a reply still counts as a model request. Local filters discard empty utterances, common sound checks, brief acknowledgments, and rapid recognition duplicates. Your microphone normally provides context. Use the reading cue to request an answer yourself.

Sufler checks some Russian word endings locally using context, interim transcripts, and localized country names. Hover over the correction icon to see the original. Exports and prompt context use the corrected text. This leaves older transcripts unchanged.

### Model and response speed

With **ChatGPT · подписка**, new installations prefer GPT-6.1 Terra with low reasoning effort when available. For formulas, drawings, or comparisons, Sufler may use GPT-6.3 Astra if your account offers it. [Fast mode](https://learn.chatgpt.com/docs/agent-configuration/speed) can speed up generation and consume more quota. Time to the first word still varies. Check your account limits and credit settings. Only the ChatGPT connection uses Codex Fast.

### Arrange and read the panels

Under **Суфлёр**, select **Разговор** (Conversation) or **С экрана** (Screen). Adjust the display, position, size, font, opacity, and reading speed for each. Drag the preview or choose one of nine positions. A dotted outline marks the other panel on the same display. The circular arrow replays the preview.

![Panel position and reading speed controls](Docs/layout.png)

- Drag the four-arrow handle to move a panel. Sufler remembers its display and position. The right arrow collapses the panel. Keep it clear of meeting controls because it accepts clicks and scrolling.
- Speech defaults to 240 words per minute. Choose 90–480 or **Без задержки** (Show as received), the screen default. You can change this during a call. Reading speed affects display only. The session window always shows incoming text immediately.
- Scroll up to read previous answers without losing your place. Click **Вниз** (Down) to return to the newest answer. Click **Сразу** (Show now) to reveal all received text. Otherwise each answer finishes before the next begins.
- **Фрагмент** marks a matching excerpt shown while the model responds. **Общие знания** means the model used general knowledge without a web check. **Из разговора** refers to dialogue. A file name identifies a source selected by the model. Verify claims and citations.
- Open **История** (History) after a call to search, review **Подсказки** (Suggestions), export Markdown, or delete a session.

![Scrollable conversation feed with two responses](Docs/feed.png)

## Privacy and storage

| Data | Handling |
| --- | --- |
| Audio | Speech recognition runs on the Mac. Sufler saves no audio files and sends no raw audio to the model service. See [pause behavior](#pause-and-catch-up). |
| Screen | The macOS picker grants one window at a time. Apple Vision reads the selected region locally through [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos). The selected service can receive recognized text. ChatGPT and API profiles with image sharing enabled may receive a magnified crop for uncertain words or the selected area for visual tasks. Selecting the entire window can send the entire window. For comparisons, the previous distinct view can be kept in memory for up to 25 seconds and sent as well. Sufler saves no video and does not upload the video stream. |
| Speech prompts | The selected service can receive the current utterance, scenario, brief, up to 14 recent turns totaling 3,000 characters, and up to four named source excerpts. A previous suggestion can add up to 650 characters, plus the preceding and original questions at up to 450 characters each. Small collections may fit in full. |
| Screen prompts | Each group can use six recent turns and up to 16 short excerpts totaling 5,400 characters. Sufler searches each question separately. |
| Wiki preparation | Explicitly building a wiki sends document names and full extracted text in batches. See [Build and use a wiki](#build-and-use-a-wiki). |
| Local files | Settings, copied documents, transcripts, and suggestions persist as JSON under `~/Library/Application Support/Sufler/` without separate app-level encryption. `Wiki/<UUID>/` contains state, a log, Markdown pages, and excerpts. Deleting a collection removes its generated files. Manage exports and backups separately. |

For Antigravity, Copilot and Claude Code, Sufler starts your installed client in a temporary directory, passing text through standard input. Screen questions use local OCR only. The official client handles authentication. Sufler never copies OAuth tokens. Each provider controls its own client logs, account settings and retention. Use a trusted client configuration without third-party hooks or plugins. Ollama Cloud runs inference remotely through the signed-in Ollama server on your Mac.

For ChatGPT subscriptions, Sufler launches the installed Codex CLI over stdio in temporary threads. It checks ChatGPT sign-in, disables shell, search, apps, and plugins in its subprocess, requests read-only access, and declines interactive actions. Provider-side handling depends on your account and settings.

The Codex client uses `/usr/bin/sandbox-exec` to block subprocess access to `/Volumes`, Documents, Downloads, and Desktop. Keep the CLI and its working data outside those locations. The connection fails closed if the utility is missing.

## Build from source

Use an Apple Silicon Mac with Xcode 16 or newer, Swift 6, Git, and Rust with edition 2024 support.

```bash
git clone https://github.com/vvvivaldy/sufler-macos.git
cd sufler-macos
./script/prepare.sh
swift test
CONFIGURATION=release ./script/build_and_run.sh --build-only
open dist
```

Drag `dist/Sufler.app` to Applications. Use `./script/build_and_run.sh --verify` to launch a development build. The preparation script builds pinned WebRTC AEC3 and TinyASR revisions, verifies model checksums, and unpacks the models into the ignored `.vendor/` directory. Rust is only required for the build.

[Contribute and run tests](CONTRIBUTING.md) · [Guide for coding agents](AGENTS.md) · [Windows porting guide](Docs/porting.md)

<a id="проверка-вики-и-сравнение-скорости"></a>

## Wiki benchmark

The default tests cover importing 1,000 files, interruption and recovery, independent collections, missing responses, outdated summaries, and retrieval from originals. To reproduce the benchmark, run the following commands in order from the repository root.

1. `SUFLER_LIVE_WIKI=1 swift test -c release --filter WikiLiveTests` uses ChatGPT quota with synthetic data. It prepares 48 pages, checks conflicting sources, and exercises both answer channels. The cache is `.build/wiki-synthetic-v1.json`.
2. `SUFLER_WIKI_BENCH=1 swift test -c release --filter WikiBenchmarkTests` runs offline against that cache. It reports median and p95 search times, first-place hits, and top-four hits. It compares the 2.0.1 scan with the new index with and without wiki expansion.

<a id="результаты-контрольного-запуска"></a>

### Results on Apple M1

In the 2.1.0 benchmark, each method ran 72 questions eight times after warm-up, rotating the order of methods. The table shows median **local retrieval time** over 576 measurements per method and collection size in a Release build.

| Notes | 2.0.1 scan | New index | New index with wiki |
| ---: | ---: | ---: | ---: |
| 48 | 0.098 ms | 0.052 ms | 0.061 ms |
| 1,000 | 1.292 ms | 0.066 ms | 0.076 ms |
| 5,000 | 7.272 ms | 0.100 ms | 0.105 ms |

The inverted index accounts for the speedup. Wiki expansion added a small cost and helped retrieve paraphrased questions. On 48 synthetic documents, the correct source appeared in the top four for 49 of 72 queries without the wiki and 72 of 72 with it. For 24 deliberately reworded questions, the correct source ranked first 17 times with the wiki. These figures measure source retrieval. Answer accuracy and time to first word require separate tests.

Preparing 48 pages with GPT-6.1 Terra took about 2 minutes 15 seconds and six requests. An unchanged rerun required no requests. The model did not see the evaluation questions during preparation. The larger sets used programmatically generated extra documents and aliases. Timings exclude preparation, speech recognition, OCR, network latency, and generation.

## License

Sufler is available under [GPL-3.0-or-later](LICENSE). [TinyASR](https://github.com/dkaraush/tinyasr/tree/39021c5372df3d311c9968583c60331e03ab097b), its C header, and the en-ru-uk model use GPL-3.0-or-later. [Silero VAD](https://github.com/snakers4/silero-vad) uses the [MIT license](Licenses/Silero.txt). [WebRTC AEC3](https://github.com/Enaium/webrtc-aec3/tree/4252234fc2101396d30820ada8c9fc28050cc697) uses [BSD 3-Clause](Licenses/WebRTC.txt) and includes [Ooura FFT](Licenses/Ooura.txt). The updater uses [Sparkle](https://sparkle-project.org/) with its [bundled licenses](Licenses/Sparkle.txt). Provider clients are downloaded separately and are subject to their own terms. Sufler is an independent project and is unaffiliated with the listed providers.
