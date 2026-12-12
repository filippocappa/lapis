# One meeting, two devices: plan

Written 12 Dec 2026. Plan only, no code yet. The idea: the iPhone and the Mac (or two iPhones) take notes on the same meeting. Each one listens. The note uses the better mic at each moment. If one stops (battery, the app closed, out of range), the other carries on. Your notes can be typed on either device.

## What exists today

- Each device records alone. The iPhone writes its note live into iCloud Drive; the Mac sees it about every 3 minutes, but read-only. The audio arrives only at Stop.
- **Join** (Select to Join, Dec 2026) puts meetings one *after* another. It is the building block for the end of a shared meeting, but two devices record the *same* minutes, so their notes overlap. Lining them up is a different job.
- Voice prints are kept per meeting on the device that recorded it (`VoiceBook.keep`). Join already uses them to give the same person the same label.
- `KeyLink` (iCloud key-value store) tells the keyboard the app is busy. It is far too slow for live use: seconds to minutes.

## The design

**Lead and helper.** The device that starts first leads. It writes the note and makes the transcript. The other one helps: it records its own audio and sends it to the lead. Either device can stop the meeting for both.

**Finding each other.** Use Network.framework with peer-to-peer on (`includePeerToPeer`, Bonjour service `_lapis._tcp`), or MultipeerConnectivity. Both use Apple's direct Wi-Fi (AWDL) and Bluetooth, not the network's router. That matters here: the campus Wi-Fi keeps devices apart, which is why `devicectl` can't see the iPhone. Pair only devices signed into the same iCloud account: a code shared through the iCloud key-value store, checked when they connect.

**One clock.** At connect, and again every minute, swap timestamps a few times (NTP-style; keep the round trip with the least delay). Every audio chunk carries the lead's time. At the end, cross-correlate a few seconds of both recordings to fix the last tens of milliseconds.

**Which mic.** The helper sends 3-second chunks as 16 kHz mono AAC (about 12 KB each; the same cut as `PhoneMeeting.cut`), plus its level and speech probability (VAD). For each window, the lead transcribes **one** of the two:
- the louder one with speech in it, and only if it wins by a margin (3 dB) for two windows in a row, so it doesn't flip back and forth;
- you can pin one in the recording screen ("Use this iPhone's mic").

Never transcribe both into the note: they hear the same words. The echo gate idea (`e59a24b`) applies here too.

**If one drops.**
- *Helper gone*: the lead carries on with its own mic. Nothing changes in the note.
- *Lead gone*: after 10 s with nothing from the lead, the helper becomes the lead. It starts its own note from that minute, with a "taking over" marker.
- *Back again*: the two hand over the missing stretch, as audio, when they reconnect.
- *Never back*: both still have their full recordings. At Stop, a **merge by time** (below) puts it together.

**Your notes on either.** Every typed line is sent to the other device at once, as (device, time, text). Each device appends what arrives; nothing is edited in place across devices, so there's no conflict to resolve. At the end, "Your notes" is all of it in time order. The iPhone's `typed` already saves itself as you type (`typedSave`), so only the sending is new.

**Merge by time** (also the fix for "I started both and forgot to link them"):
1. Line up the two recordings with the clock, or by cross-correlation if there's no clock.
2. In each window, keep the lines from the device chosen as above. Where only one device has lines, keep those.
3. Voices: the same person on both devices gets one label, through the prints (`VoiceBook.sameVoices`, as Join does).
4. The audio: the chosen device's audio per window, or simply the lead's whole recording, the helper's filling the gaps only.

Join (`MeetingImport.joinNow`) and `MeetingRecording.join` already do most of this, for parts laid one after another. Merge needs the overlap: dropping lines that both have.

## Steps

0. **Spike: does it hold up with the phone locked?** (1–2 days.) Run the transport between the iPhone in the background (audio mode, locked) and the Mac for an hour. Measure dropped chunks, delay, and battery. **If iOS stops the peer-to-peer link in the background, the plan changes**: the helper records alone and everything happens at the merge, like the "never back" case. Decide here.
1. Merge by time for two finished meetings: select two that overlap, then Join merges them instead of putting them end to end. No live link needed, and useful by itself. (2–3 days.)
2. The live link: pairing, clock, chunks, sending typed lines. (3–4 days.)
3. Mic choice per window, failover, takeover, and catching up after a reconnect. (3–4 days.)
4. UI: "Also on your Mac/iPhone" with a live meter for each device; pin a mic; a "Taking over" marker in the transcript. (2 days.)
5. Tests: the silent test kit (`-testMeeting`) with two recordings of the same AMI meeting from two mics (AMI has both close-talk and room mics: a natural test pair).

About 2–3 weeks in all. Step 1 is worth doing even if the rest waits.

## Risks

- **Background networking on iOS**: see step 0.
- **Mac in-person meetings.** The Mac records calls (app audio plus mic). The helper case is a room meeting with the Mac's mic. Check that the Mac's in-person path cuts and labels the same way.
- **Battery**: a second radio stream for hours. Settings → Battery (Dec 2026) will show the cost.
- **Privacy**: the audio travels encrypted, device to device only (TLS with the pairing code). It never goes through a server.
