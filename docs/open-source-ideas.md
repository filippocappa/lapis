# What other open-source apps do that Verbatim doesn't (yet)

Notes from reading their code (3 Dec 2026), read-only. Each item: what they do, why it matters, where it would go in Verbatim. "Take" = worth doing; "Have" = we already do it, theirs for comparison; "Skip" = not for a one-person app.

## OpenWhispr — github.com/OpenWhispr/openwhispr

Electron/React app for Mac, Windows, Linux: hotkey dictation with auto-paste, an AI agent, meetings with diarization, notes, team and enterprise features, and an Expo iPhone app with a custom keyboard.

### Take, in order

1. **Drop invented text on silence by the model's own confidence.** They drop a segment when `no_speech_prob > 0.6` and `avg_logprob <= -1.0` (Whisper's own rule, `src/helpers/noSpeechSegments.js`). We only match a list of known phrases (`Cleanup.isHallucination`, `Shared/Engine/Groq.swift`), though Groq's `verbose_json` already sends those numbers: keep them in `Segment` (`Shared/Engine/CloudSpeech.swift`). Small. Keep the phrase list too. They also leave VAD off for dictation: on takes with long pauses it swapped the text for dictionary words.
2. **Hold to talk on the Mac**, next to double-tap, with a gate for key auto-repeat (`hotkeyManager.js`, `hotkeyRepeatGate.js`, a native Globe-key listener). `Verbatim/Engine/Hotkey.swift`, `DictationController.swift`. About a day.
3. **Safer paste** (`src/helpers/clipboard.js`):
   - put the clipboard back once the app has read it, or after 450 ms, not a fixed 800 ms; skip it if the clipboard changed meanwhile;
   - type the text as keystrokes in fields that block ⌘V;
   - find the V key for the current keyboard layout (we hard-code key 9: Dvorak and others miss);
   - a space after the text so the next dictation doesn't run into it (`smartSpacing.js`, with exceptions for Chinese and Japanese).
   `Verbatim/Engine/TextInsertion.swift`.
4. **Audio from just before the hotkey on the Mac** (they keep 2 s, `preparedMicCapture.js`), so the first word is never cut. We do it on the iPhone (`KeyboardMic.lead`). Cost: the mic stays open and its light stays on. `AudioRecorder.swift`.
5. **A long take is never lost**: audio chunks written to disk while recording (`recordingSpool.js`), retry from History if the transcription or the app fails. `AudioRecorder.swift`, `HistoryView.swift`.
6. **Tone by website in a browser**: Gmail formal, Slack in Chrome casual, from the page's address read through accessibility (`toneAppCategories.js`, `textEditMonitor.js`). `Shared/Core/Styles.swift`, `ScreenContext.swift`.
7. **Mic swapped mid-recording** (AirPods connect) without losing the take (`activeMicRecovery.js`). Check what `AudioRecorder` does today.
8. **Keyboard won't take the mic while a meeting records** (`MeetingCaptureLease.swift`). We have `KeyLink.busy`: check it covers the same case.

### What they can do that we can't

- Streaming transcription while you talk (Deepgram, AssemblyAI, Gemini Live, ElevenLabs, OpenAI Realtime), text appearing live.
- More local engines: whisper.cpp on Metal/CUDA/Vulkan, Cohere through sherpa-onnx, a self-hosted OpenAI-compatible server; the model list comes from a signed registry that updates without a new app.
- An agent called by a wake word, its own hotkey, answers in a panel; editing a selection ("make this shorter"), "this is a question" answered instead of pasted (`selectionEditing.js`).
- Screenshot as context, "skills", a public API, a CLI and an MCP server.
- Dictionary also used as a word boost for the speech model, Dragon dictionary import, a shared team dictionary.
- Windows and Linux.
- iPhone keyboard: dictation inside the keyboard itself (a hidden web view holds the mic, iOS 26+, cloud only — risky, unverified), its own typing engine (autocorrect, swipe, emoji), tone and translate menu on the keyboard.

### Skip

Accounts, cloud tiers, teams, enterprise policy, the model registry, MCP/CLI, a typing engine of our own.

## Meetily — github.com/Zackriya-Solutions/meetily

