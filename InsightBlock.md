# Zero (ZER) Insight Block Explorer — Operations Reference

> **Superseded by [InsightSetup.md](InsightSetup.md)**, the current reference; this
> earlier version is kept for history and is no longer updated beyond corrections.

> **Audience:** admins and developers of the Zero Insight explorer (bitcore, nginx,
> host lifecycle). zerod internals and flag semantics: `ZeroStruct.md` in the Zero
> node repository.
> Project overview and documentation map: [README.md](README.md).

**Intended vs actual.** This document describes the *intended* configuration and
behaviour, and gives the command that checks each point on a real host. It does not
record what any host is running — that changes without this file changing, so check
with the commands given. Behaviour reasoned from code but not yet tested is marked
*untested*.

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
is to maintain in place, not upgrade (walls and versions: InsightPort.md §2).

```sh
zero-cli getnetworkinfo | grep -E '"version"|subversion'   # zerod build
systemctl show -p MainPID --value bitcore                   # bitcore PID (see §4.4)
```

### 1.1 Ports

| Purpose | Process | Port | Bind | Set in |
|---|---|---|---|---|
| P2P | zerod | 23801 | all | `port=` zero.conf |
| RPC | zerod | 23811 | `127.0.0.1` (follows `rpcallowip=127.0.0.1`) | `rpcport=` zero.conf |
| ZMQ rawtx + hashblock | zerod | 28332 | `127.0.0.1` | `zmqpub*=` zero.conf |
| Insight HTTP | bitcore | 3001 | all | `port` bitcore-node.json |
| HTTP / HTTPS | nginx | 80 / 443 | all | nginx vhost |

All are the conventional defaults. Both ZMQ topics share one port on purpose (Appendix A.1).
nginx is the only surface meant to be reachable from outside.

```sh
sudo ss -ltnp | grep -E ':(23801|23811|28332|3001|80|443)\b'
```

---

## 2. Files and configuration

### 2.1 Layout and ownership

| Item | Path | Owner, mode | After editing |
|---|---|---|---|
| zerod binaries | `~/zero/BIN/{zerod,zero-cli,zero-tx}` — hand-placed, apt never touches them | ubuntu | restart zerod |
| Node runtime | `~/.nvm/versions/node/v8.17.0/bin/node` (§2.2) | ubuntu | — |
| datadir | `~/.zero/` — `zero.conf`, `zerod.pid`, `.lock`, `chainstate/`, `blocks/`, `blocks/index/`, `debug.log` | ubuntu, dir 750, `zero.conf` 640; zerod's own files 600, its subdirs 700 | restart zerod |
| bitcore app | `~/zero/mynode/` — `bitcore-node.json`, `node_modules/`, `bitcore_start.sh`, `bitcore-node.json.spawn.bak` | ubuntu | restart bitcore |
| units | `/etc/systemd/system/{zerod,bitcore}.service` | root, 644 | `sudo systemctl daemon-reload` |
| nginx vhost | `/etc/nginx/sites-available/default` (enabled by symlink) | root | `sudo nginx -t && sudo systemctl reload nginx` |
| journald | `/etc/systemd/journald.conf` | root | `sudo systemctl restart systemd-journald` |
| TLS | `/etc/letsencrypt/live/**` (Certbot) | root, keys 600 | — |

Both daemons run as `ubuntu` (`User=` in the units), never root: the explorer parses
untrusted network data. They are *system* units in `/etc/systemd/system/` — user units
would stop at logout. A unit is started at boot only if **enabled** (symlinked into
`multi-user.target.wants`); **active** means running now. The two states are
independent. `mynode` is the placeholder name from upstream's
`bitcore-node create mynode`; it has no other meaning.

[`config/`](config/) holds samples of the intended files. Nothing on a host reads
them; compare against the live copies:

```sh
cd config        # in a checkout of this repository
diff bitcore.service /etc/systemd/system/bitcore.service
diff zerod.service   /etc/systemd/system/zerod.service
```

### 2.2 Node runtime

The service runs the absolute nvm path; systemd's PATH does not include nvm, and the
system `/usr/bin/node` (v8.10.0) must never be used. In shells, `~/.bashrc` usually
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
| `rpcallowip` | `127.0.0.1` | confine RPC to loopback |
| `rpcport` / `port` | `23811` / `23801` | §1.1 |
| `rpcuser` / `rpcpassword` | secret | must match bitcore-node.json |
| `zmqpubrawtx` / `zmqpubhashblock` | `tcp://127.0.0.1:28332` | bitcore's event feed |

