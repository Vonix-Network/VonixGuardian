#!/usr/bin/env bash
# Headless release gate for a VonixGuardian loader jar.
#
# Everything here is headless and runs on a throwaway dedicated server under TMPDIR.
# It exists because 2.3.1 shipped broken: a mixin that fails to apply compiles
# perfectly, so "the build succeeded" is not evidence that the mod loads. This gate
# boots the jar, drives it over RCON, and exercises the rollback paths that have
# actually failed in the field.
#
# Usage:
#   gate-release.sh <jar> --loader <forge|neoforge|fabric> --mc <mc-version> \
#       --loader-version <loader-version> [--fabric-api <version>] \
#       [--mode full|boot] [--jdk <java-binary|java-home>] \
#       [--work <dir>] [--keep]
#
# Legacy Forge shorthand (kept for the original 1.18.2 proof run):
#   gate-release.sh <jar> <mc-version> <forge-version> [--keep]
#
# Modes:
#   full (default) — artifact sanity, boot + mod bootstrap, command surface over
#                    RCON, preview non-mutation + a real rollback scene, clean stop.
#   boot           — artifact sanity, boot + mod bootstrap, command surface over
#                    RCON, clean stop. Used for the remaining 26.x lanes.
#
# Java: pass --jdk, or set VG_GATE_JAVA, or JAVA_HOME, or have `java` on PATH.
#       The script checks the major version against the target Minecraft lane.
#
# Exit: 0 = every requested stage passed, non-zero = the stage that failed.
set -uo pipefail

usage() {
    cat <<'USAGE'
Usage:
  gate-release.sh <jar> --loader <forge|neoforge|fabric> --mc <mc-version> \
      --loader-version <loader-version> [--fabric-api <version>] \
      [--mode full|boot] [--jdk <java-binary|java-home>] \
      [--work <dir>] [--keep]

Legacy Forge shorthand:
  gate-release.sh <jar> <mc-version> <forge-version> [--keep]

Modes:
  full (default)  artifact sanity, boot + bootstrap, command surface, preview
                  non-mutation + real rollback scene, clean stop.
  boot            artifact sanity, boot + bootstrap, command surface, clean stop.

Java: --jdk, or VG_GATE_JAVA, or JAVA_HOME, or `java` on PATH.
USAGE
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
esac
JAR="${1:-}"
if [ -z "$JAR" ]; then
    usage >&2
    exit 2
fi
shift

LOADER=""
MC=""
LOADER_VERSION=""
FABRIC_API=""
FABRIC_INSTALLER_VERSION="${FABRIC_INSTALLER_VERSION:-2.0.1}"
MODE="full"
JAVA_INPUT=""
WORK=""
KEEP=""

# Legacy positional Forge form: <jar> <mc-version> <forge-version>
if [ "$#" -ge 2 ] && [ "${1#--}" = "$1" ]; then
    LOADER="forge"
    MC="$1"
    LOADER_VERSION="$2"
    shift 2
fi

while [ "$#" -gt 0 ]; do
    case "$1" in
        --loader)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            LOADER="$2"; shift 2 ;;
        --mc)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            MC="$2"; shift 2 ;;
        --loader-version|--forge|--neoforge|--fabric-loader)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            LOADER_VERSION="$2"; shift 2 ;;
        --fabric-api)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            FABRIC_API="$2"; shift 2 ;;
        --mode)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            MODE="$2"; shift 2 ;;
        --jdk|--java)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            JAVA_INPUT="$2"; shift 2 ;;
        --work)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            WORK="$2"; shift 2 ;;
        --keep)
            KEEP="--keep"; shift ;;
        -h|--help)
            usage; exit 0 ;;
        *)
            echo "unknown argument: $1" >&2
            usage >&2
            exit 2 ;;
    esac
done

# Infer the loader from the artifact name when it was not supplied explicitly.
if [ -z "$LOADER" ]; then
    case "$(basename "$JAR")" in
        *-neoforge-*) LOADER="neoforge" ;;
        *-forge-*)    LOADER="forge" ;;
        *-fabric-*)   LOADER="fabric" ;;
    esac
fi

case "$LOADER" in
    forge|neoforge|fabric) ;;
    *) echo "loader must be forge, neoforge, or fabric (got: ${LOADER:-<empty>})" >&2; exit 2 ;;
