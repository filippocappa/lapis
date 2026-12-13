# What's changed

Newest first. Each entry says what changed and where to find it.

## 13 December 2026, voices on both devices, a quicker Record, new pictures

- **A call takes its name only from its own event.** A call used to be named after whatever was in Calendar at the time, so a Zoom call during "Gym" became "Gym". Now a call uses an event only when the event has a link to join a call on the same service (a Zoom link for Zoom, a Meet link for Meet), and so do the people, the place and the follow-up email. In a room, where there's no link, an event counts when it has people invited or a real place: "Online" or "Zoom" isn't one. Debug: `-testMeetingAt "2026-12-15 18:05"`.
- **Voice prints follow your notes.** A named voice is now kept next to the meetings, in iCloud when they are (`Voices/Voice Prints/`), so the iPhone knows the voices you named on the Mac and the other way round. The prints already on the Mac move there when iCloud is on. Joining meetings fetches their prints first.
- **Your Notes: Done.** The sheet for what the recording missed now ends with Done, and the recap is written again by itself when you changed something. With unsaved notes it can't be swiped away by mistake.
- **Record answers at once on the iPhone.** Turning the mic on took about a fifth of a second on the main thread, longer with AirPods: the tap on Record stuck. Now the recording screen comes up straight away and the mic comes on while it slides in.
- **Promo images.** `brand/promo` has a Mac picture with both halves of Lapis (what you said against what got pasted, and a meeting's notes), the iPhone app, and a social preview for GitHub. `make promo` draws them again from the screenshots. `make shots` now makes the sample data again, so "today" and the streak are about today, and uses sample tones and Groq for the run only.

## 12 December 2026, join meetings, fix a word everywhere, notes after the meeting

- **Join meetings into one.** A lesson or a call split in two or three parts can become one meeting. On the Mac, ⌘-click the cards or pick Select to Join in a card's menu; on the iPhone, hold a meeting. The transcripts follow one another, your notes go together, the recordings become one, the same person keeps one name across the parts (by their voice print), and the recap is written again. Recordings still in iCloud are downloaded first and joined before any note is touched: if one can't be read, nothing changes. The old notes go to the Trash.
- **Fix a word everywhere.** Change a word in a transcript line and Lapis offers to change it in the whole note; a name or a term also goes in the Dictionary. A capital on the first word of a sentence is left alone.
- **Notes after the meeting.** *Add What's Missing…* on a meeting's page (*Your Notes…* once there are some): type what the recording missed, said before it started or written on the board, and the recap is written again with it.
- **Battery on the iPhone.** Settings → Battery shows how much a recording costs: battery points an hour, minutes with the phone locked, and heat.
- **Voices with the phone locked.** On the iPhone the models that tell the voices apart now run on the Neural Engine and the CPU, not the GPU, which iOS blocks in the background.
- **The Live Activity stops saying "Stopped".** It's refreshed every 30 seconds while recording; if Lapis stops refreshing it, after 10 minutes it says "Open Lapis to check" instead of claiming the recording stopped.

## 10 December 2026 (night), better recaps

- **Recap Again, Your Way.** Under Improve on a meeting (on the iPhone, in the ⋯ menu): a new recap written as you ask, with the same names and transcript. Pick Shorter, Longer, English or Italiano, or type your own words ("only Marco's tasks"). The request is for that one rewrite and is never kept. Like Improve, the note as it was goes to the Trash first. Debug: `-testRecap <note.md> -testInstruction "shorter"`.
- **Tighter recaps.** The recap now leaves out small talk, covers the end of the meeting as well as the start, copies numbers, amounts and dates as said (in their own currency), keeps a guess a guess, and never turns an abbreviation or a company into a person. "Decisions" only holds what someone clearly decided, and a line like "Nessuna decisione è stata presa" or "Here is the recap:" is taken out when a model writes it anyway.
- **Company names spelled right.** The companies of the people invited, from their email addresses (anna@nordwind.com is Nordwind, not from Gmail, iCloud and the like), go to the speech model and the names check with the people's names.
- **Fewer made-up lines.** Groq's Whisper says for each sentence how sure it is that nobody spoke. A sentence it thinks is silence and isn't sure of either is dropped, the rule Whisper itself uses. On a meeting, a line made only of the names it was told to listen for ("Nordwind, SaaS, Ines.") is dropped too: that's Whisper reading its hints back on a quiet stretch. One name alone stays. Debug: `-testFilters YES`.
- **A word to the room on the iPhone.** For the first 15 seconds of a recording, the iPhone says "Let the others in the room know", as the Mac's pill already did.

## 10 December 2026 (evening), Ask cites the moment, phone calls ask first

- **Ask cites the moment, not just the meeting.** Each point in an answer has a small raised number. Under it, **Sources** lists each number with the meeting, the date, the minute, who spoke and what they said there: the sentence of that line that backs the point, or the part of a long line that does. Click a number or a source and the meeting opens with that line in view, on the Mac and the iPhone. Each time the model gives is checked against the transcript: one that isn't in it (99:00 in a 64-minute meeting, or before the first line) never shows as a source. The idea comes from Yogurt. Debug: `-testCite "<answer>" -citeIn <note.md>` shows how an answer's links become sources without asking anything.
- **Phone and FaceTime calls ask first.** With *Take notes by itself* on, an iPhone call or a FaceTime call on the Mac started the notes too. They're personal, so now they always show Take Notes on the pill and wait for you. Zoom, Meet, Teams and the rest still start by themselves.

## 10 December 2026 (afternoon), Zoom calls end on time, a gentler formal tone

- **Zoom calls end when the meeting does.** Zoom can keep the mic after you leave, so the notes kept going. Now a Zoom call is over once its meeting window has been gone for 8 s and nobody is talking, on the call or at the mic. Sharing your screen, a meeting window on another desktop or in full screen still count as the meeting. After that, Zoom holding the mic isn't a new call until a meeting window shows again. A browser call with a video still playing in another tab no longer counts as still on the call. The idea comes from Yogurt, an open-source app.
- **The meeting bot never takes your place in Meet.** Signed in to your own Google account, Meet can offer "Switch here", which would move the call from you to the bot. It now only clicks "Join here too", and your own tile, under the same name as the bot, counts as a person.
- **A gentler formal tone.** Formal used to rewrite you as a stiff work email. Now it keeps your words, your order and the first person. It drops fillers and slang ("tipo", "cioè", "bro", "like") and adds full punctuation, without bureaucratic Italian ("provvedere", "in merito a"). A casual word that means something stays ("più o meno", "uno qualsiasi").
- **Clean-up never adds a fact.** "Ho fatto 283" stays "ho fatto 283", not "283 chilometri", and an odd or casual sentence is kept, not dropped.

## 10 December 2026, Verbatim is now Lapis

- **A new name.** Another dictation app with an iPhone keyboard is already called Verbatim on the App Store. The app, the iPhone app, the keyboard, the iCloud Drive folder and the GitHub repo are now all called Lapis (Italian for pencil).
- **A new app ID, and your things come with it.** The app is now `com.fcappa.Lapis`. On the first launch on the Mac, settings, History, the Dictionary, snippets, speech models, voice prints and the bot's Chrome come over from Verbatim (`FromVerbatim.swift`). Meetings stay in the same iCloud folder and keys stay in the Keychain. Notes written by Verbatim are read as before.
- **Permissions again.** To macOS it's a new app: the setup window opens once to ask for the mic and Accessibility again, Screen Recording and Calendar are asked the next time they're needed, and Open at login has to be turned on again in Settings → Mac. On the iPhone, install Lapis, add the Lapis keyboard in Settings → Keyboards, then delete Verbatim.

## 9 December 2026, lighter on a call

- **Live words only while you can see them.** On the Mac, Apple's speech model for the live line now runs only while the meeting's page or the floating panel is on screen. Closed, minimized, hidden or covered by other windows, it rests, and it starts again when you look. Who's talking is still followed the whole time, since the notes use it to count the people.
- **Live voices on a lighter model.** They now work through 2 s of audio at a time instead of half a second: about 6 times less work for the Mac's Neural Engine, and on five test meetings the right person was put on as much of the talk or more. A change of voice shows on the live line about a second later. The model (about 90 MB) is fetched at the next meeting.
- **Less checking during a call.** Once on a call, Lapis looks for its end every 6 s instead of every 2 s, and at which mic the call uses every 10 s instead of 5.

## 4 December 2026 (night), brief me, answers from the notch, edit by voice on the iPhone

- **Brief me** *(alpha)*. `⌥⌥` and "brief me", "cosa ho domani?", "what's this week" or "prep me for the call with Marco". It shows what's coming up from Calendar (today, tomorrow, the week or the next one), what was said last time with the same people, and the to-dos still open from the last two weeks of meetings, with who has to do them. Times and titles come from Calendar, not from the model. It answers in the language you asked in. With text kept on the Mac, it shows the same card without the summaries.
- **Short commands heard as sounds.** Whisper can write a short Italian command as noise ("Ko sa odo mani"). Commands are now read as what they sound like ("cosa ho domani"), so they no longer go to the assistant as a question about the screen.
- **Answers drop down from the notch.** The answer to a question and the brief come out of the notch as a black island, in place of the panel at the bottom: a title, Copy and ×, then the answer with its bold and lists, or the brief as cards. Esc, × or a click elsewhere closes it. On a screen without a notch it hangs from the menu bar.
- **Edit by voice on the iPhone keyboard** *(alpha, off unless you turn it on)*. Settings → Keyboard → Edit by Voice puts a wand on the keyboard: say "more formal", "in English" or "drop the last sentence" and the last dictation is rewritten in place. Undo brings it back.
- **Labels in the README.** Features are marked *alpha* (built, hardly used yet) or *beta* (in use, only on one Mac and iPhone). The iPhone app is beta, its keyboard very much so.

## 4 December 2026, your notes in the recap, a floating panel

- **Your notes, in the recap.** While a meeting is recorded, type what matters in the box at the bottom of its page (on the iPhone, Notes on the recording screen): "annuale 89€?", "Kowalczyk: max 20%". When it ends, each note is in the recap in the section it belongs to, filled in from the transcript with who said it, the numbers and the time, and names spelled as you typed them. A note the call never mentioned goes in as it is. The notes stay under the recap as "Your notes", are saved a second after you stop typing, and Improve keeps them.
- **A floating panel** (Settings → Meetings → Floating panel, off unless you turn it on). While notes are taken, who's talking and their newest words sit in a small panel above every window, Zoom in full screen too. Click the pencil or press ⌥⌘N in any app to type a note without leaving the call; Esc goes back to it. Drag it anywhere and it stays there.
- **Recaps in the meeting's language.** Groq wrote the recap of an Italian meeting in English; now it's told the language. A line like "Nessuna domanda aperta emersa" no longer stays under Open questions.

## 3 December 2026 (night), the iPhone keyboard, nothing lost on the Mac

- **The Lapis keyboard on the iPhone.** It opens on a voice page: a wide capsule to talk, ⌫ and return under the thumbs, and the last dictation word by word above it. Tap a wrong word to pick another ending or a spelling guess, or say it again; the arrow takes the whole dictation out. The letters are one button away, with accents on a long press and the space bar as a trackpad. A keyboard can't use the mic, so the first tap opens Lapis, which keeps the mic ready in the background for five minutes after the last dictation; until then the keyboard starts and stops without leaving the app you're in, and music keeps playing. The text is cleaned up like on the Mac, with the same Dictionary, snippets and spoken formatting. Settings → Keyboard says how to turn it on. While a meeting is recorded, the meeting has the mic.
- **A crash doesn't lose a dictation.** What you say is written to disk once a second while you talk. If Lapis crashes or is force quit, on the next launch it's transcribed, copied, and put in History, and the pill says "Recovered your last dictation".
- **Quitting while you talk** finishes the dictation first: Lapis waits for the text (up to 20 s), pastes it, then quits.
- **Esc twice to cancel.** The first Esc shows "Esc again to cancel" on the pill for a second and a half; a single Esc meant for another app no longer throws a dictation away.

## 3 December 2026, calls without headphones, steadier live lines

- **Calls without headphones.** The mic hears the speakers, so the other side's words used to come back as "You" (56 "You" lines on a test call, 5 of them really yours). Now each piece of the mic is compared with the call audio at the same moment, and the speakers' echo is made silent before it's transcribed: on the test call all of the echo went and 86% of your voice stayed. With headphones nothing is taken out. The two sides also line up in time now: the call ran 3.5 s ahead of the mic.
- **Live lines in the right language.** A reply in the other language no longer comes out as nonsense ("Lauencleer è Elena" is "Loud and clear, Elena" again): each piece between pauses is shown in the language that heard it more surely.
- **Live lines break up less.** A sentence is no longer split across two voices every half second while the live voices are still learning someone ("That's / great. / What about / retention" is one block again). Short sentences right after another ("Got it.") are no longer lost.
- **One colour per person.** "Voice 2" purple stays purple as "Person 2" and then as "Elena", and the colour follows a rename. Before, it went grey while names were found, then changed.
- **Follows the newest line.** While notes are taken, the meeting page scrolls with each new line like a chat. Scroll up to read and it stops; scroll back to the bottom and it follows again.
- **No stutter.** The meeting page no longer hitches while notes are taken: the audio work moved off the main thread, Calendar is read once a minute, and the live lines are worked out at most five times a second.
- **Tidier recap.** No more "(0:??)" or "(last line)" where a time wasn't found, and no "Open questions" heading with only "None identified." under it.

## 2 December 2026 (evening), choose your services

- **Speech goes to** Groq, OpenAI, ElevenLabs, Deepgram or AssemblyAI, or only the Mac. **Text goes to** Groq, Claude, OpenAI, Gemini, OpenRouter or Mistral, or only the Mac: cleanup, commands, recaps, names and follow-ups. Settings → Speech on the Mac, Settings → Services on the iPhone (the old "iCloud and keys" page, now with the keys you can type).
- **Save and test** next to each key checks it with the service before keeping it in iCloud Keychain, so the other device has it too. A wrong key says so in the field.
- **Never stuck.** When the chosen service fails or has no key, Groq takes over, then the Mac. Each text service has a quick model and a bigger one, in Advanced.
- **Ask** works with a text service that reads long texts (OpenAI, Gemini, OpenRouter, Mistral) when there's no Claude key.
- The choice syncs between the Mac and the iPhone. History says which service wrote each dictation.

## 2 December 2026, the iPhone app, and who's talking live

- **An iPhone app.** Meetings, History, Stats and Settings, read from the same Lapis folder in iCloud Drive, with the same meeting page as the Mac. It takes notes too: record a meeting in the room with the phone on the table, or transcribe a recording from Files. While it records, the words show up as they're said, the newest line is on the Lock Screen and in the Dynamic Island with Stop, and a recording cut off by closing the app comes back on the next launch. Face ID lock in Settings, off unless you turn it on.
- **iCloud only.** Meetings live in Lapis's iCloud Drive folder; History, the Dictionary and snippets sync through CloudKit; keys through iCloud Keychain. Keys can now be read with the Mac locked or the iPhone in a pocket (before, Claude and Groq stopped working then).
- **Who's talking, live.** While notes are taken, the transcript is split by voice as it goes ("Voice 2", coloured), and a one-line Live panel at the bottom of the meeting shows who's talking and their newest words, on the Mac and the iPhone. Italian and English can be mixed: each turn is written in the language it sounds surer in.
- **Every sentence kept.** Where Parakeet skips a stretch of talk (it dropped whole sentences where the room switched language), that stretch is heard again on its own. Quick replies ("Quanto chiede?", "Legend. Thanks, Sara") go to whoever said them, not to the person before.
- **Names from clues.** Claude, or Groq without a Claude key, guesses who a voice is from "bravo Luca" or "Marco, did we…?", and the note shows "Luca?" for you to confirm. Clicking a name opens a new sheet: what they said, names from the meeting and Calendar, Yes or No for a guess, and "same person as" another voice.
- **How many people talked.** With the meeting in Calendar, the voices at the end look for at least as many people as were invited. On a note with its recording, Improve (or the ⋯ menu on the iPhone) takes "2…6 people" and tells the voices apart again into that many. It helps when two voices came out as one; two very similar voices (two Italian men, say) can still stay together.
- **Milestone cards** tilt with the phone, each holo with its own colours and print; the arrows go round the cards of one kind. They no longer lag.
- **Groq's new free limits** (from 14 December): a model that answers "too many requests" rests, the recap uses its own model, imports are paced.

## 1 December 2026 (night), less on the page

- **Take Notes** is red glass in the Meetings toolbar, the same size as the buttons next to it, and Ask no longer shares a capsule with the folder button. It drops a glass panel with three choices and a line each: *Call on This Mac*, *In Person*, *From a Recording…* (which replaces the separate Transcribe button).
- **Three icons on a meeting**, the same size in one glass capsule: Copy, Improve, and ⋯ with the rest (follow-up email, Reminders, the recording, Save As, Move to Trash). Improve and ⋯ open a glass panel under the capsule, each choice with a coloured icon and a line saying what it does, instead of a plain menu. A click outside or Esc closes it.
- **Follow-up email** opens a window first: *To* is filled with the people invited to the meeting's event in Calendar, and a line under it says so (or that nobody's address is there). Change anything, then *Open in Mail* or *Copy*. It's told when the meeting was ("this evening"), so it no longer says "yesterday" about a call three hours ago.
- **Ask** has a name in the toolbar and a new window: the question big, a few to start from, the answer with its times and meetings as links, and the window as tall as the answer.
- **Times in the transcript** are always on the right of each paragraph, like in the recap. They used to move to the left when the same person kept talking.
- **The call's logo on the Taking notes pill**, with a red dot, so you see which call is being written down even when notes started by themselves.
- **Sidebar shortcuts** in one word each, with right ⇧⇧ Translate, which was missing. Hover for what they do.

