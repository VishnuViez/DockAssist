# DockAssist — design

Date: 2026-11-28. Status: approved in conversation (sections 1–2 explicitly; the rest on "just build everything"). All 7 stages built.

DockAssist turns a phone into a desk panel and touch control deck for a Mac. It is a fresh build that uses
[PhoneBox](https://github.com/ersinkoc/phonebox) (MIT) as the functional reference: same widget names, the
same 12 × 6 grid, the same "the phone only sends IDs" security rule. No PhoneBox code is copied.

## Decisions

| Topic | Decision | Why |
|---|---|---|
| Scope | Everything PhoneBox has, delivered in stages (below), each tested on real phones | PhoneBox is ~47k lines of agent + ~70k lines of panel |
| Computer | macOS only; Swift menu-bar app, macOS 15+ | The user's computer is a MacBook Air M2 on macOS 27 |
| Phone UI | Compose Multiplatform: one Kotlin UI for Android and iOS | Each widget is written once and drawn natively |
| Android | Android 6 to 17 (minSdk 23) | Compose 1.10+ requires API 23; the user chose current Compose over Android 5 |
| iOS | iOS 15+ | Oldest iOS still receiving updates in late 2026 (iPhone 6s/7) |
| Transport | One WebSocket over TLS 1.2+, pinned self-signed certificate, Bonjour discovery | Live push both ways; IP changes don't break pairing |

## Components

```
DockAssist/
├── mac/                    DockAssist for Mac
│   ├── DockAssistCore/     Swift package: protocol, stores, samplers, server (unit-tested with `swift test`)
│   └── DockAssist/         SwiftUI menu-bar app + Settings window (XcodeGen project.yml)
├── app/                    Kotlin Multiplatform phone app
│   ├── shared/             protocol, connection, state, grid, widgets (Compose Multiplatform)
│   ├── androidApp/         Android entry: keep-awake, immersive, NsdManager, Keystore, CameraX + ZXing
│   └── iosApp/             iOS entry (XcodeGen): keep-awake, NWBrowser, Keychain, AVFoundation QR
└── protocol/fixtures/      example JSON messages decoded by both test suites
```

The Mac services each own one job and publish values: `SystemStats`, `ProcessSampler`, `MediaService`,
`ClaudeSessions`, `ActionRunner`, `Pairing`, `Server`. The server sends only what changed, and only the topics
the phone's visible page subscribed to.

## Pairing and connection

1. First run: the Mac creates a P-256 key and a self-signed certificate (10 years), kept in Application Support
   (0600) and loaded in memory; identity = SHA-256 of the certificate DER. It advertises
   `_dockassist._tcp` (default port 8770) with TXT `id`, `v`.
2. Settings → Pair a phone shows a QR code:
   `dockassist://pair?v=1&id=<macId>&name=<name>&fp=<hex sha256>&code=<one-time>&port=8770&hosts=<ip,ip>`.
   Hosts are private IPv4 (10/8, 172.16/12, 192.168/16), Tailscale (100.64/10) or loopback. The code works
   once and expires after 5 minutes.
3. The phone shows the Mac's name and the check code (first 8 hex characters of `fp`, as `A1B2 C3D4`); the
   user confirms it matches. The phone connects, aborts unless the leaf certificate's SHA-256 equals `fp`
   (no system-trust fallback), and sends `pair`. The Mac returns a 256-bit token and stores only its SHA-256.
4. Every later connection: find the Mac by ID over Bonjour, else the last working address, else the QR hosts;
   first frame is `hello` with the token. WebSocket pings every 10 s; offline after ~20 s; reconnect backoff
   1 → 30 s, restarted on network changes. Last values stay visible, dimmed.
5. Settings lists paired phones with Forget; Reset identity issues a new certificate and unpairs all.

## Protocol v1

JSON text frames with a `t` discriminator. Requests carry `req` (an integer) and get `ack`/result with the same
`req`. Phone → Mac: `pair`, `hello`, `subscribe {topics}`, `run {id}`, `mediaCmd {cmd}`,
`volumeCmd {level|mute|step}`, `kill {pid}`, `sessionDetailReq {id}`. Mac → phone: `paired`, `welcome`, `error`, `stats`, `history`, `procs`,
`media`, `artwork`, `sessions`, `sessionDetail`, `deck`, `layout`, `ack`, `toast`. Canonical examples live in
`protocol/fixtures/` and both sides' tests decode every file there.

## Stage 1 features

- **Mac stats** — `stat`, `gauge`, `chart` (90 s history), `meters`, `gpu`, `topprocs`, `processes` (ending a
  process is off until enabled on the Mac). CPU (per core), GPU (IOAccelerator), memory, swap, disks, network,
  ping (ICMP to 1.1.1.1), battery, uptime, CPU temperature (best-effort private sensor API). No VRAM or fan on
  this Mac, so those are hidden when absent.
- **Now Playing + volume** — `media`, `volume`. Reading uses the MediaRemote-through-`/usr/bin/perl` technique
  (the only known path since macOS 15.4, unofficial); if it fails on macOS 27, Music and Spotify are read
  through AppleScript. Controls are synthesised media keys (any player); volume is CoreAudio.
- **Claude Code sessions** — `sessions`: `~/.claude/sessions/<pid>.json` filtered to live PIDs (status
  `busy`/`idle`/`waiting`), with model, tokens, context used and last tool from the transcript
  `~/.claude/projects/<cwd with / → ->/<sessionId>.jsonl`.
- **Control Deck** — `shortcuts` grid and `button`. Actions, defined on the Mac with a Test button: open app,
  open URL/file, new terminal window (Terminal, iTerm2, Ghostty; optional folder), key combo, type text, zsh
  command (timeout, output returned), macro (steps + waits). Starters: New Terminal, Mission Control, Lock
  screen, Screenshot, Mute.
- **Clock** for the Home page.
- **Built-in pages** (portrait and landscape): Home, System, Claude, Deck. Layouts are stored on the Mac per
  phone (`layouts/<deviceId>.json`) so the stage-2 editor edits the same files.
- Mac permissions surfaced in Settings: Accessibility (keys, text, media keys), Automation (prompted per app).

## Stages 2–7 (built)

**Protocol additions** (same version, all optional fields): phone → Mac `layoutSet {layout}`, `act {target, op, args}`,
`pointer {op, dx, dy, name}`, `run` gains `value`; Mac → phone `data {topic, value}`, `goto {page, countdown, reason,
hold}`, `notify {…}`. `Caps.features` says which controls and integrations the Mac allows. Layouts gain `style`
(appearance) and `settings` (panel), pages `style`/`opts`, cells `style`/`children` (Smart Stack).

**Mac: data providers and action targets.** Each source is a `DataProvider` named by its topic (or topic family:
`command:<key>@<s>`, `camera:<name>`), sampled only while a connected phone shows it; push-style sources (webhooks,
prompts, cameras, spectrum) publish when they change. Actions go to `ActionTarget`s (`obs`, `ha`, `docker`, `audio`,
`steam`, `prompts`, `rules`, `type`, `power`, …), each checking the Mac's own settings and allowlists. Phones still
never send commands: shell output comes from deck keys, Home Assistant entities must match the Mac's patterns, feed
links must be ones the Mac fetched, Steam games must be installed, and every control that changes the Mac is off by
default.

**Stage 2 — editor, templates, appearance.** The editor runs on the phone (one Compose implementation for both
platforms) and saves the whole layout to the Mac with `layoutSet`, which validates it against the grid. 30 templates
are landscape layouts; portrait is derived by packing the same widgets (landscape and portrait units are about the
same physical size on a 2:1 screen). Appearance resolves global → page → widget, each level overriding only what it
sets.

**Stage 3 — phone-only widgets.** Time and personal widgets keep state in the phone's preferences; weather, air,
rates, crypto, stocks, Hacker News and lyrics are fetched by the phone from keyless public APIs, cached and kept when
offline. Agenda comes from the Mac's EventKit.

**Stage 4 — AI & code.** Claude limits from the Claude Code keychain sign-in (sent only to api.anthropic.com), Codex
limits from its rollout logs, CodexBar when installed; Codex and OpenCode sessions next to Claude Code's; GitHub via
the `gh` sign-in; llama-swap; permission prompts through a `PermissionRequest` hook that posts to the local webhook
server and waits for the phone (no answer = the normal terminal prompt).

**Stage 5 — Control Deck.** CoreAudio devices, microphone, push to talk, profiles, emergency mute; soundboard; radio
played by the Mac; spectrum through a Core Audio process tap; trackpad with gestures; typing; power with
hold-to-confirm; MIDI (virtual source), OSC, sounds and ~40 built-ins as deck actions; dial values via `{value}`.

**Stage 6 — integrations.** Webhook server (loopback without a key; HTTPS on the next port with the key when LAN
webhooks are on), rules engine (conditions held for N s, days/hours, rest, priority, undo when the condition ends),
pushed values and an inbox, Home Assistant REST, obs-websocket 5, Discord RPC over the local IPC socket with the
user's own application, MQTT 3.1.1, Steam library files, RSS/Atom, photo folder, RTSP cameras via ffmpeg.

**Stage 7 — USB and translations.** Android: the Mac runs `adb reverse` for each authorized device and the phone tries
127.0.0.1. iPhone: the app listens on 127.0.0.1:8771 for usbmuxd tunnels the Mac opens and relays its own connection
(to 127.0.0.1:8772) into one, so TLS and the pin stay end to end. Translations: the phone's core text in eight
languages, looked up by English text so anything untranslated stays English.

## Error handling

- Mac offline / asleep: panel dims last values and shows "Mac offline", keeps retrying.
- Unpaired or token refused: back to the pairing screen with the reason.
- A source unavailable (permission missing, no Now Playing, no sensor): its widget shows an explanatory empty
  state; nothing crashes. Settings shows which permissions are missing.
- Actions: every `run` gets a result; failures show as a toast with the error.

## Testing

- `swift test` on DockAssistCore: protocol fixtures, pair-link and check code, token store, session/transcript
  parsing, stats deltas, deck action validation, and an end-to-end TLS WebSocket test (pin, pair, hello,
  subscribe, run).
- Kotlin common tests: fixtures, pair-link parsing, reconnect backoff, grid placement.
- Run: Android emulator (Pixel 6 Pro API 35) against the real Mac agent; iOS built for the paired iPhone 15.
- Manual device checklist for the user's phones (Android 6–17, iOS 15+).