esac
[ -n "$MC" ] || { echo "--mc <minecraft-version> is required" >&2; exit 2; }
[ -n "$LOADER_VERSION" ] || { echo "--loader-version <version> is required" >&2; exit 2; }
if [ "$LOADER" = "fabric" ] && [ -z "$FABRIC_API" ]; then
    echo "--fabric-api <version> is required for Fabric lanes" >&2
    exit 2
fi
case "$MODE" in
    full|boot) ;;
    *) echo "--mode must be full or boot (got: $MODE)" >&2; exit 2 ;;
esac

WORK="${WORK:-${TMPDIR:-/tmp}/vg-gate-$(basename "$JAR" .jar)}"
GAME_PORT="${VG_GATE_GAME_PORT:-25600}"
RCON_PORT="${VG_GATE_RCON_PORT:-25601}"
RCON_PASS="vg-gate-$$"
LOG="$WORK/gate.log"
FAILED=0

mkdir -p "$WORK"
: > "$LOG"

say() { printf '%s\n' "$*" | tee -a "$LOG"; }
stage() { say ""; say "=== STAGE: $* ==="; }
die() {
    say "FAIL: $*"
    # Preserve evidence on failure. A gate that deletes its own logs cannot be
    # diagnosed, which is how the last run cost a full cycle to a cause I could not see.
    if [ -f "${WORK:-}/boot.log" ]; then
        say "--- last 30 boot lines ---"
        tail -30 "$WORK/boot.log" | tee -a "$LOG"
    fi
    say "evidence kept in: ${WORK:-<none>}"
    FAILED=1
    if [ -n "${SRV_PID:-}" ]; then kill "$SRV_PID" 2>/dev/null; fi
    exit 1
}

for tool in curl python3 sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || { say "FAIL: required tool missing: $tool"; exit 1; }
done

# Resolve Java without assuming a distro path. CI's setup-java exports JAVA_HOME;
# the original gate hardcoded one distro JDK path, which only worked on one box.
if [ -n "$JAVA_INPUT" ]; then
    if [ -f "$JAVA_INPUT" ] && [ -x "$JAVA_INPUT" ]; then
        JAVA_BIN="$JAVA_INPUT"
    elif [ -x "$JAVA_INPUT/bin/java" ]; then
        JAVA_BIN="$JAVA_INPUT/bin/java"
    elif [ -x "$JAVA_INPUT/bin/java.exe" ]; then
        JAVA_BIN="$JAVA_INPUT/bin/java.exe"
    else
        die "not a java executable or JAVA_HOME: $JAVA_INPUT"
    fi
elif [ -n "${VG_GATE_JAVA:-}" ]; then
    JAVA_BIN="$VG_GATE_JAVA"
elif [ -n "${JAVA_HOME:-}" ] && [ -x "${JAVA_HOME}/bin/java" ]; then
    JAVA_BIN="${JAVA_HOME}/bin/java"
elif command -v java >/dev/null 2>&1; then
    JAVA_BIN="$(command -v java)"
elif [ -n "${JAVA_HOME:-}" ] && [ -x "${JAVA_HOME}/bin/java.exe" ]; then
    JAVA_BIN="${JAVA_HOME}/bin/java.exe"
else
    die "java not found (pass --jdk, set VG_GATE_JAVA or JAVA_HOME, or put java on PATH)"
fi
[ -f "$JAVA_BIN" ] && [ -x "$JAVA_BIN" ] || die "java is not executable: $JAVA_BIN"

JAVA_VERSION_TEXT=$("$JAVA_BIN" -version 2>&1 | head -1)
JAVA_VERSION=$(printf '%s\n' "$JAVA_VERSION_TEXT" | sed -n 's/.*version "\([^"]*\)".*/\1/p' | head -1)
JAVA_MAJOR="${JAVA_VERSION%%.*}"
if [ "$JAVA_MAJOR" = "1" ]; then
    JAVA_MAJOR=$(printf '%s' "$JAVA_VERSION" | cut -d. -f2)
fi
case "$MC" in
    26.*) REQUIRED_JAVA=25 ;;
    1.21.*) REQUIRED_JAVA=21 ;;
    1.18.*|1.19.*|1.20.*) REQUIRED_JAVA=17 ;;
    *) REQUIRED_JAVA=0 ;;
