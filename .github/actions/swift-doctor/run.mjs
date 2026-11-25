#!/usr/bin/env node
// Composite GitHub Action runner for swift-doctor (zero external npm dependencies).
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const STICKY_MARKER = "<!-- swift-doctor-summary -->";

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
    if (baseRef) args.push("--base", baseRef);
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

async function upsertStickyComment(apiBase, repo, prNumber, token, body) {
  const comments = await githubRequest(`${apiBase}/repos/${repo}/issues/${prNumber}/comments?per_page=100`, token);
  const existing = Array.isArray(comments) ? comments.find((c) => typeof c.body === "string" && c.body.includes(STICKY_MARKER)) : null;
  if (existing) {
    await githubRequest(`${apiBase}/repos/${repo}/issues/comments/${existing.id}`, token, "PATCH", { body });
  } else {
    await githubRequest(`${apiBase}/repos/${repo}/issues/${prNumber}/comments`, token, "POST", { body });
  }
}

async function postInlineReviewComments(apiBase, repo, prNumber, commitSha, token, diagnostics) {
  const fileFindings = diagnostics.filter((d) => d.scopeKind === "file-level" && d.filePath && typeof d.line === "number");
  if (fileFindings.length === 0) return;

  const existing = await githubRequest(`${apiBase}/repos/${repo}/pulls/${prNumber}/comments?per_page=100`, token).catch(() => []);
  const existingKeys = new Set(
    (Array.isArray(existing) ? existing : []).map((c) => `${c.path}:${c.line}:${c.body?.slice(0, 60) ?? ""}`)
  );

  for (const d of fileFindings.slice(0, 20)) {
    const body = `**swift-doctor** (\`${d.rule}\`, ${d.severity}): ${d.title}\n\n${d.message}\n\n**Fix:** ${d.fix?.summary ?? d.help ?? ""}`;
    const key = `${d.filePath}:${d.line}:${body.slice(0, 60)}`;
    if (existingKeys.has(key)) continue;
    try {
      await githubRequest(`${apiBase}/repos/${repo}/pulls/${prNumber}/comments`, token, "POST", {
        body,
        commit_id: commitSha,
        path: d.filePath,
        line: d.line,
        side: "RIGHT",
      });
    } catch {
      // Line may fall outside the PR diff hunk; ignore gracefully.
    }
  }
}

async function postCommitStatus(apiBase, repo, sha, token, report, cliExitCode) {
  const score = report.summary?.score;
  const label = report.summary?.scoreLabel;
  const errors = report.summary?.errorCount ?? 0;
  const warnings = report.summary?.warningCount ?? 0;
  const state = cliExitCode === 0 ? "success" : "failure";
  const description =
    typeof score === "number"
      ? `Score ${score}/100 (${label}) — ${errors} errors, ${warnings} warnings`
      : `${errors} errors, ${warnings} warnings (${report.mode ?? "diff"} scan)`;
  await githubRequest(`${apiBase}/repos/${repo}/statuses/${sha}`, token, "POST", {
    state,
    context: "swift-doctor",
    description: description.slice(0, 140),
  });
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

    const token = env("GITHUB_TOKEN");
    const repo = env("GITHUB_REPOSITORY");
    const apiBase = env("GITHUB_API_URL", "https://api.github.com");
    const prNumber = eventPayload?.pull_request?.number;
    const sha = eventPayload?.pull_request?.head?.sha || env("GITHUB_SHA");

    if (token && repo) {
      if (prNumber && isTrue(env("INPUT_COMMENT", "true"))) {
        try {
          await upsertStickyComment(apiBase, repo, prNumber, token, formatSummaryMarkdown(report));
        } catch (err) {
          console.warn(`warning: failed to post PR comment: ${err.message}`);
        }
      }
      if (prNumber && sha && isTrue(env("INPUT_REVIEW_COMMENTS", "true"))) {
        try {
          await postInlineReviewComments(apiBase, repo, prNumber, sha, token, report.diagnostics ?? []);
        } catch (err) {
          console.warn(`warning: failed to post inline review comments: ${err.message}`);
        }
      }
      if (sha && isTrue(env("INPUT_COMMIT_STATUS", "true"))) {
        try {
          await postCommitStatus(apiBase, repo, sha, token, report, run.status ?? 0);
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
