# MIXFORGE

A DJ game built on PARENA: four decks, a real 4-channel DJ mixer, a 16-pad MIDI sampler, and a
multiplayer "DJ room" (Turntable.fm-shaped, up to 4 DJs). The DSP (every per-sample mixing and
sampling decision) is written in PARENA and compiled to WebAssembly; the browser is the host.
See `NORTHSTAR.md` for the full plan and history.

## What works today

**4-deck DJ mixer + MIDI sampler: `web/dj.html`** (working, browser). Redesigned 2026-10-16 as a
queue-driven single-player rig: paste a YouTube link and the song becomes its own deck (two decks to
start, up to four). *Load now* + a deck picker overrides a specific deck. The playing deck blends
(4 s, equal-power) or cuts into the next, then disappears; a lone deck loops. YouTube needs the
room server (`/ws?solo=1`); files and demo loops work without it. Tested headlessly
(`scripts/dj_browser_test.mjs`, yt-dlp stubbed); real YouTube downloads not exercised in that test.

- **4 decks**: load any audio file the browser can decode (e.g. the tracks `mixforge import`
  downloads), or a built-in synthesized demo loop (drums/bass/chords/arp, 124 BPM). Play/pause,
  cue, click-to-seek, ±8% pitch fader (varispeed), per-deck BPM and **Sync** (beatmatch to deck 1).
- **4-channel mixer**: trim, cubic-taper channel fader, equal-power pan, one-knob DJ filter
  (low-pass left / high-pass right), mute, solo, 3-way crossfader assign (A / Thru / B),
  equal-power crossfader, master, soft-clipping summing bus, peak meters.
- **16-pad MIDI sampler**: pads on MIDI notes 36–51 (or keys `1234 QWER ASDF ZXCV`), velocity
  sensitive; notes outside the pad bank play a chosen **chromatic pad** in exact 12-TET from its
  root; pitch bend ±2 semitones; ADSR per pad, one-shot or gated. **Beat-synced sampling**: grab
  ¼ beat to 2 bars off any deck's playhead into any pad, then play it from MIDI.
- **MIDI control** (Web MIDI — Chrome/Edge; Firefox needs a site permission add-on): CC on MIDI
  channels 1–4 drives decks 1–4 — CC7 fader, CC10 pan, CC74 filter, CC1 pitch, CC2 trim, CC8
  crossfader.