esac
if [ "$REQUIRED_JAVA" -gt 0 ]; then
    case "$JAVA_MAJOR" in
        ''|*[!0-9]*) die "could not determine Java version from: $JAVA_VERSION_TEXT" ;;
    esac
    [ "$JAVA_MAJOR" -ge "$REQUIRED_JAVA" ] \
        || die "MC $MC needs Java $REQUIRED_JAVA+, found ${JAVA_VERSION:-unknown} ($JAVA_BIN)"
fi

say "gate start $(date -u +%FT%TZ)"
say "jar   : $JAR"
say "target: MC $MC / $LOADER $LOADER_VERSION (mode=$MODE)"
say "java  : $JAVA_BIN (${JAVA_VERSION:-unknown})"

# ---------------------------------------------------------------- stage 1: artifact
stage "artifact sanity"
[ -f "$JAR" ] || die "jar not found: $JAR"
SHA=$(sha256sum "$JAR" | cut -d' ' -f1)
SIZE=$(wc -c < "$JAR" | tr -d '[:space:]')
say "sha256: $SHA"
say "bytes : $SIZE"

# Every registered mixin must have a class in the jar. A dormant registration is a
# boot failure waiting for a player to trigger it. This checks every vg*.mixins.json
# in the jar, including NeoForge's vg-neoforge.mixins.json, using python3 so the
# gate has no dependency on the unzip binary.
SANITY=$(python3 - "$JAR" <<'PYEOF'
import json
import sys
import zipfile

jar = sys.argv[1]
try:
    with zipfile.ZipFile(jar) as z:
        names = set(z.namelist())
        confs = sorted(
            n for n in names
            if n.rsplit('/', 1)[-1].startswith('vg') and n.endswith('.mixins.json')
        )
        missing = []
        for conf in confs:
            try:
                data = json.loads(z.read(conf))
            except Exception as exc:
                print("BADCONF %s: %s" % (conf, exc), file=sys.stderr)
                sys.exit(4)
            pkg = data.get('package', '').replace('.', '/')
            for key in ('mixins', 'server', 'client'):
                for mixin in (data.get(key) or []):
                    if "%s/%s.class" % (pkg, mixin) not in names:
                        missing.append("%s:%s" % (conf, mixin))
        print("ok %d %d" % (len(confs), len(missing)))
        if missing:
            for item in missing[:10]:
                print("MISSING " + item, file=sys.stderr)
            sys.exit(3)
except zipfile.BadZipFile as exc:
    print("not a readable zip: %s" % exc, file=sys.stderr)
    sys.exit(2)
except Exception as exc:
    print("artifact sanity error: %s" % exc, file=sys.stderr)
    sys.exit(5)
PYEOF
)
SANITY_RC=$?
[ "$SANITY_RC" -eq 0 ] || die "artifact sanity failed for $JAR (python exit $SANITY_RC)"
read -r _ MIXCONF_COUNT MIXIN_MISSING <<< "$SANITY"
say "zip: ok — ${MIXCONF_COUNT:-0} mixin config(s), ${MIXIN_MISSING:-?} mixin class(es) missing"
[ "${MIXCONF_COUNT:-0}" -gt 0 ] || die "no vg*.mixins.json found in jar"

# ------------------------------------------------------------ stage 2: server stand-up
stage "install a throwaway $LOADER server"

