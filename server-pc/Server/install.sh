#!/usr/bin/env bash
# Run on the Ubuntu server:  bash install.sh
set -euo pipefail
cd "$(dirname "$0")"
[ "$(id -u)" -ne 0 ] || { echo "Run this without sudo. It asks for your password when needed."; exit 1; }
[ -f config.json ] || { echo "config.json is missing. Run 'Prepare server files' on your main PC first, then copy the Server folder again."; exit 1; }
command -v python3 >/dev/null || sudo apt-get install -y python3
APP="$HOME/pc-remote"; mkdir -p "$APP"; chmod 700 "$APP"
sudo systemctl stop pc-remote 2>/dev/null || true
cp run.py server.py page.html icon.png version.txt "$APP/"; rm -f "$APP/update-pending" "$APP/update-failed"
if [ -f "$APP/config.json" ]; then echo "Keeping your existing settings."; else install -m 600 config.json "$APP/config.json"; fi
HAVE=$(python3 -c 'import json,sys;print("yes" if (json.load(open(sys.argv[1])).get("ai") or {}).get("on") else "")' "$APP/config.json")
if [ -n "$HAVE" ]; then read -rp "The AI is already set up. Change it? (y/n) " A
else
  echo "Optional: a free online AI for vaguer requests, like 'set me up for a chill night'."
  echo "Those requests, plus your app, button and nickname names, are sent to Groq, or OVHcloud as a backup."
  read -rp "Turn it on? (y/n) " A
fi
if [[ "$A" =~ ^[Yy] ]]; then
  echo "Make a free key at https://console.groq.com, then paste it here. It stays hidden as you paste."
  read -rsp "Groq key (or press Enter to use only the slower backup): " GK; echo
  GK="$GK" python3 - "$APP/config.json" <<'PYEOF'
import json, os, sys
c = json.load(open(sys.argv[1])); k = os.environ['GK'].strip()
c['ai'] = {'on': True, 'groq_key': k or (c.get('ai') or {}).get('groq_key', '')}
json.dump(c, open(sys.argv[1], 'w'), indent=1)
PYEOF
elif [ -z "$HAVE" ]; then echo "AI left off. App names and nicknames still work."; fi
sudo tee /etc/systemd/system/pc-remote.service >/dev/null <<UNIT
[Unit]
Description=PC Remote
After=network-online.target
Wants=network-online.target
[Service]
User=$USER
ExecStart=/usr/bin/python3 "$APP/run.py"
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
