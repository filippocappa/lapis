// Runs first in the meeting's page, before the page's own scripts (Verbatim's bot, ChromeDevTools.prepare).
// It gives the page a silent mic and camera, so the bot never opens the Mac's real ones, and it hears every
// voice of the call: each remote audio track goes into one 16 kHz mix, handed to Verbatim in 0.25 s pieces
// through the `__verbatimBot` binding. Nothing is captured until Verbatim calls __vb.startCapture() (the bot
// was let in), so the recording's time 0 is the moment the bot joined.
//
// Hearing the call inside the page (hooking RTCPeerConnection) is how Vexa (Apache-2.0) and Attendee do it;
// this is our own code.
(() => {
  if (window.__vb || window.top !== window) return;

  const send = (o) => { try { window.__verbatimBot(JSON.stringify(o)); } catch (e) {} };
  const log = (m) => send({ t: 'log', m: String(m) });

  // A mic and a camera that only ever send silence and black.
  const md = navigator.mediaDevices;
  if (md) {
    md.getUserMedia = async (c) => {
      const tracks = [];
      if (c && c.audio) {
        const ac = new AudioContext();
        tracks.push(...ac.createMediaStreamDestination().stream.getAudioTracks());
      }
      if (c && c.video) {
        const canvas = document.createElement('canvas');
        canvas.width = 640; canvas.height = 360;
        canvas.getContext('2d').fillRect(0, 0, 640, 360);
        tracks.push(...canvas.captureStream(1).getVideoTracks());
      }
      return new MediaStream(tracks);
    };
  }

  // Every remote audio track, as the page receives it.
  const tracks = new Map();   // id -> track, connected once capture starts
  let capturing = false, ctx = null, mix = null;

  const Orig = window.RTCPeerConnection;
  if (Orig) {
    const Hooked = function (...args) {
      const pc = new Orig(...args);
      pc.addEventListener('track', (e) => addTrack(e.track));
      return pc;
    };
    Hooked.prototype = Orig.prototype;
    Object.setPrototypeOf(Hooked, Orig);
    window.RTCPeerConnection = Hooked;
  }
  // Also what the page plays, in case a track came some other way.
  setInterval(() => {
    document.querySelectorAll('audio, video').forEach((el) => {
      const s = el.srcObject;
      if (s && s.getAudioTracks) s.getAudioTracks().forEach(addTrack);
    });
  }, 3000);

  function addTrack(track) {
    if (!track || track.kind !== 'audio' || tracks.has(track.id)) return;
    tracks.set(track.id, track);
    if (capturing) connect(track);
  }

  function connect(track) {
    try {
      ctx.createMediaStreamSource(new MediaStream([track])).connect(mix);
      log('hearing track ' + track.id);
    } catch (e) { log('track failed: ' + e); }
  }

  // Float32 to base64, in slices (String.fromCharCode takes only so many arguments).
  function base64(f) {
    const u = new Uint8Array(f.buffer, f.byteOffset, f.byteLength);
    let s = '';
    for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode.apply(null, u.subarray(i, i + 0x8000));
    return btoa(s);
  }

  // Pieces of 128 frames from the worklet, sent on in pieces of 4000 (0.25 s) with the first one's position.
  let parts = [], partsFrame = -1, partsLength = 0;
  function flush() {
    if (!partsLength) return;
    const all = new Float32Array(partsLength);
    let o = 0;
    for (const p of parts) { all.set(p, o); o += p.length; }
    send({ t: 'audio', frame: partsFrame, data: base64(all) });
    parts = []; partsLength = 0; partsFrame = -1;
  }
  function take(frame, data) {
    if (partsFrame >= 0 && frame !== partsFrame + partsLength) flush();
    if (partsFrame < 0) partsFrame = frame;
    parts.push(data); partsLength += data.length;
    if (partsLength >= 4000) flush();
  }

  const workletSource = `
    class VerbatimPCM extends AudioWorkletProcessor {
      process(inputs) {
        const input = inputs[0];
        const out = new Float32Array(128);
        if (input && input.length) out.set(input[0].subarray(0, 128));
        this.port.postMessage({ frame: currentFrame, data: out }, [out.buffer]);
        return true;
      }
    }
    registerProcessor('verbatim-pcm', VerbatimPCM);`;

  async function startCapture() {
    if (capturing) return true;
    capturing = true;
    ctx = new AudioContext({ sampleRate: 16000 });
    mix = ctx.createGain();
    const mute = ctx.createGain();
    mute.gain.value = 0;
    mute.connect(ctx.destination);
    try {
      const url = URL.createObjectURL(new Blob([workletSource], { type: 'application/javascript' }));
      await ctx.audioWorklet.addModule(url);
      const node = new AudioWorkletNode(ctx, 'verbatim-pcm', {
        numberOfInputs: 1, numberOfOutputs: 1, outputChannelCount: [1],
        channelCount: 1, channelCountMode: 'explicit', channelInterpretation: 'speakers',
      });
      node.port.onmessage = (e) => take(e.data.frame, e.data.data);
      mix.connect(node);
      node.connect(mute);
      log('capture: worklet');
    } catch (e) {
      // Older way, if the worklet is refused: bigger pieces, timed by the context's clock.
      log('worklet refused (' + e + '), using a script processor');
      const sp = ctx.createScriptProcessor(4096, 1, 1);
      sp.onaudioprocess = (ev) => {
        take(Math.round(ev.playbackTime * 16000), new Float32Array(ev.inputBuffer.getChannelData(0)));
      };
      mix.connect(sp);
      sp.connect(mute);
    }
    for (const t of tracks.values()) connect(t);
    if (ctx.state !== 'running') ctx.resume();
    setInterval(() => { if (ctx.state !== 'running') ctx.resume(); }, 2000);
    return true;
  }

  // Seconds since capture began, on the same clock as the audio; null before it.
  const now = () => (ctx ? ctx.currentTime : null);

  // The centre of the first visible element matching, for a real click from Verbatim.
  // A spot the click really lands on: Zoom covers part of its Join button with another layer, so when the
  // centre belongs to something else, other spots of the element are tried.
  function point(el) {
    if (!el) return null;
    el.scrollIntoView({ block: 'center', inline: 'center' });
    const r = el.getBoundingClientRect();
    if (r.width < 1 || r.height < 1) return null;
    const spots = [[0.5, 0.5], [0.25, 0.5], [0.75, 0.5], [0.5, 0.25], [0.5, 0.75], [0.15, 0.5], [0.85, 0.5]];
    for (const [fx, fy] of spots) {
      const x = r.left + r.width * fx, y = r.top + r.height * fy;
      const hit = document.elementFromPoint(x, y);
      if (hit && (hit === el || el.contains(hit) || hit.contains(el))) return { x, y };
    }
    return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
  }
  function visible(selector, root) {
    for (const el of (root || document).querySelectorAll(selector)) {
      const r = el.getBoundingClientRect();
      if (r.width > 0 && r.height > 0) return el;
    }
    return null;
  }
  // A button with a line of text that is one of `texts` (or matches a regular expression). By line, because
  // icons are letters too: "Continue as guest" reads "Continue as guest\narrow_forward".
  function button(texts, root) {
    for (const el of (root || document).querySelectorAll('button, [role="button"]')) {
      const lines = (el.innerText || el.textContent || '').split('\n').map((l) => l.trim()).filter(Boolean);
      if (!lines.length) continue;
      const ok = texts.some((x) => lines.some((t) => (x instanceof RegExp ? x.test(t) : t === x)));
      if (!ok) continue;
      const r = el.getBoundingClientRect();
      if (r.width > 0 && r.height > 0) return el;
    }
    return null;
  }

  // Any visible element matching `selector` whose own text is one of `texts` (links as well as buttons).
  function withText(selector, texts, root) {
    for (const el of (root || document).querySelectorAll(selector)) {
      const t = (el.innerText || el.textContent || '').trim();
      if (!texts.some((x) => (x instanceof RegExp ? x.test(t) : t === x))) continue;
      const r = el.getBoundingClientRect();
      if (r.width > 0 && r.height > 0) return el;
    }
    return null;
  }
  const pageText = () => (document.body ? document.body.innerText : '');
  const has = (t, list) => list.some((x) => t.includes(x));

  // A speaker read from the call's tiles (Zoom, Teams): told to Verbatim every second while it lasts, the
  // way the Zoom app's active speaker is read. Only the bot's own name is left out (on Verbatim's side).
  function watchTiles(current) {
    setInterval(() => {
      let name = null;
      try { name = current(); } catch (e) {}
      const at = now();
      if (name && at !== null) send({ t: 'speaking', name, at });
    }, 1000);
  }

  window.__vb = { send, log, startCapture, now, point, visible, button, withText, pageText, has, watchTiles, tracks: () => tracks.size };
})();
