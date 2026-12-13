"""Lapis's promo images: each is a small HTML page, photographed by headless Chrome.

    python3 brand/render.py               # all of them (needs Google Chrome; no Python packages)
    python3 brand/render.py promo/mac     # just the ones whose path starts with that

The Mac windows are the README's own shots in .github/screens (`make shots`), the iPhone ones are in
brand/screenshots/iphone (taken on a real iPhone with the sample meetings in .github/demo-meetings).
"""

import subprocess
import sys
import tempfile
from pathlib import Path

BRAND = Path(__file__).resolve().parent
ROOT = BRAND.parent
MAC = ROOT / ".github" / "screens"
IPHONE = BRAND / "screenshots" / "iphone"
ICON = ROOT / ".github" / "icon.png"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

LAPIS = "#2D4FB8"      # the accent colour (Shared/Colors.xcassets/AccentColor)
DEEP = "#0E1F5C"       # the bottom of the app icon's gradient
NIGHT = "#070D24"      # the dark ground of the Mac promo
PAPER = "#EEF1F8"      # the light ground of the iPhone promo
INK = "#121A3A"
GOLD = "#D9B56A"       # the pyrite flecks in real lapis lazuli, used sparingly
SANS = "-apple-system, 'SF Pro Display', 'Helvetica Neue', sans-serif"
SERIF = "'New York', 'Iowan Old Style', Georgia, serif"


# -- pieces ----------------------------------------------------------------------------------------------------


def phone(name: str, width: float, tilt: float = 0, extra: str = "") -> str:
    """An iPhone screenshot in a thin dark bezel."""
    src = (IPHONE / f"{name}.webp").as_uri()
    pad = width * 0.035
    return (
        f'<div class="phone" style="width:{width}px;padding:{pad}px;border-radius:{width * 0.16}px;'
        f'transform:rotate({tilt}deg);{extra}"><img src="{src}" style="width:100%;display:block;'
        f'border-radius:{width * 0.13}px"></div>'
    )


def screen_phone(inner: str, width: float, extra: str = "") -> str:
    """A phone whose screen is drawn here rather than shot: `inner` gets the screen's width as --w."""
    pad = width * 0.035
    w = width - 2 * pad
    return (
        f'<div class="phone" style="width:{width}px;padding:{pad}px;border-radius:{width * 0.16}px;{extra}">'
        f'<div style="position:relative;width:{w}px;height:{w * 2796 / 1290}px;border-radius:{width * 0.13}px;'
        f'overflow:hidden;background:#000">{inner(w)}</div></div>'
    )


