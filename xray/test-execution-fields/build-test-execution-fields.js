// Build the Jira "info" payload (issueJiraFields.json) used by the Xray import
// multipart endpoint to create/update the Test Execution issue.
//
// All values come from environment variables (set by the workflow step):
//   NORMALIZED_TYPE_TEST_EXECUTION, NORMALIZED_TYPE_ENVIRONMENT, NORMALIZED_COMPONENT_NAME,
//   NORMALIZED_OPERATING_SYSTEM, NORMALIZED_DATABASE_NAME, NORMALIZED_BROWSER,
//   MAJOR_VERSION, MINOR_VERSION, MODULE_NAME, TEST_PLAN_KEY, WORKFLOW_RUN_URL
// Optional overrides (MON behaviour when unset):
//   XRAY_PROJECT_KEY (default MON), JIRA_COMPONENTS (comma-separated, default MODULE_NAME),
//   XRAY_ENVIRONMENTS (comma-separated Test Environments, replaces the computed list),
//   RUN_TYPE (NIGHTLY, HOTFIX, RELEASE or COMMON, replaces the event-based run type),
//   TEST_EXECUTION_ASSIGNEE_ID (Jira account id, unset = no assignee).
// Args: <output-file>
const fs = require("node:fs");

const outputFile = process.argv[2];
if (!outputFile) {
  console.error("Usage: node build-test-execution-fields.js <output-file>");
  process.exit(1);
}

const env = process.env;
// Some products have no version, OS or database: drop those parts when empty.
const version = [env.MAJOR_VERSION, env.MINOR_VERSION].filter(Boolean).join(".");
const platform = [env.NORMALIZED_OPERATING_SYSTEM, env.NORMALIZED_DATABASE_NAME].filter(Boolean).join(" + ");
const splitList = (value) => (value || "").split(",").map((item) => item.trim()).filter(Boolean);

// Run type mirrors the Test Plan naming (jira-generate-summary): scheduled runs are
// NIGHTLY, hotfix/release branches HOTFIX/RELEASE, everything else COMMON.
const ref = env.GITHUB_REF_NAME || "";
// RUN_TYPE forces it, e.g. a manual run flagged as nightly.
const runType = env.RUN_TYPE ||
  (env.GITHUB_EVENT_NAME === "schedule"
    ? "NIGHTLY"
    : ref.startsWith("hotfix")
      ? "HOTFIX"
      : ref.startsWith("release")
        ? "RELEASE"
        : "COMMON");

// Test Execution title (the run type is surfaced right after the [TYPE] tag).
const summary = [
  `[${env.NORMALIZED_TYPE_TEST_EXECUTION}]`,
  runType,
  env.NORMALIZED_TYPE_ENVIRONMENT,
  env.NORMALIZED_COMPONENT_NAME,
  version,
  platform ? `(${platform})` : "",
]
  .filter(Boolean)
  .join(" ");

// Description: every useful piece of run context, one per line (empty values dropped).
const descriptionFields = [
  ["Component", env.NORMALIZED_COMPONENT_NAME],
  ["Version", version],
  ["Run type", runType],
  ["Environment", env.NORMALIZED_TYPE_ENVIRONMENT],
  ["Operating system", env.NORMALIZED_OPERATING_SYSTEM],
  ["Database", env.NORMALIZED_DATABASE_NAME],
  ["Browser", env.NORMALIZED_BROWSER],
  ["Test Plan", env.TEST_PLAN_KEY],
  ["Commit", env.GITHUB_SHA],
  ["Workflow run", env.WORKFLOW_RUN_URL],
];
const description =
  `Automated ${env.NORMALIZED_TYPE_TEST_EXECUTION} test execution (${runType}).\n\n${descriptionFields
    .filter(([, value]) => value)
    .map(([label, value]) => `- ${label}: ${value}`)
    .join("\n")}`;

// Environments reported to Xray (drop any that are empty so we never send blanks).
// Each value must be a declared Test Environment in the Xray project, or the import 400s.
const environments = env.XRAY_ENVIRONMENTS ? splitList(env.XRAY_ENVIRONMENTS) : [
  runType,
  env.NORMALIZED_TYPE_ENVIRONMENT,
  env.NORMALIZED_OPERATING_SYSTEM,
  env.NORMALIZED_DATABASE_NAME,
  env.NORMALIZED_BROWSER,
].filter(Boolean);

const payload = {
  fields: {
    project: { key: env.XRAY_PROJECT_KEY || "MON" },
    summary,
    issuetype: { name: "Test Execution" },
    ...(env.TEST_EXECUTION_ASSIGNEE_ID ? { assignee: { id: env.TEST_EXECUTION_ASSIGNEE_ID } } : {}),
    components: splitList(env.JIRA_COMPONENTS || env.MODULE_NAME).map((name) => ({ name })),
    description,
    priority: { name: "Low" },
    labels: ["automated-tests", "github-actions"],
  },
  xrayFields: {
    // An empty key is looked up by Xray: leave it out when there is no Test Plan.
    ...(env.TEST_PLAN_KEY ? { testPlanKey: env.TEST_PLAN_KEY } : {}),
    environments,
  },
};

fs.writeFileSync(outputFile, `${JSON.stringify(payload, null, 2)}\n`);
console.log(`Wrote Test Execution fields -> ${outputFile}`);
console.log(`  summary: ${summary}`);
