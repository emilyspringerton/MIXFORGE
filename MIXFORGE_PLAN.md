# The MIXFORGE plan (2026-11-30, handoff)

> **Update 2026-12-01: steps 1–5 are done.** The SHANKPHONE has a DJ tab, a frame around the live booth (PARENA f4ec9f8,
> SHANKPIT ec281e3). Not yet tried on a real tablet: AudioWorklet and WebCodecs inside the Android WebView, and touch on the
> decks. The GKE workflow is now manual-only. Step 6, the forced-command CI deploy, still needs a repo secret set by someone
> with GitHub access; until then, re-run `ops/gamebox/install.sh` to update the box.
>
> **Earlier the same day: steps 1–4.** MIXFORGE is live at https://mixforge.okemily.com, and on-air was verified
> live 24/24. The route differs from step 3 below: the game box opens no public HTTP, so traffic goes Cloudflare →
> WOTAN → the box on 8443 (README "Live"). Steps 5–7 remain; IDUNA's terraform record still needs the new value
> (WOTAN, proxied).

Founder, 2026-11-30: *"can we build MIXFORGE into the shank phone so we have a mobile dj booth? we can put mix forge back up on the
net ... I want it to be so that i can DJ on the tablet and then it plays in the browser on my computer thats already how its supposed to
work"*, then *"HOST IT ON THE GAME BOX"*. The session ran out of credits before it could get onto the box. This is where things stand
and the steps left, in order.

## Where it stands

- **The code already does tablet → computer.** In the DJ room (`web/multiplayer.html`), a seated DJ presses *Go on air*. Their master
  mix is encoded (Opus over WebCodecs, falling back to PCM) and relayed by `server/room_server.mjs` over the room WebSocket. Everyone
  else in the room hears it on the "On-air volume" bus. Tested in two headless Chromium tabs (`scripts/room_air_browser_test.mjs`).
  Nothing needs building for the core flow; it needs a server on the internet.
- **MIXFORGE is offline.** It was deployed to GKE (`.github/workflows/deploy.yml` → Artifact Registry → gitops), and GCP is gone
  (2026-11-26). `mixforge.okemily.com` still resolves to the old GCP address, **136.68.242.3**, and does not answer. The deploy
  workflow will fail on GCP auth; disable it or replace it (step 6).
- **The game box:** `play.okemily.com` = **144.202.54.81** (Vultr). It already runs GoblinFoxDragon under `/srv/games/gfd`
  (see GoblinFoxDragon `ops/deploy/README.md`). Its SSH host key is pinned in GoblinFoxDragon's `.github/workflows/deploy.yml`.
- **The install script is written and committed, but has not been run:** `ops/gamebox/install.sh` (7db511a). Re-runnable, as root:
  - installs node 20 and yt-dlp if missing;
  - clones main to `/srv/games/mixforge` and runs `npm ci` for the room server;
  - creates a `mixforge` system user and runs the room as `mixforge-room.service` on 127.0.0.1:8973 (nginx is the only way in);
  - writes an nginx vhost for `mixforge.okemily.com`: `web/` static, `/ws` proxied, `.mjs` and `.wasm` MIME types;
  - runs certbot once the name resolves to the box.

  It does not touch GFD's nginx config. The room server's tests pass on main (`room_server_test.mjs`, `room_air_test.mjs`).
- **What blocked the session:**
  1. The founder whitelisted the session's IP (35.236.159.221, an ephemeral box, so the next one will differ), and the SSH
     connection reached the login step. But that machine's key was never added to root's `authorized_keys`, so `Permission denied
     (publickey)`.
  2. The DNS record for `mixforge.okemily.com` still points at GCP. No Cloudflare token was available to change it.

## The steps, in order

1. **Get onto the box.** Ask the founder to whitelist your IP and add your public key to `/root/.ssh/authorized_keys` on
   play.okemily.com. Check the host key against the pinned one in GoblinFoxDragon's deploy workflow.
2. **Move the DNS.** Point `mixforge.okemily.com` A at **144.202.54.81**. Use Cloudflare: the founder does it, or gives a token.
   The old terraform for it is `IDUNA/ops/terraform/main.tf` `cloudflare_dns_record.mixforge`; update it there too so it doesn't
   flip back. Keep it DNS-only (grey cloud), or confirm that Cloudflare's proxy passes WebSockets, before relying on `/ws`.
3. **Run the installer:** `ssh root@play.okemily.com 'bash -s' < ops/gamebox/install.sh`. Its last lines print the checks: the
   unit is active, `multiplayer.html` returns 200, the room port answers. If DNS wasn't moved yet, re-run after: the second run
   gets the TLS cert. **HTTPS is required:** AudioWorklet, WebCodecs and the recorder need a secure context.