## 1 December 2026 (evening), before and after a meeting

- **What you said last time.** Five minutes before a meeting in Calendar, a notification with the last meeting with the same people (or the same name), its first point and what was left open. Click it to open those notes. Read from the recap, nothing is sent anywhere. Settings → Meetings → Before a meeting.
- **Follow-up email.** In a meeting's share menu, *Write Follow-up Email*: Claude (or Groq) writes the thank-you with what was decided and who does what, in the meeting's language, and Mail opens it addressed to the people invited in Calendar.
- **Action items to Reminders.** In the same menu. The open ones go to your default list, with the meeting in the notes and a due date when the item says one ("by Tuesday"). Ones already there are skipped.
- **Hear a line again.** The call's audio is now kept, both sides mixed into a small AAC file in `Recordings` next to the notes. Hover a line of the transcript and press play; a player at the bottom goes back and on 15 s. Settings → Meetings → Keep the recording.
- **Click a time in Ask.** Inside a meeting, the times in Ask's answer are links: click one and the transcript scrolls to that line. The answer is still there when you open Ask again.
- **What Improve changed.** After Improve, a box on the note shows before and now: how many voices, how many without a name, lines and words.
- **Dictionary words can be edited.** Click a word to fix how it's written (it's pasted exactly like that) or what it's heard as. The page now says what Always swap does.
- **History keys.** Click a dictation, then ⌘C copies it and Delete removes it. Esc lets go.