def keyboard_phone(state: str, width: float, sent: bool, extra: str = "") -> str:
    """The Lapis keyboard under a chat. The keyboard and the status bar are shot on the iPhone
    (-keyboardPreview listening|words); the chat above is drawn, a plain one that isn't any real app's."""
    def inner(w: float) -> str:
        u = w / 390                                   # the screen in points
        kb = (IPHONE / f"keyboard-{state}.webp").as_uri()
        bar = (IPHONE / "status-bar.webp").as_uri()
        bubble = f"max-width:{250 * u}px;padding:{9 * u}px {13 * u}px;border-radius:{18 * u}px;font:400 {15.5 * u}px/1.3 {SANS}"
        mine = (f'<div style="align-self:flex-end;{bubble};background:{LAPIS};color:#fff">Domani mattina ci vediamo alle 9.</div>'
                if sent else "")
        field = "" if sent else f'<span style="display:inline-block;width:{1.5 * u}px;height:{18 * u}px;background:{LAPIS};vertical-align:middle"></span>'
        return f"""
<img src="{bar}" style="position:absolute;top:0;left:0;width:100%">
<div style="position:absolute;top:{58 * u}px;left:0;right:0;display:flex;flex-direction:column;align-items:center;gap:{5 * u}px">
  <div style="width:{40 * u}px;height:{40 * u}px;border-radius:50%;background:#5B6B8F;color:#fff;
       display:flex;align-items:center;justify-content:center;font:600 {17 * u}px/1 {SANS}">M</div>
  <div style="font:500 {12 * u}px/1 {SANS};color:#fff">Marco</div>
</div>
<div style="position:absolute;left:{14 * u}px;right:{14 * u}px;bottom:{(911 / 1290 * 390 + 58) * u}px;display:flex;flex-direction:column;gap:{6 * u}px">
  <div style="align-self:center;font:500 {11 * u}px/1 {SANS};color:rgba(255,255,255,.4);margin-bottom:{4 * u}px">Today 15:02</div>
  <div style="align-self:flex-start;{bubble};background:#262629;color:#fff">Hai visto le slide nuove?</div>
  <div style="align-self:flex-end;{bubble};background:{LAPIS};color:#fff">Sì, belle. Cambierei solo il titolo della terza.</div>
  <div style="align-self:flex-start;{bubble};background:#262629;color:#fff">Ok, lo sistemo stasera</div>
  <div style="align-self:flex-start;{bubble};background:#262629;color:#fff">Ci vediamo domani? A che ora?</div>
  {mine}
</div>
<div style="position:absolute;left:{12 * u}px;right:{12 * u}px;bottom:{(911 / 1290 * 390 + 10) * u}px;height:{38 * u}px;
     border-radius:{19 * u}px;box-shadow:0 0 0 1px rgba(255,255,255,.16) inset;padding:0 {14 * u}px;display:flex;align-items:center;
     font:400 {15.5 * u}px/1 {SANS};color:rgba(255,255,255,.35)">{field}</div>
<img src="{kb}" style="position:absolute;bottom:0;left:0;width:100%">"""
    return screen_phone(inner, width, extra)


def window(name: str, width: float, extra: str = "") -> str:
    return f'<img class="window" src="{(MAC / f"{name}.png").as_uri()}" style="width:{width}px;{extra}">'


def lockup(size: float, color: str) -> str:
    """The app icon and the name, the name in New York like the app's page titles."""
    return (
        f'<div style="display:flex;align-items:center;gap:{size * 0.22}px">'
        f'<img src="{ICON.as_uri()}" style="width:{size * 1.25}px;height:{size * 1.25}px;'
        f'filter:drop-shadow(0 {size * 0.08}px {size * 0.16}px rgba(5,10,40,.35))">'
        f'<span style="font:500 {size}px/1 {SERIF};letter-spacing:-0.02em;color:{color}">Lapis</span></div>'
    )


def flecks(n: int, w: int, h: int, seed: int, opacity: float) -> str:
    """A few gold specks, like the pyrite in the stone. Fixed by the seed, so the image is the same every run."""
    x = seed
    dots = []
    for _ in range(n):
        x = (x * 1103515245 + 12345) % 2**31
        px = x % w
        x = (x * 1103515245 + 12345) % 2**31
        py = x % h
        x = (x * 1103515245 + 12345) % 2**31
        r = 0.6 + (x % 100) / 70
        dots.append(f'<circle cx="{px}" cy="{py}" r="{r:.2f}" fill="{GOLD}"/>')
    return (f'<svg width="{w}" height="{h}" style="position:absolute;inset:0;opacity:{opacity}">'
            f'{"".join(dots)}</svg>')


BASE_CSS = f"""
@font-face {{ font-family: 'New York'; src: url('file:///System/Library/Fonts/NewYork.ttf'); }}
* {{ box-sizing: border-box; margin: 0; }}
html, body {{ width: 100%; height: 100%; background: transparent; overflow: hidden; }}
body {{ font-family: {SANS}; -webkit-font-smoothing: antialiased; }}
.phone {{ background: #0B0B0C; box-shadow: 0 0 0 1.5px #3A3A3D inset, 0 40px 80px -20px rgba(14,31,92,.45),
          0 12px 30px -10px rgba(14,31,92,.35); }}
.card {{ background: rgba(28,31,42,.94); box-shadow: 0 0 0 1px rgba(255,255,255,.09) inset,
         0 30px 60px -10px rgba(0,0,0,.55), 0 8px 20px rgba(0,0,0,.35); backdrop-filter: blur(20px); }}
.window {{ display: block; filter: drop-shadow(0 30px 50px rgba(0,0,0,.45)) drop-shadow(0 8px 16px rgba(0,0,0,.3)); }}
"""

