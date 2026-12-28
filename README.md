# VonixGuardian

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Minecraft](https://img.shields.io/badge/Minecraft-1.18.2%20%7C%201.19.2%20%7C%201.20.1%20%7C%201.21.1%20%7C%2026.1.2%20%7C%2026.2%20%7C%2026.3-green.svg)]()
[![Loaders](https://img.shields.io/badge/loaders-Fabric%20%7C%20Forge%20%7C%20NeoForge-orange.svg)]()
[![Build](https://github.com/Vonix-Network/VonixGuardian/actions/workflows/build.yml/badge.svg)](https://github.com/Vonix-Network/VonixGuardian/actions/workflows/build.yml)

**A blazing-fast server-side block/inventory/entity audit & rollback tool for modded Minecraft.**

Drop-in CoreProtect-grade auditing for the modern modded ecosystem — Fabric, Forge, and NeoForge — across Minecraft 1.18.2, 1.19.2, 1.20.1, 1.21.1, 26.1.2, 26.2, and 26.3. Local SQLite database by default, optional MySQL/Postgres backend, rolling JSON log file, server-thread-friendly async queue, brigadier command tree modelled on CoreProtect's `/co` UX.

> Built and maintained by [Vonix Network](https://vonix.network).
>
> **Current release:** `2.3.2` across thirteen primary jars. The `2.3.2` change set in
> [CHANGELOG.md](CHANGELOG.md) is the shipped release on this tree — `mod_version` is
> `2.3.2`. The published `3.0.0-m1` preview remains historical provenance for its
> separate two-cell preview and is not reclassified by this release.
>
> **Public wiki:** https://modwiki.vonix.network/mods/vonixguardian/

## Feature surface

- **Logged actions** (43 action types): block place / break, container transactions, item drop / pickup / craft, entity kill, explosions, sessions (join / leave), chat, commands, sign edits (front / back / dye / waxed on 1.20+), player interactions, world events (burn, ignite, fade, form, spread, dispense, leaves decay, piston extend/retract, buckets, fluid flow), block trample / transform, redstone toggles, hopper push/pull, structure grow, portal create, hanging place/break, username changes.

- **Commands** (`/vg`, aliases `/co`, `/guardian`) — CoreProtect-shaped command tree (not complete v24 parity; see `docs/COREPROTECT-COMPARISON.md`):
  - `/vg help` — CoreProtect-style command summary.
  - `/vg inspect` (alias `/vg i`) — toggle the inspector; left/right-click any block to see history.
  - `/vg lookup <filters>` (alias `/vg l`) — paginated query with full CP filter syntax.
  - `/vg rollback <filters>` (alias `/vg rb`) — undo actions in scope (default radius 10).
  - `/vg restore <filters>` (alias `/vg rs`) — redo a rollback or apply a forward-restore.
  - `/vg purge <filters>` — delete old rows. A bare purge spans **every world**; limit it with `r:#nether`, `r:#overworld`, `r:#end`, or `r:#world_<name>`. `#preview` and `#count` report and delete nothing. Safety floors: console ≥ 24h, in-game ≥ 30d.
  - `/vg batch [list|show <id>|close <id>]` — inspect an unfinished rollback batch, or mark its audit row finished. Closing does not replay, undo, or delete anything, and does not touch the world.
  - `/vg near` — quick lookup `r:5 t:1h` around you.
  - `/vg undo` — reverse the last rollback / restore. This changes the world again.
  - `/vg consumer pause | resume | toggle` — manage the writer queue.
  - `/vg status` — the diagnostic surface: a one-sentence summary, then version, storage, writer, recovery, and configuration sections. The database read runs off the server thread.
  - `/vg reload` — re-read `config/vonixguardian/config.json`, hot-swap safe subsections.
  - `/vg config get <key>` / `/vg config set <key> <value>` — key-level hot-swap for whitelisted config keys.
  - `/vg migrate-db <sqlite | mysql | postgresql> CONFIRM` — console-only backend copy.
  - `/vg teleport <world> <x> [y] <z>` (alias `/vg tp`) — CoreProtect-parity admin teleport.
  - `/vg give <itemId> [amount]` — CoreProtect-parity give.

- **Filter mini-language** (per `docs/COREPROTECT-COMPARISON.md`):
  - Users: `u:Notch`, `u:Notch,Intelli`, `u:#fire,#tnt,#creeper,#explosion`, plus `#mob:<ns>:<path>`.
  - Time: `t:2w5d7h`, `t:2.50h`, `t:1h-2h`.
  - Radius: `r:10`, `r:#global`, `r:#world_the_nether`, `r:#worldedit` / `r:#we`, `r:#nether` / `r:#overworld` / `r:#end`.
  - Actions: `a:block`, `a:+block`, `a:-block`, `a:container`, `a:kill`, `a:chat`, `a:command`, `a:sign`, `a:session`, `a:username`, `a:click`, `a:inventory`, `a:item`, plus 22 VG-only expansion tokens (burn, ignite, fade, form, spread, dispense, piston, bucket, fluid, decay, hanging, spawn, einteract, hopper, craft, grow, portal, populate, entityblock, trample, transform, redstone). `a:click` is gated by `actions.logInteractions`.
  - Includes / excludes: `i:stone,dirt`, `e:minecraft:tnt`.
  - Hash flags: `#preview`, `#count`, `#verbose`, `#silent`, `#optimize`. On `purge`, `#preview` shows up to eight sample rows plus a count; on rollback/restore it counts the plan and keeps it for `/vg apply` — it does not draw anything in the world.

- **Storage**: SQLite (default, zero-config), MySQL, MariaDB, **PostgreSQL** (VG uniqueness). Schema migrations are dialect-aware and idempotent. Current schema is **v9**: v8 `vg_repair_required` / `vg_sink_outbox` plus the additive `vg_actions(ts, id)` index. `/vg migrate-db` copies between backends under a maintenance write-block that freezes queue admission and waits for the ring buffer, worker local batch, and in-flight sink transaction to idle before copying. This is a best-effort snapshot barrier, not a global database freeze.

- **Log file**: rolling JSON-Lines at `logs/vonixguardian/audit-YYYY-MM-DD.log` (gzipped after rotation, configurable retention).

- **Permissions**: LuckPerms-aware (canonical `vonixguardian.*` nodes, legacy `vonixguardian.command.*` aliases, and child perms `vonixguardian.lookup.block/container/item/kill/chat/command/sign/session`); permission-level fallback if LP absent (with per-node op-level overrides in config).

- **Public Java API**: `network.vonix.guardian.core.api.VonixGuardianAPI` — typed result classes (`BlockLookupResult`, `ContainerLookupResult`, `ItemLookupResult`, `InventoryLookupResult`, `SessionLookupResult`, `UsernameLookupResult`, `MessageLookupResult`, `SignLookupResult`) + `hasPlaced`, `hasRemoved`, `queueLookup`, `logChat`, `logCommand`, `logPlacement`, `logRemoval`. See `docs/API.md`.

- **Extensibility**: soft-dep pattern via reflection. Third-party mods can subscribe to `PreLogEvent` on any of the loader cells to cancel or annotate audit entries. See `docs/PLUGINS.md`.

- **i18n**: 15 bundles (en, en_us, de, es, fr, ja, ko, pl, ru, tr, tt, uk, vi, zh_cn, zh_tw). All hold the full 32-key set. The 32 keys cover the query-parser error vocabulary only — command replies are still English literals, so this is not a translated command surface. Select via `config.language`. The `tt` bundle is intentionally part-English, marked `#TODO-i18n`.

- **Performance**: bounded async writer queue with time-budgeted poll, batch INSERTs, prepared statements, indexed by `(world, x, z, y, time)`. A producer-side coalescer absorbs event storms such as the pre-coalescer HTTYD dragon flood (about 200k `LivingDestroyBlockEvent` callbacks per second before coalescing). That figure is the flood the coalescer was added to collapse, not a sustained insert rate. Auto-purge is optional: the shipped `purge.autoPurgeSeconds` is `0` (unbounded; the daemon does not run). `7776000` (90 days) is the suggested busy-server horizon.

- **Diagnostics**: `/vg status` is the canonical observability surface. Rate-limited WARN on drops. Rolling audit log side-channel.

- **Compat**: zero-touch with WorldEdit (soft-dep for `r:#worldedit`), FTB Chunks, FTB Teams, WorldBorder, Prometheus exporters, LuckPerms. Mixin-based coverage for events that Forge/Fabric APIs cannot expose natively (block burn/ignite/fade/form/spread/dispense/leaves-decay/bucket).

## Version matrix

| MC Version | Fabric | Forge | NeoForge |
|-----------:|:------:|:-----:|:--------:|
| 26.3       |   ✅   |   —   |  ✅ beta |
| 26.2       |   ✅   |   —   |    ✅    |
| 26.1.2     |   —    |   —   |    ✅    |
| 1.21.1     |   ✅   |   —   |    ✅    |
| 1.20.1     |   ✅   |   ✅  |    —     |
| 1.19.2     |   ✅   |   ✅  |    —     |
| 1.18.2     |   ✅   |   ✅  |    —     |

Thirteen primary jars: Fabric and Forge on 1.18.2, 1.19.2, and 1.20.1; Fabric and NeoForge on 1.21.1; NeoForge on 26.1.2; Fabric and NeoForge on 26.2; Fabric and NeoForge on 26.3. NeoForge did not exist before 1.20.4, so the 1.21.1 and 26.x jars replace Forge on those versions. Every jar embeds the root `mod_version`, which is `2.3.2` on this tree. The 26.3 NeoForge cell's **loader pin** is NeoForge `26.3.0.6-beta` (no stable 26.3 loader exists yet). That pin is the NeoForge version the cell compiles against. The jar is `vonixguardian-neoforge-26.3-2.3.2.jar`, with no extra version suffix.

## Architecture

```
core/                          Pure-Java engine (JDBC, queue, log, query parser,
                               rollback engine, config). Zero MC deps. Covered by the
                               core JUnit suite; not a claim that every runtime path
                               is unit-tested.

mc-<ver>/common/               Per-MC shared surface where present (1.21.1, 26.1.2,
                               26.2, 26.3): NBT codecs, command tree, event
                               payload models. Mojmap.

mc-<ver>/{fabric,forge,neoforge}/  Thin loader glue (event subscriptions, mod entry,
                                   permission bridges). ~30-50 LOC per loader.

scripts/gate-release.sh        Headless server boot + rollback release gate.
.github/workflows/             build.yml, gate.yml, release.yml.
gradle/libs.versions.toml      Single version catalog.
```

No architectury runtime — `core` is plain Java and loader modules import it directly. Smaller jars, no abstraction tax. Pattern matches LuckPerms / FastBackups / Ledger.

## Build

```bash
./gradlew -PbuildProfile=coreonly :core:test
./gradlew -PbuildProfile=mc1182 :mc-1.18.2:fabric:build :mc-1.18.2:forge:build
./gradlew -PbuildProfile=mc1192 :mc-1.19.2:fabric:build :mc-1.19.2:forge:build
./gradlew -PbuildProfile=mc1201 :mc-1.20.1:fabric:build :mc-1.20.1:forge:build
./gradlew -PbuildProfile=mc1211 :mc-1.21.1:fabric:build :mc-1.21.1:neoforge:build
./gradlew -PbuildProfile=mc2612  :mc-26.1.2:neoforge:build
./gradlew -PbuildProfile=mc262   :mc-26.2:neoforge:build
# 26.3 NeoForge loader pin is 26.3.0.6-beta. Gradle 9.2.0 (root wrapper stays 8.10.2).
gradle -PbuildProfile=mc263 :mc-26.3:neoforge:build
# Fabric 26.2 requires Gradle 9.6+ / Java 25 / Loom 1.17 (do not use the 8.10.2 wrapper):
gradle -PbuildProfile=mc262fabric :mc-26.2:fabric:build
# Fabric 26.3 requires Gradle 9.6.0+ and JDK 25 (Loom 1.17). The wrapper stays
# 8.10.2 for older cells; use a 9.6.0 Gradle install for this profile:
#   gradle-9.6.0 -PbuildProfile=mc263fabric :mc-26.3:fabric:build
```

Produces the selected profile's jars under `<module>/build/libs/`. Fabric cells nest `core` and runtime libraries
through Loom JarInJar under `META-INF/jars/`; Forge-family cells use their loader-supported
packaging. The root `build` task configures every loader cell and is intentionally avoided in
CI/release flows because multiple Fabric Loom versions can conflict when configured in one
Gradle invocation. Classifier artifacts such as `-shadow`, `-all`, and `-slim` are not release assets.

The release workflow publishes **thirteen** primary jars (the matrix above) plus `SHA256SUMS`. NeoForge 26.1.2, 26.2, and 26.3 build on Gradle 9.2.0 under profiles `mc2612`, `mc262`, and `mc263`. Fabric 26.2 and 26.3 build on Gradle 9.6.0 under `mc262fabric` and `mc263fabric`. Those Fabric cells are not included in the NeoForge profiles.

**Release gate.** `scripts/gate-release.sh` boots a jar on a throwaway dedicated server for Forge, NeoForge, or Fabric, checks the artifact's registered mixin classes, waits for `Done` plus VonixGuardian's bootstrap and `/vg` registration, drives the command surface over RCON, and in `full` mode checks that rollback `#preview` does not mutate the world before running a real rollback. CI (`.github/workflows/gate.yml`, called by both `build.yml` and `release.yml`) boot-checks all thirteen jars on every pull request and every release; the 1.18.2 through 1.21.1 lanes run in `full` mode, the 26.x lanes in `boot` mode. A release tag publishes only after the gate is green.

## Configuration

First boot writes `config/vonixguardian/config.json`:

```json
{
  "database": {
    "type": "sqlite",
    "file": "vonixguardian.db",
    "_or": "mysql / postgresql with jdbc_url, user, password"
  },
  "queue": {
    "maxSize": 50000,
    "flushIntervalMs": 5000,
    "batchSize": 1000
  },
  "logFile": {
    "enabled": true,
    "directory": "logs/vonixguardian",
    "gzipRotated": true,
    "retentionDays": 30
  },
  "actions": {
    "logBlocks": true,
    "logContainers": true,
    "logItems": true,
    "logEntities": true,
    "logExplosions": true,
    "logChat": true,
    "logCommands": true,
    "logSessions": true,
    "logSigns": true,
    "logInteractions": true,
    "logWorldEvents": true,
    "worldBlacklist": [],
    "blockBlacklist": ["minecraft:air"],
    "sourceBlacklist": [],
    "itemBlacklist": [],
    "entityBlacklist": []
  },
  "permissions": { "useLuckPerms": true, "defaultOpLevel": 3 },
  "lookup": { "defaultPageSize": 7, "maxRadius": 10000, "maxResultRows": 100000, "maxConcurrent": 4 },
  "privacy": { "hashIps": false, "salt": "vonix-guardian-default-salt-CHANGE-ME" },
  "purge": { "minAgeSecondsConsole": 86400, "minAgeSecondsInGame": 2592000, "autoPurgeSeconds": 0, "autoPurgeTime": "03:30" },
  "rollback": { "explosionSupplementalReach": 16, "mutationBatchSize": 1000, "requireConfirm": false },
  "theme": "aqua"
}
```

## Permissions

Most subcommands are gated by `vonixguardian.<cmd>` (e.g. `vonixguardian.rollback`). Three shapes exist for historical reasons, and `/vg help` prints the authoritative set:

- `vonixguardian.<sub>` — most subcommands.
- `vonixguardian.command.<sub>` — `config`, `entitylog` (which reuses `config`), `teleport`, `give`.
- `vonixguardian.migrate_db` — `migrate-db` (underscore).

`/vg batch` uses `vonixguardian.rollback`. `/vg apply` and `/vg cancel` gate on whichever of `rollback` or `restore` the pending preview came from, so there is no node to grant for them; `/vg help` and the bare `/vg` gate on `vonixguardian.base`. Two nodes are declared and enforced by nothing: `vonixguardian.lookup.ip` and `vonixguardian.bypass.inspector`. LuckPerms is auto-detected via reflection — no hard dependency. Without LP, each node's own default op level applies (0–4; see `PermissionNode`), not one uniform level.

## License

MIT. See [LICENSE](LICENSE). Inspired by CoreProtect (Artistic-2.0, separate codebase) and Ledger (LGPL-3, separate codebase) — VonixGuardian is a clean-room implementation.

## Documentation

**Operator guides**
- [docs/INSTALL.md](docs/INSTALL.md) — install procedure, prerequisites, SHA-256 verification, first boot.
- [docs/USAGE.md](docs/USAGE.md) — command reference, filter syntax, rollback walkthrough, troubleshooting.
- [docs/CONFIG.md](docs/CONFIG.md) — full `config.json` reference: every field with type, default, valid values, reload-vs-restart matrix.
- [docs/PERMISSIONS.md](docs/PERMISSIONS.md) — LuckPerms nodes, op-level fallback, `bypass` + `viewothers` semantics.
- [docs/DATABASE.md](docs/DATABASE.md) — schema (ER diagram), backup/restore per backend, direct SQL examples.
- [docs/MIGRATION.md](docs/MIGRATION.md) — switching storage backends, version upgrades, downgrade safety.
- [docs/FAQ.md](docs/FAQ.md) — compatibility (Create, Pixelmon, Dragon Mounts, WorldEdit, …), performance, security, ops.

**Developer reference**
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — engine layering, event flow, threading model, soft-dep pattern.
- [docs/API.md](docs/API.md) — public Java API for third-party mods (soft-dep reflection pattern, `EventSubmitter`).
- [docs/MODDED-ATTRIBUTION.md](docs/MODDED-ATTRIBUTION.md) — universal griefing-attribution chain (the differentiating feature).
- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) — environment setup, IDE config, adding an `ActionType`, CI overview.
- [docs/COMMON-V2-REPOSITORY.md](docs/COMMON-V2-REPOSITORY.md) — the `2.0.0` five-lane repository layout, release boundary, and build expectations.
- [SHARED-CONTRACTS.md](SHARED-CONTRACTS.md) — internal type contracts.
- [SHARED-LOADER-CONTRACTS.md](SHARED-LOADER-CONTRACTS.md) — loader-glue contracts.
- [LIBRARY-PACKAGING.md](LIBRARY-PACKAGING.md) — JarInJar and loader packaging strategy.

**Project**
- [CHANGELOG.md](CHANGELOG.md) — release history (Keep a Changelog).
- [CONTRIBUTING.md](CONTRIBUTING.md) — contribution workflow, commit conventions, DCO.
- [SECURITY.md](SECURITY.md) — public security disclosure policy.

## Credits

- **Vonix Network** team — design, implementation, ops.
- **Hermes Agent** by Nous Research — autonomous build assistant.
- **CoreProtect** by Intelli and the PlayPro team — the UX gold standard this project emulates.
- **Ledger** by QuiltServerTools — modded-Minecraft logging prior art.