## 1 December 2026, a real Zoom call: the right mic, the right speed, names from Zoom, Improve

Found on an hour-long Zoom webinar, fixed after it.

- **The call's mic, not the Mac's default.** With AirPods connected, Lapis opened them while Zoom was using the MacBook mic, which put the AirPods in call mode. It now asks macOS which mic the call app is using and records that one.
- **The other side at the right speed.** With the AirPods in call mode the output ran at 24 kHz, but the call was read as if it were 48 kHz: half an hour came out as fifteen minutes, transcribed badly and with one voice. The audio is now read at the rate the device really runs at, and follows it if it changes mid-call.
- **Names from Zoom.** Zoom shows who's speaking in its window; Lapis reads that every second, like Google Meet's captions, and the names on the tiles go to Parakeet so they're spelled right.
- **The names model leaves ordinary words alone.** It swapped "fatto" for a Dictionary word and "Simone" for "Simone Marino". It only changes a word now when it really sounds like the name.
- **Improve.** A new button on a meeting. *From a Recording…* transcribes the meeting again from a file, like the video Zoom or Drive keeps, keeping the names and moving the times to where they are in the new transcript. *Names and Recap Again* redoes just those. The old note goes to the Trash first as "… (before Improve).md".
- **Ask about one meeting.** Inside a meeting, Ask answers about that one only, with the minute each thing was said: "what did he say about investors?" took 13 s on the hour-long webinar.
- **Times on action items** too, and on every paragraph of the transcript, not only when the speaker changes.
- **Meetings open full page**, wider and with bigger text, with the next meeting from Calendar on top and **Join**. Inside a meeting only Take Notes and Ask stay in the toolbar, and the search looks for words in that meeting.
- **Menu bar.** Take Notes and In Person have their own row. The last meeting shows for 3 hours after it ended.
- **Pages tidied up.** History and Dictionary look like the other pages, with a tile per day and per group. Stats has some color. Style no longer lists hidden system apps like Problem Reporter.

