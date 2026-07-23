# Host Disk Clean-up & journald Capping

Procedure for the explorer host. Reclaims accumulated log/cache/snap waste and
applies bounded journald retention. Run as the admin; commands needing root use
`sudo`. Re-runnable — every step is idempotent.

Baseline at time of writing: `/` 126G, 75G used (62%); `/var/log` 4.8G, of which the
journal alone is 4.1G but only ~408M is live. Largest single reclaimable item after
the journal is snap (1.4G).

---

## 1. journald — cap and vacuum

The size/retention caps were never deployed: the on-disk
`/etc/systemd/journald.conf` has an empty `[Journal]` section, so the journal grew
unbounded (default cap is 10% of the fs ≈ 12.6G). Storage is persistent
(`/var/log/journal/` exists), so capping is the only thing missing.

Set the `[Journal]` section to:

```ini
[Journal]
SystemMaxUse=1G          # hard cap on disk used by the journal
SystemMaxFileSize=100M   # rotate individual journal files at this size
MaxRetentionSec=1month   # drop entries older than one month
```

Apply and reclaim:

```sh
sudo systemctl restart systemd-journald          # picks up the new caps
sudo journalctl --vacuum-size=1G                 # enforce the size cap now
sudo journalctl --vacuum-time=1month             # enforce the time cap now
journalctl --disk-usage                          # confirm <= 1G
```

`--vacuum-size` alone clears most of the ~3.7G of stale `.journal` files that
journald had dissociated but never reclaimed. Run both vacuum forms so the cap is
enforced immediately rather than waiting for the next rotation.

### Stale machine-id directory

A previous OS install left a second machine-id tree under the journal, ~17M, that
the current journald never writes to or counts:

```sh
ls /var/log/journal/                              # current = $(cat /etc/machine-id)
sudo rm -rf /var/log/journal/4d0724970c2542a790e98f181321a9be   # the old, non-current id
```

Confirm the directory you remove is **not** the one matching `cat /etc/machine-id`
before deleting.

---

## 2. Explorer flat log

The hand-launch `start.out` is outside the journal and grows unbounded; the journald
caps do not cover it. Truncate it (only while bitcore is not actively writing to it
under the hand-launch path — under systemd it is idle and safe):

```sh
ls -lh /home/ubuntu/zero/mynode/start*.out
: > /home/ubuntu/zero/mynode/start.out                       # truncate in place, keep the fd
rm -f /home/ubuntu/zero/mynode/start_*.out                   # remove rotated copies
```

Do not `rm start.out` if a hand-launched bitcore still holds it open — truncate
(`: >`) instead so the open fd keeps writing.

---

## 3. snap — drop retained old revisions

snap keeps old revisions of every package; `/var/lib/snapd` is 1.4G across multiple
`coreNN` bases. Disabled-but-retained revisions are pure waste.

```sh
snap list --all | awk '/disabled/{print $1, $3}'             # list retained old revs
# remove each disabled revision:
snap list --all | awk '/disabled/{print $1, $3}' | \
  while read name rev; do sudo snap remove "$name" --revision="$rev"; done
# then cap future retention to 2 (default is 3):
sudo snap set system refresh.retain=2
```

Do not remove active revisions or the `coreNN` bases that other snaps depend on —
the loop above only touches rows marked `disabled`. `certbot` and `go` are in use;
leave their active revisions alone.

---

## 4. Caches

```sh
sudo apt-get clean                                # /var/cache/apt/archives (already small)
sudo du -sh /home/ubuntu/.cache /home/ubuntu/.npm # ~44M + ~49M, owned by ubuntu
rm -rf /home/ubuntu/.npm/_cacache                 # npm cache; safe, refetched on demand
rm -rf /home/ubuntu/.cache/*                       # user cache
```

Run the `.cache`/`.npm` removals as `ubuntu` (no sudo) so ownership stays correct.
The npm cache is reproducible — do not confuse it with `node_modules`, which is the
deployed app and must not be touched.

---

## 5. apt state

```sh
sudo apt-get autoremove --purge                   # nothing removable today (single kernel)
sudo apt-get autoclean
```

Only one kernel is installed (`linux-image-4.15.0-76-generic`, the running one), so
there are no old kernels to reclaim. Re-check after any future kernel upgrade — old
kernels in `/boot` are a common reclaim target.

---

## 6. Verify

```sh
df -h /
sudo du -sh /var/log
journalctl --disk-usage
sudo du -sh /var/lib/snapd
```

Expected after: `/var/log` drops from 4.8G to roughly 1G + ~365M (nginx+atop);
journal at or under 1G; snapd noticeably smaller. None of this touches `~/.zero`,
`~/zero/BIN`, `~/zero/mynode/node_modules`, or any running service.

---

## What is NOT touched

- `~/.zero/` datadir, `debug.log` — node state; never a clean-up target.
- `~/zero/mynode/node_modules/` — the deployed app.
- `/var/log/nginx` (315M) — rotates via the distro's `/etc/logrotate.d/nginx`.
- `/var/log/atop` (50M) — atop's own rotation; leave it.
- Active snap revisions and `coreNN` bases in use.
