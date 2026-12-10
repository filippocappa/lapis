// Google Meet, for Lapis's bot: where the page is (waiting room, in the call, refused…), where to click,
// who is in the call, and who is talking, read from Meet's own captions (the name next to each line).
// Labels are Meet's English ones: Chrome is started in English for the bot. Meet changes its page now and
// then; these are the places to fix when the bot stops finding something.
(() => {
  if (!window.__vb || window.__vb.call) return;
  const vb = window.__vb;

  const page = () => (document.body ? document.body.innerText : '');
  const has = (t, list) => list.some((x) => t.includes(x));

  // Never "Switch here": signed in to your own Google account while you're in the call, it would move the call
  // from you to the bot. "Join here too" keeps you in.
  const JOIN = ['Ask to join', 'Join now', 'Ask to join anyway', 'Join anyway', 'Join here too', 'Join the call now'];

  const targets = {
    continueWithout: () => vb.button([/^Continue without (microphone|camera|microphone and camera)$/i]),
    // Since late 2026 a guest picks "Continue as guest" before the name field shows.
    guest: () => (targets.name() ? null : vb.button(['Continue as guest'])),
    name: () => vb.visible('input[aria-label="Your name"], input[aria-label="Enter your name"], input[placeholder="Your name"]'),
    micOff: () => vb.visible('[role="button"][aria-label^="Turn off microphone"], button[aria-label^="Turn off microphone"]'),
    cameraOff: () => vb.visible('[role="button"][aria-label^="Turn off camera"], button[aria-label^="Turn off camera"]'),
    join: () => vb.button(JOIN),
    captions: () => vb.visible('button[aria-label^="Turn on captions"], [role="button"][aria-label^="Turn on captions"]'),
    leave: () => vb.visible('button[aria-label="Leave call"], [role="button"][aria-label="Leave call"]'),
    chat: () => vb.visible('button[aria-label^="Chat with everyone"], [role="button"][aria-label^="Chat with everyone"]'),
    chatBox: () => vb.visible('textarea[aria-label="Send a message"], textarea[placeholder="Send a message"]'),
    // "This call is being recorded" and other dialogs asking for an OK before carrying on.
    dialog: () => {
      const d = vb.visible('[role="dialog"], [role="alertdialog"]');
      if (!d) return null;
      return vb.visible('button[data-mdc-dialog-action="ok"]', d) || vb.button(['Got it', 'Dismiss', 'OK', 'Join now', 'Continue'], d);
    },
  };

  function state() {
    if (location.host === 'accounts.google.com') return 'signin';
    const t = page();
    if (has(t, ["You've been removed from the meeting", 'You’ve been removed from the meeting'])) return 'removed';
    if (has(t, ['The call ended because everyone left', 'Your host ended the meeting for everyone', 'You left the meeting', 'The meeting has ended'])) return 'ended';
    if (has(t, ['denied your request to join', 'has denied your request', 'No one responded to your request to join', 'You were not let in'])) return 'denied';
    if (has(t, ["You can't join this video call", 'You can’t join this video call', 'There is a problem connecting to this video call'])) return 'blocked';
    if (has(t, ['Asking to be let in', 'Please wait until a meeting host brings you', 'You’ll join the call when someone lets you in', "You'll join the call when someone lets you in", 'Someone will let you in soon', 'Waiting for the host'])) return 'lobby';
    if (vb.visible('[aria-label^="Turn on captions"], [aria-label^="Turn off captions"]')) return 'incall';
    if (has(t, ['Check your meeting code', 'Invalid video call name', 'Your meeting code has expired', 'The meeting code you entered doesn'])) return 'invalid';
    if (targets.name() || targets.join() || targets.continueWithout() || targets.guest()) return 'prejoin';
    return 'loading';
  }

  // Where to click for `what`, or null.
  function where(what) {
    const f = targets[what];
    return f ? vb.point(f()) : null;
  }

  // Everyone with a tile, by the name Meet shows, but the bot itself. On your own Google account the bot has
  // your name: a second tile with it is you, from your own computer, and counts.
  function people() {
    const names = new Set();
    let me = null, mine = 0;
    document.querySelectorAll('[data-self-name]').forEach((e) => { me = me || e.getAttribute('data-self-name'); });
    document.querySelectorAll('[data-participant-id]').forEach((tile) => {
      const n = tile.querySelector('span.notranslate');
      const s = n && n.textContent.trim();
      if (!s || s.includes('(Presentation)') || s.includes('(Presenting)')) return;
      if (s === me) mine += 1; else names.add(s);
    });
    if (me && mine > 1) names.add(me);
    return [...names];
  }

  // The captions box: each entry is a name and what they're saying. A person's text growing means they're
  // talking now. Same reading Lapis does through Accessibility when you're in the call yourself.
  function captionsBox() {
    return document.querySelector('[role="region"][aria-label="Captions"]') ||
           document.querySelector('[aria-label="Captions"]') ||
           document.querySelector('.vNKgIf');
  }
  function entries(box) {
    const out = [];
    const seen = new Set();
    // An entry has the speaker's picture: the smallest block around it with a name line and a text line.
    for (const img of box.querySelectorAll('img')) {
      let e = img.parentElement;
      while (e && e !== box && (e.innerText || '').split('\n').filter((l) => l.trim()).length < 2) e = e.parentElement;
      if (!e || e === box || seen.has(e)) continue;
      seen.add(e);
      const lines = e.innerText.split('\n').map((l) => l.trim()).filter(Boolean);
      out.push({ name: lines[0], text: lines.slice(1).join(' ') });
    }
    if (out.length) return out;
    // No pictures: blocks of "name, text" lines, or name and text as separate blocks one after the other.
    const kids = [...box.children].map((c) => (c.innerText || '').split('\n').map((l) => l.trim()).filter(Boolean));
    for (let i = 0; i < kids.length; i++) {
      if (kids[i].length >= 2) out.push({ name: kids[i][0], text: kids[i].slice(1).join(' ') });
      else if (kids[i].length === 1 && kids[i + 1] && kids[i + 1].length >= 1) { out.push({ name: kids[i][0], text: kids[i + 1].join(' ') }); i++; }
    }
    return out;
  }

  let watching = false;
  function watchCaptions() {
    if (watching) return;
    watching = true;
    const last = new Map();
    let missingSince = Date.now();
    setInterval(() => {
      const box = captionsBox();
      if (!box) {
        if (Date.now() - missingSince > 15000) { vb.send({ t: 'captionsMissing' }); missingSince = Date.now(); }
        return;
      }
      missingSince = Date.now();
      // Several entries by one person: the newest counts.
      const latest = new Map();
      for (const e of entries(box)) if (e.name && e.text) latest.set(e.name, e.text);
      for (const [name, text] of latest) {
        if (last.get(name) === text) continue;
        last.set(name, text);
        const at = vb.now();
        if (at !== null) vb.send({ t: 'speaking', name, at, text: text.slice(-80) });
      }
    }, 300);
  }

  // What to do on the join page, in order (see MeetingBot.join), and once in the call.
  const prejoin = [['continueWithout', 'step'], ['guest', 'step'], ['name', 'name'], ['micOff', 'toggle'], ['cameraOff', 'toggle'], ['join', 'join']];
  const setup = ['captions'];

  vb.call = { state, where, people, prejoin, setup, watchSpeakers: watchCaptions };
})();
