# Zero (ZER) Insight Explorer — Setup and Operations

> **Audience:** administrators and developers of the Zero Insight block explorer
> (bitcore, nginx, host lifecycle). Project overview: [README.md](README.md).

**Intended vs actual.** This document describes the *intended* configuration and
behaviour, and gives the command that checks each point on a real host. It does not
record what any host is running — that changes without this file changing, so check
with the commands given. Behaviour reasoned from code but not yet tested is marked
*untested*.

**Validation baseline.** Everything marked tested was tested on one platform:
Ubuntu 18.04.4, kernel 4.15, systemd 237, nginx 1.14.0, OpenSSL 1.1.1, certbot
5.11 (snap), Node 8.17.0 (nvm, npm 6.13.4, node-gyp 5.0.5: Python 2.7 or 3.5–3.7; the addons were
built with it, Python not recorded, 2.7 and 3.6 present), Python 3.6 for scripts, curl 7.58,
GNU awk. Statements that depend on these versions carry **[18.04]**: validated there,
to be reconfirmed on any other release. §4.6 lists them all with what to recheck
and what is expected to differ on Ubuntu 24.04.

**Shell scripts are bash.** Every shell script of this project starts with
`#!/usr/bin/env bash` and may rely on bash 4.4 (associative arrays, namerefs,
`mapfile -d`, empty arrays under `set -u`); a shared library that needs it checks
`BASH_VERSINFO` and stops with a clear message. Ubuntu 18.04 has 4.4,
24.04 has 5.2; `/bin/sh` is dash on both, so nothing is written for `sh`. Check:
`bash -n` on every script.

**Python inside shell scripts, and when.** bash runs the steps — services, files,
`curl`, `systemctl`; Python does what bash does badly: JSON, CSV with quoting, date
arithmetic, aggregation, multi-line regex work. `python3` is on every Ubuntu host
already, so no extra package (`jq` would be one). Rules: `python3 -I`; data and
paths go in as arguments or on stdin, never pasted into the code by the shell;
an inline snippet stays a few lines — anything longer, or anything worth testing on
its own, becomes a `.py` file next to the script.

**Scripts are Python 3.** Every install, config and check script of this project is
written for Python 3 only — no Python 2 syntax, modules or compatibility shims —
with `#!/usr/bin/env python3` (never `python` or `python2`). A script either runs on
the system `python3` of every host it targets (3.6 on 18.04) or names its
interpreter; the long-term target is the current release's `python3` (3.12 on 24.04),
so modules removed in 3.12 (`imp`, `distutils`, `asyncore`, `asynchat`, `smtpd`) are
not used. Third-party code that still needs Python 2 is listed, not imitated.

**Names in examples.** Commands and samples use `insight.example.com` for the
explorer's primary name and `insight.example.net` for its second name. The
`example.com`, `.net` and `.org` domains are reserved for documentation (RFC 2606;
RFC 6761 §6.5) and belong to no one. That matters in three ways:
- a command run without editing reaches no third party and fails visibly;
- a sample keeps valid syntax, so `nginx -t` or certbot `--dry-run` on a test host
  can parse it before the names are replaced;
- no deployment's names are tied to the repository: replace both names with the
  explorer's real ones when installing.

The `insight.` prefix matches the explorer's paths (`/insight/`, `/insight-api-zero/`).
Angle-bracket placeholders (`<MEGA_ADDR>`, `<workdir>`) appear only in prose and as
command arguments to replace, never in host names or in a runnable line, where the
shell would read `<` and `>` as redirections. Credentials in samples are `<REDACTED>`.

**Samples and reference copies are definitive.** [`error/`](error/) and
[`samples/`](samples/) hold the definitive version of every changed package file
(§7.1), and [`config/`](config/) the definitive configuration. A host's
`node_modules/`, `/etc` and dotfiles are local deployments of them. A change is made
here first and then copied to a host, never the other way; a fix first tried on a
host counts only once it is here. The `zerocurrencycoin/*-zero` package repositories
are to receive the same files on a branch (§7.1); until then these copies are the
record. `scripts/insight-config-check.py` compares a host with them (§2.1).

**Comments in samples.** Intent, reasons and how to apply a setting are in this
document. A sample keeps only the comments that must stay next to the setting: a
trap, or a caution whose neglect breaks something. Two markers:
- `##` starts a note for the reader of the sample, such as where the file goes and
  which section explains it. It is not part of the installed file, and the
  comparison ignores it.
- `#` marks a comment that belongs in the installed file as well.

JSON has no comments, so `bitcore-node.json` carries a `_comment` key instead. Remove
the key when installing; the comparison drops it.

Command convention used below:

```sh
alias zero-cli='/home/ubuntu/zero/BIN/zero-cli -datadir=/home/ubuntu/.zero'
NODE=/home/ubuntu/.nvm/versions/node/v8.17.0/bin/node
```

---

## 1. Architecture

```
client ──TLS──> nginx :443 ──cleartext──> bitcore :3001 ──RPC :23811──> zerod
                                                          └──ZMQ :28332──┘
```

- **zerod** — the Zero full node and the authoritative data layer. Owns the datadir,
  serves JSON-RPC, publishes ZMQ `rawtx`/`hashblock`. Independent lifecycle.
- **bitcore** — Node v8.17.0 running `bitcore-node-zero` with `insight-api-zero` and
  `insight-ui-zero`; serves UI `/insight` and API `/insight-api-zero/` on `:3001`. In
  **connect** mode it is a client of zerod and never starts or stops it.
- **nginx** — TLS termination and reverse proxy to `127.0.0.1:3001` (§6).

The runtime is frozen on Node v8.17.0 with a circa-2021 dependency tree; the posture
is to maintain in place, not upgrade (§1.3).

```sh
zero-cli getnetworkinfo | grep -E '"version"|subversion'   # zerod build
systemctl show -p MainPID --value bitcore                   # bitcore PID (see §4.4)
```

### 1.1 Ports

| Purpose | Process | Port | Bind | Set in |
|---|---|---|---|---|
| P2P | zerod | 23801 | all | `port=` zero.conf |
| RPC | zerod | 23811 | `127.0.0.1` (`rpcbind=127.0.0.1`) | `rpcport=` zero.conf |
| ZMQ rawtx + hashblock | zerod | 28332 | `127.0.0.1` | `zmqpub*=` zero.conf |
| Insight HTTP | bitcore | 3001 | all (no bind option) — must be filtered | `port` bitcore-node.json |
| HTTP / HTTPS | nginx | 80 / 443 | all | nginx vhost |

All are the conventional defaults. Both ZMQ topics share one port on purpose (Appendix A.1).
Only nginx (80/443) and zerod P2P (23801) are meant to be reachable from outside.
bitcore listens on every interface, so a provider or host firewall must drop 3001;
otherwise clients bypass the proxy, its access log and any edge protection. The
origin address of a node that also serves P2P is public anyway.

```sh
sudo ss -ltnp | grep -E ':(23801|23811|28332|3001|80|443)\b'
# from outside the host: must time out or be refused
curl -m 5 -s http://<public-ip>:3001/insight-api-zero/sync; echo
```

### 1.2 Packages and lineage

The explorer is a `bitcore-node` stack of `zerocurrencycoin` packages, installed
from GitHub at pinned commits (`_from` in each package's `package.json` names the
commit actually installed):

| Package | Version | Direct? | Role |
|---|---|---|---|
| `bitcore-node-zero` | 3.1.2 | direct | orchestrator; connects to (or spawns) zerod, loads the services; runs as the `bitcore` process |
| `insight-api-zero` | 0.4.3 | direct | REST and websocket API (blocks, transactions, addresses, charts, price) |
| `insight-ui-zero` | 0.4.0 | direct | AngularJS web UI |
| `bitcore-lib-zero` | 0.13.19 | direct | address, transaction and block primitives (the parser) |
| `bitcore-message-zero` | 1.0.2 | transitive (via `insight-api-zero`) | message sign/verify; not in any crash path |

```json
"dependencies": {
  "bitcore-lib-zero":  "zerocurrencycoin/bitcore-lib-zero",
  "bitcore-node-zero": "zerocurrencycoin/bitcore-node-zero",
  "insight-api-zero":  "github:zerocurrencycoin/insight-api-zero",
  "insight-ui-zero":   "github:zerocurrencycoin/insight-ui-zero"
}
```

Supporting repos in the org: `bitcore-build-zero` (build tooling), `bitcoind-rpc`
(RPC client to zerod).

**Lineage.** `str4d/*-zcash` → … → `ProphetAlgorithms/*` (the real upstream, frozen
since May 2021) → `zerocurrencycoin/*`. The two have diverged in both directions,
so a blind merge would regress Zero features; `currency.js` in particular needs a
three-way reconcile. Detail, and what each side has that the other lacks:
[InsightPort.md](InsightPort.md) §3.

### 1.3 Runtime constraints

| Component | Requirement | Notes |
|---|---|---|
| Node | **v8.17.0** (nvm), npm 6.13.4 | last 8.x, EOL 2019-12-31; the only runtime this dependency tree supports |
| systemd | ≥ 237 | v237 traps: §3.1 |
| OS, nginx | validated on Ubuntu 18.04, nginx 1.14 **[18.04]** | other releases: reconfirm every row of §4.6 |
| zerod | any current release with `-insightexplorer` | check with `zero-cli getnetworkinfo` |

**Library pins.**

| Item | Pin | Upgrade target | Notes |
|---|---|---|---|
| bn.js (`bitcore-lib-zero`) | `=2.0.4` | `5.2.3` (upstream side-branch bump) | 2.x→5.x has API breaks — not drop-in; its own test-gated change |
| elliptic | `=3.0.3` | — | ancient; no target set |
| lodash | `=3.10.1` | — | ancient; no target set |
| grunt | `~0.4.2` | — | UI build tool; rebuild declined (Appendix C) |
| bower | `~1.2.8` | — | UI dep fetch; rebuild declined (Appendix C) |
| gulp (`bitcore-lib-zero`) | `^3.8.10` | — | lib build; EOL gulp 3 |
| native addons | `zmq` 2.15.3 — **required**: bitcore's ZMQ subscriber to zerod (`zmqpubhashblock`/`zmqpubrawtx`, 127.0.0.1:28332); links the system `libzmq.so.5`. `bufferutil` 1.2.1, `utf-8-validate` 1.2.2 — **optional** speed-ups for `ws` 1.1.5 (socket.io), which falls back to plain JavaScript without them | rebuild on any Node major | ABI-bound to the runtime; check with `find node_modules -name '*.node' -path '*Release*'` |

**The Node wall.** Node 8.17 bundles OpenSSL 1.0.2. Moving to Node 10 (OpenSSL
1.1.1) is the substantive jump: the native addons (`zmq`, `bufferutil`,
`utf-8-validate`) must be rebuilt against the new ABI, and deprecated `Buffer`
constructors cleaned up; later majors are comparatively smooth. The stale CA bundle
of Node 8 is handled at application level (§7.5), independently of any Node move.
Porting from sibling projects does not help here: they pin the same libraries.

---

## 2. Files and configuration

### 2.1 Layout and ownership

| Item | Path | Owner, mode | After editing |
|---|---|---|---|
| zerod binaries | `~/zero/BIN/{zerod,zero-cli,zero-tx}` — hand-placed, apt never touches them | ubuntu, dir 750, binaries 750 | restart zerod |
| Node runtime | `~/.nvm/versions/node/v8.17.0/bin/node` (§2.2) | ubuntu | — |
| datadir | `~/.zero/` — `zero.conf`, `zerod.pid`, `.lock`, `chainstate/`, `blocks/`, `blocks/index/`, `debug.log` | ubuntu, dir 750, `zero.conf` 640; zerod's own files 600, its subdirs 700 | restart zerod |
| bitcore app | `~/zero/mynode/` — `bitcore-node.json`, `node_modules/`, `bitcore_start.sh`, `bitcore-node.json.spawn.bak` | ubuntu, dir 750, `bitcore-node.json` and `.spawn.bak` 640 (RPC password), `bitcore_start.sh` 750 | restart bitcore |
| units | `/etc/systemd/system/{zerod,bitcore}.service` | root, 644 | `sudo systemctl daemon-reload` |
| nginx vhost | `/etc/nginx/sites-available/default` (enabled by symlink) | root | `sudo nginx -t && sudo systemctl reload nginx` |
| journald | drop-in `/etc/systemd/journald.conf.d/50-insight.conf`; `/etc/systemd/journald.conf` stays stock | root, 644 | `sudo systemctl restart systemd-journald` |
| TLS | `/etc/letsencrypt/live/**` (Certbot) | root, keys 600 | — |

**Modes.** Everything of the explorer under `/home/ubuntu` follows one rule:
directories 750, files 640, scripts and binaries 750. Files zerod creates itself
(600, subdirectories 700) are stricter and stay as they are. The repository checkouts
that describe the host follow the same rule. Check with
`find ~/.zero ~/zero/mynode -maxdepth 1 -perm /o=rwx` (prints nothing when correct).

Both daemons run as `ubuntu` (`User=` in the units), never root: the explorer parses
untrusted network data. They are *system* units in `/etc/systemd/system/` — user units
would stop at logout. A unit is started at boot only if **enabled** (symlinked into
`multi-user.target.wants`); **active** means running now. The two states are
independent. `mynode` is the placeholder name from upstream's
`bitcore-node create mynode`; it has no other meaning.

[`config/`](config/) holds samples of the intended files. Nothing on a host reads
them. All are validated **[18.04]** except `bitcore_start.sh` and
`logrotate-bitcore`, which are *untested*.

**Comparing a host with the repository.** `scripts/insight-config-check.py` reads
[`scripts/insight-config-check.map`](scripts/insight-config-check.map), which lists
every sample and reference copy with its standard host path. It then reads a second
map kept with the host's own records, which adds:
- `name` lines mapping the real host names to the placeholders;
- `file` lines for host paths that differ from the standard;
- `expect` lines for deviations that are known and have a reason.

Each host file is normalized toward the sample's form before the comparison, with
one method per kind of file:

| Kind | Files | Normalized by |
|---|---|---|
| `bytes` | `error/`, `samples/` | nothing: identical or not |
| `lines` | units, `bitcore_start.sh` | dropping `##` lines and blank lines |
| `keyvalue` | `zero.conf`, the journald drop-in | dropping every comment; only `key=value` pairs count |
| `json` | `bitcore-node.json` | parsing; key order, layout and `_comment` do not count |
| `nginx` | the vhost | dropping comments and layout; on the host, only the top-level directives and the server blocks for the sample's names count |

Credentials compare as `<REDACTED>` on both sides. Run it without root and without
writing anything:

```sh
python3 -I scripts/insight-config-check.py scripts/insight-config-check.map host.map
```

Exit 0: every file matches, apart from the known deviations, which are listed.
Exit 1: drift, shown as a diff of the normalized forms. Exit 2: a file is missing.
After an intended change, update the sample first, then the host (*Samples and
reference copies are definitive*, above).

### 2.2 Node runtime

**Why nvm 8.17.0, not the Ubuntu package.** 18.04 ships `nodejs` 8.10.0. 8.17.0 is the
last 8.x release and carries the security releases published after 8.10 (8.11 to
8.17); the reason for the switch was not recorded, and security is the likely one.
Node 8 itself has received no fixes since its end of life on 2019-12-31 — the
remaining exposure is the Node wall of §1.3, not the choice between 8.10 and 8.17.

