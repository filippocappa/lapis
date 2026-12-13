<p align="center"><img src="promo/social-preview.png" width="100%" alt="Lapis: talk, and it's written. Clean text in any app, notes from every meeting"></p>

# Lapis promo images

Ready-made images for GitHub, posts and slides. All of them are drawn by [`render.py`](render.py): nothing is hand-edited.

| File | What it is |
|---|---|
| [`promo/social-preview.png`](promo/social-preview.png) | GitHub's social preview, 1280 × 640 (Settings → General → Social preview) |
| [`promo/mac.png`](promo/mac.png) | Both halves of Lapis side by side: dictation (Style, and what you said against what got pasted) and meeting notes |
| [`promo/iphone.png`](promo/iphone.png) | The iPhone app: the keyboard listening and after, recording in the room, the meetings, a meeting |
| [`screenshots/iphone/`](screenshots/iphone) | The iPhone screens the promos use |

<p align="center"><img src="promo/mac.png" width="100%" alt="Lapis on the Mac"></p>
<p align="center"><img src="promo/iphone.png" width="100%" alt="Lapis on the iPhone"></p>

## Making them again

```sh
make shots        # the Mac windows, into .github/screens (sample data, nothing of yours)
make promo        # the images in brand/promo (needs Google Chrome)
```

The iPhone screens are taken on a real iPhone, with a Debug build and the sample meetings in
`.github/demo-meetings` copied into the app's own folder (not iCloud):

```sh
xcrun devicectl device copy to --device <id> --domain-type appDataContainer --domain-identifier com.fcappa.Lapis \
    --source .github/demo-meetings --destination Documents/demo
xcrun devicectl device process launch --device <id> --terminate-existing -- com.fcappa.Lapis \
    -meetingsFolder "~/Documents/demo" -AppleLanguages '(en)' -AppleLocale en_GB -openMeeting 0
xcrun devicectl device capture screenshot --device <id> --destination launch.png
```

`-demoRecording recording` is the recording screen. Then `magick launch.png -resize 645x -quality 90 brand/screenshots/iphone/launch.webp`.

The keyboard phones are drawn: a plain chat, with the keyboard and the status bar cut from shots taken with
`-keyboardPreview listening` and `-keyboardPreview words` (the keyboard starts 1885 px down on a 1290 × 2796 shot):
`magick kb.png -crop 1290x911+0+1885 +repage -resize 645x -quality 90 brand/screenshots/iphone/keyboard-words.webp`.

## Colours

| | |
|---|---|
| Lapis `#2D4FB8` | The accent, as in the app |
| Deep `#0E1F5C` | The bottom of the app icon, the dark ground |
| Paper `#EEF1F8` | The light ground behind the iPhones |
| Gold `#D9B56A` | The specks, like the pyrite in real lapis lazuli |

The name is set in New York, the serif of the app's page titles.
