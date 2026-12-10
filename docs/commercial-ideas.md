# What the commercial apps do (Dec 2026)

Researched 3 Dec 2026 from each app's site, changelog, pricing and 2026 reviews; none was used first-hand. Many reviews are written by rival apps, and accuracy and speed figures are the vendors' own. The open-source apps are in [open-source-ideas.md](open-source-ideas.md).

## Across all of them, in order

1. **Notes you type during the call, merged into the recap.** Granola's whole product, also Anarlog's. Otter's and Fathom's highlights and a "mark this" key are the light version. `MeetingNotes.swift`, `MeetingPage.swift`, `MeetingFile.swift`.
2. **Recap templates by meeting type**, a default per calendar series, and a recap language. Granola, Fathom, Fireflies, Wispr Notetaker (also Meetily, Anarlog). `MeetingNotes.swift`.
3. **Edit the last dictation by voice on the iPhone keyboard** ("make it shorter", "translate it"), with undo. Aqua. `LapisKeys/`, `Dictate.swift`.
4. **Names on screen as spelling hints in plain dictation.** Wispr, Aqua. Today Lapis reads the screen only for the assistant (`DictationController.swift` line 638), not to help spell names in a normal take. `ScreenContext.swift`, `Groq.swift`.
5. **Modes per app and website**, each with its own model, prompt and key. Superwhisper, Monologue, Wispr (also VoiceInk, OpenWhispr). `Styles.swift`.
6. **A brief on request and a daily brief** from Calendar and open action items. Otter, Granola, Fireflies. `MeetingBrief.swift`.
7. **Read-only MCP or CLI over the Markdown meetings**, so Claude Code can read them. Granola, Fireflies, Otter, Fathom, Aqua, Monologue (also FluidVoice, Anarlog).
8. **Talk share and questions per speaker.** Fireflies. Cheap from the turns we keep. `MeetingFile.swift`.
9. **Slide screenshots during a call.** Otter. `MeetingController.swift`.
10. **Small ones:** mic-silent warning, "speaking another language?" card, text replacement on the keyboard with Space to expand and Backspace to undo, start and stop sounds (Wispr); import from Wispr, Aqua, Granola, Otter (Superwhisper); consent message in the call chat (Fathom, Anarlog); live text while you speak (Aqua, Superwhisper).

Already in Lapis, though one report counted it missing: plain-text search across all meetings (`MeetingsView.swift`, `filtered`), self-corrections in the cleanup prompt (`Groq.swift`), ask across meetings (`MeetingAsk.swift`).

## What users complain about everywhere

- The visible bot and consent: Otter and Fireflies both face voiceprint and wiretap suits.
- Speaker labels merging people or wrong names at 3+ people (Granola, Fireflies, Otter, Fathom).
- Cloud only, lag and outages (Wispr, Aqua, Willow); lost long takes.
- Credits, minute caps, shrinking free plans, billing and cancellation (Otter, Fireflies, Fathom, Aqua, Monologue).
- Weak on mixed languages.
- Cleanup that silently changes meaning (Superwhisper).

These are where Lapis already stands: no bot, names from Calendar, tiles and voices, Italian and English per sentence, echo removal, cloud and on-device raced, no account and no subscription, notes as Markdown in iCloud.


## Granola — granola.ai
Bot-free AI meeting notepad: you jot rough notes in the call, and Granola merges them with the transcript into a clean note. Mac, Windows (Jun 2025), iPhone (Apr 2025), Android (Jul 2026), Apple Watch (Jul 2026). Free Basic (30 days of history), Business $14/user/month, Enterprise $35. People pick it for note quality, no visible bot, and no audio stored.

### Worth taking, in order
1. **Typed notes during the call, merged into the recap.** Granola's core. You type bullets, it expands them using the transcript and weights your lines over its own guesses. For Lapis this is the biggest gap (the open-source notes say the same: no typed notes today). Effort: medium. Touches `Shared/Core/MeetingNotes.swift` (prompt), `Shared/UI/MeetingPage.swift` (a text box, Mac and iPhone), `MeetingFile.swift` (a Notes section in the Markdown).
2. **Recap templates and Recipes.** Custom note templates are free; Recipes (Sep 2025, about 29 built in) are saved prompts you run with "/" in chat after a meeting. Gives us a standup, sales call, 1:1 and "my own" recap without code per case. Effort: small to medium. `MeetingNotes.swift`, `MeetingAsk.swift`, a picker on the meeting page.
3. **Edit notes by asking** (Jul 2025: "make it shorter", change tone). Our Ask only answers. Effort: small to medium. `MeetingAsk.swift`, `MeetingPage.swift`.
4. **MCP server and local access for your notes.** Feb 2026 MCP for Claude, ChatGPT, Cursor, Claude Code; later an API with note and transcript search. Our notes are plain Markdown in iCloud, so a small read-only MCP or CLI would be cheap and lets Claude Code read meetings. Effort: medium. New small target; reads the iCloud folder.
5. **Chat across everything with inline citations.** Agentic chat (Apr 2026), people and company views, chat about a person. We have Ask your meetings with links; add per-person and per-company pages built from names we already know. Effort: medium. `MeetingAsk.swift`, Meetings list.
6. **Agent brief / daily summary and a yearly recap.** Daily digest of your work for agents (Nov 2026), "Crunched" year recap (Dec 2026). Cheap with our existing archive and our five-minute brief. Effort: small. `MeetingBrief.swift`.
7. **Delete part of a transcript** (Jan 2026). We can fix lines by hand; add delete of a range for private moments. Effort: small. Transcript editing view.

