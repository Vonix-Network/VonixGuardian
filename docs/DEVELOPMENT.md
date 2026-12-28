# VonixGuardian — Development Guide

This guide walks contributors through setting up a local build environment,
navigating the multi-loader monorepo, and extending VonixGuardian without
breaking the shared contracts that the loader modules depend on.

If you are *using* VonixGuardian on a server, see [USAGE.md](../USAGE.md)
instead. This document is for people writing or modifying mod code.

---

## 1. Prerequisites

VonixGuardian targets seven Minecraft versions across three mod loaders, which
means the toolchain has to straddle three Java generations.

| Tool | Version | Notes |
|------|---------|-------|
| JDK 25 | required | needed by `mc-26.1.2`, `mc-26.2`, and `mc-26.3` (NeoForge plus Fabric 26.2/26.3) |
| JDK 21 | required | needed by `mc-1.21.1` (NeoForge + Fabric on MC 1.21.1 compile against Java 21) |
| JDK 17 | required | needed by `mc-1.18.2`, `mc-1.19.2`, `mc-1.20.1` (Forge & Fabric) and by `core/` |
| Gradle | 8.10.2 wrapper; 9.2.0+ for 26.x NeoForge; 9.6.0+ for Fabric 26.x | use `./gradlew` for 1.18–1.21 cells. 26.x NeoForge needs Gradle 9.2.0+; Fabric 26.x needs Gradle 9.6.0+ (`-PbuildProfile=mc262fabric` / `mc263fabric`). Do not globally bump the wrapper (see P1-G-003). |
| Git | any modern | tags drive the release workflow |
| IntelliJ IDEA Community | recommended | the project is laid out for IntelliJ's Gradle import. VS Code with the Gradle/Java extensions works, but ForgeGradle/NeoGradle run configurations are auto-generated for IntelliJ |

All three JDKs (17, 21, 25) must be discoverable. The simplest layout is to
install them with your distro's package manager (or [SDKMAN](https://sdkman.io/))
and let Gradle's toolchain provisioner pick the right one per module —
each module's `build.gradle` declares its toolchain version and Gradle will
download a matching JDK automatically if no installed copy matches.

Verify your install:

```bash
java -version          # any JDK on PATH is fine; toolchains override per-module
./gradlew --version    # should print Gradle 8.x and the JVM picked up
```

---

## 2. Repository layout

