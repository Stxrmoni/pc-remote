#!/usr/bin/env bash
# Run on the Ubuntu server:  bash install.sh
set -euo pipefail
cd "$(dirname "$0")"
[ "$(id -u)" -ne 0 ] || { echo "Run this without sudo. It asks for your password when needed."; exit 1; }
[ -f config.json ] || { echo "config.json is missing. Run 'Prepare server files' on your main PC first, then copy the Server folder again."; exit 1; }
command -v python3 >/dev/null || sudo apt-get install -y python3
APP="$HOME/pc-remote"; mkdir -p "$APP"; chmod 700 "$APP"
sudo systemctl stop pc-remote 2>/dev/null || true
cp server.py page.html icon.png "$APP/"
if [ -f "$APP/config.json" ]; then echo "Keeping your existing settings."; else install -m 600 config.json "$APP/config.json"; fi
RAM=$(awk '/MemTotal/{print int($2/1048576+0.5)}' /proc/meminfo)
if [ "$RAM" -ge 12 ]; then MODEL=qwen2.5:3b; SIZE="about 2 GB"; elif [ "$RAM" -ge 6 ]; then MODEL=qwen2.5:1.5b; SIZE="about 1 GB"; else MODEL=""; fi
HAVE=$(python3 -c 'import json,sys;print((json.load(open(sys.argv[1])).get("ai") or {}).get("model",""))' "$APP/config.json")
if [ -n "$HAVE" ]; then echo "AI already set up: $HAVE"
elif [ -z "$MODEL" ]; then echo "This PC has ${RAM} GB of memory, too little for the free AI. The word matcher still works."
else
  read -rp "Install the free AI too? It runs on this PC and downloads $SIZE, plus Ollama. (y/n) " A
  if [[ "$A" =~ ^[Yy] ]]; then
    if (command -v curl >/dev/null || sudo apt-get install -y curl) && (command -v ollama >/dev/null || curl -fsSL https://ollama.com/install.sh | sh) && ollama pull "$MODEL"; then
      python3 - "$APP/config.json" "$MODEL" <<'PYEOF'
import json, sys
c = json.load(open(sys.argv[1])); c['ai'] = {'model': sys.argv[2]}
json.dump(c, open(sys.argv[1], 'w'), indent=1)
PYEOF
    else echo "The AI did not install. Everything else still works, and you can run this again later."; fi
  fi
fi
sudo tee /etc/systemd/system/pc-remote.service >/dev/null <<UNIT
[Unit]
Description=PC Remote
After=network-online.target
Wants=network-online.target
[Service]
User=$USER
ExecStart=/usr/bin/python3 "$APP/server.py"
Restart=always
RestartSec=3
[Install]
WantedBy=multi-user.target
UNIT
# Lets PC Remote restart this PC, and nothing else.
T=$(mktemp); echo "$USER ALL=(root) NOPASSWD: /usr/bin/systemctl reboot" > "$T"
sudo visudo -cqf "$T" && sudo install -m 440 "$T" /etc/sudoers.d/pc-remote; rm -f "$T"
if sudo ufw status 2>/dev/null | grep -q "Status: active"; then
  for n in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12 100.64.0.0/10; do sudo ufw allow from $n to any port 8770 proto tcp >/dev/null; done
fi
sudo systemctl daemon-reload; sudo systemctl enable pc-remote >/dev/null 2>&1; sudo systemctl restart pc-remote; sleep 2
systemctl is-active --quiet pc-remote || { echo "It did not start. Send me this:"; journalctl -u pc-remote -n 20 --no-pager; exit 1; }
KEY=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["server_key"])' "$APP/config.json")
IP=$(ip route get 1.1.1.1 | sed -n 's/.*src \([0-9.]*\).*/\1/p')
LINK="http://$IP:8770/#$KEY"
echo; echo "PC Remote is running. Scan this with your phone on home Wi-Fi (keep it private):"
command -v qrencode >/dev/null || sudo apt-get install -y qrencode >/dev/null 2>&1 || true
command -v qrencode >/dev/null && qrencode -t ANSIUTF8 "$LINK"
echo "$LINK"
