# InsightPort — Lineage, Ecosystem Status, Component Versions & Porting

**Zero stack status:** The four `zerocurrencycoin/*-zero` repos are maintained for Zero mainnet.

This document covers **where the code came from, what state the in-family Insight
ecosystem is in, which upgrades are possible, and what is worth porting in**. What to
run and how (packages, pins, runtime, configuration, the UI bundle) is in
[InsightSetup.md](InsightSetup.md); this file does not repeat it.

---

## 1. Packages

The five `zerocurrencycoin` packages, their roles, how they are pinned and the
`package.json` dependency block: InsightSetup §1.2.

---

## 2. Upgrade targets

Runtime requirements and library pins (with their targets): InsightSetup §1.3. This
section is the upgrade path beyond them.

### 2.1 Node upgrade — target and constraints

Node 8.17 bundles OpenSSL 1.0.2; moving off it is the central upgrade. Targets:

| Target | What it buys | Cost |
|---|---|---|
| Node 10 | OpenSSL 1.1.1 — the crash #4 cert problem (InsightSetup §7.5) resolves at the runtime level | native rebuilds of `zmq`, `bufferutil`, `utf-8-validate`; `Buffer` API cleanup |
| Node 14 | longer support runway than 10 | same native-rebuild + Buffer work as 10 |

Why 8→10 is the substantive jump: InsightSetup §1.3 ("The Node wall"). The expired
AddTrust root (2020-05-30) is handled in the application (InsightSetup §7.5); a Node
10+ move would also handle it in the runtime, and the two are independent.

Migration is **not started**; v8.17.0 is the required runtime. The sequence is
brief and unverified: isolated build env at the candidate Node, rebuild the three
native addons there, `Buffer` sweep, run the lib test suites, parse-replay real
Zero blocks/txs (shielded included) and confirm hashes round-trip identical, then
stage to the host with a held rollback. Any round-trip diff stops the move.

Porting from siblings does not modernize this: Pirate (the primary porting source)
pins the same `bn.js =2.0.4`, `elliptic =3.0.3`, `lodash =3.10.1`, and `node
>=0.12.0` engines. Cherry-picks get chain logic, not a runtime or dependency
upgrade.

---

## 3. Fork lineage & upstream status

### Lineage
```
str4d/*-zcash  →  …  →  ProphetAlgorithms/*  →  zerocurrencycoin/*  (what runs in production)
```
- The **direct parent / real upstream is `ProphetAlgorithms/*`**, not str4d and not
  zerocurrencycoin. ProphetAlgorithms is the last active maintainer of *this* lineage.
- All forks default to branch `master`.

### Divergence from upstream
`zerocurrencycoin` and `ProphetAlgorithms/master` have each moved since the fork.
**Both directions matter** — the forks have *diverged*, not merely fallen behind.
A blind merge would **regress** Zero-specific features.

### What UPSTREAM has that Zero lacks (candidate improvements)
- **bitcore-node-zero**: `bitcoind.js` spawn/retry fixes, `bitcoin.conf`/`default-base-config.js`
  updates, docs (`upgrade.md`, `development.md`). *Compare with the startup retry of InsightSetup §7.6.*
- **insight-api-zero**: `currency.js` price-API rewrite, `charts.js`/`status.js`/`transactions.js`
  fixes, `saplingblocks.js` handling. (diffstat: ~9 files, +73/-58)
- **insight-ui-zero**: UI/CSS refresh, new assets, i18n (`de_DE`, `es`, `ja` `.po`), currency display.
- **bitcore-lib-zero**: `networks.js` fixes; sapling/witness primitives
  (`spenddescription.js`, `outputdescription.js`, `jsdescription.js`).

### What ZERO has that upstream lacks (would be lost in a naive merge)
From `zerocurrencycoin` ahead-commits (mostly insight-api):
- **CoinGecko** price feed (`update currency.js to use coingecko`)
- **`getsupply`** endpoint + **zeronode stats**
- Sapling/Overwinter support commits, `getSaplingBlocks`, `getsaplingwitness`, `finalsaplingroot`
- `transformInvTransaction` fixes

Caution: Upstream's `currency.js` rewrite **conflicts** with Zero's CoinGecko work — needs a
manual 3-way reconcile, NOT a merge.

