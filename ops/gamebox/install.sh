#!/usr/bin/env bash
# MIXFORGE on the game box (play.okemily.com, Vultr) -- founder 2026-11-30: "put MIXFORGE back up on the net ... HOST IT ON THE GAME BOX".
# GCP is gone (2026-11-26), so the GKE deploy (.github/workflows/deploy.yml) no longer serves anything; this puts MIXFORGE where the
# other games live, /srv/games/<game>, beside GoblinFoxDragon.
#
#   ssh root@play.okemily.com 'bash -s' < ops/gamebox/install.sh        (re-run any time: it updates in place)
#
# What it does, idempotently:
#   - node (>= 18) and yt-dlp, if missing
#   - the repo at /srv/games/mixforge (a git checkout of main; re-runs fast-forward it), the room server's npm deps
#   - a `mixforge` system user; the room server as a system unit, mixforge-room.service, on 127.0.0.1:8973 (nginx is the gate)
#   - nginx: the static client (web/) and /ws -> the room server, for MIXFORGE_HOST (default mixforge.okemily.com); a TLS cert from
#     certbot once that name resolves to this box (until then plain http on that name only)
# It does not touch GoblinFoxDragon or any other site's nginx config.
set -euo pipefail
HOSTNAME_PUB="${MIXFORGE_HOST:-mixforge.okemily.com}"
DIR=/srv/games/mixforge
REPO="${MIXFORGE_REPO:-https://github.com/emilyspringerton/MIXFORGE.git}"
log() { printf '== %s\n' "$*"; }

export DEBIAN_FRONTEND=noninteractive
need_apt=()
command -v git >/dev/null || need_apt+=(git)
command -v nginx >/dev/null || need_apt+=(nginx)
command -v curl >/dev/null || need_apt+=(curl)
command -v python3 >/dev/null || need_apt+=(python3)
if ! command -v node >/dev/null || [ "$(node -p 'process.versions.node.split(".")[0]')" -lt 18 ]; then
  log "node 20 (NodeSource)"
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
  need_apt+=(nodejs)
fi
if [ ${#need_apt[@]} -gt 0 ]; then log "apt: ${need_apt[*]}"; apt-get update -q; apt-get install -yq "${need_apt[@]}"; fi
if ! command -v certbot >/dev/null; then apt-get install -yq certbot python3-certbot-nginx || true; fi

id mixforge >/dev/null 2>&1 || useradd --system --home-dir "$DIR" --shell /usr/sbin/nologin mixforge
if [ ! -x /usr/local/bin/yt-dlp ]; then
  log "yt-dlp"
  curl -fsSL -o /usr/local/bin/yt-dlp https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp && chmod 755 /usr/local/bin/yt-dlp
fi

log "the code at $DIR"
if [ -d "$DIR/.git" ]; then git -C "$DIR" fetch -q origin main && git -C "$DIR" reset -q --hard origin/main
else rm -rf "$DIR"; git clone -q --depth 1 -b main "$REPO" "$DIR"; fi
mkdir -p "$DIR/var" "$DIR/web/room-cache"
(cd "$DIR/server" && npm ci --omit=dev --no-audit --no-fund)
chown -R mixforge:mixforge "$DIR/var" "$DIR/web/room-cache"

log "mixforge-room.service"
cat > /etc/systemd/system/mixforge-room.service <<UNIT
[Unit]
Description=MIXFORGE DJ room (WebSocket seats, turns, on-air relay)
After=network-online.target

[Service]
Type=simple
User=mixforge
WorkingDirectory=$DIR/server
Environment=PORT=8973
Environment=HOST=127.0.0.1
Environment=HOME=$DIR/var
Environment=MIXFORGE_YTDLP_BIN=/usr/local/bin/yt-dlp
Environment=MIXFORGE_YTDLP_COOKIES=$DIR/var/ytdlp-cookies.txt
ExecStart=$(command -v node) room_server.mjs
Restart=on-failure
RestartSec=5s
MemoryMax=512M

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable -q mixforge-room
systemctl restart mixforge-room

log "nginx vhost for $HOSTNAME_PUB"
cat > /etc/nginx/sites-available/mixforge <<NGX
# MIXFORGE (written by MIXFORGE/ops/gamebox/install.sh; certbot adds the TLS lines)
server {
    listen 80;
    listen [::]:80;
    server_name $HOSTNAME_PUB;
    location /.well-known/acme-challenge/ { root /var/www/html; }
    location /ws {
        proxy_pass http://127.0.0.1:8973;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 3600s;
    }
    location ~ \.mjs\$ { root $DIR/web; default_type application/javascript; try_files \$uri =404; }
    location ~ \.wasm\$ { root $DIR/web; default_type application/wasm; try_files \$uri =404; }
    location / { root $DIR/web; index index.html; try_files \$uri \$uri/ =404; }
}
NGX
ln -sf /etc/nginx/sites-available/mixforge /etc/nginx/sites-enabled/mixforge
nginx -t
systemctl reload nginx

me="$(curl -fsS -4 --max-time 8 https://api.ipify.org || true)"
dns="$(getent ahostsv4 "$HOSTNAME_PUB" | awk 'NR==1{print $1}')"
if [ -n "$me" ] && [ "$dns" = "$me" ] && command -v certbot >/dev/null; then
  log "TLS for $HOSTNAME_PUB"
  certbot --nginx -n --agree-tos --register-unsafely-without-email --redirect -d "$HOSTNAME_PUB" || log "certbot failed (see above); http works"
else
  log "no TLS yet: $HOSTNAME_PUB resolves to '${dns:-nothing}', this box is '${me:-?}'. Point the DNS here and re-run."
fi

log "checks"
sleep 2
systemctl is-active mixforge-room
curl -fsS -o /dev/null -w "web: %{http_code}\n" -H "Host: $HOSTNAME_PUB" http://127.0.0.1/multiplayer.html
curl -fsS -o /dev/null -w "room server: %{http_code}\n" http://127.0.0.1:8973/ || true
echo "MIXFORGE: $(git -C "$DIR" rev-parse --short HEAD) on $HOSTNAME_PUB"
