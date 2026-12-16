# Host Disk Clean-up

> **Superseded by [InsightSetup.md](InsightSetup.md) §5.5** (disk and logs); this
> earlier version is kept for history and is no longer updated beyond corrections.

Procedure for an explorer host: reclaims accumulated journal, snap and cache space.
Run as the admin; commands needing root use `sudo`. Every step is idempotent. None
of it touches the zerod datadir, `~/zero/BIN`, `~/zero/mynode/node_modules`, or any
running service.

Measure first and after:

```sh
df -h /
sudo du -sh /var/log /var/lib/snapd
journalctl --disk-usage
```

---

## 1. journald

The caps are part of the intended configuration:
[InsightSetup.md §5.5](InsightSetup.md#55-disk-and-logs) and the drop-in
[`config/journald.conf`](config/journald.conf) (2G, 30 days, 2G kept free). Check with
`ls /etc/systemd/journald.conf.d/` (systemd 237 has no `systemd-analyze cat-config`;
24.04 has). If they were missing,
install the drop-in, then reclaim at once instead of waiting for rotation:

```sh
sudo systemctl restart systemd-journald          # picks up the caps
sudo journalctl --vacuum-size=2G
sudo journalctl --vacuum-time=30day
journalctl --disk-usage                          # at or under 1G
```

A previous OS install can leave a second machine-id directory under
`/var/log/journal/` that journald neither writes nor counts. Remove only a
directory whose name differs from `cat /etc/machine-id`.

---

## 2. Hand-launch log

`start.out` (hand launch, InsightSetup.md §4.4) is outside the journal and grows
without bound. Truncate it in place rather than deleting it, so a process that still
holds it open keeps writing to the same file:

```sh
ls -lh ~/zero/mynode/start*.out
: > ~/zero/mynode/start.out
rm -f ~/zero/mynode/start_*.out                   # copies moved aside by bitcore_start.sh
```

---

## 3. snap — retained old revisions

snap keeps disabled old revisions of every package. Remove only rows marked
`disabled`; active revisions and the `coreNN` bases other snaps depend on stay.

```sh
snap list --all | awk '/disabled/{print $1, $3}' | \
  while read name rev; do sudo snap remove "$name" --revision="$rev"; done
sudo snap set system refresh.retain=2             # default 3
```

---

## 4. Caches

Run as the app user, without sudo, so ownership stays correct. The npm cache is
reproducible; it is not `node_modules`.

```sh
sudo apt-get clean
rm -rf ~/.npm/_cacache ~/.cache/*
```

---

## 5. apt

```sh
sudo apt-get autoremove --purge                   # also old kernels in /boot
sudo apt-get autoclean
```

---

## Not touched

- nginx logs — rotated by the distro's `/etc/logrotate.d/nginx`.
- atop logs — atop's own rotation.