## 27 November 2026, your own model on the Mac, recaps with names

- **Your own model for the text.** Settings → Speech → Text on this Mac now picks Apple Intelligence or **Your own model**: Ollama, LM Studio or anything else with OpenAI's chat API, at an address you set (`http://localhost:11434/v1` for Ollama). It cleans up dictation with the same instructions as Groq and writes meeting recaps, in small parts for small context windows. Check lists the server's models. If it doesn't answer, Apple Intelligence takes over. With Only this Mac and a speech model downloaded, nothing leaves the Mac.
- **Recaps use the names.** The recap was written from the transcript before Claude named the voices, so tasks went to "Person 1" while the transcript said "Sarah". It's written after now. Empty sections ("Open questions" with nothing under it) are left out.
- **In Person tested in a room.** Two voices played through the Mac's speakers for a minute: every sentence went to the right voice, Claude named both from the conversation, and the notes were ready 7 s after stopping.

## 27 November 2026, no more waiting on a slow Groq, meetings in the room, pick the notes folder

- **A slow Groq no longer means a 25-second wait.** With English and Italian, when Groq didn't answer in time a third request went out with a 20 s timeout before the Mac took over. Now, if Groq hasn't answered after 1.5 s, the speech model on the Mac starts too and the first one done wins; the local model loads while you talk so it's ready. Cleanup works the same way: Apple's model joins after about a second, and past a short deadline the text goes in as Whisper wrote it.
- **One failed piece doesn't hand the whole dictation to the Mac.** In a long dictation, a piece sent while you talk can fail. The whole clip now goes to Groq again (the Mac racing it), and cleanup still tries Groq, where before Apple Intelligence took 11 s to clean up 36 s of talk.
- **In Person.** Notes for a meeting in the room, heard through the mic, with the voices told apart at the end. In the menu bar, or hold Take Notes in Meetings. Named after the Calendar event that's on, when Names from Calendar is on.
- **Pick the notes folder** in Settings → Meetings, and move the meetings already saved there. Unset, it's Documents → Lapis Meetings again; this Mac keeps `~/Obsidian/Meetings`.