NIGHT_BG = (f"background: radial-gradient(90% 70% at 50% 0%, {DEEP} 0%, #0A1640 45%, {NIGHT} 100%);")
PAPER_BG = (f"background: radial-gradient(120% 90% at 30% 15%, #FFFFFF 0%, {PAPER} 50%, #DCE3F2 100%);")


# -- the images ------------------------------------------------------------------------------------------------
# Each is (path under brand/, width, height, device scale, html body).


TAGLINE = "Talk, and it's written."
SUBLINE = "Clean text in any app, as if you'd typed it. Notes from every meeting, without a bot on the call."


def said(width: float, scale: float = 1.0) -> str:
    """What you said and what got pasted: the dictation half of Lapis, in one card. The cut words are struck
    through, as the cleanup drops them (fillers, and the first try when you correct yourself: Groq.swift's prompt)."""
    f = scale
    cut = f'style="color:rgba(255,120,120,.75);text-decoration:line-through;text-decoration-thickness:1.5px"'
    label = f"font:600 {11 * f}px/1 {SANS};letter-spacing:.1em;text-transform:uppercase"
    return f"""
<div class="card" style="width:{width}px;padding:{20 * f}px {22 * f}px;border-radius:{18 * f}px">
  <div style="{label};color:rgba(214,224,255,.45)">What you said</div>
  <p style="margin-top:{10 * f}px;font:400 {16 * f}px/1.5 {SANS};color:rgba(230,234,250,.62)">
    <span {cut}>um so</span> can you look at why the build fails on CI but not locally, I think it's
    <span {cut}>the, uh, node version… no wait,</span> the workflow file</p>
  <div style="display:flex;align-items:center;gap:{10 * f}px;margin:{14 * f}px 0">
    <div style="flex:1;height:1px;background:rgba(255,255,255,.08)"></div>
    <div style="font:600 {11 * f}px/1 {SANS};color:#fff;background:{LAPIS};padding:{6 * f}px {10 * f}px;border-radius:99px">
      Pasted in Slack · Casual</div>
    <div style="flex:1;height:1px;background:rgba(255,255,255,.08)"></div>
  </div>
  <p style="font:500 {17 * f}px/1.45 {SANS};color:#fff">
    Can you look at why the build fails on CI but not locally? I think it's the workflow file.</p>
</div>"""


def label(title: str, sub: str, color: str = "#fff", subcolor: str = "rgba(214,224,255,.6)") -> str:
    return (f'<div style="font:600 13px/1 {SANS};letter-spacing:.14em;text-transform:uppercase;color:{GOLD}">{title}</div>'
            f'<div style="margin-top:8px;font:400 17px/1.35 {SANS};color:{subcolor}">{sub}</div>')