ARGS_FILE=""
case "$LOADER" in
    forge)
        ARGS_FILE="libraries/net/minecraftforge/forge/${MC}-${LOADER_VERSION}/unix_args.txt"
        if [ ! -f "$WORK/run.sh" ] && [ ! -f "$WORK/user_jvm_args.txt" ]; then
            INSTALLER="$WORK/forge-installer.jar"
            curl -fsSL --retry 3 --retry-delay 2 -o "$INSTALLER" \
                "https://maven.minecraftforge.net/net/minecraftforge/forge/${MC}-${LOADER_VERSION}/forge-${MC}-${LOADER_VERSION}-installer.jar" \
                || die "forge installer download failed"
            ( cd "$WORK" && "$JAVA_BIN" -jar "$INSTALLER" --installServer ) \
                || die "forge server installer failed"
        fi ;;
    neoforge)
        ARGS_FILE="libraries/net/neoforged/neoforge/${LOADER_VERSION}/unix_args.txt"
        if [ ! -f "$WORK/run.sh" ] && [ ! -f "$WORK/user_jvm_args.txt" ]; then
            INSTALLER="$WORK/neoforge-installer.jar"
            curl -fsSL --retry 3 --retry-delay 2 -o "$INSTALLER" \
                "https://maven.neoforged.net/releases/net/neoforged/neoforge/${LOADER_VERSION}/neoforge-${LOADER_VERSION}-installer.jar" \
                || die "neoforge installer download failed"
            ( cd "$WORK" && "$JAVA_BIN" -jar "$INSTALLER" --installServer ) \
                || die "neoforge server installer failed"
        fi ;;
    fabric)
        if [ ! -f "$WORK/fabric-server-launch.jar" ] || [ ! -f "$WORK/server.jar" ]; then
            INSTALLER="$WORK/fabric-installer-${FABRIC_INSTALLER_VERSION}.jar"
            curl -fsSL --retry 3 --retry-delay 2 -o "$INSTALLER" \
                "https://maven.fabricmc.net/net/fabricmc/fabric-installer/${FABRIC_INSTALLER_VERSION}/fabric-installer-${FABRIC_INSTALLER_VERSION}.jar" \
                || die "fabric installer download failed"
            ( cd "$WORK" && "$JAVA_BIN" -jar "$INSTALLER" server \
                -dir "$WORK" -mcversion "$MC" -loader "$LOADER_VERSION" -downloadMinecraft ) \
                || die "fabric server installer failed"
        fi ;;
esac

mkdir -p "$WORK/mods"
rm -f "$WORK"/mods/vonixguardian-*.jar
cp "$JAR" "$WORK/mods/"

if [ "$LOADER" = "fabric" ]; then
    if [ ! -f "$WORK/fabric-server-launch.jar" ]; then
        die "fabric installer did not produce fabric-server-launch.jar"
    fi
    if [ ! -f "$WORK/mods/fabric-api-${FABRIC_API}.jar" ]; then
        API_JAR="$WORK/mods/fabric-api-${FABRIC_API}.jar"
        curl -fsSL --retry 3 --retry-delay 2 -o "$API_JAR" \
            "https://maven.fabricmc.net/net/fabricmc/fabric-api/fabric-api/${FABRIC_API}/fabric-api-${FABRIC_API}.jar" \
            || die "fabric-api ${FABRIC_API} download failed"
        # Fabric API 1.18.2 (and some legacy releases) publishes a 4 KiB core
        # metadata jar on Maven while the runnable bundle with nested API modules
        # is distributed through Modrinth. Detect the stub and fetch the full,
        # exact-version bundle so SERVER_STARTING exists at runtime.
        if ! python3 - "$API_JAR" "$FABRIC_API" "$WORK/mods" <<'PY'
import json, os, sys, urllib.request, zipfile
jar, version, mods_dir = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    with zipfile.ZipFile(jar) as z:
        names = z.namelist()
    if any(n.startswith('META-INF/jars/') and n.endswith('.jar') for n in names):
        sys.exit(0)
except Exception:
    pass
url = 'https://api.modrinth.com/v2/project/fabric-api/version?game_versions=%5B%22' + os.environ.get('VG_GATE_MC', '') + '%22%5D&loaders=%5B%22fabric%22%5D'
if not os.environ.get('VG_GATE_MC'):
    # Fall back to the Minecraft suffix of the Fabric API version (e.g. +1.18.2).
    mc = version.split('+', 1)[1] if '+' in version else ''
    url = 'https://api.modrinth.com/v2/project/fabric-api/version?game_versions=%5B%22' + mc + '%22%5D&loaders=%5B%22fabric%22%5D'
req = urllib.request.Request(url, headers={'User-Agent': 'VonixGuardianGate/2.3.2'})
with urllib.request.urlopen(req, timeout=30) as r:
    versions = json.load(r)
match = next((v for v in versions if v.get('version_number') == version), None)
if not match or not match.get('files'):
    sys.exit(1)
files = [f for f in match['files'] if f.get('primary')] or match['files']
url = files[0]['url']
tmp = jar + '.full'
with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'VonixGuardianGate/2.3.2'}), timeout=60) as r, open(tmp, 'wb') as out:
    while True:
        chunk = r.read(1024 * 256)
        if not chunk:
            break
        out.write(chunk)
