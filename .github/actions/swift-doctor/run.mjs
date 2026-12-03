#!/usr/bin/env node
// Composite GitHub Action runner for swift-doctor (zero external npm dependencies).
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const STICKY_MARKER = "<!-- swift-doctor-summary -->";
const REVIEW_MARKER = "<!-- swift-doctor-review -->";

function env(name, fallback = "") {
  return process.env[name] ?? fallback;
}

function isTrue(val) {
  return String(val).toLowerCase() === "true";
}

function appendOutput(key, value) {
  const outputPath = process.env.GITHUB_OUTPUT;
  if (!outputPath) return;
  fs.appendFileSync(outputPath, `${key}=${value ?? ""}\n`, "utf8");
}

function writeStepSummary(markdown) {
  const summaryPath = process.env.GITHUB_STEP_SUMMARY;
  if (!summaryPath || !markdown) return;
  try {
    fs.appendFileSync(summaryPath, markdown + "\n", "utf8");
  } catch (err) {
    console.warn(`warning: failed to write GITHUB_STEP_SUMMARY: ${err.message}`);
  }
}

function ensureBaseCommitFetched(dir, baseSha) {
  if (!baseSha) return;
  const check = spawnSync("git", ["-C", dir, "cat-file", "-e", `${baseSha}^{commit}`], { stdio: "ignore" });
  if (check.status === 0) return;
  spawnSync("git", ["-C", dir, "fetch", "--no-tags", "--depth=1", "origin", baseSha], { stdio: "ignore" });
}

function buildCliArgs(reportPath, eventPayload) {
  const dir = env("INPUT_DIRECTORY", ".");
  const args = [dir, "--json-out", reportPath, "--no-color", "--yes"];
  const scheme = env("INPUT_SCHEME").trim();
  if (scheme) args.push("--scheme", scheme);
  const configuration = env("INPUT_CONFIGURATION", "Debug").trim();
  if (configuration) args.push("--configuration", configuration);

  const blocking = env("INPUT_BLOCKING", "none").trim() || "none";
  args.push("--blocking", blocking);

  const isPR = env("GITHUB_EVENT_NAME") === "pull_request" || env("GITHUB_EVENT_NAME") === "pull_request_target";
  const scope = env("INPUT_SCOPE", "lines").trim() || "lines";
  if (isPR && (scope === "files" || scope === "lines")) {
    args.push("--scope", scope);
    const baseRef = env("INPUT_BASE").trim() || (eventPayload?.pull_request?.base?.sha ?? "");
    if (baseRef) {
      ensureBaseCommitFetched(dir, baseRef);
      args.push("--base", baseRef);
    }
  }
  return args;
}

function formatSummaryMarkdown(report) {
  const summary = report.summary ?? {};
  const scheme = Array.isArray(report.schemes) && report.schemes.length > 0 ? report.schemes[0] : null;
  const scoreObj = scheme?.score ?? null;
  const lines = [STICKY_MARKER, "## Swift Doctor Report", ""];

  if (scoreObj && typeof scoreObj.value === "number") {
    lines.push(`**Score:** **${scoreObj.value} / 100** (${scoreObj.label})`);
    if (scoreObj.projected && typeof scoreObj.projected.value === "number") {
      lines.push(`*Top ${scoreObj.projected.after.length} fixes would bring the score to **${scoreObj.projected.value}**.*`);
    }
    lines.push("");
    const pillars = scoreObj.pillars ?? {};
    const names = ["Build", "Performance", "Correctness", "Architecture", "Security", "Accessibility"];
    const header = `| ${names.join(" | ")} |`;
    const sep = `| ${names.map(() => "---:").join(" | ")} |`;
    const vals = names.map((name) => {
      const p = pillars[name];
      if (!p || !p.applicable || p.value === null || p.value === undefined) return "n/a";
      return String(p.value);
    });
    lines.push(header, sep, `| ${vals.join(" | ")} |`, "");
  } else {
    lines.push(`**Mode:** \`${report.mode ?? "files"}\` (diff-scoped PR scan)`);
    lines.push("");
  }

  const errCount = summary.errorCount ?? 0;
  const warnCount = summary.warningCount ?? 0;
  lines.push(`**Issues:** ${errCount} error${errCount === 1 ? "" : "s"}, ${warnCount} warning${warnCount === 1 ? "" : "s"}`);

  const diagnostics = Array.isArray(report.diagnostics) ? report.diagnostics : [];
  if (diagnostics.length > 0) {
    lines.push("", "### Top Findings", "");
    for (const d of diagnostics.slice(0, 10)) {
      const loc = d.filePath ? (d.line ? `\`${d.filePath}:${d.line}\`` : `\`${d.filePath}\``) : "";
      const sev = d.severity === "error" ? "**ERROR**" : "WARN";
      lines.push(`- ${sev} \`${d.rule}\` ${loc} — ${d.title}`);
      if (d.fix?.summary) {
        lines.push(`  - Fix: ${d.fix.summary}`);
      }
    }
    if (diagnostics.length > 10) {
      lines.push("", `*… and ${diagnostics.length - 10} more findings.*`);
    }
  } else {
    lines.push("", "No issues found in this scan.");
  }

  lines.push("", "---", "*Generated offline by [swift-doctor](https://github.com/arjunrawal1/swift-doctor).*");
  return lines.join("\n");
}

