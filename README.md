# DockAssist

Turns a phone (Android 6–17, iOS 15+) into a desk panel and touch control deck for a Mac. A fresh build modelled on
[PhoneBox](https://github.com/ersinkoc/phonebox); see the [design spec](docs/superpowers/specs/2026-11-28-dockassist-design.md)
for decisions.

**Status: all 7 stages are built.** Mac stats, Now Playing, Claude Code sessions, Control Deck; an on-phone layout
editor with 30 templates, ~140 widget presets and layered appearance; phone-only widgets; AI quotas, GitHub and
permission prompts; the rest of the Control Deck; integrations (webhooks, rules, Home Assistant, OBS, Discord, Steam,
MQTT, feeds, cameras); USB; and translations. What has and hasn't been tried for real is listed under
[What was verified](#what-was-verified).

```
mac/DockAssistCore/   Swift package: protocol, pairing, stats, media, sessions, actions, TLS WebSocket server,
                      data providers and integrations (Services/), webhooks, rules, USB
mac/DockAssist/       SwiftUI menu-bar app: pairing QR, Control Deck editor, phone controls, AI, integrations, rules
app/shared/           Kotlin Multiplatform + Compose Multiplatform: connection, state, editor, templates, every widget
app/androidApp/       Android wrapper (Keystore, NsdManager, CameraX + ZXing, battery, haptics, volume-key paging)
app/iosApp/           iOS wrapper (Keychain, NWBrowser, AVFoundation scanner, haptics, USB relay)
protocol/fixtures/    Example messages decoded by both the Swift and the Kotlin tests
```

## What's in it

| Area | What the phone shows / does |
|---|---|
| **Panel** | Swipeable pages (12 × 6 landscape, 6 × 12 portrait), page bar and dots, page overview (long-press), volume keys flip pages (Android), returns home when idle, night clock, OLED shift and dim, notification banners, rule/webhook page switches with a countdown (Stay / Go now) |
| **Editor** (✎ in the page bar) | Drag to move, handle to resize, Add widget picker (~140 presets in 8 categories, searchable), per-widget options, Smart Stacks (up to 12 cards), pages (rename, reorder, hide, copy, delete, return-home time), 30 templates, appearance presets (Original, Rounded cards, Flat, Content only, Seamless) and overrides globally, per page and per widget, themes (Dark, AMOLED, Slate, Warm), panel settings. Saved on the Mac per phone |
| **Time** | Clock (status line), analog, word clock, world clocks, month calendar, next up, time progress, countdown, pomodoro + focus history, quick timer, stopwatch, meeting timer |
| **Weather & sky** | Weather, hourly / 7-day forecast, sun & moon, moon phase, air quality — straight from Open-Meteo on the phone, no key |
| **Computer** | Metric tiles, gauges, charts, memory & disks, GPU, top processes, processes, now playing, volume, synced lyrics (LRCLIB), radio (played by the Mac), spectrum bars (Core Audio tap), shortcut grid, big button, command output, trackpad (gestures), rules, battery care, on air, OBS, dictation, app console, Steam library, device batteries, Docker/Podman, meeting status, Discord, app dock |
| **AI & code** | Claude and Codex quotas with "at this pace: full in …", quota rings, CodexBar providers, sessions (Claude Code, Codex, OpenCode), GitHub reviews and CI, llama-swap, Claude Code permission prompts (Allow / Deny) |
| **Control Deck** | Page buttons, output/input device switching, microphone mute and level, push to talk, audio profiles, soundboard, emergency mute, hold-to-confirm power, dial (numbers into keys via `{value}`); Mac-side keys gain MIDI, OSC, sounds and ~40 built-ins (spaces, windows, brightness, meetings, Spotify…) |
| **Personal** | Agenda (Mac calendars), note, checklist, counter, water, breathe, quote, title, phone battery, computers (switch Macs, Wake-on-LAN), photo frame |
| **Web & data** | Custom HTML / web page (with a `window.dockassist` bridge), Home Assistant tiles and dashboard, pushed values, notifications, news feeds, Hacker News, exchange rates, crypto, stocks, image/webcam, IP cameras (RTSP via ffmpeg), MQTT status |
| **Automation** | Webhooks (`/push`, `/notify`, `/goto`, `/run`, `/refresh`), rules (22 conditions → page, notification, pushed value, key, night screen), MQTT in and out |
| **USB** | Android: `adb reverse` set up by the Mac; iPhone: usbmuxd tunnels relayed by the app — TLS and the pin still end to end |
| **Languages** | Phone UI core text in English, German, Spanish, French, Italian, Portuguese (Brazil), Japanese, Chinese (Simplified), Hindi |

Every phone control that changes the Mac (mouse, typing, power, containers, games, ending processes, permission
prompts) is **off until turned on** in the Mac's Settings › Phone controls / AI. Phones send IDs and names only;
commands, tokens and passwords stay on the Mac.

## Build

Requirements: Xcode 27 (this Mac has `Xcode-beta.app`), XcodeGen, JDK 17 or 21, Android SDK 37.

> **Trap:** this Mac's Xcode lives under `/Volumes/External/Applications/IDE's/`. The apostrophe breaks
> `make`/`cmake` shell quoting, so command-line builds use a symlink without it:
> `ln -s "/Volumes/External/Applications/IDE's/Xcode-beta.app" ~/Xcode.app` and
> `export DEVELOPER_DIR=~/Xcode.app/Contents/Developer`. Building from the Xcode app itself is unaffected.

```sh
# Mac agent tests (47 tests, incl. two end-to-end pinned-TLS tests)
cd mac/DockAssistCore && swift test

# Mac menu-bar app
cd mac && xcodegen generate && open DockAssistMac.xcodeproj      # Run the DockAssist scheme

# Phone app tests (21 tests: protocol fixtures, templates, translations, …) and the Android APK
cd app && ./gradlew :shared:testAndroidHostTest :androidApp:assembleDebug

# iOS app
cd app/iosApp && xcodegen generate && open DockAssistIOS.xcodeproj  # pick your iPhone, Run
```

## Test on your devices

1. **Mac:** run DockAssist (menu bar icon). In **Settings › Permissions** grant Accessibility, which macOS 27 calls **Device Control and Data Access** (keys, typing, media
   keys, trackpad, Lock screen). Turn on what you want under **Phone controls**, **AI & code** and **Integrations**.
2. **Android:** enable USB debugging, then `cd app && ./gradlew :androidApp:installDebug`.
3. **iPhone:** open `app/iosApp/DockAssistIOS.xcodeproj`, select the phone, Run. Allow Local Network and Camera.
4. **Pair:** on the Mac choose **Pair a phone…**, scan the QR code (or open the copied `dockassist://` link), check
   the code matches, tap **It matches, pair**.
5. Tap the panel for the page bar; **✎** opens the editor, **⚙︎** the Mac details (add or switch Macs). Long-press
   for the page overview.

The headless agent is handy for emulator work: `swift run dockassist-agent --pair --host 10.0.2.2` prints a pairing
link the Android emulator can reach.

Webhook example (from the Mac itself, no key needed):

```sh
curl -X POST http://127.0.0.1:8771/push/temperature -H 'Content-Type: application/json' \
     -d '{"value":21.5,"unit":"°C","sub":"Living room","progress":0.55}'
curl -X POST http://127.0.0.1:8771/notify -H 'Content-Type: application/json' -d '{"title":"Deploy","text":"Live","level":"ok"}'
curl -X POST "http://127.0.0.1:8771/goto/claude?countdown=0"
```

## What was verified

- **Swift: 47/47 tests.** Fixtures for every message, layout checks, JSON values, rules time windows, the HTTP parser,
  pushed values and persistence, OSC encoding, Steam/RSS/Atom parsing, `{value}` substitution, settings migration,
  reading the login shell's PATH (and giving up on a shell that hangs), adb path settings, and two end-to-end tests over a real pinned TLS WebSocket: pair → hello → subscribe → run, and data topics, widget
  actions (refused when off), layout saving with grid validation, and a webhook POST reaching the phone as a pushed
  value and a page switch.
- **Kotlin: 21/21 tests.** All fixtures; all 30 templates fit both orientations without overlaps; ~140 presets; grid
  placement; appearance layering; every translation table lines up with its placeholders; moon phase.
- **Builds:** Mac app, Android APK and iOS app (signed for device) all build with the final code.
- **Android emulator against the real agent** (Pixel 6 Pro, API 35): pairing by link, the editor (pages sheet,
  template gallery, adding the AI quotas page, saving to the Mac), and live pages for weather/sun/air quality,
  world/word clocks, calendar, moon, rates, crypto, stocks, Hacker News, GitHub (real pull request via `gh`), Claude
  quotas (real keychain sign-in), sessions, webhooks → pushed value and inbox, audio devices (real CoreAudio list),
  rules, on air, device batteries, Docker; volume-key paging; reconnect after the agent restarts.
- **Not tried for real yet:** the iPhone app (no simulator on this Mac; first run is on your iPhone), USB on either
  platform, OBS, Home Assistant, Discord, MQTT, Steam, IP cameras, the spectrum (needs the audio-capture
  permission), the Agenda (needs Calendar access in the Mac app), Claude Code permission prompts end to end, radio,
  soundboard files, trackpad and dictation (both off by default), Wake-on-LAN, Now Playing with a real track.

## Notes and limits

- **Claude quotas** read the sign-in that `claude` keeps in the keychain. On this Mac that saved token had expired
  (Claude Code didn't write a refreshed one back), so the widget says so; `claude auth status` didn't refresh it here.
  DockAssist never refreshes the token itself, because that would rotate Claude Code's own refresh token.
- **Stocks** use Yahoo's public chart endpoint; Stooq's CSV endpoint now returns 404.
- **Translations** cover the core phone UI (133 strings × 8 languages); the rest stays English, and the Mac app is
  English only. Traditional Chinese falls back to English.
- **Not built** (PhoneBox has them): per-app volume, Voicemeeter and SoundVolumeView controls (Windows-only there too),
  Spotify Web API queue/playlists (shuffle and repeat work through AppleScript), the phone → Mac bridge (clipboard and
  phone notifications), Immich albums, power standby, quotas for Grok/Cursor/Antigravity, sessions for
  Cursor/Antigravity/Pi. Dictation uses the phone keyboard's own dictation.
- Android minimum is 6.0 because Compose 1.10+ requires API 23; CameraX is pinned to 1.6.2 because 1.7 requires API 24.
  Android 6–7.0 lack the Let's Encrypt root, so HTTPS sources using it may fail there (not checked).
- **Icons:** the phone draws [Material Symbols](https://github.com/google/material-design-icons) (Rounded,
  filled; Apache 2.0) and the Mac app the matching SF Symbols, both from one list in
  `design/glyphs/glyphs.json` (`python3 design/glyphs/make_glyphs.py` regenerates the tables). The app icon for
  Android, iPhone and Mac comes from `design/icon/make_icons.py`. Deck keys saved with the old emoji switch to
  the matching icon on launch; an emoji typed by hand stays until an icon is picked.
- Now Playing uses [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) (BSD-3-Clause, vendored in
  `mac/Vendor/mediaremote-adapter`), the only known way to read Now Playing on macOS 15.4+; Music and Spotify are read
  through AppleScript if it stops working.
- An app opened from Finder, the Dock or at login only gets `/usr/bin:/bin:/usr/sbin:/sbin`, so the Mac app reads the
  login shell's PATH once at launch (`$SHELL -ilc`, then `-lc`, 5 s limit) and looks for adb, gh, docker, ffmpeg and
  the rest there first. adb in an SDK it still can't see can be entered in **Settings › General › USB** (the tool, its
  `platform-tools` folder or the SDK folder).
- Settings (including integration passwords and tokens) are stored in `~/Library/Application Support/DockAssist/settings.json`
  with 0600 permissions; webhooks without a key are accepted on 127.0.0.1 only.