Tauri app (Rust + Next.js) for Mac, Windows, Linux; meeting notes, local by default: whisper.cpp or Parakeet, summaries from a bundled llama.cpp, Ollama or cloud. SQLite. Speaker identification is a paid Pro feature: the free code only knows mic vs call audio.

### Take, in order

1. **Recap templates**: standup, retro, sales call, 1:1, and your own, each a list of sections with an instruction and a format (`frontend/src-tauri/templates/*.json`, `summary/templates/loader.rs`). `Shared/Core/MeetingNotes.swift`, the meeting page.
2. **A meeting survives a crash**: audio saved every 30 s, offered back on the next launch (`audio/incremental_saver.rs`, `TranscriptRecovery/`). `MeetingController.swift`, `MeetingRecording.swift`, `PhoneRecorder.swift`.
3. **Run a saved meeting again** with another engine or model, and remake the recap (`audio/retranscription.rs`). Reuses `Shared/Core/MeetingImport.swift`.
4. **Recap language**: an English recap of an Italian meeting (`summary/language_detection.rs`). `MeetingNotes.swift`, small.
5. **Clean what local reasoning models send back**: think blocks and preamble, retry when empty (`clean_llm_markdown_detailed`). `Shared/Engine/LocalText.swift`, small.
6. **Mic clean-up for local engines**: 80 Hz high-pass, loudness to −23 LUFS, optional RNNoise (`audio/audio_processing.rs`). Measure first. `AudioRecorder.swift`.
7. Silence skipped before upload (Silero VAD, `audio/vad.rs`): fewer calls under Groq's limit; low value, our live path already cuts at pauses.
8. A warning when Bluetooth headphones add delay. Low value.

### What they can do that we can't

- Fully offline by default, with a privacy policy.
- Windows and Linux.
- Long meetings summarised in chunks for small local models, retried and cancellable (`summary/processor.rs`).
- Confidence shown per transcript line.

### Where we're ahead of both

Speaker names (Calendar, Zoom/Meet tiles, voices remembered across meetings), echo removed on calls without headphones, live lines per person in Italian and English, ask-the-meeting and follow-ups, fixing the transcript by hand, an iPhone app with iCloud notes, cloud and on-device speech raced, native and light.

## Handy — github.com/cjpais/Handy
Offline dictation app for Mac, Windows and Linux: Rust and Tauri with a React front end, MIT licence, about 38k stars (star count not checkable from the clone). Press a key, speak, text is pasted. Its own engine (transcribe.cpp, GGUF models) runs everything on the device. No meetings, no iPhone app.

### Take, in order
1. **One key for hold and tap.** Hold past a threshold (`hold_threshold_ms`) and it is push-to-talk; a shorter tap locks recording on until the next press. Key-up is deferred by a short grace so X11 auto-repeat can't end the take, and a press that arrives while the last take is still processing is remembered, not dropped (`src-tauri/src/transcription_coordinator.rs`, `shortcut/handler.rs`). OpenWhispr's hold-to-talk idea is already in our list; Handy's version is better because the same key does both, and its state machine is pure and unit-tested. Medium. `Hotkey.swift`, `DictationController.swift`.
2. **Mute the speakers while recording.** `mute_while_recording` sets the system output mute (CoreAudio, with an osascript fallback, `managers/audio.rs`). Music or a video stops leaking into the mic and into the take. We found nothing like it in the dictation code. Small. `DictationController.swift`.
3. **Paste that waits for the target app's read.** The transcript is put on the clipboard as a lazy promise; the old clipboard comes back only after the system reports a read after our Cmd-V, after a quiet moment, and only if nobody copied meanwhile (`paste_tx/mod.rs`, `paste_tx/macos.rs`). OpenWhispr's fixed 450 ms is a guess; this removes the race that pastes your old clipboard back. They still mark it debug-gated beta. Medium. `TextInsertion.swift`.
4. **A plain-code filler and stutter pass for text no model cleaned.** `remove_filler_words` and `collapse_stutters` per language, with the capital restored after a removed word (`audio_toolkit/text.rs`). Our offline path with Exact tone or Apple's model only punctuates. Small. A pass beside `SpokenFormat.swift`.
5. **A hook script on the final text.** Whatever `hooks/transcription` prints on stdout is pasted instead (`transcription_hook.rs`). Cheap power-user extension. Small. `Dictate.swift`.
6. **Drive it from outside.** CLI flags toggle recording, toggle with post-processing, cancel and transcribe a WAV headlessly (`cli.rs`); SIGUSR signals do the same. For us this would be App Intents or a URL scheme, so Shortcuts, Raycast or a foot pedal can start a take. Medium. `DictationController.swift`, App target.
7. **Model picker with measured numbers.** The catalog carries per-language error and speed on three machine tiers, and onboarding recommends a model for the languages you picked (`catalog/catalog.json`, `src/lib/models/catalog.ts`). We have two models, so only useful if we add more. Large, low value now.
8. **Warn when keys die in secure input.** `IsSecureEventInputEnabled` polling, a banner, and a Carbon fallback for keyed shortcuts (`secure_input.rs`). Our right-Cmd tap is modifier-only, which they say keeps working, so low priority. Small. `Hotkey.swift`.

