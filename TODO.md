# VonixGuardian — TODO

**Status at 2.3.2 (2026-12-27).** Thirteen primary jars (Fabric, Forge, NeoForge;
1.18.2 through 26.3), schema **9**, root `mod_version` `2.3.2`. The old v1.3.8
checklist that used to fill this file was stale: mixin registration, the 13-cell
matrix, 43 action types, the 15 i18n bundles, config hot-swap, and the release
gate have all moved on since then. Regenerate a parity gap list from the 2.3.2
tree in Phase 3 rather than trusting the old checkboxes.

The project is still in **beta** until all of these are true:

- the CI release gate is green on all 13 lanes;
- the container/entity/explosion/sign grief scenes pass full world-state
  snapshot equality (blockstate + NBT), not just mutation-failure counts;
- MySQL/MariaDB and PostgreSQL lanes are exercised;
- the event-storm soak reports zero queue drops and a measured TPS floor;
- README, docs, TODO, and release notes agree on the current state.

## Current verified gaps (2.3.2 field evidence)

- **Silent audit loss under load is unfixed.** Production logs showed
  `AsyncWriteQueue` drops (~42,860 actions lost on 2026-11-30) and a full
  durable quarantine (~21,015 lines). Compile success and unit tests do not
  cover this.
- **MySQL is untested at runtime.** The headless gate and core tests run
  SQLite. The live server that produced the failed rollback batches was
  MySQL-backed.
- **The gate was manual and covered one lane.** `scripts/gate-release.sh` now
  supports Forge, NeoForge, and Fabric with `boot` and `full` modes, and
  `.github/workflows/gate.yml` runs it for all 13 jars. The first green CI run
  has not been observed yet; treat the wiring as unproven until it is.
- **The rollback scene is thin.** It checks preview non-mutation and counts
  mutation failures; it does not yet compare world state before/after, nor
  cover containers, entities, explosions, signs, fire, pistons, hoppers, or
  fluids.
- **26.x lanes are boot-only in the gate.** 26.1.2, 26.2, and 26.3
  NeoForge/Fabric are boot-checked, not rollback-scene checked.

## Phase 0 — CI gate and documentation truth (in progress)

- [x] `gate-release.sh`: Forge/NeoForge/Fabric installers, Java-version guard,
      boot+full modes, every `vg*.mixins.json` class check, preview mutation
      fatal, evidence preserved on failure.
- [x] `gate.yml` reusable workflow wired into `build.yml` (PR/push) and
      `release.yml` (tag), blocking release until green; all 13 jars
      boot-checked, 1.18.2–1.21.1 lanes run the rollback scene.
- [x] `build.yml` builds the three missing cells (26.2 NeoForge, 26.2 Fabric,
      26.3 Fabric) and pins Gradle 9.2.0 for 26.1.2 NeoForge.
- [x] Release notes extract the CHANGELOG section for the tagged version.
- [ ] Observe the first green CI run across all 13 gate lanes (not yet run).

## Phase 1 — grief-scene world-state suite

Add a scene suite asserting **world-state equality** by snapshotting
blockstate + NBT hash before and after each action:

- [ ] chest steal / container identity (item id, count, slot, NBT)
- [ ] sign edit (front/back lines, dye, waxed)
- [ ] furnace contents and cook state
- [ ] entity kill and respawn identity
- [ ] TNT / explosion
- [ ] fire, piston, hopper, fluid flow
- [ ] permissions (LuckPerms nodes and op-level fallback)
- [ ] flip the default config so item identity (`storage.persistNbt`) is
      captured for rollbackable rows; assert it in the suite

Per scene: snapshot → grief → lookup → preview (zero mutation) → rollback
(equals snapshot) → restore (equals griefed state) → undo.

## Phase 2 — storage lanes, soak, crash recovery

- [ ] MySQL, MariaDB, and PostgreSQL gate/test lanes.
- [ ] Event-storm soak reproducing the queue-drop and quarantine-full failure
      with **drops = 0** and a TPS floor.
- [ ] Restart-mid-rollback recovery test.

## Phase 3 — CoreProtect parity gap pass

- [ ] Re-audit `docs/COREPROTECT-COMPARISON.md` against the 2.3.2 tree and
      produce named, sized feature slices for real gaps instead of reusing the
      v1.3.8 checklist.
- [ ] Carry-over candidates from the old roadmap, **unverified** against
      2.3.2 — check before implementing: `blacklist.txt` syntax, per-world
      config overlays, `parseResult(String[])` API adapter, a
      CoreProtect-database importer, a metrics endpoint, tab-completion sweep,
      and localized command replies.

## Source of truth

- `docs/COREPROTECT-COMPARISON.md` — snapshot comparison (has a historical
  v1.2.0 matrix; the current-state section is authoritative)
- `docs/COREPROTECT-GAP-INVENTORY.md` — source-scanned gap inventory
- `docs/COMMAND-AUDIT-1.2.0.md` — historical per-command registration audit
- CoreProtect reference pin: `https://github.com/PlayPro/CoreProtect` tag
  `v24.0` commit `b5f534fd2c735c6f094cda8ca50a66324e81b048`; tag archive
  SHA-256 `54decf8412da3037fe97b09a5ec1052d257a696d940092affb5b96f098cea5b0`
