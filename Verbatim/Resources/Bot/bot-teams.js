// Microsoft Teams in the browser, as a guest, for Verbatim's bot: the same questions as bot-meet.js. Who is
// talking comes from Teams' live captions (the author next to each line), read the same way as Meet's.
//
// Selectors and page texts adapted from Vexa (Apache-2.0, github.com/Vexa-ai/vexa: modules/join/src/msteams,
// teams-capture and the bot's caption wiring) and screenapp's meeting-bot (MIT, github.com/screenappai/meeting-bot:
// src/bots/MicrosoftTeamsBot.ts). Labels are English: Chrome is started in English for the bot.
(() => {
  if (!window.__vb || window.__vb.call) return;
  const vb = window.__vb;
  const has = vb.has;

  const LOGIN = ['login.microsoftonline.com', 'login.microsoftonline.us', 'login.microsoftonline.de', 'login.microsoft.com',
                 'login.live.com', 'login.windows.net', 'login.partner.microsoftonline.cn'];

  const menuItem = (test) => {
    for (const el of document.querySelectorAll('[role="menuitem"], [role="menuitemcheckbox"], [role="menuitemradio"]')) {
      const t = (el.innerText || el.textContent || '').trim().toLowerCase();
      const r = el.getBoundingClientRect();
      if (r.width > 0 && r.height > 0 && test(t)) return el;
    }
    return null;
  };
  let captionsOn = false, moreTries = 0;
  // "Ann (Guest)" is Ann.
  const plain = (n) => n.replace(/\s*\((Guest|Unverified|External)\)$/i, '').trim();

  const targets = {
    // The page that offers the Teams app: stay in the browser.
    browser: () => vb.visible('button[aria-label="Join meeting from this browser"], button[aria-label="Continue on this browser"], button[aria-label="Join on this browser"]') ||
                   vb.button(['Continue on this browser', 'Join on this browser', 'Join from browser', 'Continue']),
    name: () => vb.visible('input[data-tid="prejoin-display-name-input"], input[placeholder*="name" i]'),
    // Labels that name what a click does: only there while the camera or mic is on.
    cameraOff: () => vb.visible('input[data-tid="toggle-video"][checked], [role="switch"][data-tid="toggle-video"][aria-checked="true"], button[aria-label*="Turn camera off" i], button[aria-label*="Turn off camera" i]'),
    micOff: () => vb.visible('button[aria-label*="Mute mic" i], button[aria-label*="Turn off mic" i], [role="switch"][title*="Mute" i]'),
    // "Don't use audio" would leave the bot hearing nothing.
    computerAudio: () => vb.visible('[role="radio"][aria-label*="Computer audio" i]:not([aria-checked="true"])'),
    join: () => {
      const b = vb.button(['Join now', 'Join']);
      return b && !b.disabled && b.getAttribute('aria-disabled') !== 'true' ? b : null;
    },
    // Live captions, through More: straight in the menu for a guest, under "Language and speech" otherwise.
    more: () => {
      if (captionsOn || moreTries >= 3) return null;
      moreTries++;
      return vb.visible('#callingButtons-showMoreBtn, button[aria-label="More"], button[aria-label="More options"]');
    },
    captions: () => {
      const m = menuItem((t) => t === 'captions' || t === 'show live captions' || t === 'turn on live captions' || t === 'live captions');
      if (m) captionsOn = true;
      return m;
    },
    speech: () => (captionsOn ? null : menuItem((t) => t.includes('language') && t.includes('speech'))),
    liveCaptions: () => {
      if (captionsOn) return null;
      const m = menuItem((t) => t.includes('live captions') && !t.includes('off'));
      if (m) captionsOn = true;
      return m;
    },
    // A menu left open: close it with More again.
    menuOpen: () => (vb.visible('[role="menu"]') ? vb.visible('#callingButtons-showMoreBtn, button[aria-label="More"], button[aria-label="More options"]') : null),
    leave: () => vb.visible('#hangup-button, button[data-tid="hangup-main-btn"], button[aria-label="Leave"]'),
    leaveConfirm: () => {
      const d = vb.visible('[role="dialog"], [role="alertdialog"]');
      return d ? vb.button(['Leave', 'Leave meeting'], d) : null;
    },
    chat: () => vb.visible('#chat-button, button[data-tid="chat-button"], button[aria-label="Chat"], button[aria-label^="Show conversation"]'),
    chatBox: () => vb.visible('[data-tid="ckeditor"][contenteditable="true"], [data-tid="ckeditor"] [contenteditable="true"], div[role="textbox"][contenteditable="true"]'),
    // "Are you sure you don't want audio or video?" and other questions before carrying on.
    dialog: () => {
      const d = vb.visible('[role="dialog"], [role="alertdialog"]');
      if (!d) return null;
      return vb.button(['Continue without audio or video', 'Got it', 'Dismiss', 'OK'], d);
    },
  };

  function state() {
    if (LOGIN.includes(location.host)) return 'signin';
    const t = vb.pageText();
    if (has(t, ["You've been removed from this meeting", 'You’ve been removed from this meeting', 'You have been removed'])) return 'removed';
    if (has(t, ['Sorry, but you were denied', 'You were denied entry', 'denied access to the meeting'])) return 'denied';
    if (targets.leave() && !has(t, ['Someone will let you in shortly', "You're in the lobby", 'You’re in the lobby'])) return 'incall';
    if (has(t, ['Meeting ended', 'Call ended', 'The meeting has ended'])) return 'ended';
    if (has(t, ['Someone will let you in shortly', "You're in the lobby", 'You’re in the lobby', 'Waiting for someone to let you in', 'Waiting to be admitted'])) return 'lobby';
    if (has(t, ['Meeting not found', "This meeting doesn't exist", 'This meeting doesn’t exist'])) return 'invalid';
    if (has(t, ['Unable to join', "We couldn't join you", 'We couldn’t join you'])) return 'blocked';
    if (targets.browser() || targets.name() || targets.join()) return 'prejoin';
    return 'loading';
  }

  function where(what) {
    const f = targets[what];
    return f ? vb.point(f()) : null;
  }

  function people() {
    const names = new Set();
    document.querySelectorAll('[data-tid="roster-participant"], [data-tid*="roster-item"]').forEach((row) => {
      const s = (row.innerText || '').split('\n').map((l) => l.trim()).filter(Boolean)[0];
      if (s) names.add(s);
    });
    document.querySelectorAll('[data-stream-type] [data-tid*="display-name"]').forEach((e) => {
      const s = (e.textContent || '').trim();
      if (s) names.add(s);
    });
    return [...names].map(plain).filter((n) => n && n !== 'You');
  }

  // Each caption line: an author and a text, in page order. A person's text growing means they're talking.
  function entries() {
    const box = document.querySelector('[data-tid="closed-caption-renderer-wrapper"]');
    if (!box) return null;
    const out = [];
    let name = null;
    for (const el of box.querySelectorAll('[data-tid="author"], [data-tid="closed-caption-text"]')) {
      const s = (el.textContent || '').trim();
      if (el.getAttribute('data-tid') === 'author') name = plain(s);
      else if (name && s) out.push({ name, text: s });
    }
    return out;
  }

  let watching = false;
  function watchSpeakers() {
    if (watching) return;
    watching = true;
    const last = new Map();
    setInterval(() => {
      const list = entries();
      if (!list) return;
      const latest = new Map();
      for (const e of list) latest.set(e.name, e.text);
      for (const [name, text] of latest) {
        if (last.get(name) === text) continue;
        last.set(name, text);
        const at = vb.now();
        if (at !== null) vb.send({ t: 'speaking', name, at, text: text.slice(-80) });
      }
    }, 300);
  }

  const prejoin = [['browser', 'step'], ['name', 'name'], ['cameraOff', 'toggle'], ['micOff', 'toggle'], ['computerAudio', 'toggle'], ['join', 'join']];
  const setup = ['more', 'captions', 'speech', 'liveCaptions', 'menuOpen'];

  vb.call = { state, where, people, prejoin, setup, watchSpeakers };
})();
