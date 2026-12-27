# Porting Sufler to Windows

**English** · [Русский](porting.ru.md) · [Home](../README.md)

The current app runs on macOS. There is no Windows binary in this repository. A port can keep the session model, data formats, and observable behavior while replacing the macOS integrations.

## Shared behavior and file formats

- [Types.swift](../Sources/Sufler/Models/Types.swift) defines preferences, collections, and history. IDs are UUIDs. Swift’s default JSON date encoding counts seconds from 2001-01-01 UTC. Hint `origin` arrived in 2.0, optional utterance `originalText` in 2.0.1. [SpeechEndings](../Sources/Sufler/Services/SpeechEndings.swift) checks Russian country names and intermediate transcripts locally.
- [Conversation](../Sources/Sufler/Services/Conversation.swift), [ReplyContext](../Sources/Sufler/Services/ReplyContext.swift), and [MaterialIndex](../Sources/Sufler/Services/MaterialIndex.swift) handle turn selection, local retrieval, and answer formatting. A single ordinary request puts history in `Контекст` before the current utterance and its origin in `Сейчас`. Preserve this order on rewind. The model can return `[skip]` to suppress a suggestion.
- [MaterialImport](../Sources/Sufler/Services/MaterialImport.swift) walks selected folders. [WikiBook](../Sources/Sufler/Models/WikiBook.swift) separates source texts from summaries and links. [WikiCompiler](../Sources/Sufler/Services/WikiCompiler.swift) sends up to 12 parts per batch on explicit request and saves progress. Search runs locally and returns original passages. [WikiTests](../Tests/SuflerTests/WikiTests.swift) cover reuse, invalidation, and interruption.
- [CallInput](../Sources/Sufler/Models/CallInput.swift) and [ScreenMemory](../Sources/Sufler/Services/ScreenMemory.swift) separate speech and screen prompts. Preserve line numbering during OCR. Never persist frames in a meeting. Version 2.1 added optional hint `screenNumber` and preference `screenStyle`. Without a saved screen style, start at the opposite edge of the display with immediate text rendering.
- [ReadingCue](../Sources/Sufler/Models/ReadingCue.swift) matches only local microphone turns. Version 2.2 adds optional `readingPhrases` to preferences. An absent key selects defaults, while an empty array disables reading cues. Preserve the actual question after stripping the trigger. Keep list navigation independent.
- [ScreenAnswers](../Sources/Sufler/Services/ScreenAnswers.swift) maintains a separate answer queue. [ScreenBatch](../Sources/Sufler/Services/ScreenBatch.swift) groups up to five tasks, with request-local numbers and stable UUIDs. Discard stale responses. [ScreenQueueTests](../Tests/SuflerTests/ScreenQueueTests.swift) exercise changes and pauses offline.
- [SessionStore](../Sources/Sufler/Stores/SessionStore.swift) coordinates input, pauses, queues, and history. [ReadingFeed](../Sources/Sufler/Models/ReadingFeed.swift) separates display speed from generation.

## Platform integrations

| Area | macOS implementation | Behavior to preserve |
| --- | --- | --- |
| Audio | AudioInput, SpeechEngine, EchoCanceller | Capture playback and microphone separately, align timestamps, convert to 16 kHz mono, and cancel echo before TinyASR. |
| Pause | PlaybackMemory, SpeechEngine | Stop both recognizers and reset decoder state. Keep at most 128,000 recent playback samples in RAM. Replay only on explicit request. |
| Screen | ScreenInput, SlideReader | Let the user select one window. Crop before OCR or encoding. Queue only the latest frame. Disconnect when the window disappears. |
| Model APIs | AnswerClient, ProviderHTTP, ProviderKeys | Keep conversation, screen and wiki traffic on the selected service. Use Windows Credential Manager for keys scoped to the provider and base URL. Cancel streams on pause. |
| Account | CodexClient | Launch the local Codex app-server over stdio. Check sign-in type, isolate the working folder, and restrict child process access. Replace macOS-specific sandbox-exec with platform protections. |
| Panels | Overlay | Keep two independently positioned, scrollable panels with separate pacing, shared pause, and mouse or voice navigation. Avoid taking focus from the call. |

## First checks

Start with [ScreenLogicTests](../Tests/SuflerTests/ScreenLogicTests.swift), [ReadingCueTests](../Tests/SuflerTests/ReadingCueTests.swift), [PauseTests](../Tests/SuflerTests/PauseTests.swift), and [FollowUpTests](../Tests/SuflerTests/FollowUpTests.swift). The [contributor guide](../CONTRIBUTING.md#testing-changes) includes synthetic audio fixtures. Keep real conversations, private screenshots, account data, and credentials out of the fork.