**ProphetAlgorithms upstream:** all four `*-zero` repos on `master` are effectively frozen since **May 2021** (Dependabot side branches excepted).

## 4. Parallel Zcash-family projects (comparative)

### The "Insight fork" (term used throughout)

Nearly every Zcash-clone explorer is the same codebase: the str4d/Zcash port of BitPay's Insight stack, four coupled npm packages — `bitcore-lib-*` (parsing primitives), `bitcore-node-*` (full-node orchestrator that spawns the coind), `insight-api-*` (REST API), and `insight-ui-*` (web frontend). Each project suffixes the coin name (`-zero`, `-pirate`, `-zen`, `-zclassic`) and patches it for their chain. In the table below, "Insight fork" means that whole four-repo stack; the Stack column only flags where a project deviates (a different stack, extras, or none).

### Caveat on "last commit" dates

GitHub `pushedAt` and a single recent commit do not mean a repo is actively maintained. Verify what the recent activity actually is before judging. Examples found here: ProphetAlgorithms looked alive at 2026-02-22 but it was a lone Dependabot bn.js bump on a side branch (master frozen 2021); Ycash repos show recent dates but much is automated/dependency churn; Horizen's 2024 commits are ZEN sidechain/pool config, not portable fixes. The status column reflects what the commits contain, not just their dates.

### Unified table

Org links the GitHub organization home; Insight repos names the specific repos (or what is used instead).