### What they do that we don't (the rest)
- Team features: Team Folders, Spaces, shared-with-me, link sharing, @mentions, workspace dictionary. Not a fit for one person.
- Integrations: Slack, Notion, HubSpot, Salesforce, Attio, Pipedrive, Zapier (8,000+ apps). A "run a command when a meeting ends" hook would cover much of this cheaply.
- Phone call notes, Apple Watch and Android apps, Windows, 32 languages and mixed-language meetings.
- File upload as chat context; SOC 2 Type 2, SSO, retention policies, HIPAA on Enterprise.

### What users complain about
- No audio kept, and transcripts can't be corrected (only deleted). We have hand-fixing, and we could keep audio optionally.
- Speaker labels unreliable with three or more people; names and company names often wrong. This is where we are strongest.
- Training on your data is on by default on Basic and Business; consent is all on you with silent capture.
- Occasional silent failures: app seems to capture, no notes appear.
- Basic limited to 30 days; $14 a month seen as steep; no import of recorded files; capture starts by hand for each meeting (reviews; the changelog suggests calendar suggestions came Dec 2025).

### Where Lapis is ahead
- Speaker names from Calendar, Zoom and Meet tiles and remembered voices, plus live lines per person in Italian and English mixed per sentence.
- Echo removal on calls without headphones.
- Dictation everywhere (hotkey, iPhone keyboard), which Granola lacks beyond "voice typing".
- Import of audio or video files, editable transcripts, follow-up email and Reminders actions.
- Notes are plain Markdown in iCloud, no account, no subscription, on-device speech option.