## 23 November 2026, a crash after dictating

- **Fixed a crash after dictating.** If the text field got shorter right after the paste (the message was sent with Enter, or the app cleared the field), Lapis could quit a second or two later. It happened on 22 November at 17:16.

## 21 November 2026, meeting notes live in the Obsidian vault

- **Meetings moved to `~/Obsidian/Meetings`.** The notes are written into the Obsidian vault instead of Documents → Lapis Meetings, so they sync with the rest of the vault (Remotely Save) and can be searched and linked in Obsidian. The Meetings page, Show Folder, Ask and Backup all use the new folder. Earlier meetings were moved there by hand.

## 13 November 2026, the screen assistant, recordings, asking your meetings, and voices

- **Screenshots in the README.** Home, Meetings, Style and Stats, made from sample data. `make shots` makes them again without putting anything on screen.
- **Ask about what's on screen.** Double-tap right ⌥ with nothing selected and say what you want.
  - Ask for something to write ("reply saying Thursday at 10 works") and it's written at your cursor. It reads the screen, so the reply fits the conversation: same language, same names, about the same length.
  - Ask a question ("what does this error mean", "what does Marco want from me") and the answer shows in a small panel at the bottom of the screen. Esc or a click anywhere else closes it, and **Copy** copies it.
  - "Open" and "search" work as before. Questions that need the web right now, like the weather, still go to Google.
  - It reads the text of the front window. If Lapis already has Screen Recording permission, it also sends a picture of that window. It never asks for that permission itself.
  - It uses Claude when you have a Claude key, Groq otherwise. With *Only this Mac* it uses Groq, like the other commands. In tests a reply took about 3.5 seconds and an answer about 3.