**[18.04]** (§4.6 P11) The service runs the absolute nvm path; systemd's PATH does not include nvm, and the
system `/usr/bin/node` (v8.10.0 on 18.04) must never be used. In shells, `~/.bashrc` usually
sources nvm *below* its `[ -z "$PS1" ] && return` guard, so non-interactive shells
fall through to the system node. Either load nvm above the guard, or — for any
check that must match the service — use the absolute path: `$NODE --check <file>`.

```sh
# ~/.bashrc, ABOVE the interactive guard
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh" --no-use
nvm use default >/dev/null 2>&1
```

### 2.3 zerod — `zero.conf`

Sample: [`config/zero.conf`](config/zero.conf). `datadir` and `pid` are not in it;
the unit passes them on the command line.

**Required**

| Key | Value | Role |
|---|---|---|
| `experimentalfeatures` | `1` | gate for `insightexplorer` |
| `insightexplorer` | `1` | address, spent and timestamp indexes plus explorer RPCs (do not add separate `addressindex`/`spentindex`/`timestampindex`) |
| `txindex` | `1` | arbitrary tx lookup |
| `server` | `1` | JSON-RPC |
| `rpcallowip` | `127.0.0.1` | accept RPC calls only from loopback; refuses them after the connection, it does not close the port |
| `rpcbind` | `127.0.0.1` | listen on loopback only; without it RPC listens on every interface |
| `rpcport` / `port` | `23811` / `23801` | §1.1 |
| `rpcuser` / `rpcpassword` | secret | must match bitcore-node.json |
| `zmqpubrawtx` / `zmqpubhashblock` | `tcp://127.0.0.1:28332` | bitcore's event feed |

**Suggested**

| Key | Value | Notes |
|---|---|---|
| `rpcworkqueue` | `1024` | default 16 gives "work queue depth exceeded" 500s under API bursts |
| `dbcache` | unset on a 4 GiB host (default 800); `2048` on 8 GiB | MiB, total of three caches; split below |
| `uacomment` | `bitcore` | optional |
| `showmetrics` | `0` | no console screen on servers |
| `disablewallet` | `1` | an explorer needs no wallet. Without it every `getinfo`, which insight's `/status` calls, reserves and returns a key under the wallet lock (two log lines each). insight reads none of the wallet fields |

**dbcache split.** `-dbcache` is one total, in MiB, default `nDefaultDbCache = 800`
(`src/txdb.h`; bounds 4 to 16384). It is a fixed default, not derived from RAM; 800
happens to suit a 4 GiB host. `src/init.cpp` divides it:

| Part | Rule | 800 (default) | 2048 |
|---|---|---|---|
| block index database | `insightexplorer=1`: ¾ of the total (otherwise ⅛) | 600 | 1536 |
| chain state database | of the rest, `min(rest/2, rest/4 + 8)` | 58 | 136 |
| in-memory UTXO set | what remains | 142 | 376 |

zerod logs the split at start (`Cache configuration:` in `debug.log`). The total is
the cache ceiling, not zerod's resident size, which also holds the block index,
mempool and wallet, beside bitcore's own memory. On a 4 GiB host leave it unset: more
cache only adds swapping. On an 8 GiB host 2048 shortens a reindex or initial sync,
mostly through the larger block-index share the explorer indexes need.

**ZMQ.** zerod offers four publishers, each `-zmqpub<topic>=<address>`:

| Option | Publishes | Explorer |
|---|---|---|
| `zmqpubrawtx` | each new mempool or block transaction, raw | **required** |
| `zmqpubhashblock` | the hash of each new tip block | **required** |
| `zmqpubhashtx` | transaction hashes | not used; leave unset |
| `zmqpubrawblock` | whole raw blocks | not used; leave unset |

bitcore refuses to start unless both required options are set and point at the same
address (`bitcoind.js` checks this; one socket carries both topics, Appendix A.1).
They are how new blocks and mempool transactions reach the API and the page's live
updates; without them the explorer would only change on restart. ZMQ has no
authentication, so the address must be loopback: `tcp://127.0.0.1:28332` in
`zero.conf` and the same string in `bitcore-node.json` (§2.4). The two unused
publishers would only add work with no subscriber. Check:
`ss -tnp | grep 28332` shows one established bitcore–zerod pair.

**Never in `zero.conf`:** `reindex=1` (it would rebuild on every start). Run
`zerod -reindex` once, by hand, when first enabling the index flags on an existing
datadir or repairing after a dirty shutdown. Set the index flags before the first
sync; flipping them later forces a full rebuild. Changing `dbcache` alone needs only
a zerod restart.

### 2.4 bitcore — `bitcore-node.json`

Sample: [`config/bitcore-node.json`](config/bitcore-node.json). Connect mode:

```json
"bitcoind": {
  "connect": [{
    "rpchost": "127.0.0.1", "rpcport": 23811,
    "rpcuser": "...", "rpcpassword": "...",
    "zmqpubrawtx": "tcp://127.0.0.1:28332",
    "zmqpubhashblock": "tcp://127.0.0.1:28332"
  }]
}
```

- `rpcport`, `rpcuser`, `rpcpassword` and both ZMQ URLs must match `zero.conf`.
- Never keep a `spawn` block next to `connect`; both would join the node pool.
- Each name in the top-level `services` array is also its key in `servicesConfig`;
  rename both or the service silently loses its config.
- `web.jsonRequestLimit: "200kb"`: the largest standard transaction (100,000 bytes)
  is 200,000 hex characters, so `/tx/send` needs more than the `100kb` default. The
  form-encoded parser in insight-api `lib/index.js` carries the same `200kb` in code
  (§7.1).
- Per-client limits go under `servicesConfig["insight-api-zero"].rateLimiterOptions`
  (`limit`/`interval` for everyone; `whitelist`, `blacklist` with their own
  `…Limit`/`…Interval`). The sample sets **600 per 10 min** (`limit: 600`,
  `interval: 600000`): the same daily ceiling as the code default of 10,800 per 3 h,
  but a burst is capped at 600 instead of 10,800. The limiter counts
  fixed windows per client address (`CF-Connecting-IP`, else `X-Forwarded-For`,
  else the socket), and a listed client without its own limit gets 0, i.e. is
  refused. It refuses with 429 but still receives every request; stopping a client
  that ignores 429 belongs in front of it (§6.2).

---

## 3. Supervision and failure handling

### 3.1 Units

Samples: [`config/zerod.service`](config/zerod.service),
[`config/bitcore.service`](config/bitcore.service).

**zerod.service**
- `Type=forking`, `PIDFile=` — `zerod -daemon` forks and writes the pidfile;
  `-pid`, `-datadir` and `PIDFile=` must agree.
- `ExecStop=zero-cli … stop` — a `systemctl stop` is a graceful RPC stop that
  flushes chainstate.
- `Restart=on-failure`, `RestartSec=15`. A clean exit (e.g. a manual
  `zero-cli stop`) is deliberately not restarted.
- `TimeoutStartSec`/`TimeoutStopSec=300`, `LimitNOFILE=65536`.
- Its log is `~/.zero/debug.log`; the journal only holds launch and exit lines.

**bitcore.service**
- `Type=simple`; stdout and stderr to the journal, `SyslogIdentifier=bitcore`.
- `After=zerod.service network-online.target` — ordering only: start after zerod's
  start job, stop before zerod at shutdown. It does not wait for zerod to be ready
  (§3.2).
- `Restart=always`, `RestartSec=30`; `StartLimitIntervalSec=300`,
  `StartLimitBurst=5` — after 5 starts in 300 s the unit stays `failed`.
- No `Requires=` or `PartOf=zerod.service` (§3.4).
- Absolute node path in `ExecStart` plus `Environment=PATH=…/v8.17.0/bin:…` (§2.2).

systemd 237 traps **[18.04]** (§4.6 P1): `StartLimit*` must sit in `[Unit]` — in
`[Service]` they are silently ignored; `StandardOutput=append:` needs systemd ≥ 240
and is a parse error here. After a systemd upgrade, run `systemd-analyze verify` on
both units.

```sh
systemctl show bitcore -p After -p Requires -p PartOf -p Restart -p RestartUSec \
  -p StartLimitIntervalUSec -p StartLimitBurst
systemctl show zerod -p Restart -p RestartUSec
```

### 3.2 Readiness

zerod's RPC accepts connections early, but until warmup ends every data call returns
error `-28` (`Loading block index…`, `Verifying blocks…`, `Rewinding blocks…`).
`getblockchaininfo` answers during warmup; its `verificationprogress` is the
readiness signal. Warmup takes about a minute on a synced node, hours on an initial
sync or reindex.

bitcore covers the gap in two layers:

1. **In process.** `_retryLoadTip` (`bitcore-node-zero/lib/services/bitcoind.js`)
   retries the tip load every 10 s, 180 attempts (30 min), with a warn line on the
   first failure and then about once a minute, then gives up with one `error` line.
2. **systemd.** After giving up, bitcore exits non-zero (`lib/scaffold/start.js`;
   upstream exited 0) and is restarted after 30 s, up to the start limit.

Together the two layers wait indefinitely: one cycle is about 30.5 min (30 min of
retries plus `RestartSec=30`), longer than the start-limit window
(`StartLimitIntervalSec=300`, `StartLimitBurst=5`), so the limit is never reached and
bitcore never lands in `failed` because zerod is unavailable (tested: with zerod
stopped, bitcore stayed up without a restart and loaded within 3 s of zerod's RPC; an
earlier doubling-delay version ran 13 cycles against a closed RPC port). Once
zerod answers, bitcore picks it up within 10 s. A flat delay keeps that pickup time
short; a growing delay would only add waiting after zerod is back. A dead zerod
therefore surfaces through zerod's own unit and the checks in §3.5, not through
bitcore. Only crashes after startup count towards the limit (row 6). For an initial
sync, follow §5.3.

### 3.3 Failure scenarios

Expected behaviour of the design in §3.1. Each row names what recovers it and what
would notice.

| # | Scenario | What happens | Recovery | Detection |
|---|---|---|---|---|
| 1 | Boot | Both start; bitcore after zerod's start job, usually during warmup; it retries (§3.2) | automatic within bitcore's budget | §4.3 after any reboot |
| 2 | zerod running, bitcore not (stopped, or `failed` after the start limit) | nothing starts bitcore; nginx returns 502 | `sudo systemctl reset-failed bitcore; sudo systemctl start bitcore` | external check (§3.5) |
| 3 | bitcore starts while zerod is stopped, failed or reindexing | bitcore retries every 10 s for 30 min, exits non-zero, restarts after 30 s, and repeats without reaching the start limit (§3.2) | start zerod; bitcore loads within 10 s of zerod's warmup ending | zerod's unit-failure hook, external check (§3.5) |
| 4 | zerod crashes while bitcore runs | systemd restarts zerod after 15 s; bitcore stays up, logs RPC errors, UI shows the zerod-offline banner, API calls fail during the gap | automatic: bitcore resumes by itself (tested) — RPC opens a new connection per request, the ZMQ subscriber reconnects, and RPC errors are logged rather than thrown | health check (§3.5) |
| 5 | zerod stopped or restarted on purpose | as 4; bitcore is not stopped or restarted with it | `systemctl start zerod`; stop bitcore first if a 502 is preferred to the banner | — |
| 6 | bitcore crashes | `Restart=always` relaunches after 30 s; zerod unaffected | automatic; repeated crashes end in `failed` (row 2) | `NRestarts`, unit-failure hook |
| 7 | Either process hangs (alive, not working) | systemd sees it as running and does nothing | §5.4 | health check only |
| 8 | Host, network, nginx, TLS or Cloudflare failure | — | provider console, nginx/certbot | external check only |
| 9 | nginx workers cannot write their temp directories | HTML and small API answers stay 200; large responses (the UI bundles) arrive truncated, so the UI renders blank; `POST /tx/send` above the body buffer gets 500 | `sudo nginx -t` or a reload, after capturing evidence (§6.3) | nginx error log `[crit]`, §6.3 checks; a status-only check misses it |

To recheck row 4: stop zerod, start it again, and check that bitcore's `/sync`
height follows the next block without a bitcore restart.

### 3.4 Why bitcore has no `Requires=`/`PartOf=zerod.service`

| Directive | Effect | Assessment |
|---|---|---|
| `Requires=` | starting bitcore also starts zerod; explicit stop of zerod stops bitcore; if zerod's start job fails, bitcore's start is cancelled as a dependency failure | Harmful. `Restart=` does not retry a dependency failure, so bitcore stays down even after zerod recovers on its own. It also undoes a deliberate zerod stop whenever bitcore restarts. |
| `PartOf=` | a stop or restart of zerod is applied to bitcore too. systemd performs an automatic restart after a crash as a restart job, which also propagates (systemd ≥ 254 offers `RestartMode=direct` to suppress this) — *untested on 237* | Not needed: bitcore resumes by itself (row 4). It would only add a bitcore restart during zerod's warmup, which relies on §3.2, and a 502 where the banner would do. |
| `After=` alone | ordering at start and shutdown | Keeps bitcore independent: it survives a zerod outage, shows the offline banner instead of a 502, and resumes when zerod returns (row 4). |

Design: `After=` only. Never add `Requires=`. Hangs need the health check (§3.5).

### 3.5 Monitoring and alerting

Error lines in the journal reach nobody unless something forwards them. There are
three layers, each catching what the others cannot:

1. **External checks (off host).** A hosted uptime service, from more than one
   location. It is the only layer that sees rows 2, 8 and 9 — host, network, nginx,
   TLS, Cloudflare. It needs no host change. One monitor per line, each hostname:

   | Monitor | Expect | Catches |
   |---|---|---|
   | `GET /insight-api-zero/sync`, every 1–5 min | 200 and keyword `"status":"finished"` | bitcore down or stuck, 502, TLS, DNS, Cloudflare |
   | `GET /insight/js/vendors.min.js`, every 15–30 min | 200 and a keyword from the file's **last** bytes | truncated responses (§6.3 row 9). A Cloudflare-cached copy can hide it: add a cache-busting query string if the service allows one |
   | TCP to the P2P port (23801), origin address, every 5–15 min | open | zerod's network side, the seed |
   | TCP to 3001, 80, 443 and SSH on the origin address, IPv4 **and** IPv6, daily | closed or timed out (inverted check) | an opened firewall, a direct path around Cloudflare |
   | TLS certificate expiry, both hostnames | more than 14 days | a failed renewal |
   | Heartbeat URL pinged by the health timer (layer 2), every 5 min | a ping within the period | the host, the timer and everything layer 2 checks |

   **Notification.** Email plus a second channel that wakes someone (phone push or a
   chat app), so one dead inbox does not hide an outage. Alert after two failed
   checks, and again on recovery, so the length of an outage is recorded. Silence
   monitors only for a planned window, with an end time. Keep the monitor list as
   text under version control next to `config/`, with the account in the off-host
   vault, so the set can be recreated on another service.
2. **Health timer (on host).** A systemd timer runs a oneshot script every 2–5 min.
   The script checks:
   - both units are active;
   - bitcore's `/sync` height is within 2 blocks of `zero-cli getblockcount`;
   - zerod's newest block is less than about 30 min old (target spacing is 2.5 min).

   On success it pings a dead-man's-switch URL (healthchecks.io or self-hosted).
   Missed pings alert, which also covers the timer itself and the whole host. On
   failure it pings the failure URL with the reason. Optionally it restarts bitcore
   when bitcore is stale but zerod is current (rows 4 and 7). It never restarts zerod
   automatically.