| Project (coin) | Org | Insight repos / stack | Stack | Status (verified) |
|---|---|---|---|---|
| Zero (ZER) — ours | [zerocurrencycoin](https://github.com/orgs/zerocurrencycoin/repositories) | `bitcore-lib-zero`, `bitcore-node-zero`, `insight-api-zero`, `insight-ui-zero` | Insight fork | **Active**; mainnet explorer in service |
| upstream of ours | [ProphetAlgorithms](https://github.com/ProphetAlgorithms) | same four `*-zero` repos | Insight fork | Master frozen May 2021; only a Dependabot side-branch since |
| Zclassic (ZCL) — our ancestor | [z-classic](https://github.com/z-classic) | `bitcore-lib-zclassic`, `bitcore-node-zclassic`, `insight-api-zclassic`, `insight-ui-zclassic` | Insight fork | Dead since Feb 2018 (pre-Sapling) |
| Pirate Chain (ARRR) | [PirateNetwork](https://github.com/PirateNetwork) | `bitcore-lib-pirate`, `bitcore-node-pirate`, `insight-api-pirate`, `insight-ui-pirate` | Insight fork | Active; api 2024-10 commit is real tx-parsing work (tx v5) |
| Horizen (ZEN) | [HorizenOfficial](https://github.com/HorizenOfficial) | `bitcore-lib-zen`, `bitcore-node-zen`, `insight-api-zen`, `insight-ui-zen` | Insight fork | Maintained to 2024, but recent commits are ZEN sidechain/pool config; **migrated off PoW to Base/EVM July 2025 — no longer a reference** |
| Komodo + asset chains | [KomodoPlatform](https://github.com/KomodoPlatform) · [DeckerSU](https://github.com/DeckerSU) | Insight plus custom komodod dev branch (txindex/addressindex/timestampindex/spentindex/zmq) plus Electrum for search; `komodo-explorers-install` | Insight + extras | Maintained via install scripts |
| TENT (TENT, formerly SnowGem/XSG) | [TENTOfficial](https://github.com/TENTOfficial) | `tent-insight`, `insight-api-tent`, `insight-ui-tent`, `bitcore-node-tent`, `bitcore-lib-tent` | Insight fork | Genuine Zcash-family Insight fork; frozen 2020-2022 (api last pushed 2022-10); no open issues/PRs |
| Hush (HUSH) | [MyHush](https://github.com/MyHush) | `TheTrunk/explorer-hush` — Iquidus Explorer 1.6.1 (MongoDB) | Different stack (not Insight) | Older/simpler |
| Firo (FIRO, formerly Zcoin/XZC) | [firoorg](https://github.com/firoorg) | No Insight/bitcore; Bitcoin-derived node | Not a Zcash/Equihash fork | Out of family; Bitcoin lineage, FiroPOW (ProgPOW), Spark/Lelantus, not Sapling |

On TENT (formerly SnowGem / XSG): this is a genuine member of the family. The TENTOfficial org carries the full Insight fork (`tent-insight`, `insight-api-tent`, `insight-ui-tent`, `bitcore-node-tent`, `bitcore-lib-tent`), all original (not GitHub forks) repos seeded from the same str4d/Zcash Insight lineage. They are frozen (bitcore repos 2020-12, insight-api last pushed 2022-10) with no open issues or PRs, so it is a portable-in-principle sibling but offers nothing newer than what Pirate already has.

On Firo (formerly Zcoin / XZC): included for completeness, but it is NOT in the Zcash/Equihash family and is not a porting candidate. Firo is a Bitcoin-derived chain — its privacy comes from the Spark protocol (and earlier Lelantus/Sigma/Zerocoin), its Proof-of-Work is FiroPOW (a ProgPOW variant), and it uses LLMQ ChainLocks. It has no Sapling, no Equihash, and no bitcore/Insight repos. Do not treat Firo code as relevant to Zero's Sapling/Equihash stack.

### Maintenance ranking of portable Insight siblings (most to least useful as a source)

1. Pirate (ARRR). `insight-ui-pirate` pushed 2026-06-11, `insight-api-pirate` 2024-10-13, `bitcore-lib-pirate` 2024-11-01. The recent api commit is "add transaction version 5" — genuine tx-parsing/consensus work — plus Sapling handling (`saplingblocks.js`, `witness.js`). Closest architectural match to Zero (privacy-default Sapling). Branches: `master`, `generic-ui`, `saplingroot`. Primary porting source.
2. Horizen (ZEN). `insight-api-zen` 2024-02-29, `insight-ui-zen` 2023-02-09, from a funded org with the most professional codebase. But its distinctive recent commits are ZEN-specific config, and it has since left the PoW chain entirely (below), so it is a one-time selective-scavenging source, not a main line.
3. Zclassic (ZCL). Zero's literal ancestor, but the explorer repos are frozen Feb 2018 (pre-Sapling). Historical reference only.

### Does Horizen have relevant fixes not in Pirate? Largely no.

From the actual recent commit logs:

- Horizen `insight-api-zen` (to 2024-02): recent work is almost entirely ZEN-chain config — "Add Gobi/PreGobi sidechain names", "add Horizen EON as a known sidechain", `sidechains.json` id updates, and `pools.json` mining-pool refreshes. These are EON/Gobi sidechain and pool metadata, not portable bug/security fixes, and they do not apply to Zero (Zero has no sidechains).
- Pirate `insight-api-pirate` (to 2024-10): newest commit is "add transaction version 5" — real tx-parsing/consensus work — plus Sapling handling.

Conclusion: Horizen is the best-engineered sibling and worth scanning for clean generic fixes in `bitcore-lib-zen`/`bitcore-node-zen` (parsing, spawn, networks), but its distinctive recent activity is ZEN-specific. Pirate remains the primary porting source.

### 4.1 Open issues and pending PRs

Nothing security- or consensus-relevant was found unmerged in the Zero or Pirate
Insight repos; the value in Pirate is its merged history (tx v5, Sapling handling).

### 4.2 Visual / UX improvements to pick up

No in-family Insight fork offers a UI to copy. Zero's `insight-ui-zero` is AngularJS ~1.5.8 + Bootstrap ~3.1.1 (both end-of-life), built with bower 1.2.8 + grunt 0.4.2. Every sibling still on Insight runs the same front end: Pirate's live explorer ([explorer.pirate.black](https://explorer.pirate.black/)) is the identical AngularJS Insight UI, its recent `insight-ui-pirate` commits are translations (2025) and a donation button (2021); TENT/SnowGem ([explorer.snowgem.org](https://explorer.snowgem.org/)) is the same UI again. Horizen is out of the comparison: as of July 2025 it migrated off its PoW chain to Base (EVM L3), ZEN is now an ERC-20, and its explorer is a Blockscout EVM instance — a different data model with nothing to port to a UTXO/Sapling chain.

The reference for modern patterns is Nighthawk's [`nighthawk-apps/zcash-explorer`](https://github.com/nighthawk-apps/zcash-explorer) — Elixir + Phoenix (~151 commits), behind [mainnet.zcashexplorer.app](https://mainnet.zcashexplorer.app/). A different stack (Phoenix, not Node/Angular), so a design reference, not a cherry-pick source.

Concrete UI/UX patterns worth adopting (most observed on zcashexplorer.app, all implementable on the existing Insight UI without a full rewrite):

1. Pool-balance hero stats on the homepage. zcashexplorer.app leads with the shielded-pool total (e.g. Orchard pool ZEC), total blocks, mempool count, and chain size as large cards. Zero already computes `getsupply`/zeronode stats and Sapling data server-side — surfacing a "shielded pool / transparent supply" headline card is mostly a front-end add on data the API already has.
2. Transaction-type badges with clear icons/labels. zcashexplorer.app tags every tx as Coinbase, Shielded (shows 0.0 public), Public/transparent, or Deshielding (z→t). A shielded vs transparent vs coinbase badge is the single highest-value readability improvement for a privacy chain and maps directly onto data Zero's parser already exposes.
3. Dark theme with a single brand accent. The modern look is a dark background plus one accent color (Zcash uses orange #ff7100); Zero would use its own brand color. This is a CSS/theme swap on the existing UI, not a framework change.
4. Relative timestamps ("12 min ago") alongside absolute, and compact recent-blocks / recent-tx tables with height, hash, age, tx count, size, value columns.
5. Operator/utility surface: explicit mempool view, node-status page, broadcast-transaction, and verify-message in a sidebar — Zero's Insight UI already has broadcast/verify, but they are buried; promoting them and adding a node-status page matches the modern layout.
6. Mobile-first responsive layout. Bootstrap 3.1.1 is technically responsive but the 2018 theme is not tuned for phones; a responsive pass is worthwhile regardless of framework.

Mapping these against the build posture (§6.3), there are three tiers, not two:

- **No-build (what we actually do): theme + colour via the `custom.css` overlay and
  any change confined to `public/views/**/*.html` templates.** Dark theme, brand
  accent, and template-level relabeling land this way with no grunt rebuild. This is
  the near-term move and is independent of the Pirate cherry-picks below.
- **Needs the declined rebuild: new components driven by `public/src` controllers** —
  tx-type badges, pool-balance hero cards, relative-timestamp directives, compact
  recent-blocks tables. These require regenerating `main.min.js`/`main.min.css`, which
  §6.3 deliberately declines (open-ended regression risk for cosmetic gain). Out of
  scope unless that posture is revisited.
- **High effort: stand up Nighthawk's Phoenix `zcash-explorer`** (or a fork) pointed
  at zerod. A modern UI, but a separate deployment in a new language stack whose
  RPC/index expectations would need checking against zerod — a replatform, not a
  near-term refresh.

Note: shielded transactions intentionally hide sender/recipient/amount, so no UI improvement changes what is visible for z-address activity — the gain is in clearly labeling what is shielded vs transparent and in surfacing pool-level aggregates, which is exactly what the modern explorers do well.

---

## 5. Options & recommendation for Zero

1. **Best near-term — harvest Pirate's commits.** Pirate runs Zero's identical stack, is
   actively maintained, and is the closest *architectural* match (privacy-default Sapling).
   Their 2024–2026 fixes are the closest thing to a "modern Zero Insight." Low-risk, same
   architecture, no rewrite.
   → Next step: clone `PirateNetwork/{insight-ui,insight-api,bitcore-lib}-pirate` alongside
   ours and produce a portable-commit diff.

2. **Also mine Horizen selectively (one-time).** `HorizenOfficial/*-zen` was the best-maintained Insight
   sibling and likely has the cleanest bug/security fixes in its older library layers.
   **Port selectively** — it carries ZEN-specific concepts (sidechains EON/Gobi,
   secure/super nodes) that don't apply to Zero, and the chain itself has since left PoW
   for Base/EVM, so this is a scavenge, not a relationship.

3. **Medium-term — adopt Komodo's deployment model, WITH CARE.** `zerod` already needs Insight
   indexes (txindex/addressindex/timestampindex/spentindex/zmq). Komodo's
   `komodo-explorers-install` automation + Electrum-for-search is a more maintainable
   deployment pattern than the current manual `bitcore_start.sh > start.out`.
   Caution: **Komodo has many chain-specific nuances and architectural differences (asset-chain
   model, custom komodod dev branch). Do NOT bulk-merge — adopt patterns/ideas, not code,
   and reconcile each piece deliberately.**

### Where the parallel projects and upstream are ahead of Zero

What another project or upstream carries that Zero does not — i.e. a different, newer,
or missing implementation worth evaluating. Items Zero already carries identically are
not listed; the point of the evaluation is the divergence. Paths and commits were
verified against the Zero and sibling commit histories.

- **bn.js (upstream has a fix Zero lacks).** Zero's `bitcore-lib-zero` pins `bn.js =2.0.4`; upstream `5.2.3` carries a fix Zero's pin predates. A 2.x→5.x jump has API breaks — not drop-in; track it as its own test-gated change, not bundled with the crash deploy. Pin and target: InsightSetup §1.3.
- **Horizen (evaluated, nothing portable).** `bitcore-lib-zen`/`bitcore-node-zen` untouched since 2022; the 2024 commits are all `insight-*-zen` ZEN sidechain/pool config (`zendoo`/certificate/sidechain-specific). The one generic-looking item, `bitcore-lib-zen` `453dc40` "Fixed circular dependency" (2021), is N/A to Zero (Zero never had the `Block↔BlockHeader` cycle). Reviewed and closed — no portable change.
- **`currency.js` (diverged — needs three-way reconcile).** Zero added CoinGecko handling; upstream rewrote the same file; both sides edited it. Do not cherry-pick blindly — Zero's local `currency.js` is additionally hardened (InsightSetup §7.5), which a reconcile must preserve.
- **Pirate transaction version 5 / Orchard (sibling has it; not relevant to Zero's chain).** Pirate carries v5/Orchard; Zero is Sapling-v4 with no NU5/Orchard activated, so there are no v5 transactions to decode and nothing to port — unless Zero ever activates an NU5-style upgrade on-chain, at which point this becomes a live target.

---

## 6. Ecosystem build toolchain & Node-pinning status

Verified against the full
four/five-repo Insight stacks for Pirate (ARRR), TENT (TENT/SnowGem), and Horizen
(ZEN). The takeaway: **no sibling has modernized the toolchain, and none pins
Node.** Porting buys chain logic, not a build-system or runtime upgrade — this
section is the evidence behind that claim in §2 and §4.

### 6.1 Build tools per repo (the whole ecosystem)

The toolchain is uniform by repo *role*, not by coin. Each role uses the same
build tool across all three families:

| Repo role | Build tool | Version (all families) | Notes |
|---|---|---|---|
| `bitcore-lib-*` | gulp | `^3.8.10` | gulp 3 (EOL); compiles lib primitives |
| `bitcore-node-*` | none | — | mocha/jshint only; no asset build |
| `insight-api-*` | none | — | mocha only; no asset build |
| `insight-ui-*` | grunt + bower | `grunt ~0.4.2`, bower per below | the only repo that needs grunt **and** bower |

**bower pin — the one ecosystem deviation:**

| Repo | bower | grunt |
|---|---|---|
| `insight-ui-pirate` | `~1.2.8` | `~0.4.2` |
| `insight-ui-tent` | `~1.2.8` | `~0.4.2` |
| `insight-ui-zen` | **`^1.8.8`** | `~0.4.2` |
| `insight-ui-zero` (ours) | `~1.2.8` | `~0.4.2` |

Horizen's `insight-ui-zen` is the **only** repo in the entire sweep that bumped
bower (to `^1.8.8`, vs everyone else's `~1.2.8`). That is the single toolchain
modernization any sibling made, and it is small. Everything else — grunt 0.4.2,
gulp 3.8, AngularJS 1.5 / Bootstrap 3.1 — is identical 2018-era EOL tooling
across Zero and all three siblings.

### 6.2 Node pinning & engines — there is none

| Signal | Finding across all 13 ecosystem repos |
|---|---|
| `.nvmrc` / `.node-version` / `.tool-versions` | **None.** Zero pin files anywhere — same as our own four repos. |
| `package.json` `engines.node` | Only `insight-api-{pirate,tent,zen}` declare anything, and it is identically `>=0.12.0` — a 2016 BitPay inheritance, not a real floor. All other repos: absent. |
| README Node prose | Every `bitcore-node-*` README carries the same **stale** 2016 text: *"Prerequisites: Node.js v0.10, v0.12 or v4."* None updated it to the Node-8 reality they actually run on. |

So there is no pinning discipline to copy and no sibling that documents a
known-good Node version. Our own InsightSetup §1.3 and §2.2
(Node v8.17.0 from nvm) is the **only** authoritative Node-version
statement in the whole family — the siblings leave it implicit.

### 6.3 Did Horizen's changes require a grunt/bower rebuild? Yes — verified.

Question raised: were Horizen's recent `insight-ui-zen` changes source-level
(needing the grunt/bower toolchain to take effect) or only template/HTML edits?
Answer from the `insight-ui-zen` commit history (HEAD `df08994`, 2023-02-09): **they ran grunt, and committed its output.** Horizen's workflow:

1. Edit source — `public/src/js/controllers/*.js`, `public/src/css/common.css`, `po/*.po`.
2. Run `grunt compile` — regenerating the served bundle: `public/js/{angularjs-all,main,vendors}.min.js`, `public/css/main.min.css`, `public/src/js/translations.js`.
3. Commit the regenerated `*.min.js` / `*.min.css` artifacts, sometimes as a dedicated commit.

The evidence: commit `51feef3` is titled literally **"grunt compile"** and
contains *only* regenerated `public/js/*.min.js`; `ce51aa8` "Regenerate assets"
rebuilt `main.min.css` + the three `min.js` bundles. Feature commit `1b69eaf`
touched `public/src/js/controllers/transactions.js` (grunt source) and the
rebuilt `main.min.js` followed.

**Implication for the [§4.2](#42-visual--ux-improvements-to-pick-up)
UI refresh — the build constraint is real, and we deliberately decline to cross it.**

The UI serves the **built** `public/js/*.min.js` and `public/css/main.min.css`,
not the `public/src/` tree. Any edit under `public/src/{js,css}` only reaches the
browser after `grunt compile` regenerates those bundles (and bower must be present
to populate `public/lib` so grunt can concatenate `vendors.min.js`). Running that
2018 toolchain — grunt 0.4.2 / bower 1.2.8 on Node 8.17.0 — to regenerate
`main.min.js`/`main.min.css` is **not something we attempt**: the expected cost is
high and, worse, a rebuild risks an unbounded set of hard-to-detect regressions in
the served bundle (silent reordering, dropped concatenation, dependency-resolution
drift) that would be very difficult to catch against a 2018 AngularJS/Bootstrap
front end. The downside is open-ended and the upside is cosmetic, so we hold the
existing built bundle as-is.

What the browser loads, which edits need no build, when `main.min.js` must be
touched, hand-patching versus `grunt compile`, and the rebuild prerequisites, data
flow and build environment: InsightSetup Appendix C.

The one item no sibling does either: an `.nvmrc` (`8.17.0`) in each repository, so
`nvm use` selects the runtime without changing the system default. A Zero-local
convenience, not a port.

---

## 7. Backlog

Open product and display questions; none scheduled.

- **Currency pulldown footer:** ZER selection shows `factor:` and a numeric value.
  Review display label, naming (scale vs rate), and value semantics across ZER, mZER,
  bits, and USD.
- **Sync timestamps:** `/sync` does not expose start/finish fields; genesis dates are
  hardcoded in the status template — revisit if API fields are added later.
- **Connection and sync UX:** optional success banner on healthy connection; coloured
  progress or status by sync phase — scope and design TBD.
- **`insight-ui-zero` issue #4 "Wrong transaction":** possible display or index bug; not
  investigated.
- **`/tx/send` reply for an empty `-25`:** zerod sometimes rejects a resent
  transaction with code `-25` and no reason; map it to a readable message in bitcore.
- **socket.io long-polling 504s:** set `proxy_read_timeout 75s` for `/socket.io/`
  (above engine.io's 60 s `pingTimeout`), or serve websocket only.