- **Translate as you dictate.** Double-tap the **right ⇧**, speak Italian and it pastes English, or speak English and it pastes Italian. Lists and line breaks are kept. Needs a Groq key. Listed in **Settings → General → Shortcuts**.
- **Transcribe a recording.** Drop an audio or video file on **Meetings**, or use the new **Transcribe a Recording** button. It becomes a meeting like any other: transcript, speakers told apart, recap. With Parakeet a one-minute video took 9 seconds.
- **Ask your meetings.** The **Ask** button on Meetings (the magnifying glass). Ask "what did we decide about pricing?" or "cosa ha detto Giulia sull'onboarding?" and Claude answers from your notes and transcripts, with links to the meetings it came from. If you have a lot of meetings, it first reads the recaps to pick which transcripts to read. Needs a Claude key, and it's off with *Only this Mac*.
- **Voices are remembered across meetings.** When you rename *Person 2* to *Sara*, or Meet's captions or the call name her, her voice is kept, and the next meeting says *Sara* by itself. Claude's guesses aren't learned, so a wrong guess can't spread.
  - In a test with the same voices in two different calls, the same voice scored 0.94 and different voices 0.17, so names only go on clear matches.
  - **Settings → Meetings → Voices** shows who it knows and lets you forget one voice or all of them. Voice prints are numbers, not audio. They stay on this Mac and aren't in backups.
- **Edit the transcript.** Hover a line and click the pencil, or right-click it, to fix what was heard. Right-click → **Said By** moves a line to another speaker, and **Delete Line** removes it.
- **Merge speakers.** When a call splits one person into two, click one of them and pick **Or the same person as**.
- **Words as you talk.** **Settings → Speech → Show words as you talk** (off by default). Your words appear in a dark card sitting right on top of the pill while you speak (under the notch in notch mode).
  - New words are grey. Once two reads in a row agree on a word it turns white, so the end of the sentence can still change while the start stays put.
  - "New line" breaks the line and "bullet point" starts a list as you say them. A "send" at the end shows as ↵.
  - Nothing goes into the app while you talk. When you stop, the cleaned-up text is pasted as usual and the card goes away.
  - For commands and translations the words show in the pill itself.
  - It needs Parakeet, which is loaded the moment you start talking, so the first words don't wait for it. It re-reads about five times a second, and each read takes about a tenth of a second. Long dictations stay that fast because it only re-reads what you've said since the last pause.
- **No more 40-second waits when the internet is bad.** The time limit on Groq and Claude only counted silence, so on a broken Wi-Fi a dictation could wait half a minute before giving up. Now it's a hard limit: with Parakeet downloaded, Groq gets about 2.5 seconds, then your Mac takes over, and the Mac's cleanup gets ready while it waits. That dictation would now take about 3 seconds.
- **"Send" after a comma always counts.** "Let me know what works for you, send" now presses Return. Before, the "you" right before it made it look like part of the sentence.

## 12 November 2026, formatting by voice, "send", export and backup

- **Format as you talk.** Say "new line", "new paragraph", "bullet", "comma", "full stop" or "question mark" and you get the real thing. Italian works too: "a capo", "nuovo paragrafo", "punto elenco", "virgola", "punto interrogativo". When you're talking *about* them ("add a new line to the file", "a missing comma"), they stay as words.
- **Say "send" at the end** (or "invia") and it presses Return after pasting, so a Slack or WhatsApp message goes without touching the keyboard. Not when it's part of the sentence ("I'll send", "te lo invia"). Turn it off in **Settings → General → Say “send” to send**.
- **Meetings can start by themselves.** **Settings → Meetings → Take notes by itself** (off by default) starts the notes as soon as a call is noticed, without the Take Notes button. The offer to take notes has its own switch there too.
- **Export a meeting** as Markdown, plain text or PDF, from the **Export** button on a meeting.
- **Backup and restore** in **Settings → General → Backup**. One zip with your meetings, history, Dictionary, snippets, styles and commands. API keys aren't in it. Restoring adds what's missing and deletes nothing, and puts your settings back as they were in the backup.

## 12 November 2026, better meeting transcripts and names

- **Meetings now use Parakeet on this Mac** when it's downloaded, instead of Groq. We tested both on three recorded meetings (English, Italian, a business call). Parakeet got more words right (12–16% wrong against 14–28% for Groq) and was about 5 times faster. The audio doesn't leave the Mac. If Parakeet fails on a piece, Groq does it.
- **Names are spelled right more often.**
  - Parakeet now listens for the names in your Dictionary and checks them against the audio. The first time, a small model is downloaded for this (about 100 MB).
  - **Settings → Meetings → Names from Calendar** (off by default). It reads who's invited to the call from Calendar and adds their names too. It asks for Calendar access when you turn it on.
  - **In Google Meet, the names on the video tiles are read too**, every 10 seconds, so people who join late count. Nothing to turn on. Your own name is left out.
  - **With only one other person on the call, the transcript uses their name** instead of *Them*.
- **Google Meet: turn on captions (the CC button) and the transcript says who said what, by name**, instead of *Person 1*, *Person 2*. Lapis doesn't use Meet's text, only whose captions are moving at each moment. Captions are only shown to you. In a test with three voices, every sentence got the right name.
  - In the test call, it fixed all 4 people's names that Parakeet had got wrong before (for example "Randy Givens" → "Randy Giveans"), without changing other words.
- **Claude fixes names after the call.** Paste an Anthropic key in **Settings → Meetings → Claude**. When the call ends, Claude reads the transcript and fixes misheard names of people, companies and products, before the recap is written. It sends the transcript to Anthropic, so it's off with *Only this Mac*. About $0.10 for an hour of call.
- **Claude also works out who Person 1, Person 2… are**, from what people say ("thanks Marco", "Sara, can you…") and the names in the call. Only when it's clear; otherwise the label stays and you can still click it to rename. Same request as the name fixes, so no extra cost.
- **Settings has a Meetings page** with what transcribes your calls, the Calendar switch and the Claude key.