def promo():
    # GitHub's social preview (Settings → General → Social preview): 1280 × 640, under 1 MB.
    yield "promo/social-preview.png", 1280, 640, 1, f"""
<div style="position:absolute;inset:0;{NIGHT_BG}"></div>
{flecks(70, 1280, 640, 7, .5)}
<div style="position:absolute;left:88px;top:0;bottom:0;width:520px;display:flex;flex-direction:column;justify-content:center">
  {lockup(88, "#fff")}
  <p style="margin-top:30px;font:600 34px/1.2 {SANS};color:#fff;letter-spacing:-0.015em">{TAGLINE}</p>
  <p style="margin-top:14px;font:400 21px/1.45 {SANS};color:rgba(214,224,255,.66)">
    Clean text in any app, as if you'd typed it.<br>Notes from every meeting, without a bot on the call.<br>On the Mac and the iPhone.</p>
</div>
<div style="position:absolute;left:720px;top:250px">{window("meetings", 640)}</div>
<div style="position:absolute;left:640px;top:60px">{said(470)}</div>
"""

    yield "promo/mac.png", 1400, 960, 2, f"""
<div style="position:absolute;inset:0;{NIGHT_BG}"></div>
{flecks(90, 1400, 960, 3, .45)}
<div style="position:absolute;top:48px;width:100%;display:flex;flex-direction:column;align-items:center;text-align:center">
  {lockup(54, "#fff")}
  <p style="margin-top:22px;font:600 26px/1.2 {SANS};color:#fff;letter-spacing:-0.01em">{TAGLINE}</p>
  <p style="margin-top:10px;font:400 18px/1.4 {SANS};color:rgba(214,224,255,.66)">{SUBLINE}</p>
</div>
<div style="position:absolute;left:64px;top:262px;width:620px">{label("Dictation", "Double-tap ⌘, talk. A tone for each app.")}</div>
<div style="position:absolute;right:64px;top:262px;width:620px">{label("Meeting notes", "Recap, action items and who said what.")}</div>
<div style="position:absolute;left:64px;top:330px">{window("style", 620)}</div>
<div style="position:absolute;right:64px;top:330px">{window("meetings", 620)}</div>
<div style="position:absolute;left:150px;top:600px">{said(500)}</div>
<div style="position:absolute;right:20px;top:560px">{phone("recording", 170, 4)}</div>
"""

    yield "promo/iphone.png", 1600, 900, 2, f"""
<div style="position:absolute;inset:0;{PAPER_BG}"></div>
<div style="position:absolute;inset:0;display:flex;align-items:center;justify-content:center;gap:28px;padding-top:10px">
  {keyboard_phone("listening", 236, False, "margin-top:120px")}
  {keyboard_phone("words", 262, True, "margin-top:40px")}
  {phone("recording", 290)}
  {phone("list", 262, 0, "margin-top:40px")}
  {phone("launch", 236, 0, "margin-top:120px")}
</div>
<div style="position:absolute;left:48px;bottom:40px">{lockup(40, INK)}</div>
<p style="position:absolute;right:52px;bottom:48px;font:400 19px/1.4 {SANS};color:rgba(18,26,58,.55);text-align:right">
  A keyboard to talk in any app, and notes in the room.</p>
"""


# -- rendering -------------------------------------------------------------------------------------------------


def render(rel: str, w: int, h: int, scale: int, body: str, tmp: Path) -> None:
    out = BRAND / rel
    out.parent.mkdir(parents=True, exist_ok=True)
    page = tmp / (rel.replace("/", "_") + ".html")
    page.write_text(f"<!doctype html><meta charset=utf-8><style>{BASE_CSS}</style>"
                    f'<body><div style="position:relative;width:{w}px;height:{h}px">{body}</div></body>')
    subprocess.run(
        [CHROME, "--headless", "--disable-gpu", "--hide-scrollbars", "--allow-file-access-from-files",
         "--default-background-color=00000000", f"--force-device-scale-factor={scale}",
         f"--window-size={w},{h}", "--virtual-time-budget=3000", f"--screenshot={out}", page.as_uri()],
        check=True, capture_output=True,
    )
    print(f"{rel}  {w * scale}×{h * scale}  {out.stat().st_size // 1024} KB")


if __name__ == "__main__":
    only = sys.argv[1:]
    with tempfile.TemporaryDirectory() as tmp:
        for rel, w, h, scale, body in promo():
            if not only or any(rel.startswith(o) for o in only):
                render(rel, w, h, scale, body, Path(tmp))