4. **Verify the real flow,** not just the pages. On the live site, open `https://mixforge.okemily.com/multiplayer.html` in two
   browsers, take a seat in one, load a demo loop, press *Go on air*, and confirm the other plays it. Automate it by pointing
   `scripts/room_air_browser_test.mjs` at the live URL. Then try one real YouTube link; it may hit YouTube's bot wall from a
   datacenter IP. If so, put a Netscape cookies.txt at `/srv/games/mixforge/var/ytdlp-cookies.txt`; the unit already passes
   `MIXFORGE_YTDLP_COOKIES`. Files and the demo loops work without YouTube.
5. **The SHANKPHONE DJ booth.** The SHANKPHONE is SHANKPIT's `android-netkit` app, a WebView on the vendored page in
   `SHANKPIT/apps/netkit/` (`index.html` + `nk-host.js`, built from PARENA `stdlib/netkit/host/*.prn`).
   - **Recommended first cut:** a **DJ** tab, beside Survival, that opens the live booth,
     `https://mixforge.okemily.com/multiplayer.html`. Either an `<iframe allow="autoplay; microphone">` or a navigation in the
     WebView. It loads over HTTPS from the box, so the WebSocket is same-origin and nothing needs bundling.
   - Add the tab in PARENA's netkit host (`nk_host_*.prn`: the tab, the view, enter/leave), and edit `index.html` and `netkit.css`
     by hand, as every SHANKPHONE view so far.
   - Regenerate `nk-host.js` into `SHANKPIT/apps/netkit` and add a PROVENANCE line. **Don't forget this step:** four rounds of
     Survival work never reached the phone because it was skipped (fixed in SHANKPIT 402ba2d).
   - **WebView settings** (`android-netkit/.../MainActivity.java`): `setMediaPlaybackRequiresUserGesture(false)` is already on.
     `setDomStorageEnabled(false)` is currently set, and MIXFORGE uses `localStorage`/`sessionStorage` (the recorder's IDUNA
     session), so the DJ view needs DOM storage enabled. Check the netkit page doesn't rely on it being off. Mixed content is
     NEVER_ALLOW, which is fine because the booth is HTTPS.
   - **Check on a real tablet:**
     - AudioWorklet in the WebView, and WebCodecs `AudioEncoder`. If WebCodecs is missing it falls back to PCM at about
       770 kbit/s; fine on Wi-Fi.
     - Touch on the decks and pads.
     - The tablet going to sleep mid-set (consider `FLAG_KEEP_SCREEN_ON` while the DJ view is up).
   - **Later, offline booth:** vendor `web/` into the APK and point its `wsUrl` (`web/dj-app.mjs`, `multiplayer` client) at
     `wss://mixforge.okemily.com/ws`. That works with no network for files and loops; on-air still needs the server.
6. **CI for the box.** Replace `.github/workflows/deploy.yml` (GKE) with the GoblinFoxDragon pattern:
   - a forced-command deploy key (`restrict,command="/usr/local/sbin/mixforge-receive"`) in root's `authorized_keys`;
   - a `MIXFORGE_DEPLOY_SSH_KEY` repo secret;
   - on push to main: run `web/*_test.mjs` and the server tests, tar the repo and pipe it over SSH;
   - the receiver unpacks into `/srv/games/mixforge`, runs `npm ci`, restarts `mixforge-room`, health-checks
     `/multiplayer.html` and the room port, and rolls back on failure.

   Copy GoblinFoxDragon `ops/deploy/gfd-receive.sh` as the starting point.
7. **Docs.** Update this README's "Live" section: it still describes `/home/fatbaby` and the GCP box. Add a CHANGELOG entry. Update
   `NORTHSTAR.md` if the booth becomes a phase.

## Honest limits to keep in mind

- On-air is relayed over WebSocket/TCP: about a third of a second of delay, and a bad network adds latency rather than dropping
  audio. WebRTC would fix that; it is not built.
- Only Chromium is verified for on-air; Firefox and Safari are untested.
- The room server has no auth: seats carry no identity, which is why it binds loopback behind nginx. Anyone with the URL can
  join a room and listen. If the booth should be private, add an IDUNA gate before sharing the link.

## Same session, related (already done, for context)

- **SHANKPIT:**
  - the OG APKs are back in releases (2476cf2);
  - the SHANKPHONE bundle was regenerated (402ba2d): bard music over WebAudio, the buff bar, third-person casts, the XP bar.
- **PARENA:**
  - `stdlib/media/synth.prn`, synthesis primitives on top of MIXFORGE's `mixer.prn` and `sampler.prn`, which Hamr World now links
    (ec2e279). MIXFORGE could use it for synthesized pads and demo content.
  - the buff bar and its movable-frame registry (f0437fd).
- **GoblinFoxDragon:** SVBUFFS (675b273).