## 12 November 2026, Apple Intelligence and voices in meetings

- **Cleanup on this Mac.** When Groq can't clean up the text (offline, out of free requests, slow, or with *Only this Mac*), Apple Intelligence on the Mac does it instead. Before, the text was pasted as heard.
  - It's lighter than Groq: punctuation, capitals and filler words go, your words stay as they are. Tones, Dictionary hints and "no wait" corrections are Groq only. In tests, the small model got those wrong and sometimes changed the meaning.
  - About a second per dictation. It loads while you talk.
- **Only this Mac now means everything.** Speech, cleanup and meeting recaps all stay on the Mac. Commands (right ⌥) still use Groq.
- **Settings → Speech → Engines** has an Apple Intelligence row: Backup, In use, or Off with the reason (for example, if Apple Intelligence is turned off in System Settings).
- **Meetings: who said what.** When the call ends, the voices on the other side are told apart and the transcript says *Person 1*, *Person 2*… instead of *Them*. With only one other person it stays *Them*. The speaker models are downloaded the first time (about 30 MB).
  - **Click a name in the transcript** to say who it is. It's changed everywhere in that meeting, recap included.
  - During the call, the other side's audio is kept in a temporary file for this and deleted as soon as the notes are written.
- **Meeting recaps on this Mac.** With *Only this Mac*, or when Groq fails, Apple Intelligence writes the recap. It's plainer than Groq's but stays on the Mac.
- The transcript now goes sentence by sentence, so you and the others interleave properly instead of in 25-second blocks.
- **Fixed: meeting transcripts with holes.** About one piece in ten sent to Groq came back as a few Dictionary words instead of what was said, so up to 25 seconds went missing. Now that piece is asked again without the Dictionary words.

## 12 November 2026, speech models on this Mac

- **Settings → Speech → Engines: download a speech model to run on this Mac.**
  - *Parakeet* (630 MB, recommended): about a tenth of a second per sentence, English, Italian and 23 more.
  - *Whisper large v3 turbo* (630 MB): the model Groq runs, 1–3 s per sentence here, uses your Dictionary words as hints.
  - Each has Download (with progress), Use, and a bin to delete it and free the space. The first time after downloading it gets ready for the Mac's chip: under a minute for Parakeet, about 10 minutes for Whisper.
- **Speech goes to: Groq first, or Only this Mac.** With *Groq first*, a downloaded model replaces Apple's engine as the backup when you're offline or Groq is slow. With *Only this Mac*, your voice never leaves the Mac. Cleanup still uses Groq, text only.
- Meeting notes follow the same choice.
- The Meetings icon in the sidebar is now a camera, the same width as the others, so the names line up.
- History shows which engine wrote each dictation (Groq, Parakeet, Whisper or Apple), and the status under the app name says which local model is ready.
- The model loads while you talk and is unloaded after 10 idle minutes, so it doesn't take memory when you're not dictating.

## 12 November 2026, right-hand keys only

- **Only the right ⌘ and the right ⌥ start dictation and commands** (and stop them). The left keys are now free for normal shortcuts. Every hint in the app says "right ⌘" / "right ⌥".

## 12 November 2026, meetings

Meeting notes, without a bot joining the call. Built so far:
- **Hearing the call.** Lapis can listen to just the meeting app (Zoom, Meet in a browser, Webex, Teams, FaceTime, Slack, Discord) plus your mic, as two separate sides.
- **Noticing calls.** When one of those apps starts using the mic, a pill asks "Zoom call · Take notes?". It stays until you answer it or the call ends, with a soft sound when it appears (a 12-second offer was too easy to miss). It doesn't ask again for the same call.
- **Meetings page** in the sidebar (⌘4). Every meeting, by day, with the app's icon, time and length. On the right: the recap (summary, decisions, action items you can tick, open questions) and the transcript with times and You / Them. Search, Copy Notes, Open in Editor, Show in Finder, Move to Trash. While a call is being written down it updates by itself. The toolbar has Take Notes / Stop. The other pages moved one number along (Dictionary is now ⌘5).
- Very short calls (under about 40 words) get "Too short for a recap" instead of a made-up summary.
- **Settings → General → Where it shows: Pill or Notch**, picked by clicking one of two small previews. Each shows a mini screen playing a dictation, then a call offer, where they'd really appear.
  - *Pill* (default): dictation at the bottom as before; call messages use the same glass pill but at the top, under the menu bar, so they don't cover the call's buttons.
  - *Notch*: everything, dictation included, drops down from the notch as a small black island.
- **The call's own logo**: a call in the browser shows the Meet / Teams / Webex / Zoom logo instead of Safari's or Chrome's, in the offer and on the Meetings page. The logos are fetched once and kept on the Mac.
- The offer is shorter: logo, "Google Meet", Take Notes, ✕.
- A Meet call in Safari is no longer mistaken for FaceTime. FaceTime only counts when the FaceTime app is open.
- **While taking notes:** the menu bar shows a record icon and the time. The menu has the "Taking notes" row with Stop, or "Take Notes" for a call it didn't notice.
- **Stops by itself** about 20 seconds after the call app lets go of the mic.
- If the call stays silent for 20 seconds, the pill says "Can't hear the call" with a button to the permission setting.