3. **Unit-failure hook.** Add `OnFailure=notify@%n.service` to both units. The
   template oneshot sends the unit name, `systemctl status` and the last 50 journal
   lines. It fires when a unit lands in `failed`: the start limit is hit (row 6), or
   zerod exits non-zero and does not come back.

**Transport.** Ubuntu ships no mail transport. There are two ways to send:
- **HTTP (preferred):** `curl` the dead-man service's failure endpoint; the service
  sends the email. One secret URL, no mail stack.
- **SMTP:** `msmtp` + `msmtp-mta` gives a sendmail-compatible relay through an
  existing SMTP account, with no daemon. This also enables `mail` (bsd-mailx),
  `logwatch` and cron `MAILTO`.

Don't run postfix or exim just for alerts.

**Other tools.**
- `monit` does process checks, HTTP checks and email itself, overlapping layers 2–3.
- `logwatch` sends a daily digest (needs the SMTP transport).
- `atop` keeps a resource history for post-mortems.
- systemd `WatchdogSec=` is not usable: it needs `sd_notify` support in the daemon.

**Placement.** Keep the alerting outside the bitcore and zerod code. The
applications only need to log, and to exit with a truthful status; the scripts and
units belong under version control next to [`config/`](config/).

---

## 4. Operations

### 4.1 Installing from scratch

1. **Node:** nvm, `nvm install 8.17.0`, `nvm alias default 8.17.0` (npm 6.13.4).
   Shell setup in §2.2.
2. **zerod:** place the binaries in `~/zero/BIN` per Zero's own docs. Write
   `~/.zero/zero.conf` from §2.3, mode 640.
3. **bitcore app:** `bitcore-node create mynode`, then install the four packages into
   `~/zero/mynode/node_modules/` (`bitcore-lib-zero`, `bitcore-node-zero`,
   `insight-api-zero`, `insight-ui-zero`). Packages and pins: §1.2.
4. **UI build:** `insight-ui-zero` ships as source. bower 1.2.8 and grunt 0.4.2 must
   run inside it before the UI renders (Appendix C).
5. **bitcore-node.json:** copy the sample, fill in the RPC credentials (§2.4), mode
   640. Keep a spawn variant as `bitcore-node.json.spawn.bak` (§5.6), also 640.
6. **Units and system config:** copy the units, then `sudo systemctl daemon-reload`.
   Enable and start zerod first: `sudo systemctl enable --now zerod`. On a new
   datadir, wait out the initial sync (§5.3), then
   `sudo systemctl enable --now bitcore`. Install the journald drop-in (§5.5), the nginx
   vhost (§6) and monitoring (§3.5).
7. **Verify:** §4.3.

### 4.2 Control

```sh
sudo systemctl restart bitcore        # bitcore only; zerod and the chain stay up
sudo systemctl restart zerod          # zerod only; bitcore stays up (§3.3 row 4)
sudo systemctl stop bitcore && sudo systemctl stop zerod     # full stop
sudo systemctl start zerod && sudo systemctl start bitcore   # full start
journalctl -u bitcore -f              # bitcore log; zerod's is ~/.zero/debug.log
```

| Stopping zerod | Use |
|---|---|
| Under systemd | `sudo systemctl stop zerod` — graceful via `ExecStop` |
| Off systemd (hand-launched) | `zero-cli stop` |
| Not responding to a graceful stop | `kill` (SIGTERM, still graceful); SIGKILL only as a last resort |

SIGKILL skips zerod's flush; the next start has to replay or reindex, which can take
hours. To test crash handling:
- **bitcore:** `sudo systemctl kill -s SIGKILL bitcore` — it should come back after 30 s.
- **zerod:** SIGTERM is a clean exit and is not restarted, and SIGKILL risks the
  above. To test how bitcore handles losing zerod, use `systemctl stop zerod`
  (rows 4–5).

### 4.3 Health check

Run after a reboot, deploy, upgrade or any unit change.

```sh
systemctl is-active zerod bitcore; systemctl --failed
pgrep -x zerod | wc -l                       # 1 — no second zerod
ps -o pid,ppid,cmd -C zerod                  # PPID 1 (systemd)
grep -c '"connect"' ~/zero/mynode/bitcore-node.json   # 1 — connect mode
zero-cli getblockcount
curl -s http://127.0.0.1:3001/insight-api-zero/sync; echo   # status finished, same height
systemctl show bitcore -p NRestarts          # stable between checks
```

### 4.4 Hand launch (diagnostics only)

```sh
/home/ubuntu/zero/BIN/zerod -daemon -conf=/home/ubuntu/.zero/zero.conf \
    -datadir=/home/ubuntu/.zero -pid=/home/ubuntu/.zero/zerod.pid
until zero-cli getbestblockhash >/dev/null 2>&1; do sleep 5; done    # wait out -28
cd ~/zero/mynode && ./bitcore_start.sh
```

`start.out` is the only log on this path. The sample
[`config/bitcore_start.sh`](config/bitcore_start.sh) keeps it: if a non-empty
`start.out` exists it is renamed `start_<YYYYMMDD-HHMMSS>.out`, then
`bitcore-node start` runs in the background with stdout and stderr in a fresh
`start.out`. Call it without a redirect: an outer `> start.out` would truncate the
old log before the script could keep it. The original one-line script
(`bitcore-node start` only) runs in the foreground and needs the redirect and the
move done by hand:
`[ -s start.out ] && mv start.out start_$(date +%Y%m%d-%H%M%S).out; ./bitcore_start.sh > start.out 2>&1 &`.
Normal operation does not use this path: `bitcore.service` starts bitcore at boot
and after a failure (§3.1). bitcore rewrites its argv to `bitcore`, so `pgrep -f bitcore-node`
finds nothing. Use `systemctl show -p MainPID --value bitcore`, or the parent of a
spawned zerod.

### 4.5 Package updates and live patches

`~/zero/mynode/node_modules` carries hand patches that are not in the upstream
packages; any tree-changing npm command drops them, and `npm ci` deletes the
directory first. The changed files are listed in the manifest (§7.1), with
reference copies in [`error/`](error/). Keep a short lock note next to
`package.json` that gives the reasons only; the list of live changes belongs in the
host's own records. Live files can also be newer than the commits npm installed
(fixes copied in from upstream `master`); compare against both before an update.

| Guard | Where | Stops | Bypass |
|---|---|---|---|
| `preinstall` script | `~/zero/mynode/package.json` | `npm install` from any shell | `ALLOW_NPM_INSTALL=1` |
| `npm()` wrapper | `~/.bashrc`, armed by `.npm-locked` | tree-changing subcommands, interactive bash only | `command npm …` |
| snapshot | `~/zero/mynode/OLD/node_modules.<date>.tgz` | — (recovery) | — |

A non-interactive `npm ci` passes both guards; recover from the snapshot.

**Patching a live file:** back up the file, edit it, `$NODE --check` it, copy the
result to [`error/`](error/), record it with the host's live changes, then take a fresh
snapshot. Restart bitcore to load the change.

**Updating packages** touches only bitcore, never zerod or the datadir:

```sh
cd ~/zero/mynode
cp bitcore-node.json bitcore-node.json.$(date +%Y%m%d-%H%M%S)
sudo systemctl stop bitcore
tar -czf OLD/node_modules.$(date +%Y%m%d).tgz node_modules package.json package-lock.json bitcore-node.json
# update the packages to the target commits:
ALLOW_NPM_INSTALL=1 command npm install
# re-apply every patch in the §7.1 manifest; rebuild the UI if its bundle changed (Appendix C)
sudo systemctl start bitcore
```

Then run §4.3 and the fix-specific checks in §7.10. If anything fails,
restore the snapshot. Keep the previous install until the update has run clean for
a while.

### 4.6 Platform upgrades

- **OS, nginx, systemd (apt):** `~/zero/BIN` and the nvm Node are unaffected.
  A systemd upgrade can change directive semantics (§3.1 traps); run
  `systemd-analyze verify` on both units afterwards.
- **Node and npm tree:** Node 8 → 10 is a wall (native rebuilds of `zmq`,
  `bufferutil`, `utf-8-validate`). Treat each dependency bump as its own test-gated change
  (§1.3).

**Platform-dependent statements.** Validated on the baseline (top of this file).
On another release — Ubuntu 24.04 is the planned one — rerun each check; the last
column is what is *expected* to differ, not tested.

| # | Statement | § | Validated on 18.04 by | Recheck | Expected on 24.04 (systemd 255, nginx 1.24, OpenSSL 3.0, Python 3.12) |
|---|---|---|---|---|---|
| P1 | `StartLimit*` only in `[Unit]`; `StandardOutput=append:` is a parse error | 3.1 | unit load, `systemctl show` | `systemd-analyze verify` both units | `append:` works (≥ 240); `[Unit]` placement still right |
| P2 | `PartOf=` restart propagation; `RestartMode=direct` absent | 3.4 | reading of v237 behaviour, *untested* | stop/restart zerod with bitcore running | `RestartMode=direct` available (≥ 254); §3.4 conclusion unchanged |
| P3 | Failure rows 1–6: retry, `Restart=always`, start limit, resume after zerod crash | 3.2, 3.3 | tests T3 A/B, reboot of 20 Oct (row 1 failed, then fixed) | acceptance tier (§4.8): restarts, zerod stop/start, reboot | same semantics; must be retested, not assumed |
| P4 | journald defaults and drop-in effect | 5.5 | `systemd-analyze cat-config`, journal sizes | the same, plus the suppression message format that the smoke test greps | defaults similar; message text may differ |
| P5 | nginx temp paths compiled in, default user `nobody`, root runs re-own them | 6.3 | incident and `nginx -V`, live repair | `nginx -V`; checks 1–3 of §6.3; the non-root scratch test | same Debian layout; check the default user in `nginx -V` |
| P6 | handshake failures logged at `crit`, session-cache `alert` | 6.3 | error log | count the levels for a day | mostly `info` (changelog; *untested*) |
| P7 | `client_body_buffer_size` 16 kB, proxy buffer defaults, `proxy_read_timeout 60s` | 6, 6.3 | defaults of 1.14 | a `tx/send` near 200 kB, a slow download of the bundle | defaults unchanged (*untested*) |
| P8 | regex location with lookahead (path allowlist), `if` on `$http_user_agent` inside `location /` | 6 | the path and UA test lists | the same lists | PCRE2 since 1.21: lookahead still supported (*untested*) |
| P9 | TLS: `options-ssl-nginx.conf`, served certificate = file on disk, Cloudflare Full (strict) | 6.1 | smoke test | the same; a handshake from Cloudflare | OpenSSL 3.0 refuses some legacy ciphers; Origin CA replaces certbot (§6.1) |
| P10 | certbot snap, webroot, `certbot reconfigure`, deploy hook; the snap rewrites `version`/`ari_retry_after` | 6.1 | `certbot renew --dry-run`, renewal files | the same, if Let's Encrypt is kept | same snap; not needed with Origin CA |
| P11 | Node 8.17 from nvm runs the tree; the native addons load | 1.3, 2.2 | production | `node -e "require('zmq');require('bufferutil');require('utf-8-validate')"` in the tree; `ldd` on each `.node` | the 18.04-built tree is expected to load: `zmq.node` needs only `libzmq.so.5` (install `libzmq5`; same soname on 24.04) besides libc/libstdc++ (*untested*). **Rebuilding is the problem:** node-gyp 5.0.5 takes Python ≤ 3.7, 24.04 ships 3.12, which needs node-gyp ≥ 10, which needs Node ≥ 16. Options below the table |
| P12 | the zerod binary built on 18.04 | 2.3 | production | `ldd zerod`; start, sync, `getnetworkinfo` | dynamic only on libstdc++: expected to run (*untested*); a 24.04 build is the clean path |
| P13 | the check scripts: GNU `date -d`, gawk, `curl --resolve --limit-rate`, `ss`, `stat -c` | 4.8, 6.3 | production | run them | 24.04 installs mawk by default: commands here avoid gawk-only features, scripts must too |
| P14 | mail transport (`msmtp`), health timer, `OnFailure=` hook | 3.5 | *untested* | install and fire a test alert | — |
| P15 | firewall (ufw) and SSH port change | — (internal plan) | not applied | the plan's own phases | ufw on the nftables backend; SSH by socket activation (`ssh.socket`): a port change needs the socket, not only `sshd_config` |

**Native addons on a newer release (P11).** In order of preference:
1. *Copy, do not rebuild.* Move the 18.04-built tree (the `node_modules` snapshot)
   with Node 8.17, install `libzmq5`, run the P11 check. Nothing compiles.
2. *Rebuild with an older Python.* Provide Python 3.7–3.11 next to the system's
   3.12 (pyenv or uv build) and point npm at it: `npm_config_python=/path/python3.x
   npm rebuild zmq bufferutil utf-8-validate`. node-gyp 5.0.5 lists 3.5–3.7; 3.8–3.11
   are *untested* with it (gyp of that age uses modules removed in 3.12).
3. *Rebuild in an 18.04 container* (Node 8.17, Python 2.7 or 3.6, `libzmq3-dev`) and
   copy `build/Release/*.node` out: the exact toolchain of the validated tree.
4. *Move the runtime* (Node ≥ 16, node-gyp ≥ 10, Python 3.12): the Node wall of §1.3,
   pulling newer `zmq`/`zeromq` and the other pins from upstream or sibling projects;
   a test-gated project of its own, not a platform step.

Sequence:
1. Note the height.
2. Snapshot the configs and units.
3. Stop bitcore, then zerod.
4. Upgrade.
5. Verify the units.
6. Start zerod, wait for RPC, start bitcore.
7. Run §4.3.

### 4.7 Static UI deploys and caches

This applies to **static assets only** — `custom.css`, the `views/*.html` templates,
images — served by `express.static`, which reads from disk per request and holds no
content cache. A `bitcore` restart has **no** effect on what a client sees for these;
the gate is the caches in front. (Backend `.js` changes are the opposite case:
`express.static` does not apply, the file is loaded into the running Node process at
startup, so a `bitcore` restart — `systemctl restart bitcore.service` if running under
systemd — **is** required for the change to take effect, and no cache-flush is
involved.)

For a static asset, if the browser or edge still shows old content after the on-disk
file has changed, flush each caching layer the request passes through, front to back,
then hard-reload the browser.

- **Reverse proxy (nginx).** Only if a `proxy_cache` is configured (the sample vhost
  in [`config/nginx-default`](config/nginx-default) configures none, so nothing to
  flush there). If one is added later, purge its cache zone or `systemctl reload
  nginx` per that config.
- **CDN / edge.** If the site is fronted by a CDN (e.g. Cloudflare, or another
  provider), the edge caches static assets and may apply its own TTL regardless of the
  origin `Cache-Control`. **Purge the CDN edge cache after every static deploy** —
  via the provider's dashboard or API — or the edge serves the stale asset until its
  TTL expires. This is the layer that most often masks a deploy.
- **Browser.** Force a cache-bypassing reload of the page so the browser re-fetches
  the asset instead of serving its own cached copy. In Chrome: **Ctrl+Shift+R** on
  Windows and Linux, **Cmd+Shift+R** on macOS. (DevTools open →
  right-click reload → "Empty Cache and Hard Reload" is the exhaustive variant.)