VonixGuardian is a **monorepo** with one Gradle build rooted at the repo top.
For the full architecture diagram (core ↔ common ↔ loader), see
[README.md → Architecture](../README.md#architecture).

```
VonixGuardian/
├── core/                          # loader-agnostic logic: SQLite, EventGate,
│                                  #   RollbackEngine, Guardian facade, theme,
│                                  #   command parser. Pure Java 17, no MC deps.
├── mc-1.18.2/
│   ├── fabric/                    # Fabric Loom build
│   └── forge/                     # ForgeGradle build
├── mc-1.19.2/
│   ├── fabric/
│   └── forge/
├── mc-1.20.1/
│   ├── fabric/
│   └── forge/
├── mc-1.21.1/
│   ├── common/                    # shared 1.21.1 surface consumed by both loaders
│   ├── fabric/
│   └── neoforge/                  # ModDevGradle (Forge -> NeoForge split at 1.21)
├── mc-26.1.2/
│   ├── common/
│   └── neoforge/                  # Java 25 / Gradle 9.2.0
├── mc-26.2/
│   ├── common/
│   ├── neoforge/                  # Java 25 / Gradle 9.2.0+; NeoForge 26.2.0.88
│   └── fabric/                    # Fabric Loom 1.17 (MC 26.2, Java 25)
├── mc-26.3/
│   ├── common/
│   ├── neoforge/                  # Java 25 / Gradle 9.2.0+; NeoForge loader pin 26.3.0.6-beta
│   └── fabric/                    # Fabric Loom 1.17 (MC 26.3, Java 25)
├── scripts/
│   └── gate-release.sh            # headless boot + rollback release gate
├── gradle/
│   └── libs.versions.toml         # single version catalog (loader versions, Mojang mappings, deps)
├── .github/workflows/             # build.yml + gate.yml + release.yml
├── docs/                          # this guide, ARCHITECTURE.md, etc.
├── settings.gradle                # enumerates every module
└── gradlew / gradlew.bat          # the wrapper — always use it
```

The two important invariants:

- **`core/` never imports Minecraft.** Anything that needs MC types lives in
  a `common/` or loader module.
- **Loader modules never reach into each other.** A 1.20.1 Forge change must
  not require touching 1.21.1 NeoForge code. Shared behavior belongs in `core/`
  (logic) or in the per-version `common/` (loader-bridge interfaces).

These rules are enforced by review, not by the build — please respect them.

---

## 3. Building

The release matrix produces **13 jars** across the supported cells. Each lands
under `<module>/build/libs/` and embeds the root `mod_version` (`2.3.2`):

| Module | Profile | JDK / Gradle | Artifact |
|--------|---------|--------------|----------|
| `mc-1.18.2:forge` | `mc1182` | 17 / 8.10.2 | `vonixguardian-forge-1.18.2-<ver>.jar` |
| `mc-1.18.2:fabric` | `mc1182` | 17 / 8.10.2 | `vonixguardian-fabric-1.18.2-<ver>.jar` |
| `mc-1.19.2:forge` | `mc1192` | 17 / 8.10.2 | `vonixguardian-forge-1.19.2-<ver>.jar` |
| `mc-1.19.2:fabric` | `mc1192` | 17 / 8.10.2 | `vonixguardian-fabric-1.19.2-<ver>.jar` |
| `mc-1.20.1:forge` | `mc1201` | 17 / 8.10.2 | `vonixguardian-forge-1.20.1-<ver>.jar` |
| `mc-1.20.1:fabric` | `mc1201` | 17 / 8.10.2 | `vonixguardian-fabric-1.20.1-<ver>.jar` |
| `mc-1.21.1:neoforge` | `mc1211` | 21 / 8.10.2 | `vonixguardian-neoforge-1.21.1-<ver>.jar` |
| `mc-1.21.1:fabric` | `mc1211` | 21 / 8.10.2 | `vonixguardian-fabric-1.21.1-<ver>.jar` |
| `mc-26.1.2:neoforge` | `mc2612` | 25 / 9.2.0 | `vonixguardian-neoforge-26.1.2-<ver>.jar` |
| `mc-26.2:neoforge` | `mc262` | 25 / 9.2.0 | `vonixguardian-neoforge-26.2-<ver>.jar` |
| `mc-26.2:fabric` | `mc262fabric` | 25 / 9.6.0 | `vonixguardian-fabric-26.2-<ver>.jar` |
| `mc-26.3:neoforge` | `mc263` | 25 / 9.2.0 | `vonixguardian-neoforge-26.3-<ver>.jar` |
| `mc-26.3:fabric` | `mc263fabric` | 25 / 9.6.0 | `vonixguardian-fabric-26.3-<ver>.jar` |

Use the scoped profiles. Configuring Fabric 26.x Loom 1.17 together with the
1.18–1.21 Loom cells in one invocation is unsupported, so CI builds each cell
in its own job.

```bash
# Core library + its tests
./gradlew -PbuildProfile=coreonly :core:test --no-daemon

# A single loader cell (repeat per profile/module; see the table above)
./gradlew -PbuildProfile=mc1211 :mc-1.21.1:fabric:build --no-daemon
./gradlew -PbuildProfile=mc1201 :mc-1.20.1:forge:build --no-daemon

# 26.x NeoForge cells use a Gradle 9.2.0 install; Fabric 26.x uses Gradle 9.6.0
gradle -PbuildProfile=mc263 :mc-26.3:neoforge:build --no-daemon
gradle -PbuildProfile=mc263fabric :mc-26.3:fabric:build --no-daemon
```

The first build per loader is slow: ForgeGradle downloads MCP mappings,
Fabric Loom decompiles Minecraft for the dev workspace, and NeoGradle pulls
the NeoForm cache. Subsequent builds reuse `~/.gradle/caches` and complete
in seconds.

---

## 4. IDE setup

### IntelliJ IDEA

1. **Open** the repository root folder (do not "Import Project" — use **Open**
   and pick the directory containing `settings.gradle`).
2. IntelliJ detects the Gradle build and offers to import. Accept.
3. Wait for indexing. The Gradle tool window will show every module nested
   under the root.
4. Set the Project SDK to JDK 17. Per-module toolchains handle the JDK 21
   step for `mc-1.21.1` automatically.

The Gradle plugins each module uses:

| Loader / MC version | Plugin |
|---------------------|--------|
| Forge 1.18.2 / 1.19.2 / 1.20.1 | **ForgeGradle 5/6** |
| Fabric (all versions) | **Fabric Loom** |
| NeoForge 1.21.1 | **NeoGradle 7** |

All three plugins run via the wrapper — you should never need to install
them by hand.

### Forge dev-run setup

ForgeGradle requires a one-time IntelliJ run-config generation step:

```bash
./gradlew :mc-1.20.1:forge:genIntellijRuns
```

After it finishes, reload the Gradle project in IntelliJ. New run
configurations appear: `runClient`, `runServer`, `runData`. Pick
`runServer` to launch a dev server with the mod loaded.

### Fabric & NeoForge dev runs

Fabric Loom and NeoGradle produce their run configurations during the
initial Gradle sync — no extra `genIntellijRuns` step. Look for
`Minecraft Server` / `Minecraft Client` entries in the run-config dropdown.

---

## 5. Running a dev server

A dev server boots Minecraft from your IDE with the mod jar live-classloaded,
so edits → rebuild → restart cycles are fast.

### Forge (1.18.2 / 1.19.2 / 1.20.1)

```bash
./gradlew :mc-1.20.1:forge:genIntellijRuns    # once
# Then in IntelliJ: Run → "runServer"
# Or from the CLI:
./gradlew :mc-1.20.1:forge:runServer
```

The first launch will prompt you to accept the EULA — edit
`mc-1.20.1/forge/run/eula.txt` and set `eula=true`.

### Fabric (1.18.2 / 1.19.2 / 1.20.1 / 1.21.1)

```bash
./gradlew :mc-1.21.1:fabric:runServer
```

Loom auto-creates the `run/` directory. Same EULA prompt applies.

### NeoForge (1.21.1)

```bash
./gradlew :mc-1.21.1:neoforge:runServer
```

NeoGradle behaves like ForgeGradle here — accept the EULA in
`mc-1.21.1/neoforge/run/eula.txt`.

Once the server is up, the mod registers its commands (`/vg`, `/inspect`,
`/rollback`, etc.) and starts the SQLite WAL writer. Log into the dev world
with a client targeting the same MC version to exercise it.

---

## 6. Adding an `ActionType`

`ActionType` is the discriminator for every event VonixGuardian persists.
Adding a new value is a small but **load-bearing** change — please read
**[SHARED-CONTRACTS.md §2.1](../SHARED-CONTRACTS.md)** first. There are 39
types as of v1.0.0; each has a stable database id that must never be reused
or renumbered.

### Step-by-step

1. **Pick the next free DB id.** Append, never insert. The id is what the
   SQLite `events.action_type` column stores; renumbering would corrupt
   every existing world.
2. **Add the enum constant** in `core/.../ActionType.java` with that id and
   a `@since` Javadoc tag.
3. **Update `EventGate.shouldLog(...)`** if the new type needs sampling,
   throttling, or per-world filtering. Most new types just fall through to
   the default — only override if you have a reason.
4. **Add a submit method** on the `Guardian` facade (the public API) **and**
   on `EventSubmitter` (the internal queue writer). Keep the parameter
   order consistent with sibling methods of the same family.
5. **Implement the inverse** in `RollbackEngine`. Every loggable action must
   know how to undo itself — block placements have block-removal inverses,
   container deposits have container-withdraw inverses, etc. If the action
   is genuinely irreversible (e.g. a chat message), make it return
   `RollbackResult.NOT_REVERSIBLE` explicitly rather than throwing.
6. **Surface it in the UI.** Add the human-readable label to
   `core/.../theme/Strings.java` so `/inspect` and `/rollback` reports
   render correctly. Translation keys, not raw strings.
7. **Write unit tests** in `core/src/test/java/`. Cover at minimum:
   `EventGate.shouldLog`, `EventSubmitter` round-trip, `RollbackEngine`
   inverse, and theme rendering.
8. **Update CHANGELOG.md** under the unreleased section.

### Pitfall: enum extensions are registry writes

Extending `ActionType` is effectively a write to a global registry that
every loader module and every persisted world shares. If two contributors
add a new value in parallel and pick the same DB id, **you will silently
ship a database conflict**. The `delegating-parallel-builds` skill
documents this pitfall in detail — when you delegate enum additions to
parallel subagents, serialize the id allocation step or do it yourself
up-front.

---

## 7. Testing

```bash
./gradlew :core:test
```

`core/` has the JUnit 5 suite — **216 tests as of v1.0.0**. They cover the
event pipeline, rollback inverses, SQLite WAL writer, command parser, and
theme rendering. Run them before every PR; CI runs them on every push and
they must pass for the workflow to succeed.

**Loader-module tests are not wired yet.** Game-test harnesses for Forge,
Fabric, and NeoForge exist but require per-loader bootstrap that we have
deferred to **v1.1.0**. Until then, loader code is exercised manually via
dev servers (§5) and integration-tested via the CI build (jar produces
without classloader errors).

If you find yourself wanting a unit test for code in a `common/` or loader
module, push the testable logic down into `core/` if at all possible — that
is the structural reason `core/` exists.

---

## 8. Commit conventions

VonixGuardian uses **[Conventional Commits](https://www.conventionalcommits.org/)**:

```
feat:  add ActionType for villager profession changes
fix:   correct WAL flush race on server shutdown
docs:  document RollbackEngine inverse contract
chore: bump fabric-loader to 0.16.2
ci:    cache neoforge userdev between builds
```

Other accepted prefixes: `refactor:`, `test:`, `perf:`, `build:`, `style:`.

### PR titles

PR titles must **summarize the change** in imperative voice — the title is
what lands in the squash-merge commit and from there into `CHANGELOG.md`.
Avoid "WIP", "fixes", or pure ticket numbers. Bad: `fix bug`. Good:
`fix: prevent rollback double-apply on chunk reload`.

### Changelog

`CHANGELOG.md` follows **[Keep a Changelog](https://keepachangelog.com/)**.
When you open a PR, add an entry under the appropriate
`## [Unreleased]` subsection (`Added`, `Changed`, `Fixed`, `Removed`,
`Security`). The release workflow promotes `[Unreleased]` to a versioned
section at tag time.

---

## 9. Continuous Integration

Three GitHub Actions workflows live in `.github/workflows/`:

### `build.yml`

- **Triggers:** every `push` to `main`/`release/**`, every `pull_request`, and
  `workflow_dispatch`.
- **Jobs:** `core` runs `:core:test` on JDK 21; `jars` builds all **13 cells**
  in a matrix using the per-cell JDK and Gradle pins; `gate` calls the reusable
  `gate.yml` workflow to boot-check all thirteen jars.
- **Required to pass** before any PR can merge.

### `gate.yml`

- **Trigger:** `workflow_call` from `build.yml` and `release.yml`.
- **Jobs:** one matrix job per primary jar (13). Each downloads its built jar,
  runs `scripts/gate-release.sh`, and requires artifact sanity (including every
  registered mixin class), `Done`, VonixGuardian bootstrap, `/vg` registration,
  and the command surface over RCON. The 1.18.2–1.21.1 lanes run `full` mode
  (preview non-mutation plus the rollback scene); the 26.x lanes run `boot` mode.

### `release.yml`

- **Trigger:** push of a tag matching `v*` (e.g. `v1.0.0`, `v1.1.0-rc1`), or
  `workflow_dispatch` (build and gate only; does not publish).
- **Jobs:** `core` runs the core suite; the build jobs produce all **13 jars**;
  `gate` boot-checks every jar; only then does `release` generate `SHA256SUMS`
  and create a GitHub Release with the tag and assets.
- The CHANGELOG section for the tagged version is extracted dynamically as the
  release body; a missing section fails the release job.

To cut a release:

```bash
# 1. Bump version in gradle.properties (and any version refs)
# 2. Move [Unreleased] -> [x.y.z] in CHANGELOG.md and date it
# 3. Commit, then tag and push (the release job waits for the 13-lane gate)
git tag -a v2.3.2 -m "VonixGuardian 2.3.2"
git push origin v2.3.2
```

The `release.yml` workflow takes it from there. If the build fails, delete
the tag (`git tag -d v1.1.0 && git push --delete origin v1.1.0`), fix the
issue, and re-tag.

---

## See also

- [CONTRIBUTING.md](../CONTRIBUTING.md) — code of conduct, PR checklist,
  reviewer assignment.
- [docs/ARCHITECTURE.md](ARCHITECTURE.md) — deeper dive on the core ↔
  common ↔ loader split, threading model, and SQLite schema.
- [SHARED-CONTRACTS.md](../SHARED-CONTRACTS.md) — the `ActionType` registry,
  event-payload shapes, and other cross-module invariants.