- **Record the mix** (`web/recorder.mjs`, both `dj.html` and `multiplayer.html`): a Record button
  taps a `MediaStreamAudioDestinationNode` fanned out from the exact same worklet output the
  speakers get (never a separate render, so it can't drift from what you actually heard), and
  records it with the browser's native `MediaRecorder` (WebM/Opus, or OGG/Opus on Firefox).
  **Download** always works — verified live in a real headless Chromium session (record → stop →
  a real non-empty audio Blob). **Save to IDUNA**: signs in via a popup to IDUNA's own hosted SSO
  page (`iam.okemily.com`), exchanges that identity for a MIXFORGE-scoped player token
  (`mixforge.play`), and uploads the recording to `POST /api/v1/games/mixforge/recordings` — a
  "my saved mixes" list lets you download them back later. **Fully live end-to-end**, verified
  with a real Playwright run against production: record → stop → sign in via the popup → save →
  the recording appears in "my mixes" with a working download button. Two real, live-only bugs
  were found this way and fixed the same session — the SSO popup was saving its session into its
  own `sessionStorage` instead of the opener's, and a real browser's Content-Type
  (`audio/webm;codecs=opus`) never matched the server's bare-type allowlist — see CHANGELOG.md's
  2026-09-29 entries for both.

Where the code lives: the DSP kernels are `PARENA/stdlib/mixforge/mixer.prn` and `sampler.prn`,
built into `web/dsp.wasm`. `web/engine.mjs` is the host (buffers, voice slots, the frame loop —
the parts PARENA's scalar-only WASM target can't express yet) and calls into `dsp.wasm` for every
decision. `web/dsp-worklet.js` runs it on the audio thread (AudioWorklet).

**The DJ Room: `web/multiplayer.html`** (working, real synchronized playback) — the real, unified
room: the full 4-deck mixer/sampler above, plus a live, multi-seat room (turn order from PARENA
`web/room.wasm`). Built from shared components (`web/deck-strip.mjs`, `web/sampler.mjs`,
`web/midi.mjs`, `web/waveform.mjs`, `web/mixforge-engine.mjs`) rather than a fork of `dj.html`'s
own script — `dj.html` stays exactly as it was, the standalone solo tool; the room evolved
alongside it by importing the same building blocks and adding room-only logic (the WebSocket/turn
state, YouTube acquisition, synchronized-playback scheduling) on top. Deck 1 is the room's shared
deck — whoever's turn it
is pastes a YouTube URL, `server/room_server.mjs` downloads it server-side (`yt-dlp`, no ffmpeg
needed — best audio-only stream, no re-encode), caches it under `web/room-cache/` (served
statically, no new nginx config), and broadcasts a near-future start time; every connected client
independently fetches + decodes the file and schedules playback against that timestamp after a
real round-trip clock-sync (`ping`/`pong`) — **roughly synchronized** (typically low tens of ms),
not sample-accurate, since deck playback is a custom per-sample AudioWorklet loop, not a stock
`AudioBufferSourceNode`. Decks 2-4 stay local (open your own file, practice, sample) — the sampler
(beat-synced pad capture) works off *any* deck regardless of source, so you can sample the room's
current track or your own locally-opened file with the exact same control. Each deck now also
draws a **real waveform** (a min/max peak overview computed from the decoded audio, redrawn with a
live playhead) and runs a **basic, honest BPM estimate** (`web/bpm.mjs` — energy-envelope
autocorrelation, pure JS, labeled `~123 BPM (est.)`, not the real aubio-FFI-bound MIR detector
NORTHSTAR's own Phase 3 still names as future, separate work — no key detection at all, same
reason).

**On air (live master-mix stream)** — any seated DJ can press *Go on air* in the room: their master output (the same
tap the recorder uses) is encoded and streamed over the room WebSocket; everyone else hears it on a separate
"On-air volume" bus, so nobody's decks are overwritten. One DJ on air at a time; the server only relays binary frames
(size- and rate-limited) and announces `onair_started`/`onair_stopped`. Codec is Opus (20 ms packets, 128 kbit/s) via
WebCodecs `AudioEncoder`/`AudioDecoder`, falling back to 24 kHz 16-bit PCM (~770 kbit/s) where WebCodecs is missing.
Listeners buffer ~250 ms, so expect roughly a third of a second of delay; late joiners pick the stream up mid-flight.
Code: `web/airstream.mjs`, `web/air-tap-worklet.js`, relay in `server/room_server.mjs`. Tests: `web/airstream_test.mjs`
(frame format, resampler, jitter scheduling), `server/room_air_test.mjs` (relay rules), and
`scripts/room_air_browser_test.mjs` (two real Chromium tabs, Opus and PCM, checks the received audio is non-silent).
Honest limits: only headless Chromium is verified — Firefox/Safari are untested (they'd use the PCM path or fail);
WebSocket/TCP, so a bad network adds latency rather than dropping packets (WebRTC would fix that, not done); the
hand-off timing in `engine.mjs` is still JS, not PARENA (the blend curves are PARENA `quarter_cos`).

Real, found-live, honestly named limitation: YouTube's own bot-detection intermittently blocks
this server's IP outright (`Sign in to confirm you're not a bot`) — confirmed live, not assumed;
`MIXFORGE_YTDLP_COOKIES` (a Netscape-format cookies.txt path) is the wired-in escape hatch once
real cookies are available. Failures surface as a real, honest `queue_failed` message in the room
UI, not a silent hang.

**Track import CLI: `src/main.c`** (working) — `mixforge import <youtube-url> [instrumental-url]`
downloads via `yt-dlp` into `tracks/main/`, `tracks/instrumental/`, appends to `tracks/library.ndjson`.
Separate code path from the room's own download (this one re-encodes to mp3 via `-x`, needs
ffmpeg; the room's deliberately doesn't, see above).

## Run it

```bash
# needs a sibling ../PARENA checkout (cd ../PARENA && make build) and llc + wasm-ld (LLVM 18)
./scripts/build_dsp_wasm.sh        # builds web/dsp.wasm, runs web/dsp_test.mjs (49 checks)
cd web && python3 -m http.server 8000
# open http://localhost:8000/dj.html, click "Start audio", press "Play all 4"
node web/render_demo.mjs out.wav   # offline: renders a scripted 47s set through the same engine
```

`web/dsp.wasm` is checked in, so the page runs without rebuilding. Room server: `cd server &&
npm install && npm start`, then open `web/multiplayer.html` in a few tabs. Real downloads need
`yt-dlp` on `PATH` (or `MIXFORGE_YTDLP_BIN`) — no ffmpeg required for the room's own download path.

**Bazel**: `bazel test //:dsp_test` runs the real DSP kernel + rendered-audio suite hermetically
against the checked-in `web/dsp.wasm` (zero npm deps — `dsp_test.mjs`/`engine.mjs` import nothing
beyond Node built-ins, same real trade-off MISHRI's own Bazel setup already accepts: hermetic
modulo a system `node` on PATH). `bazel run //:build-wasm` / `//:room-install` / `//:room-server`
/ `//:serve-web` are deliberately non-hermetic `bazel run` convenience wrappers around the real
PARENA+LLVM wasm build, `npm install`, `npm start`, and `python3 -m http.server` respectively —
each needs real network/toolchain/port access a sandboxed Bazel action doesn't get.

## Live

**https://mixforge.okemily.com**, back up 2026-12-01 on the game box (it was on GCP until GCP went on 2026-11-26).
`/multiplayer.html` is the DJ room (a seated DJ presses *Go on air* and everyone else in the room hears the mix) and
`/dj.html` is the solo tool.

- **Path:** Cloudflare (proxied) → the WOTAN box's nginx on 443 (`ops/gamebox/wotan-mixforge.conf`, a Cloudflare origin
  cert) → the game box (play.okemily.com) on 8443, the only door its firewall opens, and only to WOTAN → `web/` served
  statically and `/ws` to `server/room_server.mjs` on 127.0.0.1:8973 (`mixforge-room.service`). This is the same path
  GoblinFoxDragon's `/GFD/ws` takes.
- **Install or update** the game box side (re-runnable, as root):
  `ssh root@play.okemily.com 'bash -s' < ops/gamebox/install.sh`. The code lives at `/srv/games/mixforge` (a checkout of
  main).
- **Verified live:** `MIXFORGE_LIVE_URL=https://mixforge.okemily.com node scripts/room_air_browser_test.mjs` runs two
  headless Chromium tabs against the deployed site: on-air over Opus and over PCM, 24/24. YouTube fetching on the box has
  not been tried yet. It may hit YouTube's bot wall from a datacenter IP; the fix is a cookies file at
  `/srv/games/mixforge/var/ytdlp-cookies.txt`.
- The old GKE workflow and `ops/nginx`/`ops/systemd`/`sudo-queue` configs describe the dead GCP box. `MIXFORGE_PLAN.md`
  lists what is left.

## Status and limits

- Verified: `web/dsp_test.mjs` — kernel accuracy against `Math` references, plus rendered-audio
  checks (a Goertzel detector measures which frequencies are really in the output) for mute,
  solo, crossfader, pan, filter, pitch, MIDI CC, pads, chromatic pitch, bend, note-off, velocity,
  beat-synced capture and the soft clipper. `PARENA`'s `make test-mixforge-dsp` checks the same
  kernels on the native C target. `server/room_server_test.mjs` — real WebSocket clients, a real
  injectable-stub download (no network calls in CI), covering the full download→play sequencing,
  URL validation, honest failure handling, ping/pong clock sync, and a real, found-live fix (a
  disconnecting current-turn seat now auto-advances the turn instead of stalling the room forever).
  `multiplayer.html` itself was driven headlessly in Chromium end to end against the live server: two
  real tabs join as two real seats, one queues a real YouTube URL, the server downloads real audio,
  both tabs' clocks sync, and the room deck actually plays it (confirmed via a non-zero meter, not
  just message-passing). **Not yet tried with a physical MIDI controller.**
- No key detection at all, and BPM is a basic autocorrelation estimate (`web/bpm.mjs`), not the
  real, aubio-FFI-bound MIR detector NORTHSTAR's own Phase 3 still names as separate, future work.
  Pitch fader is varispeed — no keylock/time-stretch (NORTHSTAR Phase 4).
- Room sync is real but not sample-accurate (typically low tens of ms). **Fixed 2026-09-28**: a
  client joining mid-song now gets a real, unicast `play` message and seeks to the correct
  in-progress position instead of getting nothing until the next track (this was the actual
  "2 tabs say connected but tab 2 doesn't play" bug, found and fixed the same session it was
  reported — see `NORTHSTAR.md`'s own "Real, honest simplifications" section for the before/after
  and the real test proving it). Also fixed alongside it: dead peers (a crashed tab, a dropped
  network) used to occupy their seat forever with no way to free it — a `ws` heartbeat now reaps
  them after ~30s of no pong. YouTube's own bot-detection intermittently blocks the server-side
  download outright; `MIXFORGE_YTDLP_COOKIES` is the wired-in fix once real cookies are available.
- Linear interpolation for resampling (audible aliasing on big pitch-downs of bright material).