---

### 4.8 From smoke test to acceptance test

A smoke test is a read-only script that checks what a host runs against this
document: units, heights, public paths, limits, live patches, logs, certificates,
modes. Each check should name the section it verifies. To make it an acceptance test
that proves a new host repeats the old one:

1. **Parameters out of the script.** Hostnames, origin address, ports, expected
   limits and throttle entries go into a small config file; the script holds no host
   facts.
2. **Three tiers from one check list.**
   - *Health* (every 2–5 min, §3.5 layer 2): cheap, read-only, alerting.
   - *Smoke* (after any change): all read-only checks, including a slow large
     download and the nginx temp directories (§6.3), and drift of every managed file
     against its recorded copy.
   - *Acceptance* (once per new host, and after platform upgrades): smoke plus the
     tests that change state — bitcore restart and zerod stop/start (§3.3 rows 4–6),
     a reboot (row 1), `certbot renew --dry-run`, a `tx/send` with a known-invalid
     transaction (expect 400, not 500), robots/UA/path rules, and the external
     checks of §3.5 run from outside.
3. **Machine-readable result.** One line per check and a non-zero exit, so the
   health timer and a CI job can use it unchanged.
4. **Every automation checked by its outcome.** systemd `Restart=` (`NRestarts`,
   the start limit), the certbot timer (served certificate = file on disk, days
   left, last run `Result=success`), logrotate and journald (log sizes, no
   suppression), package timers (what they are allowed to change). An automation
   that nobody checks fails silently.
5. **Recorded baseline.** Capture every managed file and the host state (versions,
   enabled units, binary checksums, firewall state) before and after acceptance;
   the drift check compares against it from then on.

**Failure-scenario tests** (acceptance tier; rows of §3.3). Each changes state:
run in a quiet hour, with console access.

```sh
CLI="$HOME/zero/BIN/zero-cli -datadir=$HOME/.zero"
# row 4: zerod restarts while bitcore runs; bitcore must resume without a restart
sudo systemctl stop zerod; sleep 20; systemctl is-active bitcore      # active
sudo systemctl start zerod
until $CLI getbestblockhash >/dev/null 2>&1; do sleep 10; done
# after the next block (~2.5 min) both heights must match:
$CLI getblockcount; curl -s http://127.0.0.1:3001/insight-api-zero/sync; echo
# row 3: bitcore starts while zerod is down; it must wait (§3.2), not exit
sudo systemctl stop zerod; sudo systemctl restart bitcore
sleep 75; systemctl show bitcore -p NRestarts -p ActiveState         # 0, active
sudo systemctl start zerod; journalctl -u bitcore -f                  # ready within ~10 s of zerod's RPC
# row 6: bitcore crashes; systemd restarts it after 30 s
sudo systemctl kill -s SIGKILL bitcore; sleep 40
systemctl is-active bitcore; systemctl show bitcore -p NRestarts
```

If bitcore ends in `failed`: `sudo systemctl reset-failed bitcore && sudo systemctl start bitcore`.
A test of the exit status alone, without touching zerod: run a throwaway bitcore
against a closed RPC port (`config/exit1test/`) and expect exit 1:
`cd ~/zero/mynode && timeout 60 $NODE ./node_modules/bitcore-node-zero/bin/bitcore-node start -c <insight>/config/exit1test; echo $?`.

### 4.9 zerod upgrades

zerod's block index, chain state and wallet formats decide whether an upgrade needs
a reindex; the release notes say so. Without one, the upgrade is a binary swap:

```sh
cp -p ~/zero/BIN/zerod ~/zero/BIN/zerod.prev; cp -p ~/zero/BIN/zero-cli ~/zero/BIN/zero-cli.prev
sudo systemctl stop bitcore; sudo systemctl stop zerod
# install the new zerod and zero-cli into ~/zero/BIN (release archive or own build)
sudo systemctl start zerod      # then the checks below, then:
sudo systemctl start bitcore
```

**Index flags and reindex.** `-insightexplorer` adds the address, address-unspent,
spent, timestamp and block-hash indexes to `blocks/index/`, written as blocks
connect; `txindex` is on by default in Zero. The enabled flags are persisted in the
same database, so turning an index flag on or off on an existing datadir needs one
`zerod -reindex` by hand: a full rebuild, hours of explorer outage. Changing
`dbcache`, or upgrading without a format change, needs only a restart.

**RPCs bitcore depends on** (`bitcore-node-zero/lib/services/bitcoind.js`,
`insight-api-zero/lib/`): `getblock`, `getbestblockhash`, `getblockhash`,
`getblockheader`, `getblockhashes`, `getblockchaininfo`, `getinfo`,
`getrawtransaction`, `sendrawtransaction`, `getspentinfo`, the address index
(`getaddressbalance`, `getaddresstxids`, `getaddressutxos`, `getaddressmempool`),
`estimatefee`, and the Zero additions `getsupply`, `zeronodestats`,
`getsaplingblocks`, `getsaplingwitness`. bitcore matches error codes, not message
text, so changed wording in a release is harmless; a renamed or removed RPC is not.
After an upgrade, before starting bitcore:

```sh
CLI="$HOME/zero/BIN/zero-cli -datadir=$HOME/.zero"
$CLI getblockchaininfo | grep -E '"blocks"|verificationprogress'
$CLI getaddresstxids '{"addresses":["<a t-address with history>"]}' | head -3   # the index answers
$CLI getsupply | head -3; $CLI zeronodestats | head -3
```

Then start bitcore and run the smoke test; `ss -tnp | grep 28332` shows bitcore's
ZMQ subscription (ZMQ is the only push path; `-blocknotify` is not used). Rollback:
stop both, restore the `.prev` binaries, start zerod, then bitcore.

### 4.10 RPC credentials

`rpcuser`/`rpcpassword` in `zero.conf` and in `bitcore-node.json` must match. Never
use the sample values that upstream code and docs publish (`error/bitcoind.js`
shows them). To change them: back up both files, set new random values in both
(`openssl rand -hex 24`), restart zerod, then bitcore, then run the smoke test. RPC
stays bound to 127.0.0.1 (§1.1), so the values protect against local processes.

## 5. Recovery

### 5.1 Reviewing a crash

```sh
journalctl -u bitcore -b --no-pager | tail -n 80
systemctl show bitcore -p NRestarts -p Result -p ExecMainStatus
tail -n 200 ~/.zero/debug.log                # zerod
```

Match the signature against §7.2.

### 5.2 Lock files

zerod's locks (`.lock`, `chainstate/LOCK`, `blocks/index/LOCK`) are advisory fd-locks
held by the kernel for the running process — not state inside the files.
`zerod.pid` is plain text, not a lock.

| Situation | Action |
|---|---|
| Process died | The kernel released the locks; just start it |
| Process alive but wedged | Locks are correctly held; stop it (§5.4) |
| "Cannot obtain a lock" | Another zerod is alive: `sudo lsof ~/.zero/.lock`, stop that one gracefully, then start |
| No holder in `lsof`, datadir still refuses | Dirty shutdown: start with `zerod -reindex` |

Never `rm` a lock: it does not release a live holder, and it removes the guard
against a second writer.

### 5.3 Long warmup and initial sync

An initial sync or reindex takes hours; bitcore would cycle through its retries and
restarts the whole time (§3.2). Keep bitcore out of it:

```sh
sudo systemctl stop bitcore
watch -n30 'zero-cli getblockchaininfo | grep -E "\"blocks\"|verificationprogress"'
until zero-cli getbestblockhash >/dev/null 2>&1; do sleep 30; done
sudo systemctl reset-failed bitcore; sudo systemctl start bitcore
```

### 5.4 Hangs

A hung process has not exited, so systemd does nothing (§3.3 row 7).
`TimeoutStartSec`/`TimeoutStopSec` only bound the transitions.

- **bitcore stale, zerod current** (the API lags `getblockcount`, or does not answer):
  `sudo systemctl restart bitcore`.
- **zerod stalled** (height not advancing while `getpeerinfo` shows peers, or RPC not
  answering): `sudo systemctl stop zerod` — graceful, SIGKILL by systemd after
  300 s. Then `sudo systemctl start zerod`. bitcore should resume by itself
  (row 4); if it doesn't, restart it.

### 5.5 Disk and logs

The journal is the only bitcore log. It is persistent (`/var/log/journal/`). The
caps are a drop-in, so a package upgrade of `journald.conf` never undoes them:
[`config/journald.conf`](config/journald.conf), installed as
`/etc/systemd/journald.conf.d/50-insight.conf`.

| Key | systemd 237 default **[18.04]** (§4.6 P4) | Example: 126 GB root, 400 MB `/run` | Drop-in |
|---|---|---|---|
| `SystemMaxUse` | 10 % of the filesystem, at most 4G | 4G | `2G` |
| `SystemKeepFree` | 15 % of the filesystem, at most 4G | 4G | `2G` |
| `SystemMaxFileSize` | ⅛ of `SystemMaxUse`, at most 128M | 128M | unset: 128M |
| `MaxRetentionSec` | 0, off | off | `30day` |
| `RuntimeMaxUse` | 10 % of `/run`, at most 4G | about 40M | `100M` |

journald honours whichever of `SystemMaxUse` and `SystemKeepFree` leaves more room on
disk. `SystemMaxFileSize` sets the rotation step: retention and size limits delete
whole archived files, so a file holds back its oldest entries until all of it is past
the limit. At 40 MB a day, 128M files leave about three days of slack on the 30-day
limit; 100M files would change it by hours. `RuntimeMaxUse` only
applies while the journal is in `/run`, before `/var/log/journal` is writable.

At tens of MB a day the 30-day limit acts first and the 2G cap is headroom for an
outage, when bitcore's error stacks multiply the volume (§7.12). Raise `SystemMaxUse` before shortening the
retention if a burst ever reaches the cap.

```sh
df -h /; journalctl --disk-usage
du -xh /home/ubuntu /var/log 2>/dev/null | sort -rh | head -20
```

nginx and atop logs rotate on their own. zerod's own log is managed with zerod (see
its documentation).

**Reclaiming space.** Each step is idempotent and touches no service, datadir,
binary or `node_modules`.

```sh
sudo journalctl --vacuum-size=2G; sudo journalctl --vacuum-time=30day    # one-off, to the drop-in's caps
: > ~/zero/mynode/start.out; rm -f ~/zero/mynode/start_*.out             # hand-launch log (§4.4); truncate, don't rm
snap list --all | awk '/disabled/{print $1, $3}' | \
  while read n r; do sudo snap remove "$n" --revision="$r"; done      # retained old revisions only
sudo snap set system refresh.retain=2
sudo apt-get clean; sudo apt-get autoremove --purge                       # also old kernels
rm -rf ~/.npm/_cacache ~/.cache/*                                         # as the app user, no sudo
```

A previous OS install can leave a second machine-id directory under
`/var/log/journal/` that journald neither writes nor counts; remove only a directory
whose name differs from `cat /etc/machine-id`.

A full disk can stop zerod mid-write. Free space, start zerod, and if it will not
start clean, use `-reindex`. (This section replaces the earlier
[Cleanup.md](Cleanup.md).)

### 5.6 Rollback to spawn mode

In spawn mode bitcore launches and owns zerod as a child — the legacy setup. It is
hazardous:
- A bitcore crash orphans its zerod.
- The next bitcore start launches a second zerod against the same datadir.
- That collides on the lock and spirals into EMFILE (§7.7).

Use it only as a last-resort rollback. `bitcore-node.json.spawn.bak` is the anchor.

```sh
sudo systemctl disable --now bitcore zerod
zero-cli stop 2>/dev/null; sleep 5
cd ~/zero/mynode && cp -p bitcore-node.json.spawn.bak bitcore-node.json
./bitcore_start.sh                                 # §4.4; the one-line variant needs the redirect
```

The datadir is not modified. `enable --now` on both units reverses it (§4.1 step 6).

---

## 6. nginx

The sample vhost [`config/nginx-default`](config/nginx-default) is what we run, not
a requirement. Any proxy to `127.0.0.1:3001` that keeps the `/insight` and
`/insight-api-zero/` paths works.

- The vhost file is `sites-available/default`, enabled by its symlink in
  `sites-enabled/` (the stock `nginx.conf` includes that directory; `conf.d/` stays
  empty). The sample shows only the explorer's two server blocks; a host may serve
  other names from the same file.
- TLS: §6.1. Both server blocks answer ACME HTTP-01 from the webroot before any
  redirect or proxy rule, so renewal never depends on bitcore.
- Port 80 redirects to HTTPS only when the browser really used HTTP. In Cloudflare's
  *Flexible* mode the edge reaches the origin over HTTP whatever the browser used, so
  an unconditional redirect would loop. The `CF-Visitor` header carries the browser's
  scheme. In *Full (strict)* mode (§6.1) the rule is harmless.
- Log format `insight_cf` is `combined` plus `$http_cf_connecting_ip`:
  `$remote_addr` is the Cloudflare edge, and bitcore logs only failed requests, so
  this access log is the one record of who asked for what.
- `/` returns 301 to `/insight`. Only the explorer's paths go by `proxy_pass` to
  `127.0.0.1:3001/`: `/insight`, `/insight/…`, `/insight-api-zero/…` and
  `/socket.io/`. nginx answers everything else with 404 itself (scanner probes for
  `.php`, `.env`, `.git`, `wp-*`), so they cost bitcore nothing.
- Crawlers that ignore robots.txt get 403 by user agent inside the proxied location;
  `/robots.txt` stays readable to them. Check:
  `curl -s -o /dev/null -w '%{http_code}' -A meta-externalagent https://insight.example.com/insight/`
  → 403, and `/wp-login.php` → nginx's own `404 Not Found` page.
- **[18.04]** (§4.6 P7, P8) No proxy timeout, buffering or body-size overrides. The default
  `proxy_read_timeout 60s` suits short JSON; raise it only if long address-history
  calls hit it.

```sh
sudo nginx -t && sudo systemctl reload nginx
curl -sI https://insight.example.com/insight/ | head -1
```

### 6.1 Origin certificates

Cloudflare proxies every web name in **Full (strict)** mode: the edge accepts only an
origin certificate that is valid and covers the requested name, and answers 526
otherwise. An expired certificate, or a renewed one nginx has not loaded, takes the
site down for visitors while the origin itself looks healthy.

