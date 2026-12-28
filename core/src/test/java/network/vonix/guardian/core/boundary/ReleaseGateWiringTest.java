package network.vonix.guardian.core.boundary;

import network.vonix.guardian.core.action.ActionType;
import org.junit.jupiter.api.Test;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

/**
 * Guards the Phase 0 release-gate wiring and the docs truth pass.
 *
 * <p>The gate only blocks a broken jar if every cell builds and every built jar
 * is actually gated. A matrix edit that adds a cell to one workflow and forgets
 * the other reintroduces the 2.3.1 failure mode (build green, jar never booted).
 * The docs checks keep README/INSTALL/AGENTS/TODO pinned to the root
 * {@code mod_version} instead of drifting a release behind again.</p>
 */
class ReleaseGateWiringTest {

    private static final List<String> ALL_MODULES = List.of(
            "mc-1.18.2:forge",
            "mc-1.18.2:fabric",
            "mc-1.19.2:forge",
            "mc-1.19.2:fabric",
            "mc-1.20.1:forge",
            "mc-1.20.1:fabric",
            "mc-1.21.1:neoforge",
            "mc-1.21.1:fabric",
            "mc-26.1.2:neoforge",
            "mc-26.2:neoforge",
            "mc-26.2:fabric",
            "mc-26.3:neoforge",
            "mc-26.3:fabric"
    );

    @Test
    void buildAndReleaseWorkflowsBuildAllThirteenLanesWithTheRightToolchains() throws Exception {
        Path root = repoRoot();
        String build = Files.readString(root.resolve(".github/workflows/build.yml"));
        String release = Files.readString(root.resolve(".github/workflows/release.yml"));

        assertThat(ALL_MODULES).hasSize(13);
        for (String module : ALL_MODULES) {
            String buildLine = matrixEntry(build, "module: '" + module + "'");
            assertThat(buildLine)
                    .as("build.yml jars matrix must include %s", module)
                    .isNotNull();
            assertThat(matrixEntry(release, "module: '" + module + "'"))
                    .as("release.yml matrix must include %s", module)
                    .isNotNull();
        }

        // The 26.x NeoForge cells need Gradle 9.2.0 (Gradle 8.10.2 cannot load
        // Java 25 bytecode); the Fabric 26.x cells need Gradle 9.6.0 for Loom 1.17.
        assertThat(matrixEntry(build, "module: 'mc-26.1.2:neoforge'")).contains("gradle: '9.2.0'");
        assertThat(matrixEntry(build, "module: 'mc-26.2:neoforge'")).contains("gradle: '9.2.0'");
        assertThat(matrixEntry(build, "module: 'mc-26.3:neoforge'")).contains("gradle: '9.2.0'");
        assertThat(matrixEntry(build, "module: 'mc-26.2:fabric'")).contains("gradle: '9.6.0'");
        assertThat(matrixEntry(build, "module: 'mc-26.3:fabric'")).contains("gradle: '9.6.0'");
        for (String module : ALL_MODULES) {
            assertThat(matrixEntry(build, "module: '" + module + "'")).doesNotContain("gradle: '8.10.2'");
        }
    }

    @Test
    void gateWorkflowBootChecksAllThirteenJarsAndBlocksReleases() throws Exception {
        Path root = repoRoot();
        String gate = Files.readString(root.resolve(".github/workflows/gate.yml"));
        String build = Files.readString(root.resolve(".github/workflows/build.yml"));
        String release = Files.readString(root.resolve(".github/workflows/release.yml"));

        assertThat(gate).contains("workflow_call:");
        assertThat(build).contains("uses: ./.github/workflows/gate.yml");
        assertThat(release).contains("uses: ./.github/workflows/gate.yml");
        assertThat(release).contains("needs: [build-all, build-fabric-26x, gate]");
        assertThat(release).contains("needs: [core, build-all, build-fabric-26x]");

        for (String module : ALL_MODULES) {
            String lane = module.replace(':', '-');
            String artifact = "jar-" + lane;
            String line = matrixEntry(gate, "lane: '" + lane + "'");
            assertThat(line)
                    .as("gate.yml must boot-check %s", lane)
                    .isNotNull();
            assertThat(line).contains("artifact: '" + artifact + "'");
            assertThat(line).contains("mc: '" + module.substring(3, module.indexOf(':')) + "'");
            if (lane.startsWith("mc-26.")) {
                assertThat(line).as("26.x gate lane %s", lane).contains("mode: 'boot'");
                assertThat(line).contains("jdk: '25'");
            } else {
                assertThat(line).as("fleet gate lane %s runs the full rollback scene", lane)
                        .contains("mode: 'full'");
                String expectedJdk = lane.startsWith("mc-1.21.1") ? "21" : "17";
                assertThat(line).contains("jdk: '" + expectedJdk + "'");
            }
            if (lane.endsWith("-fabric")) {
                assertThat(line).contains("fabric_api:");
            }
        }
    }