### What they can do that we can't
- Fully offline with about 30 curated engines (Parakeet, Whisper, Canary, Qwen3-ASR, Moonshine, Voxtral, Cohere and more), downloaded by the user, with GPU on Windows and Linux. We have Parakeet and Whisper large v3 turbo only (`Shared/Engine/LocalSpeech.swift`).
- The engine runs in a child process, so a GPU crash or hang kills only the worker, with a CPU-only retry (`engine_supervisor/`). Ours runs in-process.
- Streaming models decode while you talk, and a Live overlay shows committed and tentative text (`managers/transcription/live.rs`, `src/overlay/RecordingOverlay.tsx`). We have a live panel too, and Parakeet partials, so this is parity, not a gap.
- A separate language detector (VoxLingua ECAPA) picks among the languages you speak for models that can't detect (`language_detection/`). We lean on Groq's auto detection.
- Windows, Linux (Wayland layer shell, several typing tools), a Raycast extension, interface in many languages.
- A "Try it" onboarding step with a mascot (`src/components/onboarding/screens/TryIt.tsx`). I did not check whether our onboarding does the same.
- AirPods mode: moves a headset to this Mac so its mic doesn't return silence (`airpods_mode`). Unverified how well it works.

### Where Verbatim is ahead
- Meetings, speaker names, recap, ask-the-meeting: Handy has none of it.
- Cleanup by an LLM with a tone per app, commands on a selection, ask about the screen, translate on a key. Handy's post-processing is one prompt list sent to an API (`post_process_prompts`).
- Echo removal, cloud and on-device speech raced, long dictations sent in parts at pauses.
- iPhone app and keyboard, iCloud notes. Native Swift, light, no web view overlay.
- Spoken formatting in Italian and English (`SpokenFormat.swift`). Handy's filler lists are per language but it has no spoken punctuation that I found.

## VoiceInk — github.com/Beingpax/VoiceInk
Native Swift/SwiftUI macOS 15+ dictation app (SwiftData, whisper.cpp, FluidAudio for Parakeet, Sparkle), GPL v3, about 7k stars, sold as a licensed build with the source open. Dictation only: no meeting recording. Paths below are under `VoiceInk/` in the repo. Read-only review; I could not run it, so UI behaviour is inferred from code.