**New deployments: Cloudflare Origin CA.** One certificate from the Cloudflare
dashboard (SSL/TLS → Origin Server) covering every name the origin serves, valid up
to 15 years. Install the
certificate and key as root, key mode 600, name them in the vhosts, and
`nginx -t && systemctl reload nginx`. There is no renewal, no ACME challenge, no
certbot and no reload hook. The certificate is trusted only by Cloudflare's edge,
which is the design: the origin serves Cloudflare and nobody else (the host
firewall allows 80/443 from Cloudflare's ranges only). Pair it with Authenticated
Origin Pulls so the origin also accepts only Cloudflare's client certificate. A name
switched to DNS-only (grey cloud) would then fail in browsers; keep every web name
proxied.

**Where Let's Encrypt is used: one method, webroot** **[18.04]** (certbot 5.11 snap; §4.6 P10).
- Every certificate uses `--webroot -w /var/www/certbot-webroot`. Every server block,
  port 80 and 443, serves the challenge directory before any redirect or proxy:
  `location /.well-known/acme-challenge/ { root /var/www/certbot-webroot; }`
  (in the sample). Let's Encrypt fetches
  `http://<name>/.well-known/acme-challenge/<token>` through Cloudflare, follows a
  redirect to https, and arrives from a Cloudflare edge, so the Cloudflare-only
  firewall does not block it.
- Every certificate carries `--deploy-hook "systemctl reload nginx"`: nginx loads the
  renewed certificate as soon as it is written. Set it with `certbot reconfigure`
  (certbot 2.3 and later); on an older certbot, an executable script running
  `systemctl reload nginx` in `/etc/letsencrypt/renewal-hooks/deploy/` does the same
  for every certificate. Without a hook nginx keeps the old certificate until the
  next reload, and the edge answers 526 once it expires.
- No nginx installer (`--installer null`): certbot never edits the vhosts.
- A Cloudflare Redirect Rule on a name intercepts the challenge at the edge; keep
  such rules off the certificate's names, or redirect at the origin instead.
- Changes go through `certbot reconfigure`, which test-renews before it saves; the
  files in `/etc/letsencrypt/renewal/` are certbot's and are not edited by hand.
- Let's Encrypt sends no expiry mail (since 2025). The check is the served
  certificate against the file and its days left, for every name:

```sh
sudo certbot certificates
sudo certbot renew --dry-run
n=insight.example.com
echo | openssl s_client -connect 127.0.0.1:443 -servername $n 2>/dev/null | openssl x509 -noout -enddate
sudo openssl x509 -noout -enddate -in /etc/letsencrypt/live/$n/cert.pem      # must match
```

### 6.2 Request limits in front of bitcore

bitcore's limiter (§2.4) answers 429 but receives every request first. A client that
ignores 429, such as an address sweep at hundreds of requests a second, keeps nginx
and Node busy at full rate. Two layers stop such a client earlier.

**Cloudflare rate-limiting rule (edge).** Free plan, per zone: one rule; the match
can only test the URI path (and Verified Bot); counting per client IP; period 10 s;
mitigation 10 s; action Block, answered with Cloudflare's default 429 (a custom
response needs Pro). Each zone that carries an explorer name needs its own rule:

| Field | Value |
|---|---|
| Where | dashboard → the zone → Security → Security rules → Create rule → Rate limiting rules |
| Name | `insight API per-IP burst` |
| If incoming requests match | URI Path *starts with* `/insight-api-zero/` (or *contains*, if the operator list offers no *starts with*; both match `//addr` variants) |
| With the same characteristics | IP |
| When rate exceeds | 50 requests per 10 seconds |
| Then take action | Block, for 10 seconds |

The path occurs only on the explorer names, so a path-only match does not touch the
other hosts of the zone. 50 in 10 s is five a second sustained: a page load issues
a handful of API calls and stays far below; an address sweep runs at tens to
hundreds a second.
Blocked requests never reach the origin. Counters are kept per Cloudflare location,
which is the same thing for a single client. Results: the zone's Security events.

**nginx `limit_req` (origin).** A shared-memory counter per key, checked before
`proxy_pass`: a refused request costs nginx a lookup and no Node work. It smooths as a
leaky bucket (rate plus burst) rather than bitcore's fixed window.

The key has to be the real visitor. Behind Cloudflare the visitor is in the request
header `CF-Connecting-IP`, but a header is whatever the sender writes, and a client
that connects to the origin directly, not through Cloudflare, writes its own:
- keyed on `$http_cf_connecting_ip`, such a client picks a new value per request and
  gets a fresh bucket each time, or writes another visitor's address and uses up
  that visitor's allowance;
- a request without the header has an empty key, and nginx does not count requests
  with an empty key: a direct client that sends none is not limited at all.

`ngx_http_realip_module` makes the key trustworthy whatever the firewall does. With
`set_real_ip_from` listing Cloudflare's ranges and `real_ip_header CF-Connecting-IP`,
nginx takes the header only from a Cloudflare peer and otherwise keeps the peer's own
address; `$binary_remote_addr` is then the visitor or the direct client, never a value
the client chose. The same change lets bitcore's limiter key correctly, by passing
the verified address on (`proxy_set_header CF-Connecting-IP $remote_addr;`), and a
log format that wants the edge address keeps it as `$realip_remote_addr`.

```nginx
# http level, e.g. /etc/nginx/conf.d/cloudflare-realip.conf, generated from
# https://www.cloudflare.com/ips-v4 and ips-v6
set_real_ip_from 173.245.48.0/20;        # one line per range
real_ip_header CF-Connecting-IP;
limit_req_zone $binary_remote_addr zone=insight_api:10m rate=5r/s;

# in the explorer's 443 server block
location /insight-api-zero/ {
    if ($http_user_agent ~* "Applebot|Reflectionbot|meta-externalagent") { return 403; }   # as in location /
    limit_req zone=insight_api burst=100 nodelay;
    limit_req_status 429;
    proxy_set_header CF-Connecting-IP $remote_addr;
    proxy_pass http://127.0.0.1:3001;    # no URI: the path is passed unchanged
}
```

The separate location is needed because `limit_req` and the bot rule in `location /`
do not apply to a more specific location. 5 per second with a burst of 100 lets a
page load through at once and refuses a sustained sweep; bitcore's 600 per 10 min
still caps a slower poller. Refresh the ranges when Cloudflare changes them, as for
the firewall.

Order: the Cloudflare rule first (no origin change), then real IP with `limit_req`,
then the firewall restriction to Cloudflare's ranges, which removes the direct path
altogether.

### 6.3 Temp directories (proxy and request-body buffering)

**Design** **[18.04]** (nginx 1.14; §4.6 P5–P7). nginx buffers what does not fit in memory to temp files: upstream
responses larger than the proxy buffers, when the client reads slower than bitcore
writes, and request bodies larger than `client_body_buffer_size` (16 kB on 64-bit).
The Ubuntu package compiles the paths in: `/var/lib/nginx/{body,proxy,fastcgi,scgi,uwsgi}`
(`nginx -V`), each owned by the worker user (`user www-data;`) with mode 700. Whenever
nginx runs as root — start, reload, and `nginx -t` — it creates these directories and
makes them owned by the `user` of *the configuration it was given*, adding `u+rwx`
(`ngx_create_paths`).

```sh
sudo stat -c '%U %a %n' /var/lib/nginx/body /var/lib/nginx/proxy   # expect: www-data 700
```

**Failure.** If the directories belong to anyone else, every request that needs a
temp file fails while the rest keeps working:

| Seen by | Symptom |
|---|---|
| Visitors | `/insight/` loads (200) but stays blank: `vendors.min.js` and `angularjs-all.min.js` (~0.5 and ~0.4 MB) arrive truncated. Fast clients and Cloudflare's cached copy may still get the whole file, so it looks intermittent |
| Wallets, pools | `POST /insight-api-zero/tx/send` with a body over the buffer (transactions of more than about 8 kB, e.g. many inputs or payout outputs) → **500**. nginx fails before proxying: the node never saw the transaction, so resending is safe |
| API clients | large answers (`/txs`, address histories) truncated or 500 |
| nginx error log | `[crit] … open() "/var/lib/nginx/proxy/…" failed (13: Permission denied) while reading upstream`, and the same for `/var/lib/nginx/body/…` |
| Access log | 200 with a body size below the file's size for the bundles; 500 on `tx/send` |
| bitcore | nothing: it served every request in full |

**Causes.** In order of likelihood:
1. `sudo nginx -t -c <other.conf>` (or `sudo nginx -c …`) with a config that lacks
   `user www-data;`. The build has no `--user`, so the default is `nobody`, and that
   root run hands the live temp directories to `nobody`.
2. A recursive `chown`/`chmod` over `/var/lib` or `/var/lib/nginx`.
3. A package or tool that resets ownership.

`errno 28` (`No space left on device`) in the same lines is a full disk or exhausted
inodes instead (§5.5).

**Filter by message, not by level** **[18.04]** (§4.6 P6). nginx 1.14 logs failed client TLS handshakes
(`SSL_do_handshake() failed … unsupported protocol / bad key share`) at `crit` and a
full session cache (`could not allocate new session in SSL session shared cache`) at
`alert`: noise from scanners and old clients, tens a day. The level cannot be set
per message, and raising `error_log` to `alert` would hide this failure. Count
`[crit]` lines that name `/var/lib/nginx` (check 2 below), and treat the TLS lines as
noise. Later nginx versions log most handshake failures at `info` (per the nginx
changelog; *untested here*).

**Avoid.**
- Never run nginx as root against a scratch config. Test it as your own user, with
  `pid`, `error_log` and all five `*_temp_path` directives pointing into a scratch
  directory: `nginx -t -c <dir>/t.conf -p <dir>/`. The alert that it cannot open
  `/var/log/nginx/error.log` is harmless. If a root run is unavoidable, the scratch
  config must carry `user www-data;`. A real-config `sudo nginx -t` is always safe.
- No recursive mode or owner changes under `/var/lib`. The "directories 750, files
  640" rule (§2.1) covers the explorer's own trees, not system state.
- After any nginx work: run the checks below, including a slow download.

**Detect.** Each check covers what the others miss:

```sh
# 1. ownership: run BEFORE any `sudo nginx -t`, which repairs it and hides the fault
sudo find /var/lib/nginx -mindepth 1 -maxdepth 1 ! -user www-data   # expect no output

# 2. error log: any temp-file failure in the last hour
since=$(date -d '-1 hour' '+%Y/%m/%d %H:%M:%S')
sudo awk -v t="$since" '($1" "$2) >= t && /\[crit\].*\/var\/lib\/nginx/' /var/log/nginx/error.log | wc -l   # expect 0

# 3. a slow client forces a temp file; compare with the size bitcore serves
want=$(curl -s http://127.0.0.1:3001/insight/js/vendors.min.js | wc -c)
got=$(curl -sk --resolve insight.example.com:443:127.0.0.1 --limit-rate 100k \
  https://insight.example.com/insight/js/vendors.min.js | wc -c)
[ "$got" = "$want" ] && echo ok || echo "TRUNCATED $got of $want"
```

An external check of `/sync` or of the HTML status does not see this. An external
keyword check for the bundle's last bytes does, but a check through Cloudflare may
get the cached copy; the health timer (§3.5) should run checks 1–2 every few
minutes.

**Identify.** Before changing anything, keep the evidence. The next `nginx -t`,
reload or restart erases the ownership, and logrotate compresses and later deletes
the logs:

```sh
sudo stat -c '%U:%G %a %z %n' /var/lib/nginx /var/lib/nginx/*        # owner, mode, change time
sudo grep -c 'Permission denied' /var/log/nginx/error.log
sudo zgrep -h -m1 'Permission denied' /var/log/nginx/error.log.*.gz | sort | head -1   # first occurrence
sudo zgrep -h 'COMMAND=.*nginx' /var/log/auth.log* | sort                              # root nginx runs
```

The first error comes minutes after the root run that caused it; a normal `nginx -t`,
reload or start ends it. Count the damage from the access log: truncated bundle
downloads and `tx/send` 500s per day, and the clients that got the 500s.

**Mitigate.** `sudo nginx -t` with the real config makes the directories the
worker user's again, with no restart and no dropped connection — tested. A reload
does the same (same code path, *untested*). Then repeat the three checks. If the
error persists, set the owner directly:
`sudo chown www-data /var/lib/nginx/{body,proxy,fastcgi,scgi,uwsgi}; sudo chmod 700 …`.

**Would a restart help?**

| Action | Repairs? | Diagnoses? | Cost |
|---|---|---|---|
| `sudo nginx -t` (real config) | yes | no; erases the ownership evidence | none |
| `systemctl reload nginx` | yes (*untested*) | no; same | none |
| `systemctl restart nginx` | yes (*untested*) | no; same | drops open connections and websockets |
| logrotate's `USR1` (log reopen) | no | — | — |
| restart bitcore or zerod | no | misleads: bitcore was never at fault | 502 for seconds; zerod warmup |
| host reboot | yes, as a side effect of nginx starting | no; erases evidence | minutes of outage and the boot risks of §3.3 row 1 |

A restart only hides the cause, and the same root run will break it again. Diagnose
from the error log and `stat` first, then use the cheapest fix: `nginx -t`.

**Notify.** Tell those affected what failed and for how long:
- wallet and pool operators: `tx/send` 500s were not received by the node, so
  transactions without a confirmation should be sent again;
- users: the UI was blank and has been fixed; no data was lost.

Give the dates and the contact. A client that retried hundreds of times may need a
direct message.

---

## 7. Code changes and known defects