**Suggested**

| Key | Value | Notes |
|---|---|---|
| `rpcworkqueue` | `1024` | default 16 gives "work queue depth exceeded" 500s under API bursts |
| `dbcache` | `800` (4 GiB host) – `2048` (8 GiB) | MiB; sizing in `ZeroStruct.md` §4.3 |
| `uacomment` | `bitcore` | optional |
| `showmetrics` | `0` | no console screen on servers |

**Never in `zero.conf`:** `reindex=1` (it would rebuild on every start). Run
`zerod -reindex` once, by hand, when first enabling the index flags on an existing
datadir or repairing after a dirty shutdown. Set the index flags before the first
sync; flipping them later forces a full rebuild (`ZeroStruct.md` §13).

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

systemd 237 (Ubuntu 18.04) traps: `StartLimit*` must sit in `[Unit]` — in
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
   retries the tip load with a doubling delay from 5 s, capped at 160 s, 10 attempts
   (about 13 min), then gives up with one `error` line. *Known defect:* the delay is
   currently ignored, so the attempts run back to back — InsightFix.md §3.
2. **systemd.** After giving up, bitcore exits non-zero (`lib/scaffold/start.js`;
   upstream exited 0) and is restarted after 30 s, up to the start limit.

A wait longer than both budgets leaves bitcore `failed` until someone starts it;
for an initial sync, follow §5.3.

### 3.3 Failure scenarios

Expected behaviour of the design in §3.1. Each row names what recovers it and what
would notice.

| # | Scenario | What happens | Recovery | Detection |
|---|---|---|---|---|
| 1 | Boot | Both start; bitcore after zerod's start job, usually during warmup; it retries (§3.2) | automatic within bitcore's budget | §4.3 after any reboot |
| 2 | zerod running, bitcore not (stopped, or `failed` after the start limit) | nothing starts bitcore; nginx returns 502 | `sudo systemctl reset-failed bitcore; sudo systemctl start bitcore` | external check (§3.5) |
| 3 | bitcore starts while zerod is stopped, failed or reindexing | bitcore retries, exits non-zero, restarts every 30 s, then `failed` | start zerod; when it answers, row 2 | unit-failure hook (§3.5) |
| 4 | zerod crashes while bitcore runs | systemd restarts zerod after 15 s; bitcore stays up, logs RPC errors, UI shows the zerod-offline banner, API calls fail during the gap | *untested:* bitcore resumes by itself — RPC opens a new connection per request, the ZMQ subscriber reconnects, and RPC errors are logged rather than thrown | health check (§3.5) |
| 5 | zerod stopped or restarted on purpose | as 4; bitcore is not stopped or restarted with it | `systemctl start zerod`; stop bitcore first if a 502 is preferred to the banner | — |
| 6 | bitcore crashes | `Restart=always` relaunches after 30 s; zerod unaffected | automatic; repeated crashes end in `failed` (row 2) | `NRestarts`, unit-failure hook |
| 7 | Either process hangs (alive, not working) | systemd sees it as running and does nothing | §5.4 | health check only |
| 8 | Host, network, nginx, TLS or Cloudflare failure | — | provider console, nginx/certbot | external check only |

Row 4 must be confirmed by test before it is relied on: stop zerod, start it again,
and check that bitcore's `/sync` height follows the next block without a bitcore
restart.

### 3.4 Why bitcore has no `Requires=`/`PartOf=zerod.service`

| Directive | Effect | Assessment |
|---|---|---|
| `Requires=` | starting bitcore also starts zerod; explicit stop of zerod stops bitcore; if zerod's start job fails, bitcore's start is cancelled as a dependency failure | Harmful. `Restart=` does not retry a dependency failure, so bitcore stays down even after zerod recovers on its own. It also undoes a deliberate zerod stop whenever bitcore restarts. |
| `PartOf=` | a stop or restart of zerod is applied to bitcore too. systemd performs an automatic restart after a crash as a restart job, which also propagates (systemd ≥ 254 offers `RestartMode=direct` to suppress this) — *untested on 237* | Useful only if bitcore cannot resume by itself (row 4). Otherwise it adds a bitcore restart during zerod's warmup, which relies on §3.2, and a 502 where the banner would do. |
| `After=` alone | ordering at start and shutdown | Keeps bitcore independent: it survives a zerod outage, shows the offline banner instead of a 502, and resumes when zerod returns (row 4, *untested*). |

