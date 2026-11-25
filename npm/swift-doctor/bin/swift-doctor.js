#!/usr/bin/env node
"use strict";

const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

function resolvePlatformPackage() {
  const { platform, arch } = process;
  if (platform === "darwin" && (arch === "arm64" || arch === "x64")) {
    return "@swift-doctor/darwin";
  }
  if (platform === "linux" && arch === "x64") {
    return "@swift-doctor/linux-x64";
  }
  if (platform === "linux" && arch === "arm64") {
    return "@swift-doctor/linux-arm64";
  }
  return null;
}

function resolveBinary() {
  if (process.env.SWIFT_DOCTOR_BINARY) {
    return process.env.SWIFT_DOCTOR_BINARY;
  }
  const pkgName = resolvePlatformPackage();
  if (!pkgName) {
    console.error(
      `error: swift-doctor does not ship a prebuilt binary for ${process.platform}/${process.arch}. ` +
        `Build from source with \`swift build -c release\` or install via Homebrew.`
    );
    process.exit(1);
  }
  try {
    const pkgJson = require.resolve(`${pkgName}/package.json`);
    const binPath = path.join(path.dirname(pkgJson), "bin", "swift-doctor");
    if (fs.existsSync(binPath)) {
      return binPath;
    }
  } catch {
    // Fall through to helpful error below.
  }
  console.error(
    `error: optional platform package ${pkgName} is not installed. ` +
      `Reinstall without --no-optional or install via Homebrew (brew install arjunrawal1/tap/swift-doctor).`
  );
  process.exit(1);
}

const binary = resolveBinary();
const result = spawnSync(binary, process.argv.slice(2), { stdio: "inherit" });
if (result.error) {
  console.error(`error: failed to launch ${binary}: ${result.error.message}`);
  process.exit(1);
}
if (result.signal) {
  process.kill(process.pid, result.signal);
}
process.exit(result.status ?? 0);
