# Zero (ZER) Insight Block Explorer

Operations and engineering documentation for the Zero Insight block explorer — the
public block explorer for the Zero (ZER) chain, and the node it runs against.

**Audience:** specialty ops. Beyond the project lead, at most a handful of people
worldwide need this tree. General Zero users and builders stay in the node-repo
docs (**BUILD_ZERO**, **ZERO_COIN**, **README**); those keep only a short explorer
pointer, not this runbook.

## Introduction

The explorer is one Node process (`bitcore`, the `bitcore-node-zero` orchestrator
with the Insight API and UI) fronting one Zero full node (`zerod`), behind nginx.
The packages are a rename-fork of str4d's Zcash Insight, run on Node v8.17.0 against
a dependency tree frozen circa 2021; the posture is to maintain and harden the stack
in place rather than upgrade the runtime.

This documentation assumes an expert reader: a senior Linux administrator and
software engineer.

## Project status

| Item | Status |
|------|--------|
| **Public explorer** | Zero mainnet Insight; host names are not part of this repository |
| **Stack repos** | `insight-ui-zero`, `insight-api-zero`, `bitcore-lib-zero`, `bitcore-node-zero` |
| **Node backend** | `zerod` with `-experimentalfeatures`, `-insightexplorer`, `-txindex`; `-reindex` on first index enable |
| **Indexer scope** | Transparent **t-address** search via daemon addressindex RPCs; shielded z-addrs not indexed chain-wide |
| **Public docs** | Zero **README**, **BUILD_ZERO**, **ZERO_COIN** (Block explorer sections) |

## Documentation map

| Document / path | Holds |
|---|---|
| [README.md](README.md) | This overview and entry points |
| [InsightSetup.md](InsightSetup.md) | The reference: architecture, packages and lineage, configuration, supervision and failure design, install, operation, recovery, nginx, the code changes and known defects, developer notes, integrator API, UI bundle |
| [`config/`](config/) | Definitive configuration samples for the host that serves the explorer (`zerod`, `bitcore`, nginx, journald); placeholders and comment markers: InsightSetup introduction |
| [`error/`](error/) | Definitive copies of modified backend files, and corrected package READMEs; a host's `node_modules/` holds local deployments of them |
| [`samples/`](samples/) | Definitive copies of modified UI files under `insight-ui-zero/public/` |
| [`scripts/`](scripts/) | Explorer checks: `insight-smoke.sh` (read-only smoke test; host values in a config file, template `insight-smoke.conf.example`), `insight-txsize.sh` (`/tx/send` body limit), `insight-config-check.py` with `insight-config-check.map` (a host against `config/`, `error/`, `samples/`). Repository checks: `repo-public-scan.sh` (secrets and private names before a push), `repo-py3-check.py` and `repo-py3-inline.py` (Python version checks), `repo-script-inventory.py` (script inventory) |
| [InsightPort.md](InsightPort.md) | Lineage, versions and upgrade targets, sibling projects, build toolchain, product backlog |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Commit convention, pre-push scan, script checks, planned hooks |
| [InsightBlock.md](InsightBlock.md), [InsightFix.md](InsightFix.md), [Cleanup.md](Cleanup.md) | Superseded by InsightSetup (whole, §7, §5.5); kept for history |

Package source lives in the separate `zerocurrencycoin/*-zero` repositories.

## Start here, by role

**Administrator** — running `zerod` and `bitcore` on the host.

- Install from scratch: [InsightSetup §4.1](InsightSetup.md#41-installing-from-scratch)
- Operation (control, health check, updates, static deploys): [§4](InsightSetup.md#4-operations)
- Supervision, failure scenarios, monitoring: [§3](InsightSetup.md#3-supervision-and-failure-handling)
- Recovery (crashes, locks, warmup, hangs, disk, rollback): [§5](InsightSetup.md#5-recovery)
- **Never `npm install`/`ci` in the app directory** — live patches: [§4.5](InsightSetup.md#45-package-updates-and-live-patches)

**Developer** — working on the explorer code.

- Code changes, crash signatures, known defects: [§7](InsightSetup.md#7-code-changes-and-known-defects) and [`error/`](error/)
- Developer notes (ZMQ, connect/spawn, reconnection): [Appendix A](InsightSetup.md#appendix-a--developer-notes)
- UI bundle and what needs a rebuild: [Appendix C](InsightSetup.md#appendix-c--ui-bundle-what-needs-a-rebuild); UI files: [`samples/README.md`](samples/README.md)
- Packages, lineage, runtime constraints: [§1.2–1.3](InsightSetup.md#12-packages-and-lineage)

**Integrator** — building an app or wallet against the explorer API.

- Route prefix and endpoints: [Appendix B](InsightSetup.md#appendix-b--integrator-api)