### Take, in order
1. **Fix the paste to fit the text around the cursor.** Before pasting, they read the focused field's text and selection through Accessibility on a background queue with a 0.25 s budget (`Infrastructure/SystemIntegration/Paste/PasteTextContextReader.swift`), then `SmartPunctuation.swift` adjusts only the inserted text: lowercases the first letter mid-sentence, drops a final period if a lowercase word follows, adds or removes spaces next to letters and brackets, skips code, emails and non-ASCII. It aborts if the field or caret moved. Fixes "dictated text runs into the next word" and wrong capitals in mid-sentence edits. Medium. `Verbatim/Engine/TextInsertion.swift` already reads field value and selection (`readValue`, `readSelection`); the logic would go before `paste`. This is stronger than the plain trailing space in docs/open-source-ideas.md.
2. **Know whether the paste landed.** The text goes on the clipboard as a lazy "promise" (`PasteReadWatcher.swift`); if the app never reads it after ⌘V within 1-3 s, they know the paste failed and keep the text on the clipboard, with a notice (`CursorPaster.swift`, `keepTextOnClipboard`). Clipboard restore is skipped if the clipboard changed. Verbatim's fixed 800 ms restore (`TextInsertion.paste`) can silently lose text in a frozen app. Medium. `TextInsertion.swift`, `DictationController.swift`.
3. **Paste methods for hostile fields.** Four modes (`PasteMethod.swift`): default, AppleScript, direct typing, and "remote desktop typing" that sends physical key codes for the current keyboard layout (`RemoteTextTyper.swift`), for VMs and Citrix. Covers the hard-coded V key 9 problem already noted. Small to medium. `TextInsertion.swift`.
4. **Phonetic dictionary pass on the final text.** `PhoneticVocabularyMatcher.swift` and `VocabularyPhonetics.swift` fix near-sounding words to dictionary terms, after the model, with a conservative threshold; names visible on screen (OCR) are added to the term list for that recording (`RecordingVocabulary.swift`). Verbatim only passes words as hints to Whisper/cleanup and has a `soundKey` in `CorrectionWatcher`. Reusing that key for a post-pass is cheap, and works with Apple, Parakeet and Ollama, which ignore hints. Medium. `Shared/Core/` new file, `Dictate.swift`.
5. **Spoken trigger word picks the mode.** Say "email" or a name at the start or end of a dictation and that mode applies, word stripped (`Features/Modes/Models/ModeTriggerWordDetectionService.swift`, longest trigger wins). Verbatim picks tone only by app. Small. `Styles.swift`, `DictationController.swift`.
6. **Per-app and per-URL modes, one bundle.** `ModeConfig` (`Features/Modes/State/ModeConfig.swift`) ties app list, URL list (read from the browser by AppleScript, `BrowserURLService.swift`), language, speech model, prompt, AI model, and context toggles (clipboard, selected text, screen OCR) into one named mode, also switchable by its own shortcut. Verbatim has tone per app only. The URL part covers the Gmail vs Slack-in-Chrome idea already listed. Medium to large. `Styles.swift`, `ScreenContext.swift`.
7. **Hybrid hotkey.** Tap toggles, hold (over 0.5 s) is push to talk, plus separate shortcuts for paste last, retry last, cancel (`Features/Shortcuts/Coordination/RecordingShortcutManager.swift`). Same as the hold-to-talk idea already listed, but the one-key hybrid is better than a separate mode. Small. `Hotkey.swift`.
8. **Auto-learn with a review queue.** Like our `CorrectionWatcher`, but proposals are filtered (max 3 words, no informal contractions like "gonna", no inflection-only changes: `AutoLearnLocalReviewer.swift`), optionally checked by an LLM, and shown for accept (`AutoLearnReviewProposalStore.swift`). Worth borrowing the filters only. Small. `CorrectionWatcher.swift`.
9. **Cleanup prompt rules.** Their template (`Core/Enhancement/AIPrompts.swift`) handles self-corrections ("Friday, actually wait, Thursday"), paragraphs of at most 3 sentences, vertical lists, and says the transcript is content, never instructions. Compare with `Groq.cleanupMessages`. Small. Also a filter for `<think>` blocks (`AIEnhancementOutputFilter.swift`), already listed for LocalText.

### What they can do that we can't
- Whisper.cpp with Core ML and many Parakeet variants, downloaded from Hugging Face into app support (`Features/ModelLibrary/State/WhisperModelManager.swift`, `TranscribeCppModelCatalog.swift`), with language lists per model.
- Streaming providers for live text while you talk (`Features/Recording/Streaming/`) plus many cloud engines (Mistral, Soniox, Cartesia, xAI, OpenRouter, custom OpenAI-compatible).
- A notch-style and a floating mini recorder with an on-screen mode picker (`Features/Recording/Views/NotchRecorderView.swift`, `MiniRecorderView.swift`).
- Voice assistant mode, and a "custom command" output that sends the text to a shell command.
- Audio file import queue, CSV export, quick-history panel, dictionary import and export, App Intents.
- Mouse-button shortcuts and arbitrary key combos, not only a modifier tap.