- **Notes, quick version.** While the call runs, both sides are written down every ~25 seconds into a file in **Documents → Lapis Meetings**, as "You" and "Them" lines with times. When the call ends, a recap (summary, decisions, action items, open questions) goes on top, and the pill shows "Meeting notes ready" with Open.
- If the mic picks up the others through the speakers, those repeated lines are dropped.
- The call doesn't end while you're muted, as long as the call app is still playing sound.

No audio is saved.

## 12 November 2026, afternoon

- **No more long "Writing" when Groq is slow.** It used to wait up to 20 s for Groq, then try again for another 20 s before using the Mac (42 s once at 12:22). Now it waits 5 to 12 s depending on how long you talked, never tries twice, and the pill says "Groq is slow, using this Mac" while the Mac takes over.
- The project folder and the GitHub repo are now both called Lapis (github.com/filippocappa/lapis, private). The old Parla files went to the Trash.

## 12 November 2026, later

- **Commands:** the plain Write / Open and search switch is now a wide sliding switch, with a one-line description under each side.
- **Stats → Fun facts:** starts on a random fact each time, not always the book.
- **Settings (⌘,):** now a 16:9 window with a sidebar, like the main window. That also removes the big highlight box that showed over the tabs.
- **Settings → Speech → Engines:** shows what runs online (Groq, Whisper large v3 turbo) and offline (Apple's speech engine), and which one is in use.
- **Settings → Speech → Today on Groq's free plan:** the numbers now account for the steady refill (one cleanup back every ~1.5 min, one transcription every ~45 s) instead of assuming a reset.

## 12 November 2026

### Speed
- **It isn't live streaming.** It still waits for you to stop, but two things make it much faster:
  - **Smaller upload.** Audio is compressed before it goes to Groq (about 7 times smaller). On a 43-second clip, transcribing went from about 2 s to 0.7 s.
  - **Early parts.** After 15 seconds of talking, the audio so far is sent at your next natural pause, while you keep talking. When you stop, only the last part is left. In the same test, the last part took 0.44 s against 0.81 s for the whole clip, with the same text.
- History now shows the app you pasted into, not the one you were in when you started talking.

### Commands (sidebar → Commands)
- Two tabs: **Write** and **Open and search**.
- **Your commands.** Save a short name with your own instruction, for example "bullets" → "Turn it into a bullet list".
  - With text selected, it runs your instruction on the selection.
  - With nothing selected, it writes from what you say after the name and pastes it at your cursor ("standup finished login, working on stats").
  - Anything you say after the name is added just that once ("bullets, keep it to three").
  - Starters: bullets, tldr, reply, translate, standup.
- **Your sites.** Add a site it doesn't know (name and address). "open Linear" and "search Linear for …" then work. To search inside the site, search it for the word TEST and paste that address.

### Style (sidebar → Style)
- Cleanup is merged into Style; there's no separate Cleanup setting any more.
  - Formal = cleaned and smoothed.
  - Normal and the casual tones = cleaned.
  - Exact = the words as heard.
- A slider per app with an icon for each tone.
- **Examples written for each app.** The model guesses what you'd typically dictate in that app and writes it in every tone. A new app gets one a few seconds after you add it.
- **Edit Tones** (top right) shows what each tone tells the AI, and lets you change it. Reset puts back the original. The base cleanup instructions are at the bottom.
- **Custom** tone that follows instructions you write.
- Casual is now clearly different from Normal: it trims words, joins sentences with commas, and drops the final full stop.
- Formal no longer translates Italian into English.

### Stats (sidebar → Stats)
- The number tiles have small charts inside.
- **Fun facts** show one at a time. A bar fills over 7 seconds, then it moves on. It pauses while the pointer is over it. Click a bar to jump; click the book fact for another book.

### Snippets (sidebar → Snippets)
- Same tile look as the other pages.
- When empty, it shows starters (my email, my phone, my address, meeting link, sign off). Click one to fill the boxes.

### Settings (⌘,)
- Tabs with icons: General, Speech, Permissions. Each group sits in its own tile, with an icon on every row.
- All tabs are the same size, so switching no longer resizes the window (that was the flash).
- "Learn from my fixes" moved to General. The cleanup model is under Speech → Advanced.
- **Speech → Today on Groq's free plan.** Shows how many transcriptions and cleanups are left today and when they refill. The numbers update with every dictation; Check Now asks Groq again.

### Look
- Page titles use a serif font (New York). Easy to switch back.

## Groq's free plan, in short
- Per day: 2,000 transcriptions and 1,000 cleanups. A dictation uses up to 2 transcriptions and 1 cleanup.
- It doesn't reset at midnight. Each one you use comes back on its own, spread over 24 hours: a cleanup every ~86 s, a transcription every ~43 s.
- Per minute: about 8 dictations.
- When a limit is hit, speech falls back to Apple's engine on the Mac and text pastes without cleanup.
