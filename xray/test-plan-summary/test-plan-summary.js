#!/usr/bin/env node
// Summary of the Test Plan a run reports to: "<RUN TYPE> <PROJECT TYPE> <MAJOR VERSION>",
// e.g. "RELEASE OSS 27.01". The run type is the one test-execution-fields puts in the
// Test Execution title.
//
// Environment: PROJECT_TYPE, MAJOR_VERSION, RUN_TYPE (optional, forces the run type),
// GITHUB_EVENT_NAME, GITHUB_REF_NAME, GITHUB_OUTPUT (optional: outputs also go to stdout).
const fs = require("node:fs");
const { resolveRunType } = require("../lib/run-type");

const env = process.env;
const projectType = env.PROJECT_TYPE || "";
const majorVersion = env.MAJOR_VERSION || "";
if (!projectType || !majorVersion) {
  console.error("::error::project_type and major_version are required");
  process.exit(1);
}

const runType = resolveRunType({
  forced: env.RUN_TYPE,
  eventName: env.GITHUB_EVENT_NAME,
  refName: env.GITHUB_REF_NAME,
});
const summary = `${runType} ${projectType} ${majorVersion}`;

const outputs = `summary=${summary}\nrun_type=${runType}\n`;
if (env.GITHUB_OUTPUT) fs.appendFileSync(env.GITHUB_OUTPUT, outputs);
console.log(`Test Plan summary: ${summary}`);