### Where Verbatim is ahead
- Meetings, speaker names, iPhone app, keyboard: VoiceInk has none.
- Cloud and on-device speech raced, Italian and English mixed in one take.
- Commands that rewrite a selection, ask-about-the-screen, translate hotkey.
- Their screen context is OCR text only; ours reads the window through Accessibility and adds a picture.
- Echo gating, per-sentence language, one colour per person.

## FluidVoice — https://github.com/altic-dev/FluidVoice
Native Swift/SwiftUI macOS 15+ dictation app (about 649 Swift files), GPL v3, about 9k stars (star count from the brief, not shown in the clone). Local-first: FluidAudio (their fork) Parakeet, Qwen3, Whisper, Apple Speech, plus their own "Fluid Speech" models and on-device "Fluid Intelligence" cleanup. It also has meetings (FluidMeet), a local HTTP API, a CLI, and iPhone, Windows and Linux betas that are not in this repo. Confirmed it is the dictation app.

### Take, in order
1. **Check the paste landed, and offer the text if it didn't.** After Cmd+V they read the focused field back through accessibility (caret, value, character count) and only declare a miss when all of them are unchanged; otherwise "unknown", and a notice offers to copy (`Services/PasteVerifier.swift`, `DeliveryTargetAssessment.swift`). The pasteboard item is lazily promised, so a read receipt shows whether any app asked for it (`PasteDeliveryCoordinator.swift`). We paste blind and only fall back to copy when no field is found. Medium. `Verbatim/Engine/TextInsertion.swift`, `DictationController.swift`.
2. **Paste key for the current keyboard layout.** `PasteKeyCodeResolver.swift` and `PasteKeyCodeCache.swift`, refreshed on input-source change. Already in OpenWhispr item 3; theirs is more careful (tested on live layouts). Small.
3. **Pause music while you talk.** One reconciler pauses the current player at record start and resumes only if it paused it, and a slow query can't pause after key release (`MediaPlaybackService.swift`). They use a Perl helper process for the private media API, which is fragile and I did not trace it. I found no equivalent in Verbatim. Medium, mostly the risk. New file in `Verbatim/Engine/`, hooked from `DictationController.swift`.
4. **Learn dictionary spellings from your edits.** After a paste, if you keep a replaced word, it becomes a saved rule; editing it drops it (`DictionaryVoiceSpellingLearner.swift`, `AutomaticDictionaryCorrectionDetector.swift`). Verbatim has `CorrectionWatcher.swift`: compare what it learns and add the "kept it" confirmation. Small to medium.
5. **Mouse button as the dictation key, and a hold-Space-to-mute inside a take.** Side buttons start and end a press, with the paired mouse-up swallowed (`GlobalHotkeyManager.swift`). Hold Space mutes the mic while you think, then continues the same recording (`HoldToMuteKeyState.swift`, `DictationMuteTimeline.swift`). Small each. `Verbatim/Engine/Hotkey.swift`.
6. **Spoken "send" that survives streaming flicker.** Once partials armed it, a final "sent it" still counts (`SpokenSendParser.swift`). We already have spoken send; only worth it if we add live partials. Small.
7. **Real echo cancellation in meetings.** WebRTC AEC3 through a C bridge, fed the call audio as reference (`Services/Meeting/AEC/`, `MeetingAECProcessor.swift`), plus an echo scorer and veto (`MeetingEchoSignalScorer.swift`). Ours compares and silences echo before transcribing and kept 86% of your voice on the test call; I can't tell from the code which is better, but AEC3 is the standard and could be tried on the same test call. Large. `MeetingController.swift`.
8. **Local API and CLI for meetings.** `fluidvoice meet list/show/summary/search`, a skill installer for coding agents, and routes like `/v1/meetings/live` and `/v1/transcribe` on 127.0.0.1 (`Services/LocalAPI/`, `FluidServe/`). OpenWhispr's notes put MCP/CLI under "Skip"; revisit only if you want Claude Code to read your meetings. Medium.
9. **Crash-safe meeting audio.** Each chunk written with fsync and a ledger, recoverable after a crash (`Meeting/MeetingAudioChunkLedger.swift`, `MeetingRecoveryTests.swift`). Same as Meetily item 2, theirs is thorough. Medium.

