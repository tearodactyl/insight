#!/usr/bin/env bash
# Read-only smoke test of a Zero Insight explorer host, against InsightSetup.md.
#
#   scripts/insight-smoke.sh HOST.conf
#
# HOST.conf is a bash file with the host's values (template: insight-smoke.conf.example).
# Prints one line per check (ok / FAIL / warn); exit 1 on any FAIL, 2 on bad usage.
# Changes nothing and broadcasts nothing. Needs sudo for the journal, nginx logs,
# nginx temp directories and certificate files.
# Validated on Ubuntu 18.04 [18.04] (systemd 237, nginx 1.14, gawk, curl 7.58); on
# another release reconfirm per InsightSetup 4.6 (P13) before trusting a pass.
#
# Run it after any restart, reboot or change (InsightSetup 4.8: smoke tier).

conf=${1:?usage: insight-smoke.sh HOST.conf}
[ -r "$conf" ] || { echo "cannot read $conf" >&2; exit 2; }

# defaults; HOST.conf overrides
HOSTS=""                                       # public base URLs, primary first
API=http://127.0.0.1:3001/insight-api-zero     # bitcore, direct
CLI="$HOME/zero/BIN/zero-cli -datadir=$HOME/.zero"
NODE_DIR=$HOME/zero/mynode                     # bitcore tree and bitcore-node.json
REF=$(cd "$(dirname "$0")/.." && pwd)/error    # reference copies of patched files
RATE_LIMIT=600                                 # expected X-RateLimit-Limit
THROTTLED=""                                   # "address limit" expected in the blacklist
ACCESS_LOG=/var/log/nginx/nginx_insight443.log # 443 log, insight_cf format (config/nginx-default)
CERT_NAMES=""                                  # Let's Encrypt lineages; empty: skip
ORIGIN_IP=""                                   # public address, for the :3001 note
extra_checks() { :; }                          # host-specific checks, may use ok/fail/warn
# shellcheck source=/dev/null
. "$conf"
[ -n "$HOSTS" ] || { echo "HOSTS not set in $conf" >&2; exit 2; }
H1=${HOSTS%% *}                                # primary base URL
N1=${H1#https://}                              # its host name
NM=$NODE_DIR/node_modules
fails=0

ok()   { printf 'ok    %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
warn() { printf 'warn  %s\n' "$*"; }
check() { if eval "$2" >/dev/null 2>&1; then ok "$1"; else fail "$1"; fi; }
code() { curl -s -m 10 -o /dev/null -w '%{http_code}' "$@"; }

echo "== services"
for u in zerod bitcore nginx; do check "$u active" "systemctl is-active --quiet $u"; done
n=$(systemctl show bitcore -p NRestarts --value)
[ "$n" = 0 ] && ok "bitcore NRestarts=0" || warn "bitcore NRestarts=$n (crash or zerod outage since start?)"
check "bitcore After= includes zerod.service" "systemctl show bitcore -p After --value | grep -qw zerod.service"
check "bitcore Restart=always, RestartSec=30" \
  "[ \"\$(systemctl show bitcore -p Restart --value)\" = always ] && [ \"\$(systemctl show bitcore -p RestartUSec --value)\" = 30s ]"

echo "== chain and sync"
zh=$($CLI getblockcount 2>/dev/null)
bh=$(curl -s -m 10 "$API/sync" | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["height"])' 2>/dev/null)
if [ -n "$zh" ] && [ -n "$bh" ] && [ $((zh - bh)) -le 1 ] && [ $((zh - bh)) -ge -1 ]; then
  ok "bitcore height $bh = zerod $zh"
else
  fail "bitcore height '$bh' vs zerod '$zh'"
fi

echo "== public paths (through the CDN)"
for h in $HOSTS; do
  check "$h/insight/ 200" "[ \$(code $h/insight/) = 200 ]"
  check "$h API /sync 200" "[ \$(code $h/insight-api-zero/sync) = 200 ]"
  check "$h robots.txt 200" "[ \$(code $h/robots.txt) = 200 ]"
done
check "robots.txt carries origin rules" \
  "curl -s -m 10 $H1/robots.txt | grep -q 'Disallow: /insight-api-zero/'"
check "robots.txt readable by Reflectionbot" "[ \$(code -A 'Reflectionbot/1.0' $H1/robots.txt) = 200 ]"
check "Reflectionbot page 403" "[ \$(code -A 'Reflectionbot/1.0' $H1/insight/) = 403 ]"
check "Applebot page 403" "[ \$(code -A 'Applebot/0.1' $H1/insight/) = 403 ]"
check "meta-externalagent page 403" "[ \$(code -A 'meta-externalagent/1.1' $H1/insight/) = 403 ]"
check "facebookexternalhit (link previews) page 200" "[ \$(code -A 'facebookexternalhit/1.1' $H1/insight/) = 200 ]"
check "scanner path answered by nginx, not bitcore" "curl -s -m 10 $H1/wp-login.php | grep -q '<title>404 Not Found'"

echo "== API limits"
check "default client limit $RATE_LIMIT per 10 min (X-RateLimit-Limit; InsightSetup 2.4)" \
  "curl -s -m 10 -D- -o /dev/null $API/sync | grep -qi '^X-RateLimit-Limit: $RATE_LIMIT\b'"
# one value from bitcore-node.json as JSON; file and key path go in argv, never into the code
cfg() {
  python3 -I -c 'import json, sys
v = json.load(open(sys.argv[1]))
for k in sys.argv[2:]:
    v = v[k]
print(json.dumps(v))' "$NODE_DIR/bitcore-node.json" "$@" 2>/dev/null
}
if [ -n "$THROTTLED" ]; then
  set -- $THROTTLED   # address limit
  bl=$(cfg servicesConfig insight-api-zero rateLimiterOptions blacklist)
  bll=$(cfg servicesConfig insight-api-zero rateLimiterOptions blacklistLimit)
  [[ $bl == *"\"$1\""* && $bll == "$2" ]] \
    && ok "throttle entry for $1 in bitcore-node.json" \
    || fail "throttle entry for $1 in bitcore-node.json (blacklist $bl, limit $bll)"
fi
jl=$(cfg servicesConfig web jsonRequestLimit)
[ "$jl" = '"200kb"' ] && ok "jsonRequestLimit 200kb in bitcore-node.json" \
  || fail "jsonRequestLimit in bitcore-node.json is $jl, expected \"200kb\""

echo "== live patches match the reference copies (drift)"
while read -r live ref; do
  check "$live" "cmp -s $NM/$live $REF/$ref"
done <<'EOF'
bitcore-node-zero/lib/services/bitcoind.js bitcoind.js
bitcore-node-zero/lib/services/web.js web.js
bitcore-node-zero/lib/scaffold/start.js start.js
insight-api-zero/lib/index.js index.js
insight-api-zero/lib/ratelimiter.js ratelimiter.js
insight-api-zero/lib/currency.js currency.js
insight-api-zero/lib/addresses.js addresses.js
EOF

extra_checks

echo "== logging"
l=$(sudo journalctl -u bitcore --since -10min -q --no-pager | wc -l)
[ "$l" -lt 600 ] && ok "bitcore journal $l lines / 10 min" || warn "bitcore journal $l lines / 10 min (expected well under 600)"
s=$(sudo journalctl -u systemd-journald --since -24h -q --no-pager | grep -c 'Suppressed.*bitcore')
[ "$s" = 0 ] && ok "no journald suppression of bitcore in 24 h" || warn "journald suppressed bitcore $s times in 24 h (zerod outage?)"
check "nginx 443 log ends with visitor address" \
  "sudo tail -1 $ACCESS_LOG | grep -qE '\"[0-9a-fA-F.:]+\"\$'"

echo "== nginx temp files (InsightSetup 6.3; before 'nginx -t', which repairs ownership)"
bad=$(sudo find /var/lib/nginx -mindepth 1 -maxdepth 1 ! -user www-data -printf '%u:%p ')
[ -z "$bad" ] && ok "/var/lib/nginx/* owned by www-data" || fail "/var/lib/nginx not www-data's: $bad (capture stat before any nginx -t)"
since=$(date -d '-1 hour' '+%Y/%m/%d %H:%M:%S')
c=$(sudo awk -v t="$since" '($1" "$2) >= t && /\[crit\].*\/var\/lib\/nginx/' /var/log/nginx/error.log | wc -l)
[ "$c" = 0 ] && ok "no temp-file [crit] in nginx error log, last hour" || fail "$c temp-file [crit] lines in nginx error log, last hour"
want=$(curl -s -m 10 http://127.0.0.1:3001/insight/js/vendors.min.js | wc -c)
got=$(curl -sk -m 30 --resolve "$N1:443:127.0.0.1" --limit-rate 100k \
  "https://$N1/insight/js/vendors.min.js" | wc -c)
[ "$want" -gt 0 ] && [ "$got" = "$want" ] && ok "vendors.min.js complete to a slow client ($got bytes)" \
  || fail "vendors.min.js to a slow client: $got of $want bytes"

echo "== exposure"
check "nginx config test" "sudo nginx -t"
if [ -n "$ORIGIN_IP" ] && curl -s -m 3 -o /dev/null "http://$ORIGIN_IP:3001/" 2>/dev/null; then
  warn ":3001 answers on the public address from this host (expected; only an outside check counts, InsightSetup 1.1)"
fi

if [ -n "$CERT_NAMES" ]; then
  echo "== certificates"
  # Full (strict): an expired or unloaded certificate is a 526 at Cloudflare (InsightSetup 6.1)
  for n in $CERT_NAMES; do
    served=$(echo | openssl s_client -connect 127.0.0.1:443 -servername "$n" 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null)
    file=$(sudo openssl x509 -noout -enddate -in "/etc/letsencrypt/live/$n/cert.pem" 2>/dev/null)
    check "$n served certificate is the one on disk" "[ -n \"$served\" ] && [ \"$served\" = \"$file\" ]"
    days=$(( ( $(date -d "${file#notAfter=}" +%s 2>/dev/null || echo 0) - $(date +%s) ) / 86400 ))
    [ "$days" -gt 21 ] && ok "$n expires in $days days" || fail "$n expires in $days days (renewal due at 30; check certbot)"
  done
  check "certbot timer active" "systemctl is-active --quiet snap.certbot.renew.timer"
fi

echo "== modes"
# directories 750, files 640 (InsightSetup 2.1): nothing of the explorer open to others
for f in ~/.zero/zero.conf "$NODE_DIR/bitcore-node.json"; do
  check "$(basename "$f") not readable by others, not group-writable" "[ -z \"\$(find $f -perm /o=rwx,g=w)\" ]"
done
check "~/.zero, ~/zero, $NODE_DIR closed to others" \
  "[ -z \"\$(find ~/.zero ~/zero $NODE_DIR -maxdepth 0 -perm /o=rwx)\" ]"

echo
[ $fails = 0 ] && echo "all checks passed" || echo "$fails check(s) FAILED"
exit $((fails > 0))