What is changed in the explorer packages, and why. The crash fixes (#1, #3, #4) are on
the `zerocurrencycoin/*-zero` default branches; a change not yet there is marked.

### 7.1 Changed-file manifest

Every file the fixes and UI changes touch, with its path **relative to
the root of its package repo**. Reference copies under `error/` and `samples/` are
listed in the right-hand column where they exist.

| Repo | Path relative to repo root | What | Reference copy |
|---|---|---|---|
| `bitcore-lib-zero` | `lib/transaction/transaction.js` | #1 diagnostic context | `error/transaction.js` |
| `bitcore-node-zero` | `lib/services/bitcoind.js` | #1 rawtx door, #2 fd-leak/retry, log volume (§7.12) | `error/bitcoind.js` |
| `bitcore-node-zero` | `lib/services/web.js` | log volume (§7.12) | `error/web.js` |
| `bitcore-node-zero` | `lib/scaffold/start.js` | non-zero exit on startup failure, Ctrl-C exit 0 (§7.8); not yet upstream | `error/start.js` |
| `insight-api-zero` | `lib/index.js` | #1 inv door, request log errors only (§7.12), form body limit `200kb` (§2.4) | `error/index.js` |
| `insight-api-zero` | `lib/ratelimiter.js` | one warning per limited client and window (§7.12) | `error/ratelimiter.js` |
| `insight-api-zero` | `lib/addresses.js` | #3 OOM cap | `error/addresses.js` |
| `insight-api-zero` | `lib/currency.js` | #4 TLS CA trust + price-feed JSON shape | `error/currency.js` |
| `insight-api-zero` | `lib/common.js` | one line per repeated `RPCError`, readable empty `-25` (§7.12) | `error/common.js` |
| `insight-api-zero` | `lib/transactions.js` | `tx/send` without `rawtx` → 400 `Missing rawtx. Code:-22`, was a 500 with the stack shown to the client (§7.11) | `error/insight-api-zero/lib/transactions.js` |
| `insight-ui-zero` | `public/views/includes/connection.html` | zerod offline banner (§7.9) | `error/insight-ui-zero/public/views/includes/connection.html`, `samples/views/includes/connection.html` |
| `insight-ui-zero` | `public/css/custom.css` | ice-blue light theme (new file) | `samples/css/custom.css` |
| `insight-ui-zero` | `public/index.html` | sized-PNG favicon links + `custom.css` `<link>` | `samples/index.html` |
| `insight-ui-zero` | `public/views/status.html` | mainnet label, Warnings filter, hardcoded genesis dates | `samples/views/status.html` |
| `insight-ui-zero` | `public/views/index.html` | About-panel copy with links | `samples/views/index.html` |
| `insight-ui-zero` | `public/views/includes/header.html` | text Zero brand, plain Conn, sync tooltip | `samples/views/includes/header.html` |
| `insight-ui-zero` | `public/views/includes/currency.html` | currency dropdown footer row | `samples/views/includes/currency.html` |
| `insight-ui-zero` | `public/views/includes/search.html` | search form | `samples/views/includes/search.html` |
| `insight-ui-zero` | `public/img/icons/favicon-16x16.png` | sized PNG favicon (new file) | `samples/img/icons/favicon-16x16.png` |
| `insight-ui-zero` | `public/img/icons/favicon-32x32.png` | sized PNG favicon (new file) | `samples/img/icons/favicon-32x32.png` |
| `insight-ui-zero` | `public/js/main.min.js` | USD amounts rounded to 4 decimals, not 2 (§7.13); hand-patch | `error/insight-ui-zero/public/js/main.min.js` |
| `insight-ui-zero` | `public/src/js/controllers/currency.js` | the same change in the source, not served (§7.13) | `error/insight-ui-zero/public/src/js/controllers/currency.js` |

The backend files are source hardening in the API and node packages. The UI entries
are HTML/CSS/assets, plus one hand-patch of `main.min.js` mirrored in its source
(§7.13, Appendix C.5).

### 7.2 Crash signatures

Taken from the `bitcore` log at the time of each crash.

| # | Signature | First seen | Fatal? | Root cause |
|---|---|---|---|---|
| 1 | `RangeError: Index out of range` in tx parser | 2022-09 (recurs ×2 2022-09, 2023-06; absent 2024–2026) | Yes — kills process | Malformed/truncated tx buffer off the ZMQ `rawtx` topic makes `Transaction.fromBuffer` read past the end; the throw is uncaught in the event handler. **Two doors** (inv path + rawtx path). |
| 2 | `Error: EMFILE: too many open files` | 2026-06-20 | Yes | Stale datadir lock → ~5 s restart loop leaks ZMQ sockets/fds until `ulimit -n`. `startRetryCount: 60` made it worse. |
| 3 | `FATAL ERROR: ... JS heap out of memory` (abort + core) | 2025-06 | Yes | One Express `response.send()` builds a ~163 MB string (163144806 bytes, `response.js:107`) — oversized unpaginated API response — past the ~1.4 GB Node-8 heap. |
| 4 | `Error: certificate has expired` | 2023-05 at the latest (hundreds a day from 31 May 2023, found by a log index); repeats ~10 min | No — kept serving | Outbound price-feed TLS fails under Node 8.17's stale bundled CA roots. |

The Node-8 constraint behind #4 is in §1.3; the lock mechanics behind #2 in §5.2.

### 7.3 Crash #1 — tx-parser `RangeError` (two doors)

**Symptom.**

```
RangeError: Index out of range
  at BufferReader.readUInt32LE (bitcore-lib-zero/lib/encoding/bufferreader.js:81)
  at Transaction.fromBufferReader (bitcore-lib-zero/lib/transaction/transaction.js:366)
  at Transaction.fromBuffer (bitcore-lib-zero/lib/transaction/transaction.js:350)
  at InsightAPI.transactionEventHandler (insight-api-zero/lib/index.js:290)
  at Bitcoin._zmqTransactionHandler (bitcore-node-zero/lib/services/bitcoind.js:647)
```

zerod publishes a raw tx on the ZMQ `rawtx` topic → the handler calls
`new Transaction().fromBuffer(txBuffer)`. For a malformed/truncated frame,
`BufferReader.readUInt32LE` reads past the end and throws `RangeError`. Nothing
catches it → uncaught exception → Node tears the whole process down (logs then
show shutdown + `ECONNREFUSED` on the next request). Trigger is a bad/partial ZMQ
frame or a non-standard tx the parser desyncs on. Present only in 2022–2023 logs,
absent 2024–2026, so rare — but fatal.

**Fix shape — validate the frame, then parse inside try/catch, at *both* parse
sites.** Size-up first so an empty/truncated/absurd frame is rejected cheaply
before the parser touches it; the try/catch is the backstop for frames that pass
the size check but are still malformed (bad varint counts). One bad frame is
logged and dropped instead of killing the process. **Crash #1 has two doors and
both must be shut** — deploying only one leaves the other wide open:

- **Door 1 — inv path** (`insight-api-zero/lib/index.js`): constants
  `InsightAPI.MIN_TX_BYTES = 10` / `MAX_TX_BYTES = 2 MB`, guard +
  try/catch in `transactionEventHandler`. Logger is reached as
  `this.node.log` (there is no top-level `log` in that file; inside the handler
  `this` is the InsightAPI instance):

  ```js
  // insight-api-zero/lib/index.js — transactionEventHandler
  if (!Buffer.isBuffer(txBuffer) ||
      txBuffer.length < InsightAPI.MIN_TX_BYTES ||
      txBuffer.length > InsightAPI.MAX_TX_BYTES) {
    this.node.log.warn('transactionEventHandler: rejecting inv tx frame, bad size: ' + ...);
    return;
  }
  var tx;
  try {
    tx = new Transaction().fromBuffer(txBuffer);
  } catch (err) {
    this.node.log.warn('transactionEventHandler: failed to parse inv tx, skipping: ' + err.message);
    return;
  }
  ```

- **Door 2 — rawtx path** (`bitcore-node-zero/lib/services/bitcoind.js`,
  `_zmqTransactionHandler`). The originally-unguarded door — it parses every rawtx
  ZMQ frame via `tx.fromString(message)` with no size check and no try/catch, so the
  same `RangeError` kills the process independently of the inv fix. Mirrors door 1
  (§7.6): frame-size guard and parse try/catch in `_zmqTransactionHandler`.

- **Door 3 — diagnostic context** (`bitcore-lib-zero/lib/transaction/transaction.js`):
  re-throws the bare `RangeError` with context (buffer length + parsed version) so
  the cause is identifiable in logs. Not required to stop the crash (the two handler
  try/catches do that), but it makes both doors' logs diagnosable.

**Design note — `warn`, not `error`.** A malformed ZMQ frame is *expected*
untrusted input and the process recovers fully by dropping it — that is the
definition of `warn`. `error` is reserved for "the node is broken." This crash is
local hardening, not a port from any sibling project.

### 7.4 Crash #3 — JS-heap OOM from an oversized response

**Symptom.** `FATAL ERROR: ... JS heap out of memory`,
abort + core dump. One Express `response.send()` built a ~163 MB string
(163144806 bytes, `response.js:107`) on a ~1.4 GB Node-8 heap. Culprit: an
unpaginated API response — most likely `addr/:addr` returning the full `txList`
when `from`/`to` are omitted, or an unbounded `utxo`/`multiutxo` array.

**Fix shape — bound the response before serializing.** In
`insight-api-zero/lib/addresses.js`:

- A `sendChecked(self, res, data)` helper that
  `JSON.stringify`s the body *inside try/catch* (a serialization throw becomes a
  handled error, not a crash), enforces `MAX_RESPONSE_BYTES = 50 MB`
  → `413 jsonp` when exceeded,
  then sends. A clean `413` instead of allocating hundreds of MB and aborting.
  Applied to `show`, `utxo`, `multiutxo`, `multitxs`.

  ```js
  // addresses.js — sendChecked (shape)
  var body;
  try { body = JSON.stringify(data); }
  catch (e) { return res.status(500).jsonp({ error: 'serialization failed' }); }
  if (body.length > MAX_RESPONSE_BYTES) {
    return res.status(413).jsonp({ error: 'Response too large; use pagination (from/to or pageNum).' });
  }
  res.set('Content-Type', 'application/json').send(body);
  ```

- The address summary's txid list is capped at `MAX_TXIDS = 100000`
  with `txAppearancesTruncated` /
  `txAppearancesLimit` flags so callers know to page;
  utxo arrays are rejected with a `413` past `MAX_UTXOS = 100000`.

**Cap values.** The count caps sit at `100000`/`100000`, which serves the
common-large "whale" class whole (sizing, below). `MAX_RESPONSE_BYTES`
(50 MB) is the real OOM guard; the count caps are a cheap early-out
so we never even build arrays we already know are too big.

| Constant | Value | Role |
|---|---|---|
| `MAX_RESPONSE_BYTES` | 50 MB | Hard OOM backstop. Serialize, measure, `413` if body > 50 MB. Catches any response by serialized size regardless of element count. |
| `MAX_TXIDS` | 100,000 | Truncate the summary txid list; set `txAppearancesTruncated` + `txAppearancesLimit`. |
| `MAX_UTXOS` | 100,000 | `413` if a `/utxo` array exceeds this count. |

**Sizing — what the real worst case looks like.** A small set of **high-volume
addresses** appear in a slice of nearly every block's coinbase, so their
tx-appearance and UTXO counts dwarf any ordinary address and define the worst-case
load for `/utxo`. Measured against the caps:

| Class | txAppearances | UTXOs | `/utxo` result |
|---|---:|---:|---|
| drained high-volume addr | ~389k | 0 | 200 (empty set) |
| ~512k-UTXO mega-address | ~800k | ~512k | **413** (~135 MB if served whole) |
| ~800k-UTXO mega-address | ~800k | ~800k | **413** (~210 MB → **would OOM** if served whole) |
| ~80k-UTXO addr (calibration) | ~80k | ~80k | 200 (~20.7 MB) — served whole |

(Specific addresses are intentionally omitted; the figures above are generalized to
the size classes that matter for the caps.)

**How the 100k cap maps to bytes.** A single serialized `/utxo` element
(`transformUtxo`: address, txid, vout, scriptPubKey hex, amount, satoshis, height,
confirmations) is **≈ 260–280 B** — the empirical unit rate. Two anchors hold this:

- *Measured:* the ~80k-UTXO calibration address returned a full **~20.7 MB** body
  (200). That back-solves to 20.7 MB ÷ ~80k ≈ **273 B/UTXO**, squarely in the
  260–280 B band.
- *Calculated:* at the `MAX_UTXOS = 100,000` cap, 100k × 260–280 B ≈ **26–38 MB** — the
  full range, still under the 50 MB ceiling with margin.

So 100k is the largest count cap that *cannot* breach the byte ceiling even at the
280 B upper bound, while still serving the common-large whale class whole. By
contrast an ~800k-UTXO address served whole (~210 MB ≈ 800k × 263 B) is exactly the
crash-#3 abort. **Decision: keep caps at 100k.** Do NOT raise them to serve the
mega-addresses in full — that re-introduces the OOM we just closed. Note the cap
currently rejects only *after* the node returns the full UTXO set, so the 413 path is
slow on the mega-addresses (the upstream fetch cost remains); a pre-count /
pagination is the durable fix. These high-volume addresses are
**known mega-addresses** — a `/utxo` 413 on them is expected, not a regression.

**Design note.** Pagination machinery already exists (`transactions.js` paginates
via `pageNum` → `from`/`to`); the fix applies the same discipline to the address
endpoints. `--max-old-space-size=4096` is a *stopgap*, not a fix — it moves the
cliff without removing it; use it alongside, never instead of, the size guard.

### 7.5 Crash #4 — expired-certificate price feed

**Symptom.** `Error: certificate has expired`,
repeating ~every 10 min. **Non-fatal** — the explorer keeps serving; only
`currency.js`'s outbound CoinGecko fetch fails. The remote certs are valid; Node
8.17's *bundled* CA roots are too stale to validate them (AddTrust External CA Root
expired 2020-05-30), so TLS is rejected locally.

**Fix shape — trust the OS CA bundle, degrade gracefully.** In
`insight-api-zero/lib/currency.js`:

- **CA trust (the actual handshake fix):** load the OS CA bundle once at module
  load from `CA_CANDIDATES` (`/etc/ssl/certs/ca-certificates.crt`,
  `/etc/pki/tls/certs/ca-bundle.crt`) into `SYSTEM_CA`,
  and pass it as `ca` on each request via `requestOpts(url)`. Falls back to Node's default trust if absent.
  `rejectUnauthorized` is **left on** — this fixes verification, it does not
  disable it.

  ```js
  // currency.js — module load
  var SYSTEM_CA = (function() {
    for (var i = 0; i < CA_CANDIDATES.length; i++) {
      try { return fs.readFileSync(CA_CANDIDATES[i]); } catch (e) {}
    }
    return null;
  })();
  function requestOpts(url) {
    var opts = { url: url, timeout: 15000, headers: { 'User-Agent': 'ZeroInsight/1.0 (insight-api-zero)' } };
    if (SYSTEM_CA) { opts.ca = SYSTEM_CA; }
    return opts;
  }
  ```

- **CoinGecko requests:** `requestOpts` sets outbound headers and passes the OS CA
  bundle when available (see snippet above).
- **`binance` alias:** the compiled UI reads `res.data.binance` for USD conversion;
  the handler adds `binance: self.usd` beside `usd` and `btc` in the JSON (legacy
  field name, not a Binance feed).
- **`error` → `warn`:** a feed failure is expected, recoverable degraded input —
  log `warn` and serve last-known rates, instead of `log.error(err)` every 10 min
  (and the old `console.log(ee)` on parse failure becomes `log.warn`).
- **Guarded `response` deref:** old code read `response.statusCode` even when `err`
  was set (so `response` could be undefined); now `err` returns early and
  `response`/`statusCode === 200` is null-checked; `JSON.parse` is in try/catch.
- **Cold-start bug fixed:** constructor now initializes `this.usd = 0; this.btc = 0;`
  (plus `binanceRate`/`cryptopiaRate`/`timestamp`). Previously neither was set, so
  the first request compared `undefined === 0` (always false) and the freshness
  check never fired on a cold start.
- **Best-effort wrapper:** the whole refresh block is in try/catch so nothing in
  the feed path can throw into the Express handler.

**Design note.** This app-level fix is correct *regardless* of any Node upgrade; a
move to Node 10+ would fix the handshake at the runtime layer as well (§1.3).

### 7.6 `bitcoind.js` hardening

`bitcore-node-zero/lib/services/bitcoind.js` carries five changes that together
close the crash-#1 rawtx door (§7.3 door 2), the crash-#2 EMFILE fd-leak, and
unify the startup retry — three signatures at the orchestrator layer in one file.

#### The five changes

**1. New constants**, with the other `Bitcoin.DEFAULT_*`:

```js
Bitcoin.DEFAULT_START_RETRY_INTERVAL = 10000;  // flat delay between tip-load attempts
Bitcoin.DEFAULT_START_RETRY_COUNT = 180;       // 180 x 10s = 30 min before giving up
Bitcoin.MIN_TX_BYTES = 10;                     // reject rawtx ZMQ frames smaller than this
Bitcoin.MAX_TX_BYTES = 2 * 1024 * 1024;        // ...or larger than 2 MB, before parsing
```