### What they can do that we can't
- Live words while you talk in dictation: true streaming Parakeet (160 ms chunks) feeds a notch-aware overlay (`ParakeetRealtimeProvider.swift`, `UI/OverlayCaption*.swift`, `NotchOverlayManager.swift`). Verbatim shows no live text during a take.
- Vocabulary boosting inside Parakeet, and voice-trained pronunciation of dictionary words matched against audio (`ParakeetVocabularyStore.swift`, `PronunciationDictionaryStore.swift`). Experimental by their own label.
- Fully offline speech plus offline cleanup and edit models; one-click recommendation by Mac hardware (`DashboardModelRecommendation.swift`). I can't verify their model quality.
- Spoken emoji and number/quantity formatting (`TextNormalization/`). Verbatim has `SpokenFormat.swift`; I did not compare coverage.
- Audio history with ZIP export, a stats share card, global search across settings and history.
- Windows, Linux and an iPhone beta (not in this repo, so unverified).

### Where Verbatim is ahead
- Speaker names: Calendar, Zoom and Meet tiles, voices remembered across meetings and "Luca?" guesses. Theirs only has diarization labels you rename by hand (`MeetingAssignSpeakersSheet.swift`).
- Live lines per person in Italian and English mixed. They pick one language per run.
- Ask the meeting, follow-ups, recap with decisions and actions.
- Screen-aware commands and Commands/Translate on their own keys.
- Small: no 6 MB-class Swift file (`ASRService.swift` is over 7,700 lines), no analytics, no updater stack.
- A working iPhone app and keyboard code in the same repo, with iCloud notes.

## Hex — github.com/kitlangton/Hex
Confirmed. Native Swift macOS dictation app (press and hold a hotkey, text pasted), Apple Silicon only, Parakeet TDT v3 (FluidAudio) and WhisperKit on device, built on TCA with a testable `HexCore` package. MIT, about 2.9k stars. Caution: the README says the Swift app is no longer maintained and moved to a Rust rewrite (anomalyco/hex), so this is a frozen reference, not something to track. No cloud engines, no meetings.

### Take, in order
1. **A pure hotkey state machine with tests.** `HexCore/Sources/HexCore/Logic/HotKeyProcessor.swift` takes key events and returns start, stop, cancel or discard. It has press-and-hold and double-tap lock together, a "dirty" state that ignores everything until all keys are up (so releasing an extra modifier never re-triggers), a 0.3 s minimum for modifier-only keys (`RecordingDecision.swift`), a discard on mouse click inside that window, and Esc always cancels. It is covered by `HotKeyProcessorTests.swift` and takes the clock as a dependency. Verbatim's `Verbatim/Engine/Hotkey.swift` has the dirty and click logic inline in NSEvent callbacks with no tests, and no hold-to-talk (already in open-source-ideas as OpenWhispr item 2: Hex's version is the cleaner model to copy). Medium. Touches `Hotkey.swift`, `DictationController.swift`.
2. **Paste that falls back.** `Hex/Clients/PasteboardClient.swift` waits until the pasteboard change count commits (polls 5 ms, up to 150 ms), then tries Cmd-V, then the frontmost app's Edit > Paste menu item, then inserts through Accessibility (`insertTextAtCursor`). It restores the old clipboard after 500 ms only if the paste worked, otherwise the text stays on the clipboard. It also finds the V key for the current layout (Sauce library, `vKeyCode()`), which overlaps open-source-ideas item 3 (hard-coded key 9). The menu-item and AX fallbacks are new. Small to medium. Touches `Verbatim/Engine/TextInsertion.swift`.
3. **Pause music while recording.** `pauseAllMediaApplications()` in `Hex/Clients/RecordingClient.swift` (AppleScript for Music, Spotify, VLC and others, with an error back-off), resumed afterwards, plus an option to mute system volume. It also unmutes an input device that is muted at the Core Audio level (`unmuteInputDevice`, around line 1128). I found nothing like either in Verbatim. Small. Touches `Verbatim/Engine/AudioRecorder.swift`, `DictationController.swift`.
4. **Keep the machine awake while recording.** `SleepManagementClient` in HexCore holds an IOKit assertion during a take (`preventSystemSleep` setting). Matters for long dictations and meetings. Small. Touches `DictationController.swift`, `MeetingController.swift`.
5. **A hotkey tap that heals itself.** `Hex/Clients/KeyEventMonitorClient.swift` uses a CGEventTap, watches accessibility and input-monitoring trust, re-enables the tap when macOS disables it, and restarts it after sleep or wake (`registerSystemEventObservers`). It reads the Fn key through `maskSecondaryFn`, so Fn or Globe can be the hotkey. Verbatim uses NSEvent global monitors, which cannot swallow the key and offer no such recovery. I did not verify whether Verbatim re-arms after wake. Medium. Touches `Hotkey.swift`.
6. **Word removals as regex.** `HexCore/.../Models/WordRemoval.swift` drops fillers by user patterns, then `WordRemapping.swift` replaces with escape sequences (`\n`, `\t`) and word-boundary matching. We have replacements (`Vocabulary.applyReplacements`, `Shared/Core/Models.swift`); the removal list and `\n` in a replacement ("new paragraph") are the new parts. Small.
7. **Pre-roll ring buffer, with an indicator for it.** `SuperFastCaptureController.swift` keeps a 1 s ring of 16 kHz audio and prepends 0.45 s, with an adaptive stop grace of 20 to 80 ms measured from callback timing. Same idea as open-source-ideas item 4; the adaptive stop tail (our stop may clip the last word) is the extra. Small. Touches `AudioRecorder.swift`.

