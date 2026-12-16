#!/usr/bin/env bash
# /tx/send body-limit test. Posts invalid transaction hex of several sizes, as JSON and
# form-encoded; zerod refuses it as invalid (bad-txns-vin-empty), so nothing is relayed.
# Expect 400 (zerod's reject) up to the 200kb limit and 413 above it:
#   scripts/insight-txsize.sh                           # bitcore directly
#   U=https://explorer.example.com/insight-api-zero/tx/send scripts/insight-txsize.sh
U=${U:-http://127.0.0.1:3001/insight-api-zero/tx/send}
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
for kb in 90 150 199 250; do
  hex=$(head -c $((kb * 1000 / 2)) /dev/zero | od -An -v -tx1 | tr -d ' \n' | sed 's/^00/ff/')
  printf '{"rawtx":"%s"}' "$hex" > "$d/json"
  printf 'rawtx=%s' "$hex" > "$d/form"
  j=$(curl -s -m 10 -o "$d/rj" -w '%{http_code}' -H 'Content-Type: application/json' --data-binary @"$d/json" "$U")
  f=$(curl -s -m 10 -o "$d/rf" -w '%{http_code}' -H 'Content-Type: application/x-www-form-urlencoded' --data-binary @"$d/form" "$U")
  printf '%3d kB  json %s %-34.34s  form %s %-34.34s\n' "$kb" "$j" "$(head -c 60 "$d/rj" | tr '\n' ' ')" \
    "$f" "$(head -c 60 "$d/rf" | tr '\n' ' ')"
done
