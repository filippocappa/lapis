<div align="center">

<img src=".github/icon.png" width="128" height="128" alt="Lapis app icon">

# Lapis

**Talk anywhere on your Mac. The text lands where you're typing.**

A native macOS dictation app. Tap a key, speak in English or Italian, tap again,<br>
and clean text is pasted at your cursor. It also takes meeting notes without a bot joining the call,<br>
and an iPhone app (beta) has the same notes, takes them in the room, and adds a keyboard to talk in any app.

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)](#requirements)
[![iOS 26+](https://img.shields.io/badge/iOS-26%2B-000000?logo=apple&logoColor=white)](#iphone)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://swift.org)
[![Version](https://img.shields.io/badge/version-0.1-blue)](project.yml)

</div>

<p align="center">
  <img src="brand/promo/mac.png" width="860" alt="Lapis on the Mac: dictation, with what you said and the clean text that got pasted, next to a meeting's notes">
</p>

---

> **Some of this is very new.** Features marked *alpha* are built but have hardly been used for real yet: expect them to break. Features marked *beta* are in use but only on my own Mac, iPhone and calls, so they may behave differently on yours. The iPhone app is in beta, and its keyboard very much so.

## Features

- **Dictate into any app.** Double-tap right `⌘`, talk, tap right `⌘` again. The text is pasted where your cursor is. The left `⌘` stays free for normal shortcuts.
- **Cleaned to fit the app.** Filler words go, punctuation goes in. Each app gets its own tone (Formal, Normal, Casual, Exact or your own), so Slack and Mail don't read the same.
- **Commands.** Double-tap right `⌥` to rewrite the selected text, open apps and sites, search, or run your own saved commands ("bullets", "reply", "standup").
- **Ask about the screen.** With nothing selected, `⌥⌥` and "reply saying Thursday works" writes the reply at your cursor, using what's on screen. Ask a question ("what does this error mean") and the answer drops down from the notch.
- **Brief me** *(alpha)*. `⌥⌥` and "brief me", "cosa ho domani?" or "prep me for the call with Marco": what's coming up today, tomorrow, this week or next, from Calendar, with what was said last time with the same people, and the to-dos still open from your recent meetings. It drops down from the notch, in the language you asked in.
- **Translate.** Double-tap right `⇧` and speak Italian to paste English, or the other way round.
- **Fast.** Audio is compressed before upload, and long dictations are sent in parts at your natural pauses, so only the last bit is left when you stop.
- **Online or fully on your Mac.** Groq's Whisper by default. Download Parakeet or Whisper large v3 turbo in Settings to run speech on the Mac, and the text is cleaned up there too, as a backup or for everything: by Apple Intelligence, or by your own model through [Ollama](https://ollama.com), LM Studio or anything else that answers OpenAI's chat API.
- **Meeting notes, no bot.** Notices when Zoom, Meet, Teams, Webex, FaceTime, Slack or Discord starts a call and offers to take notes, or starts them by itself if you want. It hears the call app and the mic the call is using as two sides, writes the transcript as it goes, tells the other voices apart, and adds a recap (summary, decisions, action items, open questions) when the call ends. Names come out right more often: Parakeet checks your Dictionary, the people invited in Calendar and the names on Google Meet's video tiles against the audio, and Claude can fix misheard names after the call. In Google Meet with captions on, each sentence gets the name of who said it; in Zoom, the name comes from whoever's tile is speaking. Without either, Claude (or Groq without a Claude key) works out who's who from the conversation: sure names go straight in, guesses from clues like "bravo Luca" show as "Luca?" for you to confirm. Voices you've named are recognised in later meetings. Fix any line of the transcript by hand, move it to another speaker, or merge two speakers. Export any meeting as Markdown, text or PDF.
- **Send the bot** *(alpha)*. Can't make a call, or don't want to sit through it? **Send Bot**, next to Join, sends a bot from this Mac in your place: its own Chrome joins with the mic and camera off, says in the chat that it's taking notes, and leaves when the call ends. You get the same notes, with names from Meet's or Teams' captions, or from Zoom's speaker tile. Zoom and Teams calls it joins in the browser, as a guest *(not yet tried on a live call)*. For a meeting later on, it joins by itself when it starts. Needs Google Chrome; for Google Meet, also a Google account for the bot (Meet doesn't let in bots that aren't signed in): Settings → Meetings → Meeting bot.
- **Your notes in the recap** *(beta)*. Type a few words while the meeting is recorded ("pricing: Q2?", "Luca sends deck"), on its page, on the iPhone, or in a floating panel above the call with ⌥⌘N. The recap is built on them: each note comes back in the right section, filled in from what was said, and they stay under the recap. After the meeting, *Add What's Missing…* takes what the recording missed and writes the recap again.
- **Who's talking, live.** While the notes are taken, a one-line Live panel at the bottom of the meeting shows who's talking and their newest words, and the transcript is already split by voice ("Voice 2", in the same colour, which stays that person's colour once they have a name). The page follows the newest line like a chat until you scroll up. Italian and English can be mixed in the same meeting: each stretch between pauses is written in the language it sounds surer in.
- **Calls without headphones** *(beta: tried on one test call)*. On a call through the Mac's speakers, the mic hears the other side too. Lapis compares the mic with the call audio and silences the echo before transcribing, so their words don't come back as yours.
- **Meetings in the room.** For a meeting that isn't on the Mac (the office, a talk, a client's place), start **In Person** and leave the Mac on the table. It listens through the mic, tells the voices apart at the end (Person 1, Person 2…, or the names of voices it has met before) and writes the same transcript and recap as for a call.
- **Join meetings** *(alpha)*. A lesson or a call recorded in parts becomes one meeting: ⌘-click the cards (on the iPhone, hold one) and Join. One transcript, one recording, one recap, and the same person keeps one name across the parts.
- **Transcribe a recording.** Drop an audio or video file on Meetings and it becomes a meeting with a transcript, speakers and a recap.
- **Notes in iCloud, and only there.** Each meeting is a plain Markdown file in the **Lapis** folder of iCloud Drive, so the iPhone app has it too. There's no other folder to pick: no vault, no Dropbox. Signed out of iCloud, the notes wait in Documents → Lapis Meetings and move to iCloud when you sign in.
- **Ask your meetings.** "What did we decide about pricing?" Claude reads your notes and transcripts and backs each point with a small number for the moment it was said. Under the answer, Sources lists each one with the meeting, the minute, who spoke and their words. Click one to open the meeting at that line. A time that isn't in the transcript never shows as a source. Inside a meeting, Ask answers about that one only.
- **Upcoming meetings.** With Calendar on, the next meeting is at the top of Meetings and in the menu bar, with **Join** for Zoom, Meet and Teams links.
- **Before a meeting.** Five minutes before a meeting in Calendar, a notification says what you talked about last time with the same people (or the last meeting with the same name) and what was left open. Click it to open those notes.
- **After a meeting.** *Write Follow-up Email*, in a meeting's ⋯ menu, drafts the thank-you with what was decided and who does what, addressed to the people invited to its event in Calendar; read it, change it, then open it in Mail. *Add Action Items to Reminders*, in the same menu, puts the open ones in Reminders, with a due date when the item says one.
- **Hear it again.** The call's audio is kept next to the notes (both sides mixed, about 15 MB an hour). Hover a line of the transcript and press play to hear it from there. Turn it off in Settings → Meetings.
- **Improve a meeting.** If the notes came out badly (a poor connection, audio lost), pick the call's recording, like the video Zoom saves, and the meeting is transcribed again from it, keeping the names and moving the times to match. Or just have the names and recap done again. The old note goes to the Trash first, and a box on the new one says what changed: voices, names, lines. If two people came out as one, say how many talked (2 to 6) and the voices are told apart again into that many.
- **Learns your words.** A Dictionary of names and terms, filled in by itself when you fix a word it got wrong. Fix a word in a meeting's transcript and Lapis offers to fix it in the whole note. Click a word to change how it's written or what it's heard as.
- **Words as you talk** (off by default). Your words appear in a card on the pill while you speak, grey until they settle, already formatted.
- **Format by voice.** Say "new line", "bullet", "comma" or "question mark" ("a capo", "virgola" in Italian). End with "send" and it presses Return too.
- **Snippets.** Say "my email" and get your email.
- **Nothing lost.** What you say is saved to disk as you talk: after a crash or a force quit, the next launch writes it out, copies it and puts it in History. Quitting while you talk finishes the dictation first, and it takes Esc twice to cancel one.
- **iCloud sync.** History, the Dictionary and snippets sync through your private iCloud database, meetings through iCloud Drive, keys through iCloud Keychain. No server of ours sees them.
- **Backup.** Meetings, history, Dictionary, snippets and settings in one zip, from Settings → General.
- **History and Stats.** Every dictation with the app it went into and the engine that wrote it, plus words per minute, time saved and a few fun facts.
- **Pill or Notch.** Status shows as a small glass pill at the bottom of the screen, or drops down from the notch. Answers and briefs always come out of the notch.

## Screens

**Home.** Words today, speed against typing, time saved and the apps you talk in.

<img src=".github/screens/home.png" width="860" alt="Lapis's Home page: words dictated today, speed against typing, time saved and the apps you talk in">

**Meetings.** The recap and the transcript, with names, after a call.

<img src=".github/screens/meetings.png" width="860" alt="A meeting with its summary, decisions, action items and a transcript split by speaker">

**Style.** A tone for each app, with an example of how the same thing comes out.

<img src=".github/screens/style.png" width="860" alt="The Style page: a tone picker for Discord, Chrome, Linear, Mail, Messages and Notes">

**Stats.** Words, speed, streaks and a few fun facts.

<img src=".github/screens/stats.png" width="860" alt="The Stats page: time talking, time saved, words per minute and streaks">

The screens use sample data. `make shots` makes them again, `make promo` the images in [`brand/`](brand).

## Usage

| Action | How |
|---|---|
| Start dictating | Double-tap right `⌘` |
| Stop and paste | Tap right `⌘` |
| Cancel | `Esc` twice |
| Command | Double-tap right `⌥`, speak, tap right `⌥` |
| Brief me | `⌥⌥` and "brief me" or "cosa ho domani?" |
| Translate | Double-tap right `⇧`, speak, tap right `⇧` |
| Take meeting notes | **Take Notes** on the call pill, or from the menu bar |
| Type a note during a meeting | `⌥⌘N` (with the floating panel on) |
| Notes for a meeting in the room | **In Person** in the menu bar, or **Take Notes → In Person** in Meetings |
| Open Lapis | Menu bar icon. Pages are `⌘1` to `⌘8`. |
| Settings | `⌘,` |

## Pages

| Page | What's there |
|---|---|
| **Home** | Today's words, time saved and your speaking speed |
| **Stats** | Words over time, speed, apps you dictate into, fun facts |
| **History** | Every dictation, searchable, with the app and engine. Click one, then ⌘C to copy it or Delete to remove it |
| **Meetings** | The next meeting from Calendar, then calls by day. A meeting opens full page with the recap and the transcript (You, Person 1, Person 2… click a name to see what they said, confirm a guess like "Luca?", pick a name or merge them with another voice), Ask, Improve, the follow-up email, Reminders, the recording, and a search in its words |
| **Dictionary** | Words and names it should always get right |
| **Snippets** | Short phrases that expand into longer text |
| **Style** | The tone for each app, with examples and editable instructions |
| **Commands** | Your saved commands and your own sites to open and search |

## iPhone

*Beta.* The iPhone app reads the same Lapis folder in iCloud Drive, so every meeting taken on the Mac is there, and the other way round.

<img src="brand/promo/iphone.png" width="860" alt="Lapis on the iPhone: the keyboard dictating in a chat, recording in the room, the meetings and a meeting's notes">

- **Meetings, History, Stats and Settings** tabs, with the same meeting page as the Mac: recap, transcript, names, the recording, Ask.
- **Take notes in the room.** Record a meeting with the phone on the table. The words show up as they're said, a new line each time the voice changes, in Italian and English at once. The newest line is on the Lock Screen and in the Dynamic Island, with Stop. A recording cut off by closing the app comes back on the next launch, to be written or thrown away.
- **Transcribe a recording** picked from Files, one or several at once.
- **The Lapis keyboard** *(very beta)*. Talk in any app: the text is cleaned up as on the Mac and goes in where you're typing. Tap a wrong word to fix it, or switch to the letters. The first tap opens Lapis to start the mic, which then stays ready in the background for five minutes. Turn it on from Settings → Keyboard. It's new and still rough in places.
- **Edit by voice** *(alpha, off unless you turn it on)*. With Settings → Keyboard → Edit by Voice on, the wand on the keyboard changes the last dictation by what you say: "more formal", "in English", "drop the last sentence". Undo puts it back. It needs a text service (Groq, Claude…).
- **Ask** opens out of its button at the top into a bar at the bottom.
- **Milestones** as cards that tilt with the phone.
- **Battery** *(alpha)*, in Settings: what a recording costs an hour, with the phone locked or not.
- **Face ID lock**, off unless you turn it on.

**Settings → Services** picks where speech and text go, as on the Mac, and takes the keys: one typed on the phone is on the Mac too, through iCloud Keychain. Parakeet is downloaded in Settings to transcribe on the phone.

## Speech engines

**Settings → Speech → Speech goes to** (on the iPhone, **Settings → Services**) picks the online service:

| Service | Model | Notes |
|---|---|---|
| Groq | Whisper large v3 turbo | Default. Free within Groq's daily limit. |
| OpenAI | `gpt-transcribe` | Paid. Your Dictionary as keywords. *Alpha: not tried live yet.* |
| ElevenLabs | Scribe v2 | Paid. Keeps Italian and English in the same sentence. |
| Deepgram | Nova-3, multilingual | Paid by the minute. Your Dictionary as key terms. *Alpha: not tried live yet.* |
| AssemblyAI | its default | Paid. Slower: best for recordings and meetings. *Alpha: not tried live yet.* |

Or on the Mac itself:

| Engine | Where it runs | Notes |
|---|---|---|
| Parakeet | This Mac | 630 MB download. About 0.1 s per sentence. |
| Whisper large v3 turbo | This Mac | 630 MB download. 1 to 3 s per sentence, uses your Dictionary as hints. |
| Apple speech | This Mac | Built in. Last resort when offline. |

Cleanup, commands, meeting recaps and follow-ups go to the service in **Settings → Speech → Text goes to**. Each has a quick model (cleanup, commands) and a bigger one (recaps, names, follow-ups), changed in Advanced. OpenAI, Gemini and Mistral are *alpha*: not tried live yet.

| Service | Quick | Bigger |
|---|---|---|
| Groq | `qwen/qwen3.8-27b` | `openai/gpt-oss-120b` |
| Claude | Haiku 5.5 | Opus 5.5 |
| OpenAI | `gpt-6-luna` | `gpt-6.2-sol` |
| Gemini | `gemini-3.5-flash-lite` | `gemini-3.8-flash` |
| OpenRouter | `google/gemini-3.5-flash-lite` | `google/gemini-3.8-flash` |
| Mistral | `mistral-small-latest` | `mistral-medium-latest` |

When the chosen one fails or has no key, Groq takes over, then the text model on the Mac (**Settings → Speech → Text on this Mac**):

| Text model | Where it runs | Notes |
|---|---|---|
| Apple Intelligence | This Mac | Built in on Macs that have it. Lighter: punctuation and filler words, your words kept as they are. |
| Your own model | This Mac, or a machine you choose | Ollama, LM Studio, llama.cpp: any server with OpenAI's chat API. Gets the same cleanup instructions as Groq (tone per app, your Dictionary, "new line"). If it doesn't answer, Apple Intelligence does. |

To use your own model with Ollama: install it, run `ollama pull qwen3:8b` (or any model your Mac can hold), pick **Your own model**, and press **Check**. The address is `http://localhost:11434/v1` unless you change it (LM Studio's is `http://localhost:1234/v1`). Long meetings are summarised in small parts, since a local server often reads only a few thousand tokens at a time. Commands (right ⌥) and translation still need an online service.

With an online service chosen, the Mac takes over when you're offline or the service is slow (or, for Groq, out of free requests). *Only this Mac* (speech, cleanup and recaps never leave the Mac). With *Only this Mac*, a speech model downloaded and your own model or Apple Intelligence for the text, nothing goes over the internet; Claude's pass on meeting names and Ask are off.

## Install

Lapis uses [XcodeGen](https://github.com/yonaskolb/XcodeGen), so the `.xcodeproj` isn't in the repo.

```bash
brew install xcodegen
git clone https://github.com/filippocappa/lapis.git
cd lapis
make install      # Release build into /Applications, then launch
```

`make run` builds and launches a Debug copy instead. The iPhone app is the `LapisPhone` scheme in Xcode.

Add your [Groq](https://console.groq.com/keys) key in **Settings → Speech** (or pick another service there and add its key: **Save and test** checks it). For name fixes in meeting notes, add an [Anthropic](https://console.anthropic.com/settings/keys) key in **Settings → Meetings**. Keys are stored in iCloud Keychain, so the iPhone app has them too.

> [!IMPORTANT]
> On first launch Lapis asks for **Microphone** and **Accessibility** (to paste and read the selection). Meeting notes also need **Screen & System Audio Recording**, only to hear the call app.

> [!TIP]
> Build with your **Apple Development** identity (set in `project.yml`). With ad-hoc signing, macOS treats every rebuild as a new app and asks for the permissions again.

### Requirements

- macOS 26 or later, iOS 26 or later for the iPhone app
- Xcode 27 / Swift 6
- A free Groq API key (or a key for OpenAI, ElevenLabs, Deepgram, AssemblyAI, Claude, Gemini, OpenRouter or Mistral), or a local model downloaded in Settings

## How it works

```
right ⌘ ×2 ──▶ mic ──▶ compress ──▶ Groq Whisper ──▶ cleanup (Groq, tone per app) ──▶ paste
                          │              │
                          │              └─ slow or offline ─▶ Parakeet / Whisper on the Mac / Apple
                          │                                     then cleanup with Apple Intelligence
                          │                                     or your own model (Ollama…)
                          └─ after 15 s, earlier parts are sent at each pause
```

1. **Listen.** The mic records while you talk. After 15 seconds, the audio so far is sent at your next pause, so the end goes faster.
2. **Transcribe.** Groq's Whisper gets the compressed audio. With a speech model on the Mac, if Groq hasn't answered after about 1.5 seconds the Mac starts too, and the first one done wins (the pill says so). Without one, Groq gets 5 to 12 seconds before Apple's speech takes over. With no internet the Mac does it straight away.
3. **Clean up.** The text goes to a Groq language model with the tone set for the app you're in and your Dictionary. If Groq is slow the text model on the Mac (Apple Intelligence or your own) starts too after about a second; offline or with *Only this Mac*, it does it alone.
4. **Paste.** It's pasted at your cursor and saved to History.

Meetings use a Core Audio process tap to hear only the call app, plus the mic. Each piece of the mic is compared with the call audio at the same moment, and what is only the speakers' echo is silenced, so a call without headphones doesn't put the other side's words under "You". Both sides are transcribed about every 25 seconds, with Parakeet on the Mac when it's downloaded (Groq otherwise), into a Markdown file in the Lapis folder in iCloud Drive. In person there's no call app: only the mic, and every voice it hears goes through the same telling apart. A small CTC model checks the names from the Dictionary and Calendar against the audio of each piece. While it records, FluidAudio's streaming Sortformer guesses who's talking, about a second behind, for the Live panel and the first split of the transcript. When the call ends, FluidAudio's offline speaker models tell apart the voices on the other side again from a temporary file, which is more accurate: they look for at least as many voices as were heard live, and as were invited in Calendar. Short replies and stretches the voice turns miss are matched to the voice they sound like. Voices you've named are kept as voice prints (numbers, not audio) and matched in later meetings. With an Anthropic key, Claude then fixes misheard names in the transcript and says who Person 1, Person 2… are when the conversation makes it clear (someone is called by name, or introduces themselves). Then the recap is written from the named transcript, by Groq, your own model or Apple Intelligence. With *Keep the recording* on (Settings → Meetings), the two sides are mixed into one AAC file in `Recordings` next to the notes, named by the meeting's start time; with it off, no audio is saved.

## Project structure

`Shared/` is compiled into both the Mac app and the iPhone app; everything under `Lapis/` is the Mac app only.

| Folder | Responsibility |
|---|---|
| `Shared/Core/` | Meeting notes, imports, Ask, follow-up, the meeting file format, live words, spoken formatting, settings, stats, styles, History's data |
| `Shared/Engine/` | Groq, Claude, the other services (`Providers`, `CloudSpeech`), local speech (Parakeet, Whisper), Apple speech, Apple Intelligence, audio files and 16 kHz clips, Calendar, voices |
| `Lapis/App/` | Entry point, menu bar and window setup |
| `Lapis/Core/` | Dictation and meeting controllers, backup, permissions, the pre-meeting notice |
| `Lapis/Engine/` | Hotkeys, the mic, system audio tap, call detection, people on the call, screen reading, pasting, commands |
| `LapisPhone/` | The iPhone app: tabs, recording in the room, iCloud files, Face ID lock |
| `LapisKeys/` | The iPhone keyboard, and `KeyLink`, how it asks the app to listen |
| `LapisLive/` | The iPhone's Lock Screen and Dynamic Island while recording |
| `Lapis/UI/Main/` | The main window pages |
| `Lapis/UI/Pill/` | The pill and the notch island |
| `Lapis/UI/Settings/` · `Onboarding/` · `MenuBar/` | Settings, first launch, menu bar menu |
| `Lapis/Resources/` | Info.plist, entitlements, app icon, start and stop sounds |
| `brand/` | The promo images and the script that draws them |

## Dependencies

- [FluidAudio](https://github.com/FluidInference/FluidAudio) for Parakeet and for telling voices apart in meetings
- [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift) for Whisper on the Mac

Everything else is Apple frameworks: AppKit, SwiftUI, AVFoundation, Core Audio, Speech and Foundation Models (Apple Intelligence).

## Changelog

What's changed, in plain words: [CHANGELOG.md](CHANGELOG.md).
