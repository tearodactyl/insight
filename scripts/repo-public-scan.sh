#!/usr/bin/env bash
# Scan a repository (working tree and every commit) for secrets and private names
# before a push to a public remote.
#
#   scripts/repo-public-scan.sh REPO [PATTERNS] [-v]
#
# Built-in patterns find secrets and addresses. PATTERNS is an optional private file
# of extra patterns, one per line as `name<TAB>regex` (host names, providers,
# internal paths, personal data); keep it outside the public repository, since it
# lists what must not appear. Every PATTERNS entry must have zero hits.
# Prints hit counts for the tree, the full history and the commit messages of all
# refs; -v shows tree hits.
# Exit 0 when the working tree is clean, 1 on hits, 2 on bad usage.

R=${1:?usage: repo-public-scan.sh REPO [PATTERNS] [-v]}
X=""; v=0
for a in "${@:2}"; do
  if [ "$a" = -v ]; then v=1; else X=$a; fi
done
[ -z "$X" ] || [ -r "$X" ] || { echo "cannot read $X" >&2; exit 2; }
[ -z "$X" ] || X=$(cd "$(dirname "$X")" && pwd)/$(basename "$X")   # before the cd below
cd "$R" || exit 2

declare -A P=(
 [private_key]='BEGIN [A-Z ]*PRIVATE KEY'
 [rpc_credential]='rpc(password|user|auth)[[:space:]"]*[=:][[:space:]"]*[^[:space:]<"$]{6,}'
 [token]='(api[_-]?key|token|secret|passw(or)?d)[^a-z]{0,4}[=:][[:space:]]*["'"'"']?[A-Za-z0-9_\-]{16,}'
 [github_token]='gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}'
 [ipv4_not_local]='\b(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])(\.(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])){3}\b'
 [ipv6_global]='\b(2a0[0-9a-f]|2001|260[0-9a-f]|2620|2804)[0-9a-f]*:[0-9a-f:]{4,}'
)
must_zero="private_key token github_token ipv6_global ipv4_not_local rpc_credential"
if [ -n "$X" ]; then
  while IFS=$'\t' read -r name re; do
    [ -z "$name" ] || [ "${name:0:1}" = "#" ] && continue
    P[$name]=$re; must_zero="$must_zero $name"
  done < "$X"
fi
# loopback, unspecified, documentation ranges, the Cloudflare range used as an example
allow_ip='^(127\.0\.0\.1|0\.0\.0\.0|192\.0\.2\.[0-9]+|198\.51\.100\.[0-9]+|203\.0\.113\.[0-9]+|173\.245\.48\.0)$'

bad=0
printf '%-16s %8s %10s %9s\n' pattern tree history messages
msgs=$(git log --all --format=%B 2>/dev/null)
for k in "${!P[@]}"; do
  t=$(git grep --untracked -EIn "${P[$k]}" -- . 2>/dev/null)   # new files count too
  h=$(git grep -EIn "${P[$k]}" $(git rev-list --all) 2>/dev/null | cut -d: -f2-)
  m=$(echo "$msgs" | grep -E "${P[$k]}")
  if [ "$k" = ipv4_not_local ]; then
    t=$(echo "$t" | grep -oE "${P[$k]}" | grep -vE "$allow_ip"); h=$(echo "$h" | grep -oE "${P[$k]}" | grep -vE "$allow_ip")
    m=$(echo "$m" | grep -oE "${P[$k]}" | grep -vE "$allow_ip")
  fi
  if [ "$k" = ipv6_global ]; then   # 2001:db8::/32 is the documentation range
    t=$(echo "$t" | grep -v '2001:db8:'); h=$(echo "$h" | grep -v '2001:db8:'); m=$(echo "$m" | grep -v '2001:db8:')
  fi
  if [ "$k" = rpc_credential ] || [ "$k" = token ]; then   # upstream sample values are public
    t=$(echo "$t" | grep -v 'ZeroNode'); h=$(echo "$h" | grep -v 'ZeroNode'); m=$(echo "$m" | grep -v 'ZeroNode')
  fi
  nt=$(echo -n "$t" | grep -c .); nh=$(echo -n "$h" | sort -u | grep -c .); nm=$(echo -n "$m" | grep -c .)
  printf '%-16s %8s %10s %9s\n' "$k" "$nt" "$nh" "$nm"
  [ $v = 1 ] && [ "$nt" -gt 0 ] && echo "$t" | cut -c1-140 | head -20
  [[ " $must_zero " == *" $k "* ]] && [ "$nt" -gt 0 ] && bad=1
done
[ $bad = 0 ] && echo "working tree clean" || echo "working tree has hits: rerun with -v"
exit $bad