**2. `_zmqTransactionHandler` — size guard + try/catch** (the crash-#1 rawtx door). Replaces the bare
`var tx = bitcore.Transaction(); tx.fromString(message);`:

```js
if (!Buffer.isBuffer(message) ||
    message.length < Bitcoin.MIN_TX_BYTES ||
    message.length > Bitcoin.MAX_TX_BYTES) {
  log.warn('_zmqTransactionHandler: rejecting rawtx frame, bad size: ' + ...);
  return;
}
var tx = bitcore.Transaction();
try {
  tx.fromString(message);
} catch (err) {
  log.warn('_zmqTransactionHandler: failed to parse rawtx, skipping: ' + (err.message || err));
  return;
}
```

**3. One retry helper**, used by both start paths. A `setTimeout` loop at a flat
interval; `_loadTipFromNode` no longer logs `-28` itself:

```js
Bitcoin.prototype._retryLoadTip = function(node, callback) {
  var self = this;
  var attempt = 0;
  function tryLoad() {
    if (self.node.stopping) { return callback(null, true); }
    attempt++;
    self._loadTipFromNode(node, function(err) {
      if (!err) { return callback(null, false); }
      if (attempt >= self.startRetryCount) {
        log.error('Failed to load tip from zerod after ' + attempt +
          ' attempts, giving up: ' + (err.message || err));
        return callback(err, false);
      }
      var delay = self.startRetryInterval;
      if (attempt === 1 || attempt % Math.max(1, Math.round(60000 / delay)) === 0) {
        log.warn('Tip load attempt ' + attempt + '/' + self.startRetryCount + ...);
      }
      setTimeout(tryLoad, delay);
    });
  }
  tryLoad();
};
```

**4. `_initZmqSubSocket` — fd-leak guard** (the EMFILE root cause), before `node.zmqSubSocket = zmq.socket('sub')`:

```js
if (node.zmqSubSocket) {
  try { node.zmqSubSocket.close(); }
  catch (e) { log.warn('ZMQ: error closing stale sub socket: ' + (e.message || e)); }
}
```

**5. `_spawnChildProcess` and `_connectProcess` both call `_retryLoadTip`.** The two inline
`async.retry({times, interval: self.startRetryInterval}, ...)` blocks are removed;
the RPC client is hoisted out, each site calls
`self._retryLoadTip(node, function(err, stopped) { ... })`. `_connectProcess` keeps
`rejectUnauthorized: _.isUndefined(config.rpcstrict) ? true : config.rpcstrict`.

#### Reasoning

- **Crash #1 has two doors, and `bitcoind.js` is the one nobody fixed.** Both the
  inv handler and `_zmqTransactionHandler` feed *untrusted* ZMQ bytes into the same
  parser. The rawtx handler had no guard, so a malformed frame throws
  `RangeError` straight out of `tx.fromString` and kills the process regardless of
  the `index.js` fix. Change 2 mirrors the inv fix exactly — both doors shut, both
  log the same way.
- **The EMFILE leak is in bitcore, not zerod.** `_initZmqSubSocket` overwrote
  `node.zmqSubSocket` without closing the previous socket; under spawn-mode
  respawns the orphaned sub-socket fds accumulated until `EMFILE`. zerod is the ZMQ
  **PUB** and has nothing to close. Change 4 closes the stale socket before
  re-creating it. In connect mode this path does not run (no respawns), but the fix
  is correct and cheap, so it stays.
- **Retry policy.** The old retry was a flat `5 s × 60`, and `startRetryCount: 60`
  made the spawn-mode EMFILE spiral worse. The policy is a flat `10 s × 180`
  (30 min), then one `log.error` and give-up (§3.2). Both values can be set under
  `servicesConfig.bitcoind` in `bitcore-node.json` (`startRetryInterval` in ms,
  `startRetryCount`).
- **Why not a doubling delay.** A first version used a capped doubling delay
  (`5, 10 … 160` s) and passed it to `async.retry` as a function `interval`. Only
  async ≥ 2 accepts that; the installed async 1.5.2 runs `parseInt` on it, gets NaN
  and uses 0 ms, so all attempts ran back to back in about 25 ms and bitcore exited
  before zerod finished its warmup. Hence the plain `setTimeout` loop. A flat delay
  also keeps the pickup time short once zerod answers. **That first version is what
  `zerocurrencycoin/bitcore-node-zero` `master` carries** (June 2026): an install
  from `master` gets the back-to-back retry. Use the reference copy
  [`error/bitcoind.js`](error/bitcoind.js) until the corrected version is merged.

### 7.7 Crash #2 — removed by running in connect mode

Crash #2's *mechanism* is spawn-mode: bitcore owning zerod's lifecycle. A stale
datadir lock ("Cannot obtain a lock... probably already running") makes each `zerod`
spawn fail; the fixed-interval respawn loop (outside `async.retry`, so
`startRetryCount: 60` never bounded it) plus the `_initZmqSubSocket` fd-leak turn
one failure into fd exhaustion. Spawn-mode hazards: §5.6.

**In connect mode this root cause is gone:** systemd runs zerod, bitcore only
connects to its RPC + ZMQ, so there is no respawn loop, no spawn-time fd-leak path,
and no stale-lock collision. A bitcore restart re-attaches to the still-running
zerod instead of spawning a rival. zerod surviving a bitcore crash is *correct* — it
is the stable thing bitcore reconnects to.

The fd-leak and retry changes (§7.6) are belt-and-suspenders for
this signature: the architectural change removes the trigger; the code change makes
the path safe even if it is ever exercised again.

### 7.8 Exit status on startup failure

The design assumed that giving up meant a non-zero exit, but upstream
`lib/scaffold/start.js` called `cleanShutdown` with exit 0, so a supervisor saw a
clean stop and did not restart. `cleanShutdown` now takes an exit code, and the
startup-failure path passes 1; signal and normal stops still exit 0. Not yet
upstream. Unit settings: §3.1.

Ctrl-C: `exitHandler` is bound to `SIGINT`, and Node passes the signal name to the
listener; the handler took that string for an error, logged `uncaught exception:
SIGINT` and exited 255. It now treats the argument as an error only when it was not
registered for `SIGINT`, so Ctrl-C exits 0 through the clean-shutdown path.

### 7.9 UI banner — "zcashd" → "zerod"

The red offline banner inherited from str4d's Zcash Insight fork read *"Can't
connect to zcashd…"*. This explorer fronts **zerod**, so it is wrong; corrected to
*"Can't connect to zerod to get live updates"*.

The banner used angular-gettext's `translate` directive (English source text = catalog
lookup key), but there are no zerod translations. The fix **removes the directive**
and edits the text — the `<p>` renders its literal English in every locale. This
touches only `connection.html`; the catalog (`translations.js` / `main.min.js`) is
not in play and needs no edit or rebuild.

| File | Change |
|---|---|
| `views/includes/connection.html` | `!apiOnline` `<p>`: text → "Can't connect to zerod to get live updates", `translate` removed |

**Serving.** Static template — no service restart. Served under the `/insight/` prefix
(`/insight/views/includes/connection.html`); fetched live, so a browser Shift-reload
picks it up.

**Verifying the banner.**

The banner only renders when the gate is tripped, and the connection is normally
healthy, so verification is done by **forcing the banner** without disturbing zerod:

1. **Render the banner (no node interference).** In the browser DevTools console on
   the live site:

   ```js
   angular.element(document.querySelector('.connection-status'))
     .scope().$apply(function(s){ s.apiOnline = false; });
   ```

   The red `alert-danger` box appears (it renders when `!apiOnline || !serverOnline
   || !clienteOnline`). Confirm the text reads "Can't connect to zerod to get live
   updates" — no "zcashd". DevTools Network → **Offline** is the alternative trigger.

2. **Locale-independence.** Use the footer language dropdown
   (Deutsch / Español / 日本語); each must show the **same English** sentence — the
   directive is gone, so there is no per-locale lookup and the literal renders in
   every language. `setLanguage` clears `$templateCache` and `$route.reload()`, so no
   manual refresh is needed.

3. **Served template check.** Fetch the public template at the `/insight/` prefix
   and diff against `samples/views/includes/connection.html` (or the package repo
   copy). Confirm the `!apiOnline` `<p>` has no `translate` attribute and reads
   "zerod", not "zcashd".

### 7.10 Verifying the fixes hold

Each fix has a cheap health check. Run these from the host; the service runs as
`bitcore.service` under systemd in **connect** mode. (Set the journal window to your
deploy date or a recent span, e.g. `--since '-7d'`.)

**Crashes #1–#3 (any of them kills the process).** Service state and restart
count: §4.3. The signatures:

```sh
journalctl -u bitcore.service --since '<deploy-date>' \
  | grep -Ei 'heap|OOM|RangeError|EMFILE|FATAL'     # expect: nothing
```

**Crash #1 (bad-frame doors).** The fix logs-and-drops instead of crashing. A bad
frame appears as a `warn`, not a process death:

```sh
journalctl -u bitcore.service --since '<deploy-date>' \
  | grep -E 'rejecting (inv|rawtx)|failed to parse'
```

Occasional lines = the guard working. A *stream* of them = a buggy/abusive peer —
cross-reference `zero-cli getpeerinfo` and `Misbehaving` in zerod's `debug.log` for
attribution (ZMQ strips the peer IP before bitcore sees the frame). Ban from zerod,
not bitcore: `zero-cli setban <ip> add`.

**Crash #3 (oversized response).** Confirm the caps fire on a high-volume
mega-address with a clean `413`, not an abort (substitute a known mega-address):

```sh
curl -s -o /dev/null -w '%{http_code} %{time_total}s\n' \
  https://insight.example.com/insight-api-zero/addr/<MEGA_ADDR>/utxo
# expect 413 on an ~800k-UTXO mega-address; the ~80k-UTXO address returns 200 ~20.7 MB
```

**Crash #4 (price feed).** Non-fatal; the explorer keeps serving last-known rates.
Health = the feed is refreshing, not erroring every ~10 min:

```sh
journalctl -u bitcore.service --since '<deploy-date>' | grep -Ei 'certificate|currency'
# expect: no 'certificate has expired'
```

The front-page price ticker showing a live USD/BTC value is the user-visible proof.

**UI banner:** §7.9.

### 7.11 Known defects

**`tx/send` without `rawtx` (fixed).** `TxController.send` passed `req.body.rawtx`
unchecked to `bitcoind-rpc`, whose argument converter calls `toString()`. A POST with
no `rawtx` threw before any RPC call. Express answered 500, and without `NODE_ENV` its
error page showed the stack and install paths. The process did not crash. The fix
answers a missing or `null` `rawtx` with 400 `Missing rawtx. Code:-22`, the code zerod
gives for an undecodable transaction. Empty and non-string values still go to zerod,
which answers the same code. Running bitcore with `NODE_ENV=production` would hide
stacks from any other uncaught route error.

**SIGTERM is not handled.** `systemctl stop` sends `KillSignal`, by default SIGTERM
(15). `start.js` registers its clean-shutdown handler for SIGINT only, so on SIGTERM
Node's default action ends the process at once, skipping `node.stop()` — the
services' `stop()` calls, closing the ZMQ subscriber and the RPC client. In connect
mode bitcore holds no state that needs flushing, so this is harmless today: the
unit runs with the default.

For later consideration, `KillSignal=SIGINT` in `[Service]` would route every stop
through the clean path (§7.8):

| | SIGTERM (default, live) | SIGINT |
|---|---|---|
| Path | Node default: immediate exit | `exitHandler`, `node.stop()`, exit 0 |
| Exit status seen by systemd | killed by signal 15, counted as a clean stop | 0 |
| Time to stop | immediate | until the services stop; SIGKILL after `TimeoutStopSec` (90 s) |
| Matters for | nothing today | spawn mode (stopping the child zerod), any future service that keeps state |
| Risk | none known | a `stop()` that hangs delays every stop and reboot by up to 90 s |

To adopt it: add `KillSignal=SIGINT`, `daemon-reload`, then
`time sudo systemctl stop bitcore` (expect a few seconds and a "stopped" log line from
each service), `start`, and `systemctl show bitcore -p NRestarts` unchanged. An
alternative is a SIGTERM handler in `start.js` bound to the same `exitHandler`,
which also covers a plain `kill`.

**Residual `zcashd` strings in `bitcoind.js`.**

`bitcore-node-zero/lib/services/bitcoind.js` carries inherited `zcashd` strings from
the str4d Zcash lineage. The pidfile path is a functional bug; the rest are message text.

| Function | Text | Kind |
|---|---|---|
| **`_stopSpawnedBitcoin`** | `var pidPath = spawnOptions.datadir + '/zcashd.pid'` | **filesystem path — bug** |
| `_loadSpawnConfiguration` | `'...in zcashd config options'` (×3 checkArgument) | error string |
| `_checkConfigIndexes` | `'...zcashd is undergoing a reindex.'` | log warn |
| `_spawnChildProcess` | `'Stopping while trying to spawn zcashd.'` | error string |
| `_connectProcess` | `'Stopping while trying to connect to zcashd.'` | error string |
| `stop` | `'zcashd spawned process exited with status code: '`, `'zcashd process did not exit'` | error strings |

**Wrong pidfile name in the spawn-mode orphan reaper.** `_stopSpawnedBitcoin`
reads `pidPath` to find and `SIGINT` a zerod that a prior spawn left orphaned in the
datadir, before launching a new one. It targets `zcashd.pid`, but the Zero daemon
writes `zerod.pid`, so the read hits `ENOENT` and the function treats it as "no orphan,
continue" — silently failing to reap a genuinely orphaned zerod, the path to the #2
EMFILE/datadir-lock failure. It is spawn-mode-only, so a **connect**-mode install
never executes it; but spawn is a supported deployment choice, so for a spawn-mode
install this is an active bug, not dormant. Fix is a one-line retarget:

```js
var pidPath = spawnOptions.datadir + '/zerod.pid';
```

This is the portable fix (`fs.readFile` + `process.kill` work on any Node host,
including non-Linux). A Linux-only reaper keyed on the datadir lock-holder
(`lsof ~/.zero/.lock`) + process parentage would be more robust where available, but
must not replace the portable pidfile path for cross-platform spawn installs.

Behavioral change → code review + `bitcoind.js` redeploy, validated in a spawn-mode
window (connect mode never exercises this path). The remaining lines are user-facing
message text; safe to retarget `zcashd`→`zerod` in the same revision.


### 7.12 Log volume

Upstream logs one line per HTTP request, per socket subscribe, unsubscribe and
disconnect, and per `bitcoind/*` subscriber change — several lines a second on a
public explorer, most of it duplicating nginx's access log. The changes:

| File | Change |
|---|---|
| `insight-api-zero/lib/index.js` | request log (morgan) only for status ≥ 400 |
| `insight-api-zero/lib/ratelimiter.js` | `Rate limited` warning once per client and window, not per rejected request |
| `bitcore-node-zero/lib/services/web.js` | per-socket `subscribe`, `unsubscribe`, `disconnect` lines removed |
| `bitcore-node-zero/lib/services/bitcoind.js` | per-subscriber `(un)subscribe` lines removed |

With them, nginx's access log is the only per-request record; behind Cloudflare it
must log the visitor address (`config/nginx-default`, `log_format insight_cf`).

**`insight-api-zero/lib/common.js`.** `handleErrors()` is the error path of every API
route. Upstream it has two flaws:
- While zerod is unreachable, every API request fails with the same `RPCError`, and
  upstream logs its stack, about ten lines a request. During an outage that exceeds
  journald's per-unit rate limit (1000 lines per 30 s by default), and journald then
  drops lines, startup messages included.
- zerod refuses a second version of a transaction that spends the same input as
  one in its mempool with code `-25` and an empty reason, so the client sees
  `. Code:-25`.

The change:
- Each distinct `RPCError` message is logged once a minute, as one line, with the
  count of repeats since the last line:
  `RPCError: <message> (repeated N times since last logged)`.
- The table of messages is cleared past 100 entries, so it stays bounded.
- Other errors still log their stack, and all replies keep their status: 503 for
  RPC failures, 400 with the code for RPC refusals.
- An empty `-25` reason becomes `Transaction rejected: it conflicts with a
  transaction already in the mempool`, so the reply stays `400 … Code:-25` (B.3).