    @Test
    void gateScriptCoversEveryLoaderAndFailsOnPreviewMutation() throws Exception {
        Path root = repoRoot();
        String script = Files.readString(root.resolve("scripts/gate-release.sh"));

        assertThat(script).contains("--loader");
        assertThat(script).contains("forge|neoforge|fabric");
        assertThat(script).contains("--mode");
        assertThat(script).contains("--fabric-api");
        assertThat(script).contains("JAVA_BIN");
        assertThat(script).doesNotContain("/usr/lib/jvm/java-17");
        assertThat(script).as("NeoForge uses vg-neoforge.mixins.json; the sanity scan must not hardcode vg.mixins.json")
                .contains("startswith('vg') and n.endswith('.mixins.json')");
        assertThat(script).contains("die \"rollback #preview changed the world");
        assertThat(script).contains("forge-${MC}-${LOADER_VERSION}-installer.jar");
        assertThat(script).contains("neoforge-${LOADER_VERSION}-installer.jar");
        assertThat(script).contains("fabric-installer-${FABRIC_INSTALLER_VERSION}.jar");
    }

    @Test
    void publicDocsMatchTheGradleReleaseVersion() throws Exception {
        Path root = repoRoot();
        String props = Files.readString(root.resolve("gradle.properties"));
        String version = null;
        for (String line : props.split("\\R")) {
            if (line.startsWith("mod_version=")) {
                version = line.substring("mod_version=".length()).trim();
            }
        }
        assertThat(version).isNotBlank();

        String readme = Files.readString(root.resolve("README.md"));
        assertThat(readme).contains("**Current release:** `" + version + "`");
        assertThat(readme).contains("`mod_version`, which is `" + version + "`");
        assertThat(readme).contains("vonixguardian-neoforge-26.3-" + version + ".jar");
        assertThat(readme).contains("(" + ActionType.values().length + " action types)");
        assertThat(readme).doesNotContain("**Current release:** `2.2.1`");
        assertThat(readme).doesNotContain("`mod_version` is\n> still `2.2");

        assertThat(Files.readString(root.resolve("docs/INSTALL.md")))
                .contains("# VonixGuardian — Install Guide (v" + version + ")")
                .contains("all version `" + version + "`")
                .contains("vonixguardian-forge-1.20.1-" + version + ".jar");
        assertThat(Files.readString(root.resolve("AGENTS.md")))
                .contains("**Project release:** **`" + version + "`**")
                .contains("embedded public version on every current cell");
        assertThat(Files.readString(root.resolve("docs/DATABASE.md")))
                .contains("**Version:** " + version);
        assertThat(Files.readString(root.resolve("docs/COREPROTECT-COMPARISON.md")))
                .contains("**Current `" + version + "` release:**");
        assertThat(Files.readString(root.resolve("docs/COMMON-V2-REPOSITORY.md")))
                .contains("current release in this tree is **" + version + "**");
        assertThat(Files.readString(root.resolve("TODO.md")))
                .contains("**Status at " + version);
        assertThat(Files.readString(root.resolve("docs/DEVELOPMENT.md")))
                .contains("release matrix produces **13 jars**")
                .doesNotContain("produces **8 jars**");
    }

    private static String matrixEntry(String yaml, String needle) {
        for (String line : yaml.split("\\R")) {
            if (line.contains(needle)) {
                return line;
            }
        }
        return null;
    }

    private static Path repoRoot() {
        Path root = CoreImportBoundaryTest.repoRoot();
        assumeTrue(root != null, "repo root not resolvable");
        return root;
    }
}