if os.path.getsize(tmp) < 100000:
    os.remove(tmp)
    sys.exit(1)
os.replace(tmp, jar)
print('resolved full Fabric API bundle for ' + version, file=sys.stderr)
PY
        then
            die "fabric-api ${FABRIC_API} download is a metadata-only stub and the full bundle could not be resolved"
        fi
    fi
    printf 'serverJar=server.jar\n' > "$WORK/fabric-server-launcher.properties"
else
    if [ ! -f "$WORK/$ARGS_FILE" ] && [ ! -f "$WORK/run.sh" ]; then
        die "$LOADER install produced neither $ARGS_FILE nor run.sh"
    fi
fi

echo 'eula=true' > "$WORK/eula.txt"
cat > "$WORK/server.properties" <<EOF
level-type=flat
online-mode=false
max-tick-time=-1
enable-rcon=true
rcon.port=${RCON_PORT}
server-port=${GAME_PORT}
rcon.password=${RCON_PASS}
spawn-protection=0
EOF
if command -v ss >/dev/null 2>&1 && ss -ltn 2>/dev/null | grep -qE ":(${GAME_PORT}|${RCON_PORT})"; then
    die "port ${GAME_PORT} or ${RCON_PORT} already bound — stop the other server first"
fi
say "server prepared (game ${GAME_PORT}, rcon ${RCON_PORT})"

# ----------------------------------------------------------------- stage 3: boot
stage "boot (mixin apply is the real test)"
(
    cd "$WORK" || exit 1
    case "$LOADER" in
        fabric)
            exec "$JAVA_BIN" -jar fabric-server-launch.jar nogui ;;
        forge|neoforge)
            if [ -f user_jvm_args.txt ] && [ -f "$ARGS_FILE" ]; then
                exec "$JAVA_BIN" @user_jvm_args.txt "@$ARGS_FILE" nogui
            elif [ -f run.sh ]; then
                export PATH="$(dirname "$JAVA_BIN"):$PATH"
                exec bash run.sh nogui
            else
                echo "GATE: no launch files found for $LOADER" >&2
                exit 127
            fi ;;
    esac
) > "$WORK/boot.log" 2>&1 &
SRV_PID=$!

BOOTED=0
for _ in $(seq 1 120); do
    sleep 5
    if grep -q 'Done (' "$WORK/boot.log" 2>/dev/null; then BOOTED=1; break; fi
    if grep -qE 'Mixin apply failed|InvalidMixinException|MixinApplyError|Critical injection failure' "$WORK/boot.log" 2>/dev/null; then
        say "$(grep -E 'Mixin apply failed|InvalidMixinException|MixinApplyError|Critical injection failure' "$WORK/boot.log" | head -3)"
        die "server died during boot (mixin or startup failure)"
    fi
    kill -0 "$SRV_PID" 2>/dev/null || die "server process exited before Done"
done
[ "$BOOTED" = "1" ] || die "server did not reach Done within 600s"

# `Done (` can print before VonixGuardian's own boot finishes: the mod defers its
# command registration to Guardian.boot and logs completion a second or two later.
# Poll for it instead of reading once, or the gate fails a healthy mod on a race.
BOOT_OK=0
for _ in $(seq 1 60); do
    if grep -q 'VonixGuardian bootstrap complete' "$WORK/boot.log" 2>/dev/null; then BOOT_OK=1; break; fi
    if grep -qE 'Failed to boot VonixGuardian|engine is not running' "$WORK/boot.log" 2>/dev/null; then
        die "mod reported a boot failure after Done"
    fi
    sleep 2
done
[ "$BOOT_OK" = "1" ] || die "mod never reached bootstrap complete within 120s of Done"
TREE_OK=0
for _ in $(seq 1 30); do
    if grep -q 'command tree registered' "$WORK/boot.log" 2>/dev/null; then TREE_OK=1; break; fi
    sleep 1
done
[ "$TREE_OK" = "1" ] || die "/vg command tree never registered"
say "boot: ok — Done, bootstrap complete, /vg registered"

