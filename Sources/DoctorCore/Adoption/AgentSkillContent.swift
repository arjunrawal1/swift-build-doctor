import Foundation

/// Self-contained coding-agent skill content shipped inside the `swift-doctor` binary.
/// Requires zero runtime network calls.
public enum AgentSkillContent {
    public static let relativeCursorPath = ".cursor/skills/swift-doctor/SKILL.md"
    public static let relativeClaudePath = ".claude/skills/swift-doctor/SKILL.md"
    public static let relativeAgentsPath = ".agents/skills/swift-doctor/SKILL.md"

    public static let markdown: String = """
    ---
    name: swift-doctor
    description: Diagnose and fix Swift and Xcode build, performance, correctness, architecture, security, and accessibility issues using the local `swift-doctor` CLI.
    ---

    # swift-doctor

    Use `swift-doctor` to run a fast, offline, deterministic 6-pillar health scan on Swift and Xcode repositories and apply high-impact fixes in a scan -> fix -> re-verify loop.

    ## Quick workflow

    1. **Baseline scan (structured JSON):**
       ```bash
       swift-doctor --json --blocking none
       ```
       - For multi-scheme Xcode projects, pass `--scheme <Name>` (or `-y` to scan all schemes).
       - For standalone `Package.swift` repositories, run from the package root with no flags.
       - To focus on your current branch changes, run:
         ```bash
         swift-doctor --scope lines --json --blocking none
         ```
       - For staged pre-commit checks:
         ```bash
         swift-doctor --staged --blocking error --no-color
         ```

    2. **Inspect any finding with code frame & fix steps:**
       ```bash
       swift-doctor why 1
       swift-doctor why <file:line>
       swift-doctor why <finding-id>
       swift-doctor rules explain <rule-id>
       ```

    3. **Fix highest-impact scored errors first:**
       - Prioritize findings listed in `schemes[0].score.projected.after` and `severity == "error"`.
       - Check `fix.kind`, `fix.summary`, and `fix.steps` in the JSON output.
       - Apply minimal, targeted code or build-setting edits.
       - Only use inline suppression (`// swift-doctor-disable-next-line <rule-id> -- <reason>`) when a finding is genuinely intentional and cannot be fixed cleanly; inline-suppressed findings still count in the 0-100 health score.

    4. **Re-verify:**
       - Re-run `swift-doctor --json --blocking none` (or `swift-doctor --score`) to confirm the issue is resolved and the score improved.
       - Run `swift test` or `xcodebuild` as appropriate to confirm project builds and tests remain green.

    ## Build calibration (optional)

    - If you have an `xcodebuild` text log (local or CI), pass `--build-log <file>` to calibrate Build Time savings into measured seconds and unlock `build/slow-type-check` and `build/fixed-overhead`.
    - On macOS, run `swift-doctor measure --scheme <Name>` (or `--print` to inspect commands) to capture clean and incremental build logs automatically.

    ## Rules, configuration & docs

    - List all 54 rules across the 6 pillars (`Build`, `Performance`, `Correctness`, `Architecture`, `Security`, `Accessibility`):
      ```bash
      swift-doctor rules list --no-color
      ```
    - Configure thresholds, accepted findings, or rule severities in `doctor.config.json` (or via `swift-doctor rules set <rule> <off|warn|error>`).
    - Exit codes: `0` clean/non-blocking, `1` blocking findings or invalid input/config, `2` `xcodebuild`/`model` failure.
    - Key JSON fields (`schemaVersion: 1`): `summary.{score,scoreLabel,errorCount,warningCount}`, `schemes[0].score.projected.after`, `diagnostics[].{rule,severity,filePath,line,message,docs,fix:{kind,summary,steps}}`.
    - Machine-readable docs: `https://arjunrawal1.github.io/swift-doctor/llms.txt` and `https://arjunrawal1.github.io/swift-doctor/llms-full.txt`.
    """
}