async function githubRequest(url, token, method = "GET", body = undefined) {
  const res = await fetch(url, {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      "Content-Type": "application/json",
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!res.ok) {
    const text = await res.text().catch(() => "");
    throw new Error(`GitHub API ${method} ${url} failed (${res.status}): ${text.slice(0, 200)}`);
  }
  return res.status === 204 ? null : res.json();
}

async function upsertStickyComment(apiBase, repo, prNumber, token, body, { createIfMissing = true } = {}) {
  const comments = await githubRequest(`${apiBase}/repos/${repo}/issues/${prNumber}/comments?per_page=100`, token);
  const existing = Array.isArray(comments) ? comments.find((c) => typeof c.body === "string" && c.body.includes(STICKY_MARKER)) : null;
  if (existing) {
    await githubRequest(`${apiBase}/repos/${repo}/issues/comments/${existing.id}`, token, "PATCH", { body });
  } else if (createIfMissing) {
    await githubRequest(`${apiBase}/repos/${repo}/issues/${prNumber}/comments`, token, "POST", { body });
  }
}

function parseCommentableLines(files) {
  const byFile = new Map();
  for (const file of files) {
    if (!file || !file.filename || !file.patch) continue;
    const lines = new Set();
    let newLine = 0;
    for (const patchLine of file.patch.split("\n")) {
      const hunk = patchLine.match(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@/);
      if (hunk) {
        newLine = Number(hunk[1]);
        continue;
      }
      if (patchLine.startsWith("+") || patchLine.startsWith(" ")) {
        lines.add(newLine);
        newLine += 1;
      }
    }
    byFile.set(file.filename, lines);
  }
  return byFile;
}

async function postInlineReviewComments(apiBase, repo, prNumber, commitSha, token, diagnostics, directoryInput) {
  const files = await githubRequest(`${apiBase}/repos/${repo}/pulls/${prNumber}/files?per_page=100`, token).catch(() => []);
  const commentableByFile = parseCommentableLines(Array.isArray(files) ? files : []);
  const dirPrefix = String(directoryInput || ".").replace(/^\.\/?/, "").replace(/\/$/, "");

  const resolveRepoPath = (filePath) => {
    const norm = String(filePath || "").replace(/\\/g, "/").replace(/^\.\//, "");
    if (commentableByFile.has(norm)) return norm;
    const prefixed = dirPrefix ? `${dirPrefix}/${norm}` : norm;
    if (commentableByFile.has(prefixed)) return prefixed;
    return null;
  };

  const fileFindings = diagnostics.filter((d) => d.scopeKind === "file-level" && d.filePath && typeof d.line === "number" && d.line > 0);
  const seen = new Set();
  const batchComments = [];
  for (const d of fileFindings) {
    const repoPath = resolveRepoPath(d.filePath);
    if (!repoPath) continue;
    const allowedLines = commentableByFile.get(repoPath);
    if (!allowedLines || !allowedLines.has(d.line)) continue;
    const dedupeKey = `${repoPath}:${d.line}:${d.rule}`;
    if (seen.has(dedupeKey)) continue;
    seen.add(dedupeKey);
    const docsUrl = `https://arjunrawal1.github.io/swift-doctor/rules/${d.rule}.html`;
    const fixText = d.fix?.summary ?? d.help ?? "";
    const fixSection = fixText ? `\n\n**Fix:** ${fixText}` : "";
    batchComments.push({
      path: repoPath,
      line: d.line,
      side: "RIGHT",
      body: `${REVIEW_MARKER}\n**swift-doctor** (\`${d.rule}\`, ${d.severity}): ${d.title}\n\n${d.message}${fixSection}\n\n[Rule docs](${docsUrl})`,
    });
  }

  // Capture prior swift-doctor review comments so we clear stale ones after posting (or on clean scan).
  const existing = await githubRequest(`${apiBase}/repos/${repo}/pulls/${prNumber}/comments?per_page=100`, token).catch(() => []);
  const priorIds = (Array.isArray(existing) ? existing : [])
    .filter((c) => typeof c.body === "string" && (c.body.includes(REVIEW_MARKER) || c.body.startsWith("**swift-doctor** (")))
    .map((c) => c.id);

  // If findings exist but none mapped onto diff hunks, preserve prior feedback rather than wiping it.
  if (batchComments.length === 0 && fileFindings.length > 0) return;

  if (batchComments.length > 0) {
    await githubRequest(`${apiBase}/repos/${repo}/pulls/${prNumber}/reviews`, token, "POST", {
      commit_id: commitSha,
      event: "COMMENT",
      comments: batchComments.slice(0, 30),
    });
  }

  for (const id of priorIds) {
    try {
      await githubRequest(`${apiBase}/repos/${repo}/pulls/comments/${id}`, token, "DELETE");
    } catch {
      // Ignore already-deleted or inaccessible review comments.
    }
  }
}

async function postCommitStatus(apiBase, repo, sha, token, report, cliExitCode, runUrl) {
  const score = report.summary?.score;
  const label = report.summary?.scoreLabel;
  const errors = report.summary?.errorCount ?? 0;
  const warnings = report.summary?.warningCount ?? 0;
  const state = cliExitCode === 0 ? "success" : "failure";
  const description =
    typeof score === "number"
      ? `Score ${score}/100 (${label}) — ${errors} errors, ${warnings} warnings`
      : `${errors} errors, ${warnings} warnings (${report.mode ?? "diff"} scan)`;
  const payload = {
    state,
    context: "swift-doctor",
    description: description.slice(0, 140),
  };
  if (runUrl) payload.target_url = runUrl;
  await githubRequest(`${apiBase}/repos/${repo}/statuses/${sha}`, token, "POST", payload);
}

async function main() {
  const binary = env("SWIFT_DOCTOR_BIN");
  if (!binary) {
    console.error("error: SWIFT_DOCTOR_BIN is not set");
    process.exit(1);
  }

  let eventPayload = null;
  const eventPath = env("GITHUB_EVENT_PATH");
  if (eventPath && fs.existsSync(eventPath)) {
    try {
      eventPayload = JSON.parse(fs.readFileSync(eventPath, "utf8"));
    } catch {
      eventPayload = null;
    }
  }

  const reportPath = path.join(os.tmpdir(), `swift-doctor-report-${Date.now()}.json`);
  const args = buildCliArgs(reportPath, eventPayload);

  const run = spawnSync(binary, args, { encoding: "utf8" });
  if (run.stdout) process.stdout.write(run.stdout);
  if (run.stderr) process.stderr.write(run.stderr);

  let report = null;
  if (fs.existsSync(reportPath)) {
    try {
      report = JSON.parse(fs.readFileSync(reportPath, "utf8"));
    } catch {
      report = null;
    }
  }

  if (report) {
    appendOutput("score", report.summary?.score ?? "");
    appendOutput("score-label", report.summary?.scoreLabel ?? "");
    appendOutput("error-count", report.summary?.errorCount ?? 0);
    appendOutput("warning-count", report.summary?.warningCount ?? 0);
    appendOutput("report-path", reportPath);

    const summaryMarkdown = formatSummaryMarkdown(report);
    writeStepSummary(summaryMarkdown);

    const token = env("GITHUB_TOKEN");
    const repo = env("GITHUB_REPOSITORY");
    const apiBase = env("GITHUB_API_URL", "https://api.github.com");
    const serverUrl = env("GITHUB_SERVER_URL", "https://github.com");
    const runId = env("GITHUB_RUN_ID");
    const runUrl = repo && runId ? `${serverUrl}/${repo}/actions/runs/${runId}` : "";
    const prNumber = eventPayload?.pull_request?.number;
    const sha = eventPayload?.pull_request?.head?.sha || env("GITHUB_SHA");

    if (token && repo) {
      if (prNumber && isTrue(env("INPUT_COMMENT", "true"))) {
        const hasDiagnostics = Array.isArray(report.diagnostics) && report.diagnostics.length > 0;
        const commentOnClean = isTrue(env("INPUT_COMMENT_ON_CLEAN", "true"));
        try {
          await upsertStickyComment(apiBase, repo, prNumber, token, summaryMarkdown, {
            createIfMissing: hasDiagnostics || commentOnClean,
          });
        } catch (err) {
          console.warn(`warning: failed to post PR comment: ${err.message}`);
        }
      }
      if (prNumber && sha && isTrue(env("INPUT_REVIEW_COMMENTS", "true"))) {
        try {
          await postInlineReviewComments(apiBase, repo, prNumber, sha, token, report.diagnostics ?? [], env("INPUT_DIRECTORY", "."));
        } catch (err) {
          console.warn(`warning: failed to post inline review comments: ${err.message}`);
        }
      }
      if (sha && isTrue(env("INPUT_COMMIT_STATUS", "true"))) {
        try {
          await postCommitStatus(apiBase, repo, sha, token, report, run.status ?? 0, runUrl);
        } catch (err) {
          console.warn(`warning: failed to update commit status: ${err.message}`);
        }
      }
    }
  }

  process.exit(run.status ?? 1);
}

main().catch((err) => {
  console.error(`error: ${err.message}`);
  process.exit(1);
});
