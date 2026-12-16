# Contributing

How changes to this repository are made, so that each one can later be squashed,
cherry-picked, or reapplied to another repository (the `zerocurrencycoin/*-zero`
packages, a host's private operations repository).

## Commits

- **One topic per commit**, complete in itself: the doc text, sample and script for
  the same change go together; unrelated topics stay apart even when made the same
  day. A topic that also changes a private host repository gets one commit there
  with the same subject.
- **Subject:** `<area>: <what changed>`, imperative, at most 72 characters. Areas in
  use: `nginx`, `units`, `journald`, `certs`, `limits`, `bots`, `checks`, `capture`,
  `platform`, `docs`, `incident`, `repo`, `scripts`.
- **Body:** say what the diff cannot show, in a few lines: why; what was verified and
  where (`validated on 18.04`, `untested`); whether it matches a live host or is
  design only; which earlier commit it corrects or extends; what to do when
  reapplying elsewhere. Do not restate the diff.
- **Trailers** for reintegration: `Pairs-with: <repo> <subject>`,
  `Supersedes: <short hash>`, `Platform: 18.04`.
- No dates beyond what the reason needs, no attribution lines, and no facts about a
  particular host: names, addresses, providers, accounts and measurements belong in
  that host's private repository.

## Before every push

```sh
scripts/repo-public-scan.sh . PRIVATE-PATTERNS    # tree and history; must say "working tree clean"
```

`PRIVATE-PATTERNS` is kept outside this repository (it lists what must not appear
here); without it, only the built-in secret and address patterns run.

## Scripts

Rules: InsightSetup.md, top ("Shell scripts are bash", "Python inside shell
scripts", "Scripts are Python 3"). Checks before commit:

```sh
bash -n scripts/*.sh
mkdir -p /tmp/inline && ls scripts/*.sh > /tmp/sh.list && scripts/repo-py3-inline.py /tmp/sh.list /tmp/inline
ls scripts/*.py /tmp/inline/s*.py 2>/dev/null > /tmp/py.list   # no snippets is fine
python3 scripts/repo-py3-check.py /tmp/py.list /tmp/py.json   # with the oldest and newest target python3
```

State the minimum Python version in the script when it is above the system
`python3` of a host it targets.

## Commit hooks (planned, not active)

Ideas:
- *pre-commit* (local, fast): scan only the staged diff with the public-scan
  patterns: refuse keys, credentials, tokens, non-local addresses and the private
  names. Also refuse files over a size limit and binaries outside an allow-list.
- *commit-msg*: enforce the subject form `<area>: …` of at most 72 characters;
  refuse `Co-Authored-By` and other attribution lines.
- *pre-push*: scan every outgoing commit (`git rev-list @{u}..HEAD`), or the full
  history for a branch with no upstream.
- *author check*: refuse commits whose author is not the configured identity.
- *server side*: GitHub secret scanning with push protection (free for public
  repositories); it catches known token formats, not names or addresses.

Steps when adopted:
1. Give `scripts/repo-public-scan.sh` the options `--staged` (scan `git diff --cached`)
   and `--range A..B` (scan commits), keeping one pattern list for all uses.
2. Put the hooks in `config/hooks/` (`pre-commit`, `commit-msg`, `pre-push`), each a
   few lines calling the scanner. They read the private pattern file from the path
   in `git config hygiene.patterns` and warn but proceed when it is absent, so
   public clones still work.
3. Enable per clone: `git config core.hooksPath config/hooks` (`git clone` does not
   copy hooks).
4. Test: stage a file with a fake key, a fake address and a bad subject; each hook
   must refuse. `git commit --no-verify` is the deliberate bypass.
5. Enable secret scanning and push protection in the repository settings.
