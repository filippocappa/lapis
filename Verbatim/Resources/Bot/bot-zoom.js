// Zoom in the browser (the web client, app.zoom.us/wc/…), for Verbatim's bot: the same questions as
// bot-meet.js. Who is talking comes from the active speaker's tile, as with the Zoom app.
//
// Selectors and page texts adapted from Vexa (Apache-2.0, github.com/Vexa-ai/vexa: modules/join/src/zoom and
// zoom-capture) and screenapp's meeting-bot (MIT, github.com/screenappai/meeting-bot: src/bots/ZoomBot.ts).
// Labels are English: Chrome is started in English for the bot.
(() => {
  if (!window.__vb || window.__vb.call) return;
  const vb = window.__vb;
  const has = vb.has;

  const targets = {
    cookies: () => vb.visible('#onetrust-accept-btn-handler'),
    // The meeting's landing page (a link that isn't the web client): "Join from your browser".
    browser: () => vb.withText('a, button, [role="button"]', [/^join from (your )?browser$/i]),
    // Zoom's own question before asking the browser for the mic and camera. "Allow" matters: without it
    // Zoom doesn't send the bot anyone's audio. (The mic and camera it gets are the silent ones.)
    allow: () => vb.button(['Allow', /^Use microphone and camera$/i]),
    name: () => vb.visible('#input-for-name, #inputname, input[placeholder="Your Name" i], input[aria-label="Your Name" i]'),
    micOff: () => vb.visible('#preview-audio-control-button[aria-label="Mute"]'),
    cameraOff: () => vb.visible('#preview-video-control-button[aria-label="Stop Video"]'),
    join: () => {
      const b = vb.visible('button.preview-join-button, #joinBtn') || vb.button(['Join']);
      return b && !b.disabled && !b.classList.contains('disabled') ? b : null;
    },
    // Once in: computer audio, in case Zoom asks.
    audio: () => vb.button([/^Join Audio by Computer$/i, /^Join with Computer Audio$/i, /^Join Audio$/i]),
    leave: () => vb.visible('[footer-section="right"] button[aria-label="Leave"], button[aria-label="Leave"]'),
    leaveConfirm: () => vb.visible('button.leave-meeting-options__btn--danger, button.leave-meeting-options__btn, button.zm-btn--danger[aria-label*="Leave"]'),
    chat: () => vb.visible('button[aria-label^="open the chat panel" i], button[aria-label^="close the chat panel" i], button[aria-label="Chat" i]'),
    chatBox: () => vb.visible('.chat-rtf-box__editor-outer [contenteditable="true"], [contenteditable="true"][aria-label*="chat" i], textarea.chat-box__chat-textarea'),
    dialog: () => {
      const m = vb.visible('.zm-modal, .ReactModal__Content, .relative-tooltip');
      if (!m) return null;
      // Not the leave question, and not a "removed / ended" notice (state() reads those first).
      if (m.querySelector('.leave-meeting-options__btn')) return null;
      return vb.button(['OK', 'Got it', 'Close'], m);
    },
  };

  function state() {
    const t = vb.pageText();
    const lower = t.toLowerCase();
    if (/(^|\.)zoom\.us$/.test(location.host) && location.pathname.startsWith('/signin')) return 'signin';
    if (has(lower, ['sign in to join this meeting', 'authentication is required', 'only authenticated users can join', 'this meeting requires authentication'])) return 'signin';
    if (has(lower, ["automated bots aren't allowed", 'automated bots aren’t allowed', 'must use zoom rtms', 'detected you may be a bot'])) return 'blocked';
    if (has(lower, ['you have been removed', 'removed from the meeting'])) return 'removed';
    if (has(lower, ['this meeting has been ended by host', 'meeting has ended', 'ended by the host', 'host ended the meeting'])) return 'ended';
    if (targets.leave()) return 'incall';
    if (has(t, ['Waiting for the host to start this meeting', 'Waiting for the host to start the meeting', 'The host has another meeting in progress'])) return 'notStarted';
    if (has(t, ['Please wait, the meeting host will let you in soon', 'Host has joined. We', 'Waiting Room', 'waiting room'])) return 'lobby';
    if (has(lower, ['this meeting link is invalid', 'meeting does not exist', 'invalid meeting id', 'this meeting id is not valid'])) return 'invalid';
    if (!targets.name() && vb.visible('input[type="password"], input[placeholder*="passcode" i]')) {
      const p = vb.visible('input[type="password"], input[placeholder*="passcode" i]');
      if (!p.value) return 'passcode';
    }
    if (targets.cookies() || targets.browser() || targets.allow() || targets.name() || targets.join()) return 'prejoin';
    return 'loading';
  }

  function where(what) {
    const f = targets[what];
    return f ? vb.point(f()) : null;
  }

  // The tiles' names. Zoom shows a name at the bottom of each tile.
  function people() {
    const names = new Set();
    document.querySelectorAll('.video-avatar__avatar-footer, .video-avatar__avatar-name').forEach((e) => {
      const s = (e.querySelector('span') || e).textContent.trim();
      if (s) names.add(s);
    });
    return [...names];
  }

  // The tile Zoom marks as the active speaker; a few places, as Zoom moves them around.
  function speaker() {
    const frame = vb.visible('.speaker-active-container__video-frame') ||
                  vb.visible('.speaker-bar-container__video-frame--active') ||
                  vb.visible('[class*="single-"][class*="-container__video-frame"]') ||
                  vb.visible('.gallery-video-container__video-frame--active, [class*="video-frame--active"]');
    if (!frame) return null;
    const footer = frame.querySelector('.video-avatar__avatar-footer, .video-avatar__avatar-name');
    if (!footer) return null;
    // Muted means the tile is only pinned or left over.
    if (footer.querySelector('[class*="muted" i], [aria-label*="muted" i]')) return null;
    const n = ((footer.querySelector('span') || footer).textContent || '').trim();
    return n || null;
  }

  let watching = false;
  function watchSpeakers() {
    if (watching) return;
    watching = true;
    vb.watchTiles(speaker);
  }

  const prejoin = [['cookies', 'step'], ['browser', 'step'], ['allow', 'step'], ['name', 'name'], ['micOff', 'toggle'], ['cameraOff', 'toggle'], ['join', 'join']];
  const setup = ['audio'];

  vb.call = { state, where, people, prejoin, setup, watchSpeakers };
})();