### What they can do that we can't
- Fn or Globe as the hotkey, and any key plus modifiers chord, recorded in a hotkey picker (`HotKeyView.swift`).
- Parakeet through FluidAudio and WhisperKit with a model catalogue: star ratings, download progress, a "prewarming" state shown in the indicator (`TranscriptionIndicatorView.swift`, `ModelDownloadFeature.swift`). We have Parakeet and Whisper local already (README), so this is only UI polish. I could not confirm how Hex warms a model beyond loading at first use and a prewarm flag (`TranscriptionClient.swift`).
- A test suite around the logic (HotKeyProcessor, remapping, recording race, history). Verbatim has replay tools for captions and meetings, not for dictation hotkeys.

### Where Verbatim is ahead
- Cloud engine racing, Groq default, translation, commands, screen-aware replies, per-app tone. Hex only transcribes and pastes.
- Meetings, speaker names, recap, iPhone app, keyboard, iCloud notes: Hex has none.
- Hex's indicator is a plain full-screen transparent NSPanel with a coloured capsule (`InvisibleWindow.swift`); our notch and live panels are richer.
- Hex's remapping is plain find and replace; ours also learns from corrections (`CorrectionWatcher.swift`).
- Not verified: Hex sound feedback (four mp3 cues, `SoundEffect.swift`) versus ours; I did not check Verbatim's sounds.

## Anarlog (ex Hyprnote) — github.com/fastrepl/anarlog
Open-source Granola alternative: no bot joins, audio captured on the device, local SQLite plus files, Markdown export. Rust with a GPUI desktop app (Mac, Windows, Linux), a CLI with an MCP server, an iOS/Android beta, and a Fastrepl cloud (Soniox, Claude through OpenRouter, sync) that is optional. MIT for the community client, enterprise parts commercially licensed. Star count not checked from the code (you said about 10k). I read the crates and `apps/desktop-gpui` only; nothing was built or run. The repo is mid-migration (comments say "shipping's" TypeScript app is the reference), so some behaviour lives in code I did not see.