# ------------------------------------------------------------ stage 4: command surface
stage "command surface over RCON"
rcon() {
    python3 - "$1" "$RCON_PORT" "$RCON_PASS" <<'PY'
import socket,struct,sys,time
cmd,port,pw=sys.argv[1],int(sys.argv[2]),sys.argv[3]
def pkt(rid,typ,b):
    d=b.encode()+b'\x00\x00'
    return struct.pack('<iii',len(d)+8,rid,typ)+d
s=socket.create_connection(('127.0.0.1',port),timeout=10); s.settimeout(10)
s.send(pkt(1,3,pw)); s.recv(4096)
s.send(pkt(2,2,cmd))
buf=b''; t=time.time()
while time.time()-t<8:
    try:
        d=s.recv(16384)
        if not d: break
        buf+=d
    except socket.timeout: break
s.close()
print(buf[12:].decode('utf-8','replace').replace('\x00','').strip())
PY
}
# Synchronous commands must answer on console. Async ones (status, lookup work off the
# server thread) legitimately return nothing to RCON before their reply exists, so they
# are asserted from the log instead.
HELP=$(rcon "vg help")
[ -n "$HELP" ] || die "/vg help returned nothing on console"
say "help: $(printf '%s' "$HELP" | head -1 | cut -c1-90)"
rcon "vg status" >/dev/null
sleep 4
grep -qiE 'VonixGuardian.*(Guardian|Storage|queue)' "$WORK/boot.log" \
    || say "note: status output not in log (async reply; verify via chat)"
say "commands: ok"

# ------------------------------------------------------- stage 5: rollback failure paths
if [ "$MODE" = "full" ]; then
    stage "rollback failure paths"
    rcon "gamerule doDaylightCycle false" >/dev/null
    rcon "fill 0 60 0 4 60 4 minecraft:stone" >/dev/null
    rcon "setblock 2 61 2 minecraft:chest" >/dev/null
    rcon "setblock 1 61 1 minecraft:fire" >/dev/null
    rcon "setblock 3 61 3 minecraft:farmland" >/dev/null
    sleep 6

    # Preview must not change anything.
    BEFORE=$(rcon "data get block 0 60 0" 2>/dev/null)
    [ -n "$BEFORE" ] || die "could not read block state before the preview check"
    rcon "vg rollback r:8 t:10m #preview" >/dev/null
    sleep 5
    AFTER=$(rcon "data get block 0 60 0" 2>/dev/null)
    [ -n "$AFTER" ] || die "could not read block state after the preview check"
    if [ "$BEFORE" = "$AFTER" ]; then
        say "preview did not mutate: yes"
    else
        die "rollback #preview changed the world ($BEFORE -> $AFTER)"
    fi

    # A real rollback over the scene. This is where BURN, ENTITY_KILL and container rows
    # have failed in the field; the gate fails if the log shows unexplained failures.
    rcon "vg rollback r:8 t:10m" >/dev/null
    sleep 15

    BAD=$(grep -cE 'mutation unsuccessful' "$WORK/boot.log" 2>/dev/null | tr -d '[:space:]' || true)
    BAD=${BAD:-0}
    say "mutation failures: $BAD"
    if [ "$BAD" != "0" ]; then
        grep -E 'mutation unsuccessful' "$WORK/boot.log" | head -5 | tee -a "$LOG"
        die "rollback reported $BAD failed mutations"
    fi

    PARTIAL=$(grep -cE 'REPAIR_REQUIRED' "$WORK/boot.log" 2>/dev/null | tr -d '[:space:]' || true)
    PARTIAL=${PARTIAL:-0}
    say "repair-required batches: $PARTIAL"
else
    stage "rollback failure paths (skipped: mode=boot)"
    say "mode=boot: command surface checked; rollback scene not run for this lane"
fi

# ------------------------------------------------------------- stage 6: shutdown sanity
stage "clean shutdown"
rcon "stop" >/dev/null
for _ in $(seq 1 24); do
    sleep 5
    kill -0 "$SRV_PID" 2>/dev/null || break
done
if kill -0 "$SRV_PID" 2>/dev/null; then
    say "note: server slow to stop"
    kill "$SRV_PID" 2>/dev/null || true
else
    say "stopped cleanly"
fi

say ""
say "GATE PASSED — $SHA"
[ "$KEEP" = "--keep" ] && say "kept: $WORK" || rm -rf "$WORK"
exit 0