### Sources
- [Granola pricing](https://www.granola.ai/pricing)
- [Granola changelog](https://www.granola.ai/docs/changelog)
- [Granola integrations](https://www.granola.ai/integrations)
- [Granola free vs paid](https://www.granola.ai/blog/granola-free-vs-paid-features-each-plan)
- [tl;dv review](https://tldv.io/blog/granola-review/)
- [Business Dive review](https://thebusinessdive.com/granola-review)
- [Meeting Notes Review](https://meetingnotesreview.com/granola-review)
- [Bluedot review](https://www.bluedothq.com/blog/granola-review)

Not verified: how the enhance step weights notes (no help-center page read), exact Recipe count (one review), Slack plan tier (sources disagree), whether the dates in the fetched changelog are accurate beyond that page, and whether any review is from real long-term users.


## Fireflies — fireflies.ai
Cloud meeting assistant: a bot joins Zoom, Meet and Teams (since Nov 2025 also a botless desktop app, a Chrome extension and phone apps), then transcribes, summarises and feeds CRMs and chat tools. Free, Pro $10, Business $19, Enterprise $39 per seat per month billed yearly ($18 and $29 monthly for Pro and Business). People pick it for the free unlimited transcription, 100+ languages, deep CRM sync and team search. Since Nov 2026 it sells "Fred", an AI teammate across meetings, email and Slack.

### Worth taking, in order
1. **Meeting search across all meetings, with a jump to the moment.** Their search finds a phrase across months and links to the timestamp, free on every plan. We search inside one meeting and Ask answers across meetings, but no plain keyword search over the whole archive. Small to medium. Meetings list in the Mac app, reading the Markdown files in iCloud, and the timestamp links Ask already makes.
2. **Talk time, questions and sentiment per speaker.** Their meeting page shows each person's share of talk, questions asked and a positive/neutral/negative split (Business plan). We already have per-voice turns with times, so talk share and question count are cheap to compute locally. Small. `Shared/Core/MeetingFile.swift` for the numbers, `Shared/UI/MeetingPage.swift` for a small strip. Skip sentiment unless it is free from the recap call.
3. **Recap shapes by meeting type.** Their custom summary sections and AI Skills pick a format (sales call, standup, interview). Same as Meetily's templates already on our list, so one change covers both. Small to medium. `Shared/Core/MeetingNotes.swift`.
4. **Soundbites: save a quoted stretch with its audio.** Select lines, keep a named clip with audio, share it. We already keep the call audio and play from any line. Medium. `MeetingPage.swift`, share as an audio file plus text.
5. **A morning brief and meeting prep.** Daily Brief rolls meetings, email and Slack into one digest. We have the five-minute pre-meeting note; a daily one from Calendar plus open action items is a small extension. Small. `MeetingBrief.swift`.
6. **MCP or local API over the meetings.** Their MCP server lets Claude, ChatGPT and Cursor query transcripts and action items. Already noted as optional in our open-source list; Markdown in iCloud means a tiny read-only MCP is easy. Medium, low priority.

### What they do that we don't (the rest)
- Bot that joins by itself from the calendar, so it records when your laptop is shut. Also a video recording with the bot.
- Topic trackers (keywords counted across calls), team analytics, scorecards (MEDDIC, BANT).
- CRM autofill and Deal Intelligence for HubSpot and Salesforce; about 30 CRMs receive notes; Zapier, Slack, Notion, 240+ connected apps.
- Live Assist: real-time answers, coaching and translation during the call.
- Fireflies Talk: free dictation in any app with a Command Mode spoken to Fred, 90+ languages. This is our other half; their quality in noise was reported weak.
- Email and Slack assistants, Voice Agents that take calls, Scheduler, Clips screen recorder, a "Fly" phone-back hardware recorder (announced, due 2027).
- Teams: sharing links, channels, permissions, HIPAA, SSO. Skip for us.
- Windows, Android, a web app, a public API.

### What users complain about
- AI credits run out (20 to 50 shared team credits, then paid packs; auto-renewing add-ons). A flat price with no meter is a selling point.
- The bot: shows in the participant list, joins unexpected meetings, the Mac app joined with auto-join off. We have no bot and ask first.
- Wrong speakers in calls of six or more, an invented third speaker, swapped labels, poor with accents, jargon and names.
- Trial billing: card needed, auto-subscribes, cancelling is awkward; some reports of being charged.
- Exports behind a paid plan; one calendar per account; support through an AI bot.
- Privacy: two BIPA lawsuits (Dec 2025, Mar 2026) over voiceprints collected without consent. Ours are remembered locally, which is worth saying.
- Interface mostly English; Italian is supported but not their main language.

### Where Lapis is ahead
- No bot, no account, no credits; notes are plain Markdown in your own iCloud, free to export.
- Speaker names from Calendar, Zoom and Meet tiles and remembered voices, with "Luca?" guesses to confirm; theirs mislabels.
- Echo removal on calls without headphones; live lines per voice in mixed Italian and English.
- Dictation with per-app tone, commands on a selection, screen-aware replies, in one native app, plus the iPhone keyboard.
- Cloud or fully on-device speech.

### Sources
- [Fireflies pricing](https://fireflies.ai/pricing)
- [tl;dv, Fireflies review 2026](https://tldv.io/blog/fireflies-review/)
- [eesel, Fireflies review 2026](https://www.eesel.ai/blog/fireflies-ai-review)
- [Fireflies Fred announcement, 11 Nov 2026](https://www.manilatimes.net/2026/11/11/tmt-newswire/globenewswire/firefliesai-evolves-from-ai-notetaker-to-ai-teammate-in-its-most-significant-expansion-to-date/2467648)
- [Search summary of 2026 launches and reviews](https://scribbl.co/post/fireflies-ai-review)

Not verified: I never reached Fireflies' own changelog or help center (only the pricing page loaded), so 2026 launch dates come from press and review sites. Review sites disagree slightly on plan limits. Topic tracker and talk-time details are from one review, not their docs. I did not test the product.


## Otter — otter.ai
Meeting assistant for web, iOS, Android, and since April 2026 a Mac and Windows desktop app. Free (300 min/month, 30 min per meeting), Pro $8.33 to $16.99, Business $19.99 to $30 per user per month. People pick it for the live transcript that others can open, the Zoom/Meet/Teams bot, and AI Chat across all meetings.

### Worth taking, in order
1. **Pre-meeting brief on request, plus "what is open" from past calls.** Otter's Work Mode (Oct 2026) builds a brief from past conversations, open action items and connected files. We already notify 5 minutes before with last-time notes. Add a "Brief me" button on the Upcoming card that runs the same data through the model on demand. Small. `MeetingBrief.swift`, Meetings page.
2. **Share a live transcript link.** Otter's notetaker posts a link in the call chat; guests watch the transcript live and can highlight and comment. For us a read-only page needs a server, so the cheap version is sharing the finished Markdown or PDF to a chat from the meeting page, plus an iCloud share link to the file. Small for the cheap version, large for true live. `MeetingPage.swift`, `MeetingFile.swift`.
3. **Highlights and comments on transcript lines, feeding the recap.** Otter has a Takeaways panel that turns highlights into action items. Tap a line to star it or add a note; the recap prompt weighs starred lines. Pairs with the typed-notes gap in open-source-ideas. Medium. `MeetingPage.swift`, `MeetingNotes.swift`, Markdown format.
4. **Screenshots of shared slides during a call.** Otter captures each new slide or screen share and puts it in the transcript timeline. We hold the call audio tap already; ScreenCaptureKit window grabs when the picture changes, with a thumbnail row in the meeting and a line to the recap. Medium. `MeetingController.swift`, `MeetingFile.swift` (images next to the .md in iCloud).
5. **Desktop auto-recording from mic activity.** Otter (Aug 2026) starts when the mic turns on. We detect call apps already; check that a mic-active signal covers calls in apps we don't list (browser tabs, WhatsApp). Small. `MeetingController.swift`.
6. **Voice agent for questions mid-call ("Hey Otter").** Answers aloud-triggered questions from the web and documents. Skip the bot; the cheap form is a hotkey that asks about the meeting so far, using Ask. Medium. `MeetingAsk.swift`.
7. **MCP server over our meetings.** Otter exposes meeting history to Claude and ChatGPT. Already noted as optional in the FluidVoice list. Medium.

### What they do that we don't (the rest)
- Bot joins and records for you, so you can skip the call (OtterPilot, Meeting Agent). We have no bot by design.
- Teams workspace, shared folders, channels, admin controls, SSO, API and webhooks.
- Integrations: Salesforce, HubSpot, Zapier, Notion, Slack; AI Chat connectors via MCP to Gmail, Drive, Jira (Enterprise).
- Work Mode drafts proposals, CRM updates and follow-ups; Live Assist gives private coaching tips in the call window (sales and recruiting playbooks).
- Custom vocabulary pools per team; 17 languages (one per recording, no mixing as far as I could tell).
- Chat across all meetings with metered queries (we have this).
- Export docx and srt, playback to 3x with skip silence.

### What users complain about
- Plan caps: Pro was cut from 6,000 to 1,200 minutes in 2024 at the same price; free is 30 min per meeting and 3 imports for life. Chance: no minute limits.
- Billing and cancellation: surprise annual renewals, repeated charges, many Trustpilot and BBB complaints.
- Speaker labels merge people, worse with accents and crosstalk.
- Privacy and consent: the visible bot joining uninvited, and the consolidated class suit (N.D. Cal.), where an August 2026 ruling let wiretap and voiceprint claims proceed (allegations only).
- Support redirects; Trustpilot about 3.3 to 3.8 against G2 4.4.
- English-first: weak on mixed languages.

### Where Lapis is ahead
- No bot, no consent friction for the other side; echo removal without headphones.
- Speaker names from Calendar, Zoom and Meet tiles and remembered voices.
- Live lines per voice with Italian and English mixed per sentence.
- Dictation anywhere on the Mac and an iPhone keyboard; Otter has none.
- Notes are plain Markdown in iCloud, local or cloud speech, no minutes cap, no subscription.
- Ask-the-meeting links to the minute; follow-up email and Reminders actions.

### Sources
- [Otter Q4 2026 launch (Work Mode, Live Assist)](https://otter.ai/blog/otter-rethinks-the-meeting-new-ai-preps-you-coaches-you-and-follows-through)
- [Otter pricing page](https://otter.ai/pricing)
- [Otter 2026 timeline via search summary (Fast Company, NoJitter)](https://www.fastcompany.com/91633159/otter-ai-is-moving-beyond-transcription-and-deeper-into-your-workday)
- [Help center: automated slide capture](https://help.otter.ai/hc/en-us/articles/5093321813911-Automated-Slide-Capture-Overview)
- [Help center: Notetaker settings, live transcript link](https://help.otter.ai/hc/en-us/articles/13675989227543-Manage-your-Otter-Notetaker-settings)
- [Computerworld: voice-activated agent](https://www.computerworld.com/article/3853655/otter-ais-voice-activated-ai-agent-can-answer-questions-during-online-meetings.html)
- [Javis review, features and lawsuit](https://javisreview.com/review/otter-ai-review-2026/)
- [Pricing and complaints roundup](https://aginsi.com/review/otter-ai-pricing)


## Fathom — fathom.video
AI meeting notetaker (now fathom.ai, bought by Superhuman in Sept 2026). Mac, Windows, Chrome extension, iOS app (Oct 2026), for Zoom, Meet, Teams, Slack Huddles. Free forever with unlimited recording, transcripts, instant summaries and clips; Premium $16-20, Team $15-19, Business $25-34 per user a month. People pick it for the free tier and for a summary that arrives seconds after the call.

### Worth taking, in order
1. **Recap templates by meeting type.** Fathom has 15+ summary templates (sales, BANT, 1:1 and so on) and "meeting types" that pick a default template. Our recap is one fixed shape. Small to medium. `Shared/Core/MeetingNotes.swift` (prompt), a picker in `Shared/UI/MeetingPage.swift`; later a default per Calendar series (`MeetingBrief.swift`).
2. **Highlight a moment during the call.** A button or key marks "this matters"; the mark shows in the notes and can be shared as a clip. Fathom removed its in-meeting highlight summaries in June 2025 but kept highlights, also in the API. For us: a hotkey or iPhone button that stores a timestamp, listed first in the recap. Small. `MeetingController.swift`, `MeetingFile.swift`.
3. **Consent notice in the call chat.** Fathom enforces a chat message for bot-free meetings (Sept 2026), plus a consent email. We record without a bot, so this is the trust gap. Anarlog already does it by Accessibility. Medium. `MeetingController.swift`.
4. **Summary language setting.** Default summary language (Auto or one of 7), translated summaries and action items. Matches our Italian and English mix. Small. `MeetingNotes.swift`.
5. **Share a link or clip.** Fathom clips and playlists are its viral loop. Ours has Markdown, text and PDF export only. A share needs hosting, so only the copy-summary-with-timestamps part is cheap. Medium to large.

### What they do that we don't (the rest)
- Video recording of the call and playback with transcript sync (bot or full capture).
- CRM sync (HubSpot, Salesforce, Asana), Zapier, public API, webhooks, MCP for Claude and ChatGPT.
- Team workspace: folders, comments, trackers (competitor, objection alerts), deal view, AI scorecards and coaching, SSO, HIPAA.
- Live summaries during a meeting (April 2026). We show live lines, not a live summary.
- Transcription in about 38 languages; we do two.
- Custom dictionary for accuracy (May 2025). We have a Dictionary too.
- Rewards points, referrals.

### What users complain about
- Free plan shrank: advanced summaries limited to a few calls a month (5 per month since Feb 2025); Ask Fathom across calls looks back two weeks only on free. Chance: everything free for the user's own keys.
- The visible bot, and bot not admitted. Bot-free is still beta, Mac only, and reportedly paid.
- Misspelled names, dropped sentences, tasks given to the wrong person, generic follow-up emails (Unite.ai review).
- No audio or video file upload.
- Speaker labels slip in big calls; accuracy drops on jargon.
- Fewer integrations than Fireflies (about 30 against 200+).

### Where Lapis is ahead
- No bot at all, and capture works on video-less calls and in the room.
- Names from Calendar, Zoom and Meet tiles, and remembered voices, versus names from the invite.
- Live per-speaker lines, Italian and English mixed per sentence.
- Echo removal without headphones.
- Dictation, keyboard and commands; Fathom has none.
- Upload a recording; Fathom can't.
- Ask-the-meeting across all meetings is free of a lookback limit; local Markdown in iCloud, own keys, on-device option.

### Sources
- [Fathom pricing](https://fathom.ai/pricing)
- [Fathom release notes](https://help.fathom.video/en/articles/6220097)
- [Fathom 3.0 press release](https://www.businesswire.com/news/home/20260415965820/en/Fathom-Unveils-Major-Platform-Update-Adding-Bot-Free-Capture-Account-Wide-Meeting-Insights-and-Widely-Expanded-LLM-Integrations)
- [Unite.ai review](https://www.unite.ai/fathom-review/)
- [Anarlog: Fathom complaints](https://anarlog.so/blog/fathom-ai-complaints/)
- [Fireflies review of Fathom](https://fireflies.ai/blog/fathom-ai-notetaker)

Not verified: exact free-plan caps (sources disagree), whether a highlight button still exists in the live UI, clip details (the release notes don't mention clips), direct Reddit threads (none found), and the pricing page's per-plan "limited use" labels.


## Wispr Flow — wisprflow.ai
Cloud dictation app for Mac, Windows, iPhone and Android, plus (since Aug 2026) a bot-free meeting Notetaker on Mac, Windows and iPhone. Free: weekly word cap (about 2,000 words) and a limited meeting allowance. Pro: $15 a month or $12 annual. Growth and Enterprise add SSO, admin controls, audit logs, HIPAA with a BAA. People pick it for clean, punctuated text in any app, 100+ languages, and the same product on every device.

### Worth taking, in order
1. **A "Speaking a different language?" nudge and a quick language switch.** Flow notices dictation outside your chosen languages and shows a card (Nov 2026). Lapis mixes Italian and English already, but a third language (a name, a quote, a call in French) is not offered. Small. Settings language list, `DictationController.swift`.
2. **Spoken-name boost from the screen.** Flow reads the field text, on-screen names, conversation participants and coding file names, and feeds them to the model; Canto-2 claims 69% of hard names right. Lapis has screen context for commands but check whether plain dictation also gets names from the window. Medium. `ScreenContext.swift`, `Groq.swift` cleanup message.
3. **Mic-silent warning during dictation.** Flow warns the moment the mic hears nothing (Oct 2026). Small. `AudioRecorder.swift`, `DictationController.swift`.
4. **Keyboard polish on iPhone.** Start and stop sounds on keyboard dictation, and text replacement: a saved shortcut expands when you press Space, Backspace brings the abbreviation back (Nov 2026). Lapis has snippets on Mac; the Space-expand and Backspace-undo on the keyboard would be new. Small to medium. `LapisKeys/`.
5. **Whisper mode.** Quiet speech close to the mic comes out clean (guides say 92 to 95% accuracy against 97%). Mostly a quiet-audio gain and a model that tolerates it. Medium, measure first. `AudioRecorder.swift`.
6. **Hands-free with auto-segmentation and a wake word ("Hey Flow").** Sources disagree on exactly what the wake word does. Large, low priority. `Hotkey.swift`.
7. **Meeting extras:** regenerate the recap in another language, reusable "skills" (type "/" for a saved prompt) across one or many meetings, @people with contact cards. Overlaps Meetily and Anarlog items already listed. Small to medium. `MeetingNotes.swift`, `MeetingAskView.swift`.

### What they do that we don't (the rest)
- Android and Windows apps; shared team dictionary, snippets and billing; SSO, SCIM, audit logs, admin policy that locks Context Awareness off.
- MCP and app connectors on Pro. Perplexity-style voice search when Command Mode has no selection.
- Their own speech model (Canto, Sep 2026; Canto-2 error rate 9.9% to 6.3%, a third fewer errors across 14 languages). Dictionary terms are used only when spoken.
- Website-aware styles (formal in Gmail, casual in WhatsApp) by app category and site. Lapis styles are per app only.
- Movable Flow Bar, dark mode, custom mouse and keyboard shortcuts, virtual mic selection.
- Notetaker on iPhone: widgets, Control Center, Action Button, background recording, offline transcription, sync with desktop. Imports Otter transcripts.
- SOC 2 Type II and ISO 27001 certificates, Privacy Mode on every plan.

### What users complain about
- Latency: about 1 to 2 s after stop in reviews, 8 to 10 s startup in one 90-day review, multi-day incident 27 May to 3 June 2026. Chance: Lapis races cloud and on-device and sends long takes in parts.
- Cloud only, no offline mode.
- Heavy Windows app (Electron, around 800 MB idle), freezes in the target app.
- iPhone: the app must be re-opened and you swipe back each time; breaks with the Apple or an external keyboard; long takes lost with AirPods; sessions capped near 5 minutes. Chance: our app holds the mic warm for 5 minutes. Check ours for long takes with AirPods.
- Privacy worries: reads text around the cursor, early policy about training, app re-adding itself to startup. Trustpilot 2.7 against G2 4.5.
- Weekly cap on free, $144 a year, slow support.

### Where Lapis is ahead
- Runs on the Mac: on-device Parakeet or Whisper, and local cleanup, so it works offline and sends nothing if you choose.
- Italian and English mixed in one take, with spoken formatting in both; Wispr is strong in English and broad elsewhere, but I found nothing on per-sentence mixing.
- Meetings: speaker names from Calendar and Zoom or Meet tiles, voices remembered, live lines per person, echo removal without headphones, ask-the-meeting, follow-up email, Reminders. Wispr's Notetaker only recently added Teams and Meet speaker detection.
- Translate on its own key, commands that read the screen with a picture, dictionary learned from edits (Wispr has this too).
- Self-correction ("no wait, Wednesday") is already in the cleanup prompt (`Groq.swift`), so Backtrack is parity.
- No account, no subscription, no telemetry.

### Sources
- [Wispr pricing](https://wisprflow.ai/pricing)
- [Wispr help center](https://docs.wisprflow.ai)
- [Context Awareness doc](https://docs.wisprflow.ai/articles/4678293671-feature-context-awareness)
- [Releasebot changelog](https://releasebot.io/updates/wispr-flow)
- [releases.sh](https://releases.sh/wispr-flow)
- [tl;dv review](https://tldv.io/blog/wisprflow/)
- [Willow Voice comparison](https://willowvoice.com/blog/wispr-flow-worth-it-review)
- [Mintavocado 90-day review](https://mintavocado.com/en/wispr-flow-my-complete-review-after-3-months-of-daily-use-2026/)
- [TechCrunch iOS launch](https://techcrunch.com/2025/06/03/wispr-flow-releases-ios-app-in-a-bid-to-make-dictation-feel-effortless)
- [Wispr Flow 101 guide](https://sidsaladi.substack.com/p/wispr-flow-101-the-complete-guide)

Not verified: the search tool returned summaries, not the full pages. Whisper mode, Command Mode plan limits, wake-word behaviour and the 5-minute iPhone cap come from third-party reviews that disagree. No Reddit threads were reachable. Latency figures from Willow Voice are a competitor's. I did not check the Wispr iPhone keyboard first-hand.


## Superwhisper — superwhisper.com
Dictation app for Mac, Windows, iOS, Android and Linux, with a Mac meeting recorder. Free tier (small Whisper models, meetings on Mac); Pro is $8.49/month, $84.99/year or $249.99 lifetime (BYO keys, all cloud and local models, file transcription, translate to English). People pick it for per-app "modes", offline Whisper/Parakeet, and a developer who ships almost weekly (about 50 Mac releases in 2026).

### Worth taking, in order
1. **Mode per app or site, each with its own model, prompt and shortcut.** A custom mode picks speech model, language model, prompt, auto-paste, autocapitalize, and activates by app or website (3.13, Apr 2026), with per-mode push-to-talk/toggle keys. We have tones per app and saved commands, but not a model or shortcut per tone. Medium. `Shared/Core/Styles.swift`, `Hotkey.swift`, Settings.
2. **Reprocess a history item with another mode.** History is full-text searchable, plays back by segment, and any item can be re-run through a different mode. Small to medium. History view, `DictationController.swift`. We keep no audio per dictation, as far as the README says; check first.
3. **Control from outside: deep links and shortcuts.** Links to start/stop recording and open history, double-tap shortcuts, a Send shortcut. The iPhone Info.plist has a URL scheme; the Mac has no way to drive a take from Raycast or Shortcuts. Small to medium (App Intents).
4. **Live text while you talk (S1 Realtime, Parakeet Realtime, Scribe).** Streaming, with the connection kept open between modes, 14 languages. Already on the open-source list, so this is more evidence. Large. `AudioRecorder.swift`, an overlay.
5. **Import from other apps.** Vocabulary and history from Wispr Flow, Aqua Voice, Typeless, Willow, and meetings from Granola and Otter. Cheap way to win switchers. Small. Dictionary and History import.
6. **Polish level (Light, Standard, Heavy) and spoken commands in the cleanup mode.** Small. Cleanup prompt in `Shared/Core`.
7. **Mute other apps' audio while recording ("Muffle"), pause media.** Small. `AudioRecorder.swift`.

### What they do that we don't (the rest)
- Own speech model family (S1-Voice, S1-mini on device with tone control), Cohere Transcribe, ElevenLabs Scribe, Gemini and Grok models; BYO keys for GPT, Claude, Opus.
- Agent action: dictate to Claude Code, Codex, OpenCode, Cursor and answer their prompts by voice; chat with an agent during and after a meeting.
- Recording retention settings, organization policies, SOC 2 (enterprise).
- Windows, Android, Linux.
- Word-by-word playback highlighting, WPM stats share card, forced alignment for vocabulary on Whisper.
- Meeting extras: Google Calendar one-click join, resume a finished meeting, timeline with speaker avatars, summaries in the transcript's language, lead with actions and decisions.
- iOS 3.0 (Oct 2026): redesigned keyboard with swipe typing, mode switch while speaking. I could not verify how the keyboard gets the mic.

### What users complain about
- Setup feels like configuring a server; the "Super" default quietly rewrites meaning ("before I check" became "without checking") with no flag. Chance: show what the cleanup changed.
- Proper nouns drift, and long takes (3+ min) get worse. A 25-minute recording returned "No voice found".
- Audio saved to disk by default with no opt-out; API keys in plaintext JSON (one review). Cloud mode reportedly sends app name, clipboard and focused text beyond audio.
- Meetings (before 3.0) had no speaker labels; one reviewer would not recommend it for meetings. iOS and Windows lag the Mac; price is high; the free trial is short.
- Caveat: several reviews come from competitors.

### Where Lapis is ahead
- Italian and English mixed, with spoken formatting in both; meetings handle the two languages per sentence.
- Dictionary learned from your edits; Superwhisper's is typed in or imported.
- Commands with screen context and "ask about the screen"; its context is selection and clipboard.
- Meetings: named voices remembered across meetings, live names from Meet/Zoom, echo removal without headphones, Ask over all meetings, pre-meeting brief, follow-up email.
- Cloud and on-device speech raced, not chosen by hand.
- Keys in iCloud Keychain, notes as plain Markdown in iCloud Drive; iCloud sync of history.
- Free and no account, no license.

### Sources
- [Superwhisper home](https://superwhisper.com)
- [Pricing](https://superwhisper.com/pricing)
- [Docs](https://superwhisper.com/docs)
- [Changelog](https://superwhisper.com/changelog)
- [tl;dv review](https://tldv.io/blog/superwhisper-review/)
- [Review roundup search (Voibe, Spokenly, MetaWhisp, voice-list)](https://www.getvoibe.com/resources/superwhisper-review/)
- [iOS 3.0 post](https://creatorstoolbox.com/blog/superwhisper-3-ios)


## Aqua Voice — aquavoice.com
Cloud dictation app with its own speech model, Avalon. Mac, Windows, iPhone keyboard (Apr 2026) and Android (Oct 2026). Free 2,000 words (reviews say 1,000, one time), Pro $10/month, Max $19/month, Business $19/seat, all billed yearly. People pick it for accuracy on names, code and technical words, and for how much it ships: edit by voice, Notetaker, MCP and CLI. Aqua is a major competitor, so Willow Voice is not covered here.

### Worth taking, in order
1. **Edit your last dictation by voice, with undo and rerun.** Aqua's Voice Edit Mode (iPhone, Apr 2026) revises the last transcript or the selection ("remove the filler", "translate this"); a miss can be rerun or undone. Our commands rewrite a selection on the Mac only. For the keyboard, a "change what I just said" button on the keyboard would be the most useful thing a phone user could get. Medium. `LapisKeys/KeyboardView.swift`, `Shared/Core/Dictate.swift`, `DictationController.swift`.
2. **Words from the screen as spelling hints, per take.** Deep Context takes one screenshot when you start, picks words it could mishear (names, code) and feeds them to the speech model; nothing kept. Ours reads the window and adds a picture for commands, so check whether plain dictation passes those on-screen names to the speech hint and to the Dictionary pass. Small to medium. `ScreenContext.swift`, `Dictate.swift`.
3. **Dictionary matched by sound.** Aqua (Oct 2026) matches terms by sound, with bulk add and replacements that expand short phrases. We have `soundKey` in `CorrectionWatcher`; a post-pass on the final text, plus bulk add and import, would help every engine, including Apple and Parakeet. Same idea as VoiceInk in open-source-ideas. Medium. `Shared/Core/Models.swift` (`Vocabulary`).
4. **Words appear live as you speak.** Realtime Mode (Max) shows text streaming and "send it" presses Enter, with a choice of Enter, Cmd+Enter or Ctrl+Enter. We show nothing during a take. Parakeet partials exist. Medium to large. `DictationController.swift`, `PillView.swift`.
5. **Draw on screen while dictating (Aqua Pen).** Circle part of the screen, and a screenshot is pasted after your words. Cute and useful for bug reports to a coding agent. Medium. New file in `Lapis/Engine/`.
6. **Local MCP and CLI over dictations and meetings**, so Claude or Codex can read them. Already noted under FluidVoice; Aqua ships it free, which makes it a selling point. Medium. Meetings files are plain Markdown already, so a small CLI may be enough.

### What they do that we don't (the rest)
- Own trained model (Avalon 1.5, 5.55 average error on OpenASR, natively multilingual, said to beat ElevenLabs Scribe V2 in blind tests, 97.4% on key terms on a benchmark they made themselves).
- Windows, Android, Linux for the CLI; mouse side button as the key; first-run setup that checks mic and key and walks through a first dictation.
- Custom Instructions in plain language, naming the app inside the rule ("lowercase in iMessage and Slack").
- Notetaker with share links, Granola and Otter import; shared team dictionaries, SSO, zero data retention.
- Pixel pet that replaces the floating bar (gimmick, but it drives word counts and talk).
- Autocorrect and swipe typing inside their iPhone keyboard.

### What users complain about
- Cloud only: no offline, dictation stops without network. Our on-device engines are the answer.
- Misses text on long sessions, failed pastes, shortcuts that stop responding, dictionary words inserted that were never said.
- Picks up TV, music and nearby voices.
- Free tier tiny and one time; price rose in Oct 2026; no lifetime option.
- Stores transcripts unless Privacy Mode is on; unclear about training.
- VoiceOver and accessibility trouble on iPhone.
- Long dictation can come out wordy.

### Where Lapis is ahead
- Italian and English mixed, spoken formatting in both, per-app tone chosen automatically.
- Cloud and on-device speech raced, local cleanup through Ollama, bring your own key; no subscription.
- Meetings: speaker names from Calendar and Zoom/Meet tiles, voices remembered, echo removal, live lines per person, follow-ups, Ask. Aqua only labels speakers.
- Dictionary learned from your edits; translate on its own key; commands with screen context.
- Native Swift, light.

### Sources
- [Aqua Voice home and pricing](https://aquavoice.com)
- [Aqua changelog](https://aquavoice.com/changelog)
- [Aqua llms.txt (Deep Context, Pen, MCP, CLI, Notetaker)](https://aquavoice.com/llms.txt)
- [Aqua for iOS](https://aquavoice.com/blog/aqua-voice-for-ios)
- [Voibe review](https://www.getvoibe.com/resources/aqua-voice-review/)
- [Search results across Spokenly, Blabby, Willow and Bundl reviews](https://spokenly.app/blog/aqua-voice-review)

Not verified: accuracy figures and the Voice Arena rank are Aqua's own claims; most reviews come from rival apps; how Custom Instructions and Deep Context behave in practice; exact free-tier size (2,000 vs 1,000 words) and Pro price ($8 vs $10) differ by source and date. I did not use the app.


## Willow Voice — willowvoice.com
Native dictation app for Mac, Windows, iPhone and Android (launched March 2025). Free tier is small; Pro is $12/mo annual or $15 monthly, Business $28 to $35. People pick it for speed (vendor claims about 200 ms), style memory and an auto-learning dictionary.
### Worth taking, in order
1. **Reach for a one-key "write this for me" mode (Scribe).** You mumble rough notes and get a polished message. Lapis's commands and screen-aware reply nearly do this but need the command key and a selection or screen. A tone-style "compose from rough notes" default on the normal dictation key is a prompt change. Small. `Shared/Core/Styles.swift`, `Dictate.swift`.
2. **Show the iPhone keyboard with real editing.** Reviewers credit Willow's full keyboard (dictation plus quick text edits) because you don't switch keyboards to fix a word. Ours is voice-first only. Medium. `LapisKeys/`.
3. **Writing-style memory.** Willow keeps a persistent profile of how you write, beyond per-app tone. We learn words, not style. Medium. `Styles.swift`, `CorrectionWatcher.swift` (feed it edits, not just words).
4. **Whisper mode.** Handles whispering and noisy rooms; useful for open offices. Unverified how it works. Medium. `AudioRecorder.swift`.
### What they do that we don't (the rest)
- Windows and Android; sync across devices.
- "Hey Willow" desktop assistant (wake word); we use hotkeys.
- SOC 2 Type II, HIPAA, zero retention, team plans and admin controls.
- 100+ languages (we do Italian and English well).
- Hold-fn push to talk (we only double-tap).
### What users complain about
- iPhone keyboard: clunky, too tall, dictation sometimes bounces back to Messages, background recording worries.
- Cloud first; offline mode uses a smaller model and is opt-in.
- Technical vocabulary and mid-sentence language switching are inconsistent.
- Reports of it rewriting words like "delete" as commands, with no off switch (one source, unverified).
- Subscription only, 3-seat team minimum, free tier used up in a session.
### Where Lapis is ahead
- Meetings, speakers, recap (Willow has none, no diarization).
- Italian and English mixed per sentence, spoken formatting in both.
- Cloud and local raced; commands on a selection, screen context, translate.
- No subscription, nothing leaves except to the engines you pick.
### Sources
- [Willow home](https://willowvoice.com)
- [MakerStack review](https://makerstack.co/reviews/willow-review/)
- [Voibe review (competitor)](https://www.getvoibe.com/resources/willow-voice-review/)
- [Search results: SoftOrbits, MakerStack, BossAI](https://www.softorbits.net/how-to/willow-voice-review.html)

## Monologue — monologue.to (by Every)
Mac, iPhone, iPad and Apple Watch app (no Windows or Android). Pro is $15/mo or $144/yr; free is a one-time 1,000 words. People pick it for polish, app-aware modes and its own fast model, mono-1.
### Worth taking, in order
1. **Modes by app and website, with custom instructions per mode.** Built-in and custom, triggered by app or site. We have tone per app only. Medium. `Styles.swift`, `ScreenContext.swift` (URL via accessibility). Already in our ideas file from VoiceInk.
2. **Mid-sentence self-correction and spoken formatting handled by the model.** mono-1 is built for "Friday, actually Thursday", pauses, "new paragraph", lists. Check our cleanup prompt covers it. Small. `Shared/Engine/Groq.swift` (`cleanupMessages`).
3. **Voice notes with search and summaries**, separate from dictation, plus Apple Watch capture. We have meetings but no quick personal voice notes. Medium. `LapisPhone/`, meeting file format.
4. **Open access for agents: MCP, CLI, public API** over notes. Cheap to expose if wanted. Medium. Meetings folder is already Markdown.
### What they do that we don't (the rest)
- Own dictation model, claimed 109 ms median, 7.22% WER on a public benchmark (vendor numbers).
- Apple Watch app; iPad.
- Enterprise API for mono-1.
- Bot-free meeting notes arrived in Pro (basic: no speaker names found).
### What users complain about
- Tiny free trial, no lifetime option, price rose from $10 to $15.
- Screen reading is a privacy worry; audio goes to third-party providers.
- Dictionary is manual per its own page (sources conflict); occasional multi-second delays in older reviews; settings clutter, resets, some apps not working (2-star App Store review).
- Offline is Mac-only and loses smart formatting.
### Where Lapis is ahead
- Meetings with named speakers, live lines, echo removal, recap, ask-the-meeting.
- Dictionary that learns from your edits.
- Commands, translate, Italian and English.
- Cloud and on-device raced; no subscription.
### Sources
- [Monologue home](https://www.monologue.to)
- [Introducing mono-1](https://www.monologue.to/blog/introducing-mono-1)
- [Voibe review (competitor)](https://www.getvoibe.com/resources/monologue-review/)
- [Willow's Monologue page (competitor)](https://willowvoice.com/blog/monologue-pricing-alternatives)
- [Pocket-lint](https://www.pocket-lint.com/monologue-voice-typing/)

## AirAss — airass.wtf
Added 10 Dec 2026 from the site only. Invite-only, no download yet, no price, and the tone is half joke. It's a Mac menu bar app (macOS 14.4+) that hears both sides of any call, with no bot, and whispers an answer into your AirPods when you're stuck. Its example: a question about uptime answered with "99.95%, one outage in March." The panel shows the AirPods, recording on or off, a level meter for you and for them, and the last thing it whispered. It doesn't say how it knows you're stuck.

### Worth taking
1. **Ask during the call, with the call as context.** ⌥⌥ with nothing said, or "what do I say?", answers from the last couple of minutes of the live transcript plus past meetings with the same people. Today `MeetingAsk.swift` reads saved meetings only and `BriefOnRequest.swift` reads Calendar and old notes. Neither reads the call in progress. Answer in the notch panel. Effort: medium. `BriefOnRequest.swift`, `Assistant.swift`, `MeetingController.swift` (live turns).
2. **Spoken answer in the headphones**, as a setting: `AVSpeechSynthesizer`, quiet, over the call. Only when the output is headphones, since through speakers the mic would send it to the other side (notch only then). Keep our own voice out of the system-audio tap, or the whisper lands in the transcript. Effort: small once 1 exists. `SystemAudio.swift`.

### Cautions
- Ask on request first. Guessing "stuck" (a question aimed at you, then silence) will fire wrongly, and a voice in your ear while you talk is worse than none. Automatic can come later as an option.
- Only facts from the call or your notes. A made-up "99.95%" whispered in a sales call is the real risk: say "not in your notes" or mark a suggestion as one.
- Speed: a fast model and a short window, since a whisper 3 seconds late is useless. On request fits the Groq free tier (10 a minute, 100 a day per model from 14 Dec); always listening wouldn't.

### Sources
- [AirAss home](https://www.airass.wtf/#1)

## Others worth knowing
2026 roundups also name Typeless (many platforms, generous free tier), Spokenly (free local dictation, Mac, iPhone, Windows, Android), VoiceInk (one-time $25 local Mac app), MacWhisper (file transcription) and Dragon (long-time incumbent, one-time price). Wispr Flow is the usual cross-platform pick, Superwhisper the privacy and model-choice pick, Aqua Voice the technical-vocabulary pick. Most rankings are written by vendors, so each puts itself first.