### Take, in order
1. **A notepad you type in during the call, merged into the recap.** Their summary prompt gets "Pre-Meeting Notes" (snapshot before the call) and "Meeting Notes" (full notes now) and is told to focus on what was added, to treat bold, italic, underline, strikethrough and `###` headers as importance signals, and to correct itself from the transcript (`crates/template-app/assets/enhance.system.md.jinja`, `enhance.user.md.jinja`; editor in `apps/desktop-gpui/src/editor/`). Verbatim has no typed notes: I found nothing in `MeetingNotes.swift` or `MeetingPage.swift`. This is the core Granola behaviour and the biggest gap, and the pre-meeting snapshot pairs with our five-minute brief. Medium. `Shared/Core/MeetingNotes.swift` (prompt and file format), `Shared/UI/MeetingPage.swift` (a text box), `MeetingFile.swift` (a "Notes" section in the Markdown).
2. **Reviewable AI edits.** Chat can propose a replacement of your notes or the recap, and it lands in an inbox you apply or decline (`apps/desktop-gpui/src/workspace/proposals.rs`, `meeting/tools.rs`, `meeting/correction.rs`, which does whole-word, case-insensitive replacement and takes your dictionary terms). Our Ask only answers. Medium. `MeetingAsk.swift`, `MeetingPage.swift`.
3. **Recap templates, per recurring series.** Templates are sections with a title and a description, with favourites, a default, and a default per calendar series (`workspace/templates.rs`, `series_template_picker.rs`). Meetily's templates are already in our list; the new part is picking a default by recurring event. Small once templates exist. `MeetingNotes.swift`, `MeetingBrief.swift`.
4. **ASR patch pass, constrained.** A second model fixes transcript words, but may only emit RFC 6902 `replace` on `/words/N/text`, never add, drop or reorder, so timings and speakers stay intact (`transcript-patch.system.md.jinja`). Fits our Dictionary and `-Improve` flow. Small. `MeetingFile.swift`, `Shared/Core/MeetingImport.swift`.
5. **Auto-stop with a confirmation.** When the call app releases the mic, wait 5 s, check the meeting window, and if unclear ask "Did your meeting end?" with a 30 s countdown (`apps/desktop-gpui/src/meeting/schedule/auto_stop.rs`). Check what `MeetingController.swift` does today. Small.
6. **Recovery of an interrupted meeting.** Audio chunks are kept, recovered and re-transcribed in batch on the next launch (`meeting/recovery.rs`). Already in your Meetily list; same idea, nothing new.
7. **Ask the meetings with tools and folders.** Chat tools: list meetings, get transcript, recurring-meeting history, search content, folders (`meeting/ai.rs`, `crates/search-core`, Tantivy full-text with per-language tokenizers). Ours reads notes directly; a real index only matters if the archive grows large. Medium, low priority. `MeetingAsk.swift`.
8. **Hooks and export.** User commands run before and after a recording (`meeting/hooks.rs`), PDF export through Typst (`crates/export-core`), `anarlog` CLI and MCP server (`apps/cli`, `crates/mcp`). A "run a shell command when a meeting finishes" hook is small; the rest is skip. `MeetingController.swift`.

### What they can do that we can't
- Post a consent notice in the call chat through Accessibility, once per meeting, for Zoom, Teams, Slack and Webex (`crates/detect/src/meeting_notice/mod.rs`, `meeting_chat/`). Also a camera watermark (`crates/camera-watermark-core`). Unverified whether these are on by default.
- Windows and Linux, Android, a watch companion.
- Real streaming engines in one pipeline: Soniox live, Deepgram, Apple SpeechAnalyzer, whisper.cpp and a Soniqo local engine (`crates/transcribe-*`), plus local pyannote diarization written in Rust (`crates/pyannote-local`).
- Screenshot activity capture and a daily summary (`activity-capture`, `daily-summary` templates). Not meeting-related, and privacy-heavy.
- Encrypted cloud sync, sharing links, teams and enterprise controls, retention policies for audio (`meeting/retention.rs`).
- Extract contacts from a calendar event (`event-contact.system.md.jinja`).

### Where Verbatim is ahead
- Echo: they run a learned AEC (ONNX, `crates/aec`, `native_meeting/echo.rs`) on a raw mic against the call track and turn it off on headphones. Same approach as ours in spirit; I could not compare quality, and ours is measured on a real call.
- Speaker names: ours come from Zoom/Meet tiles, Calendar and voices remembered across meetings. Theirs has a "This is me" identity and voiceprint matching by elimination (`crates/voiceprint`, `meeting_speakers`), but I saw no live per-person Italian/English lines.
- Live lines per voice, mixed Italian and English handled per sentence: nothing like it in their code.
- Native Swift, light, with an iPhone app on iCloud Drive; theirs is a large Rust workspace with an optional backend.