A count is printed only when the message recurs after its interval; there is no
timer. The `-25` wording is inferred from the zcashd-derived mempool code and is
*untested* against a live conflict.

Check, offline, with stub objects:
- 150 refused RPCs within a minute give one line;
- the next one, 61 s later, carries `(repeated 149 times …)`;
- a `-25` with an empty reason gets the new text, and one with a reason is
  unchanged.

On a host: stop zerod for about a minute under traffic and expect one `RPCError`
line per minute in `journalctl -u bitcore`.

### 7.13 USD amounts shown as zero

With the footer currency set to USD, `getConvertion()` in the UI's
`CurrencyController` multiplies each ZER amount by the price from
`/insight-api-zero/currency` and rounds the result. Upstream rounds to 2 decimals,
which suits coins worth dollars. At ZER's price (about $0.014 in Dec 2026) every
amount under about 0.36 ZER rounded to 0, and the `toFixed(8)` guard against
scientific notation then printed it as `0.00000000 USD`. Most outputs of a Zero block
are below that, for example the fixed 0.10125 ZER coinbase share.

The change rounds USD to 4 decimals. The `mZER` and `bits` branches are unchanged.

| File | Change |
|---|---|
| `public/js/main.min.js` (served) | `"USD"===this.symbol?response=_roundFloat(value*this.factor,4)`, was `,2`; the string occurs once |
| `public/src/js/controllers/currency.js` (source) | the same, so a rebuild keeps it (Appendix C.5) |

Results at $0.01384523: 17.13 ZER → `0.2372 USD` (was 0.24), 1.35 → `0.0187` (0.02),
0.10125 → `0.0014` (0), 21,982 → `304.3498` (304.35). Amounts under about 0.0036 ZER,
mostly fees, still show 0; rounding to significant digits would remove that limit at
the cost of a larger edit.

**Deploying.** Static file, no restart. The bundle is served with
`Cache-Control: public, max-age=14400`, so browsers and a CDN may keep the old copy
for up to 4 hours: purge it at the CDN, and Shift-reload to check.

**Checking.** Before deploying, run the old and new `getConvertion` under Node on a few
amounts, for USD and `bits`. After deploying, open a block page with USD selected.

**Known defect, not changed: price 0 after a restart.** `insight-api-zero`'s
`CurrencyController` starts with `usd = 0`. The first request after bitcore starts
begins the price fetch but is answered at once with `usd: 0`. The UI reads the price
once per page load, so a page loaded then shows every amount as 0 until it is
reloaded. A fix would fetch the price at startup, and the UI would fetch it again
when it gets 0.

---

## Appendix A — Developer notes

### A.1 ZMQ: one port, two topics

zerod opens one ZMQ PUB socket and publishes each message with a topic frame
(`rawtx`, `hashblock`) first. bitcore opens one SUB socket and subscribes to both
topics, so pointing both `zmqpub*` options at the same address is the normal setup.
Upstream bitcore-node docs use separate ports only for multiple daemons. There is no
ZMQ heartbeat: silence means "no new tx or blocks", not "dead", so check liveness
another way (§3.5).

### A.2 connect vs spawn, and reconnection

`bitcoind.js` `start()` branches on the config. `connect` creates an RPC client and a
ZMQ subscriber against a running daemon; `spawn` launches zerod through
`_spawnChildProcess`. Both paths are stock code, so the mode is pure configuration.

The tip-load retry (§3.2) runs only at startup. After that, nothing in bitcore
re-establishes connections on its own. None is needed:
- The RPC client (`bitcoind-rpc`) makes a new HTTP request per call.
- libzmq reconnects a SUB socket and re-sends its subscriptions automatically
  (`ZMQ connected`/`ZMQ disconnect` lines in the journal).
- The `bitcoind` service logs its `error` events instead of throwing.

That is the basis for §3.3 row 4, which a zerod stop/start test confirmed. Crash signatures and
fixes: §7.

---

## Appendix B — Integrator API

### B.1 Route prefix

`bitcore-node.json` sets no `routePrefix`, so each service mounts at its own name
(`insight-api-zero/lib/index.js` `routePrefix = this.name`;
`bitcore-node-zero/lib/service.js`). The API is at `/insight-api-zero` — not BitPay's
`/insight-api`, which returns 404 here.

| Stack | API prefix |
|---|---|
| BitPay Insight (Bitcoin) | `/insight-api` |
| Zcash (str4d `insight-api-zcash`) | `/insight-api-zcash` |
| Zero | `/insight-api-zero` |

To change it, set `"routePrefix"` under `servicesConfig."insight-api-zero"` and
change the UI's expected prefix to match; changing only one side breaks the UI.

### B.2 Endpoints

```sh
curl https://insight.example.com/insight-api-zero/sync                 # {status, syncPercentage, height}
curl https://insight.example.com/insight-api-zero/status?q=getInfo
```

### B.3 Using the API: limits and client behaviour

What an operator can tell API clients (miners, pools, exchanges, wallets). The
limits are the sample configuration's (§2.4, §6); a host may set others.

| Item | Behaviour |
|---|---|
| Requests per client address | 600 per 10 min, fixed window. Over the limit: 429 until the window ends. Headers `X-RateLimit-Limit` and `X-RateLimit-Remaining`. A CDN or nginx limit (§6.2) may refuse bursts earlier |
| `POST /tx/send` body | up to 200 kB, JSON or form-encoded. Above: 413. Split a larger consolidation into several transactions |
| Crawling | `/robots.txt` applies; crawlers that ignore it get 403 |
| Access | through the explorer's hostname. The server's own address is not a stable endpoint: a host behind a CDN may accept web traffic from the CDN only (§6.2), and it bypasses the CDN's protection and caching |

Client patterns and what to do:

- **`400 … Code:-25` right after a send.** A second version of a transaction that
  spends the same input is refused with code -25, often with no message text (with
  `common.js` of §7.12 it reads `Transaction rejected: it conflicts with a transaction
  already in the mempool`). The
  first version is in the mempool or the chain. Check it with
  `GET /insight-api-zero/tx/<txid>` instead of re-signing.
- **The same rejected transaction sent again and again.** A 413 or a -25 does not
  change on retry. Fix the transaction (size, inputs), do not loop.
- **A 5xx from `/tx/send`.** Check whether the transaction is known
  (`GET /tx/<txid>`); if not, send it again. A proxy fault returns 5xx before the
  node sees the transaction (§6.3).
- **High-volume polling and address sweeps.** Tens of thousands of requests a day,
  or `/addr/<addr>` for very many different addresses, run into 429. For that
  volume, run a node with `insightexplorer=1` and query it locally. For new
  transactions on your own addresses, use the websocket feed rather than polling.
- **socket.io.** Prefer the websocket transport. With HTTP long polling, a 504 after
  60 s means "reconnect", not an outage.
- **404 and 400 on paths that do not exist.** `/api/masternodes/…` is not part of
  this API; `/addr/undefined` means the client did not set the address. Check the
  API base (B.1) and how requests are built.

---

## Appendix C — UI bundle: what needs a rebuild

The UI serves the **built** bundles `public/js/*.min.js` and `public/css/main.min.css`,
not the `public/src/` tree. Regenerating them needs the 2018 toolchain (grunt 0.4.2,
bower 1.2.8 on Node 8.17.0), and a rebuild risks hard-to-detect regressions in the
served bundle (concatenation order, dependency drift) for cosmetic gain. The posture
is therefore: templates, `custom.css` and images change freely; controller logic
changes by hand-patching `main.min.js`; a full rebuild is declined unless that
posture is revisited.

### C.1 Served paths vs source (canonical)

The browser loads what `index.html` references — not the `public/src/` tree.
Bitcore serves `insight-ui-zero/public/` as static files under `/insight/`; there is
no dev-server transpile step in production.

| Path under `insight-ui-zero/public/` | Browser loads? | Grunt rebuild? | How deployed UI work ships |
|---|---|---|---|
| `views/**/*.html`, `index.html` | yes (runtime Angular templates) | **no** | edit file; reference copies in docs `samples/` |
| `css/custom.css`, `img/**` | yes | **no** | edit file; theme overlays `main.min.css` |
| `js/main.min.js`, `js/*.min.js`, `css/main.min.css` | yes (`index.html` script/link tags) | **normally declined** — hold upstream bundle | hand-patch min file **or** edit `public/src/` then `grunt compile` (C.6) |
| `public/src/js/**`, `public/src/css/**` | **no** (source only) | yes — output must land in `js/*.min.js` / `main.min.css` | not served until compiled or mirrored by a min-file hand-patch |

### C.2 How `index.html` wires the browser

At the bottom of `index.html` (and the matching live file), scripts load in fixed order:

1. `js/vendors.min.js` — third-party libs from `public/lib/` (bower output, concatenated by grunt)
2. `js/angularjs-all.min.js` — Angular stack slice
3. `js/main.min.js` — app module: controllers, services, directives, routing

Styles: `css/main.min.css` (grunt-built from `public/src/css/`), then **`css/custom.css`**
(one extra `<link>` added for Zero — not part of the upstream bundle).

Nothing under `public/src/` appears in those tags. Editing `public/src/js/controllers/currency.js`
on disk does **nothing** in a user's browser until its logic is copied into `main.min.js`
(by grunt or by hand).

Templates under `public/views/` are different: Angular loads them over HTTP when a route or
`ng-include` resolves (e.g. `views/includes/connection.html`). They are plain HTML on disk —
no concatenation step — which is why the zerod offline banner shipped without touching grunt.

### C.3 Why templates and `custom.css` need no build

- **Templates** — fetched at runtime; `$templateCache` and `ng-include` read the file the
  server already exposes. Change the HTML, deploy, hard-reload (and purge CDN if applicable).
- **`custom.css`** — additive stylesheet loaded *after* `main.min.css`. Overrides use the same
  class names the bundle already defines; `!important` is sometimes needed where upstream rules
  are specific. **`main.min.css` is never hand-edited** — re-tinting stays in `custom.css`.
- **Images / favicons** — static files; same deploy path as templates.

**Without editing `main.min.js` (or other `*.min.*` bundles):** templates, `index.html`,
`custom.css`, and static images. That covers every routine UI change shipped so far (connection
banner, theme, favicons, status copy). Footer *labels* in `currency.html` can change;
**controller logic** (e.g. what value `currency.factor` holds) lives only in `main.min.js`.

### C.4 When you must touch `main.min.js`

Use this decision guide before editing:

| You want to change… | Edit | Grunt? |
|---|---|---|
| Wording, layout, visibility in a `.html` view | `public/views/…` | no |
| Colours, spacing, navbar/search chrome | `public/css/custom.css` | no |
| Favicon, icons, static art | `public/img/…` | no |
| `$scope` / `$rootScope` behaviour, services, routing, filters | `public/js/main.min.js` (or `public/src/` + rebuild) | hand-patch: no; full rebuild: yes (declined) |
| Upstream LESS/CSS in the built theme | `public/src/css/` then rebuild | yes (declined) — prefer `custom.css` instead |

**Templates bind to scope names defined in `main.min.js`** (e.g. `currency.factor`, `sync.status`).
Changing the footer *text* is template work; changing what `factor` *is* when ZER is selected is
controller work and requires `main.min.js`.

### C.5 Hand-patching `main.min.js` vs `grunt compile`

Edits under `public/src/` do **not** reach the browser by themselves. Two ways to change
JS behaviour:

1. **`grunt compile`** after editing `public/src/` — regenerates `main.min.js` and
   related bundles from the full source tree. Full 2018 toolchain; **declined** for routine
   work (regression risk, above). Horizen's workflow: edit src, run grunt, commit the
   new `*.min.js` artifacts.
2. **Hand-patch `public/js/main.min.js`** — edit the served bundle directly (typically a
   unique find/replace inside a minified controller). **No grunt run**; the browser loads
   the patched file on next deploy. This is the practical hotfix path when rebuild is declined.

**Hand-patch workflow:**

- Locate the minified block with `grep` (must be a **unique** string — one match only).
- Apply the smallest change that mirrors what you would put in `public/src/…`.
- Commit **both** the min patch and the readable `public/src/` file when possible, so a
  future rebuild does not silently drop the fix.
- Smoke-test in browser: currency footer, routing, search — minified edits are easy to break
  with a missing comma or truncated identifier.
- No `node --check` on the bundle; syntax errors surface only at runtime.

**Misreadings to avoid:**

- *"Editing `public/src` affects the browser"* — **false** unless you also update `main.min.js`
  or run `grunt compile`.
- *"No grunt means no JS changes"* — **false** — hand-patching `main.min.js` is a JS change
  without grunt.
- *"Templates can fix controller bugs"* — **false** when the bug is the value bound to scope
  (factor regression), not the label around it.

So "no grunt rebuild" is true for templates/CSS/images. For controller fixes, the
alternative to grunt is **patch `main.min.js` on disk**, not skip the bundle.

### C.6 Rebuilding the bundle (declined by default)

A fresh `insight-ui-zero` clone is not build-ready. Before `grunt compile`:

| Step | Why |
|---|---|
| **Node.js v8.17.0** | Last 8.x; only supported runtime for this dependency tree (§1.3). Modern Node (e.g. v25) fails on native/gyp deps; Apple Silicon needs Docker or an x86/Node-8 environment. |
| **`npm install`** | Installs grunt, concat/minify plugins, and other devDependencies into `node_modules/` (absent in a bare clone). |
| **`bower install`** | Populates `public/lib/` with vendored Angular, Bootstrap, etc. A sparse clone may only have `zeroclipboard`; grunt cannot build `vendors.min.js` without the full bower tree. |
| **`grunt compile`** | Regenerates `public/js/{angularjs-all,main,vendors}.min.js`, `public/css/main.min.css`, and `public/src/js/translations.js`. Default `grunt` also watches; one-shot build uses `grunt compile`. |

Template/CSS-only deploys need **none** of the above. Hand-patching `main.min.js` also
needs none — only a text edit and deploy.

**What `grunt compile` consumes and produces.**

Rough data flow (upstream `Gruntfile.js` in `insight-ui-zero`):

```
bower install  -->  public/lib/          (Angular, Bootstrap, …)
public/src/js/   -->  grunt concat/uglify -->  public/js/main.min.js
public/src/css/  -->  grunt less/minify  -->  public/css/main.min.css
public/lib/      -->  grunt concat       -->  public/js/vendors.min.js
po/*.po          -->  grunt gettext      -->  public/src/js/translations.js  (also folded into main)
```

If `bower install` was skipped, grunt typically fails mid-task with missing files under
`public/lib/`. If `npm install` was skipped, `grunt` itself is not on PATH / not in
`node_modules/.bin/`. Both must succeed on **Node 8.17.0** before trusting output.

**After a rebuild (if ever run):** diff the three `public/js/*.min.js` and `main.min.css`
against the previous commit — expect large hunks even for small src edits. Smoke-test
routing, search, currency pulldown, and block/tx pages before promoting to production.
A silent concat order change can break Angular DI without a compile error.

**Build environment.** Node 8.17.0 is required; modern Node fails on the native
dependencies. Either a host with the nvm Node 8.17.0, working in a copy rather than
the served tree, or Docker `node:8.17.0`:
`docker run -v $PWD:/app -w /app node:8.17.0 sh -c 'npm install && bower install --allow-root && grunt compile'`.
