#!/usr/bin/env bash
# Sets up FreeLLMAPI on the server PC: several free AIs behind one address, as a backup for PC Remote.
# It's someone else's free project (github.com/tashfeenahmed/freellmapi), fixed here to one tested version.
# Run it again to repair it. "bash free-ai.sh remove" takes it away again.
set -euo pipefail
IMAGE='ghcr.io/tashfeenahmed/freellmapi@sha256:856d0b3b5691d84e33e19de62ac7fbac6055ee51f2dff0bd68f2bfa2e643e1f1'  # v0.16.84
NAME=free-ai; PORT=3001; WEB=8444; DIR="$HOME/free-ai"
say() { printf '\n%s\n' "$*"; }
stop() { printf '\nStopped: %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || stop 'Run this without sudo. It asks for your password when it needs it.'
[ "$(uname -m)" = x86_64 ] || stop 'This needs a normal 64-bit PC.'
d() { sudo docker "$@"; }

if [ "${1:-}" = remove ]; then
  d rm -f "$NAME" >/dev/null 2>&1 || true
  sudo tailscale serve --https="$WEB" off >/dev/null 2>&1 || true
  say "Removed. Its saved keys are still in the Docker volume free-ai-data. To delete those too: sudo docker volume rm free-ai-data"; exit 0
fi

if ! command -v docker >/dev/null; then
  say 'Installing Docker, which runs it in its own box...'
  sudo apt-get update -qq
  # needrestart is told to leave running programs alone, so nothing else on this PC is restarted.
  sudo NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1 DEBIAN_FRONTEND=noninteractive apt-get install -y -qq docker.io >/dev/null
fi
d info >/dev/null 2>&1 || sudo systemctl enable --now docker
if ! d inspect "$NAME" >/dev/null 2>&1 && ss -ltnH "sport = :$PORT" | grep -q .; then stop "Something else already uses port $PORT."; fi

# The address on Tailscale, if there is one.
HOST=''
if command -v tailscale >/dev/null; then HOST="$(tailscale status --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))' 2>/dev/null || true)"; fi

mkdir -p "$DIR"; chmod 700 "$DIR"
if [ ! -s "$DIR/env" ]; then (umask 077; printf 'ENCRYPTION_KEY=%s\n' "$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')" > "$DIR/env"); fi

say 'Getting it (a few minutes on slow internet)...'
d pull -q "$IMAGE" >/dev/null
d rm -f "$NAME" >/dev/null 2>&1 || true
# Only this PC can reach the port. Memory is capped so it can't slow the other things down.
d run -d --name "$NAME" --restart unless-stopped --memory 700m --security-opt no-new-privileges \
  -p "127.0.0.1:$PORT:3001" -v free-ai-data:/app/server/data --env-file "$DIR/env" \
  -e "ALLOWED_HOSTS=${HOST:-localhost}" -e FREELLMAPI_HOST_BIND=127.0.0.1 "$IMAGE" >/dev/null
ready=''
for _ in $(seq 60); do ready="$(curl -fsS "http://127.0.0.1:$PORT/api/auth/status" 2>/dev/null || true)"; [ -z "$ready" ] || break; sleep 2; done
[ -n "$ready" ] || { d logs --tail 15 "$NAME"; stop 'It did not start. Send Claude a photo of the lines above.'; }

URL="http://localhost:$PORT"
if [ -n "$HOST" ]; then
  # Its own port, so the addresses that are already in use stay as they are.
  now="$(sudo tailscale serve status --json 2>/dev/null || echo '{}')"
  used="$(printf '%s' "$now" | python3 -c 'import json,sys
w=(json.load(sys.stdin) or {}).get("Web") or {}
print(next((h.get("Proxy","other") for k,v in w.items() if k.endswith(":'"$WEB"'") for h in (v.get("Handlers") or {}).values()),""))' 2>/dev/null || true)"
  case "$used" in
    '') if sudo timeout 40 tailscale serve --bg --https="$WEB" "http://127.0.0.1:$PORT" >/dev/null; then URL="https://$HOST:$WEB"; else say 'Tailscale did not accept the new address, so use it on this PC for now.'; fi ;;
    *":$PORT") URL="https://$HOST:$WEB" ;;
    *) say "Port $WEB on Tailscale is already used by something else, so I left it alone." ;;
  esac
fi

say '-----------------------------------------------'
echo "Done. Open this on your phone:  $URL"
if printf '%s' "$ready" | grep -q '"needsSetup":true'; then
  echo "Setup code:                     $(d logs "$NAME" 2>&1 | grep -oE 'setup code: [A-Z0-9]+' | tail -1 | cut -d' ' -f3)"
  echo 'Take a photo of this screen. The rest is on your phone.'
fi
echo '-----------------------------------------------'