Design: `After=` only. If the row-4 test shows bitcore does not resume, add
`PartOf=zerod.service`. Never add `Requires=`. Hangs need the health check (§3.5)
either way.

### 3.5 Monitoring and alerting

Error lines in the journal reach nobody unless something forwards them. There are
three layers, each catching what the others cannot:

1. **External HTTP check (off host).** A hosted uptime service polls
   `https://explorer.example.com/insight-api-zero/sync` every 1–5 min, expects
   `"status":"finished"`, and emails on failure. It is the only layer that sees rows
   2 and 8 — host, network, nginx, TLS, Cloudflare. It needs no host change.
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
   lines. It fires when a unit lands in `failed`: the start limit is hit (rows 3 and
   6), or zerod exits non-zero and does not come back.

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
   `insight-api-zero`, `insight-ui-zero`). Commits and pins: InsightPort.md §1.
4. **UI build:** `insight-ui-zero` ships as source. bower 1.2.8 and grunt 0.4.2 must
   run inside it before the UI renders (InsightPort.md §6).
5. **bitcore-node.json:** copy the sample, fill in the RPC credentials (§2.4). Keep
   a spawn variant as `bitcore-node.json.spawn.bak` (§5.6).
6. **Units and system config:** copy the units, then `sudo systemctl daemon-reload`.
   Enable and start zerod first: `sudo systemctl enable --now zerod`. On a new
   datadir, wait out the initial sync (§5.3), then
   `sudo systemctl enable --now bitcore`. Install `journald.conf` (§5.5), the nginx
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
cd ~/zero/mynode && ./bitcore_start.sh > start.out 2>&1 &
```

`bitcore_start.sh` runs `node ./node_modules/bitcore-node-zero/bin/bitcore-node start`.
`start.out` is the only log on this path; move an old one aside rather than
overwrite it. bitcore rewrites its argv to `bitcore`, so `pgrep -f bitcore-node`
finds nothing. Use `systemctl show -p MainPID --value bitcore`, or the parent of a
spawned zerod.

### 4.5 Package updates and live patches

`~/zero/mynode/node_modules` carries hand patches that are not in the upstream
packages; any tree-changing npm command drops them, and `npm ci` deletes the
directory first. The patched files are listed in the InsightFix.md changed-file
manifest, with reference copies in [`error/`](error/). Keep a short lock note next
to `package.json` that names them and the guards below.

| Guard | Where | Stops | Bypass |
|---|---|---|---|
| `preinstall` script | `~/zero/mynode/package.json` | `npm install` from any shell | `ALLOW_NPM_INSTALL=1` |
| `npm()` wrapper | `~/.bashrc`, armed by `.npm-locked` | tree-changing subcommands, interactive bash only | `command npm …` |
| snapshot | `~/zero/mynode/SAVE/node_modules.<date>.tgz` | — (recovery) | — |

A non-interactive `npm ci` passes both guards; recover from the snapshot.

**Patching a live file:** back up the file, edit it, `$NODE --check` it, copy the
result to [`error/`](error/), add it to the lock note, then take a fresh
snapshot. Restart bitcore to load the change.

**Updating packages** touches only bitcore, never zerod or the datadir:

```sh
cd ~/zero/mynode
cp bitcore-node.json bitcore-node.json.$(date +%Y%m%d-%H%M%S)
sudo systemctl stop bitcore
tar -czf SAVE/node_modules.$(date +%Y%m%d).tgz node_modules package.json package-lock.json bitcore-node.json
# update the packages to the target commits:
ALLOW_NPM_INSTALL=1 command npm install
# re-apply every patch in the InsightFix.md manifest; rebuild the UI if its bundle changed (§4.1 step 4)
sudo systemctl start bitcore
```

Then run §4.3 and the fix-specific checks in InsightFix.md §6. If anything fails,
restore the snapshot. Keep the previous install until the update has run clean for
a while.

### 4.6 Platform upgrades

- **OS, nginx, systemd (apt):** `~/zero/BIN` and the nvm Node are unaffected.
  A systemd upgrade can change directive semantics (§3.1 traps); run
  `systemd-analyze verify` on both units afterwards.
- **Node and npm tree:** Node 8 → 10 is a wall (native rebuilds of zeromq,
  leveldown, secp256k1). Treat each dependency bump as its own test-gated change
  (InsightPort.md §2).

Sequence:
1. Note the height.
2. Snapshot the configs and units.
3. Stop bitcore, then zerod.
4. Upgrade.
5. Verify the units.
6. Start zerod, wait for RPC, start bitcore.
7. Run §4.3.

---

## 5. Recovery

### 5.1 Reviewing a crash

```sh
journalctl -u bitcore -b --no-pager | tail -n 80
systemctl show bitcore -p NRestarts -p Result -p ExecMainStatus
tail -n 200 ~/.zero/debug.log                # zerod
```

Match the signature against InsightFix.md §1.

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

An initial sync or reindex takes hours — far beyond bitcore's retry budget. Keep
bitcore out of it:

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

The journal is the only bitcore log. It is persistent (`/var/log/journal/`), and by
default it may grow to 10 % of the filesystem. The intended caps are in
[`config/journald.conf`](config/journald.conf): 1G total, 100M files, one month.

```sh
df -h /; journalctl --disk-usage
du -xh /home/ubuntu /var/log 2>/dev/null | sort -rh | head -20
```

nginx logs rotate via the distro. Reclaiming journal, snap and cache space:
[Cleanup.md](Cleanup.md). zerod's own log is managed with zerod (see its
documentation).

A full disk can stop zerod mid-write. Free space, start zerod, and if it will not
start clean, use `-reindex`.

### 5.6 Rollback to spawn mode

In spawn mode bitcore launches and owns zerod as a child — the legacy setup. It is
hazardous:
- A bitcore crash orphans its zerod.
- The next bitcore start launches a second zerod against the same datadir.
- That collides on the lock and spirals into EMFILE (InsightFix.md §4).

Use it only as a last-resort rollback. `bitcore-node.json.spawn.bak` is the anchor.

```sh
sudo systemctl disable --now bitcore zerod
zero-cli stop 2>/dev/null; sleep 5
cd ~/zero/mynode && cp bitcore-node.json.spawn.bak bitcore-node.json
./bitcore_start.sh > start.out 2>&1 &
```

The datadir is not modified. `enable --now` on both units reverses it (§4.1 step 6).

---

## 6. nginx

The sample vhost [`config/nginx-default`](config/nginx-default) is what we run, not
a requirement. Any proxy to `127.0.0.1:3001` that keeps the `/insight` and
`/insight-api-zero/` paths works.

- TLS uses Certbot certificates under `/etc/letsencrypt/live/`.
- `/` returns 301 to `/insight`; everything else goes by `proxy_pass` to
  `127.0.0.1:3001/`.
- No proxy timeout, buffering or body-size overrides. The default
  `proxy_read_timeout 60s` suits short JSON; raise it only if long address-history
  calls hit it.

```sh
sudo nginx -t && sudo systemctl reload nginx
curl -sI https://explorer.example.com/insight/ | head -1
```

Certificate renewal. nginx may serve several Certbot lineages, the explorer's and
those of other sites on the host. Cloudflare in Full (strict) mode answers 526 when
the origin certificate has expired. Certbot renews on its timer, but nginx keeps
serving the old certificate until it is reloaded, so a renewal that is never loaded
takes the names down once the old certificate expires. Each lineage therefore needs
a deploy hook:

```bash
sudo certbot certificates                       # lineage names and expiry dates
sudo certbot reconfigure --cert-name <name> --deploy-hook "systemctl reload nginx"
sudo certbot renew --dry-run
```

On certbot older than 2.3, put an executable script running `systemctl reload
nginx` in `/etc/letsencrypt/renewal-hooks/deploy/` instead; it applies to every
lineage. Without the hook, reload nginx by hand after each renewal, before the
old certificate expires.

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

That is the basis for §3.3 row 4, which is still *untested*.

Crash signatures and their fixes: InsightFix.md.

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
curl https://explorer.example.com/insight-api-zero/sync               # {status, syncPercentage, height}
curl https://explorer.example.com/insight-api-zero/status?q=getInfo
```
