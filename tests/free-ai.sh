#!/usr/bin/env bash
# Runs the real setup with a pretend Tailscale that already has two addresses in use.
set -uo pipefail
bad=0; ck() { if eval "$2"; then echo "PASS  $1"; else echo "FAIL  $1"; bad=1; fi; }
sudo tee /usr/local/bin/tailscale >/dev/null <<'T'
#!/usr/bin/env bash
if [ "$1" = status ]; then echo '{"Self":{"DNSName":"gifts.example.ts.net."}}'; exit; fi
if [ "$*" = 'serve status --json' ]; then cat /tmp/serve.json; exit; fi
echo "$*" >> /tmp/ts.log
case "$*" in *--https=8444\ http*) python3 - <<'P'
import json; j=json.load(open('/tmp/serve.json')); j['Web']['gifts.example.ts.net:8444']={'Handlers':{'/':{'Proxy':'http://127.0.0.1:3001'}}}; json.dump(j,open('/tmp/serve.json','w'))
P
;; esac
T
sudo chmod +x /usr/local/bin/tailscale; echo '{"Web":{"gifts.example.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:8090"}}},"gifts.example.ts.net:8443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:8770"}}}}}' > /tmp/serve.json; chmod 666 /tmp/serve.json; touch /tmp/ts.log; chmod 666 /tmp/ts.log
bash server-pc/free-ai.sh | tee /tmp/out.txt; grep -E 'example.ts.net:8444' /tmp/out.txt >/dev/null; ck 'phone address shown' "grep -q 'https://gifts.example.ts.net:8444' /tmp/out.txt"
code=$(grep -oE 'Setup code: +[A-Z0-9]+' /tmp/out.txt | awk '{print $3}'); ck 'setup code shown' "[ ${#code} = 10 ]"
ck 'other addresses untouched' "grep -q ':8090' /tmp/serve.json && grep -q ':8770' /tmp/serve.json && [ \$(wc -l < /tmp/ts.log) = 1 ]"
ck 'only this PC can reach the port' "ss -ltnH 'sport = :3001' | awk '{print \$4}' | grep -qx '127.0.0.1:3001'"
H=(-s -H 'Host: gifts.example.ts.net:8444' -H 'Content-Type: application/json'); A=http://127.0.0.1:3001
ck 'needs the code' "[ \$(curl \"\${H[@]}\" -o /dev/null -w '%{http_code}' $A/api/auth/setup -d '{\"email\":\"a@example.com\",\"password\":\"pretend-pass-1\"}') = 403 ]"
tok=$(curl "${H[@]}" $A/api/auth/setup -d "{\"email\":\"a@example.com\",\"password\":\"pretend-pass-1\",\"setupCode\":\"$code\"}" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("token",""))'); ck 'account made' "[ -n '$tok' ]"
key=$(curl "${H[@]}" -H "Authorization: Bearer $tok" $A/api/settings/api-key | python3 -c 'import json,sys; print(json.load(sys.stdin)["apiKey"])'); ck 'key works for PC Remote' "[ \$(curl -s -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer $key' $A/v1/models) = 200 ]"
echo "memory: $(sudo docker stats --no-stream --format '{{.MemUsage}}' free-ai)"
bash server-pc/free-ai.sh > /tmp/out2.txt; ck 'running it again keeps the account' "! grep -q 'Setup code' /tmp/out2.txt"; ck 'and the key' "[ \$(curl -s -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer $key' $A/v1/models) = 200 ]"
sudo systemctl restart docker; sleep 15; ck 'comes back after a restart' "[ \$(curl -s -o /dev/null -w '%{http_code}' $A/api/auth/status) = 200 ]"
bash server-pc/free-ai.sh remove; ck 'removes cleanly' "! sudo docker inspect free-ai >/dev/null 2>&1"
exit $bad
