// Provision Xray Tests for e2e scenarios that carry no Jira-key tag: create a Cucumber
// Test for each and inject `@<KEY>` (e.g. @MON-12345) above the scenario. Idempotent —
// a scenario that already has such a tag is skipped, so a re-run only covers what is
// missing (and is the fallback if a create fails). Scenarios (or whole features) tagged
// @ignore are skipped too: they never run, so they get no Xray Test.
//
// Required env: FEATURES_DIR, XRAY_TOKEN (unless DRY_RUN=true)
// Optional env: PROJECT_KEY (default MON), DRY_RUN (default false)

const fs = require("node:fs");
const path = require("node:path");
const { createXrayGraphqlClient, loadGraphqlOperation, PROJECT_KEY_REGEX } = require("../lib/xray-client");
const {
  SCENARIO_REGEX,
  FEATURE_REGEX,
  scenarioLineIndexes,
  tagLinesAbove,
  inheritedTagLines,
  scenarioBlock,
  normalizeGherkin,
} = require("../lib/gherkin");

// The @ignore tag itself, not a tag that starts with it such as @ignore-firefox.
const IGNORE_TAG_REGEX = /(?:^|\s)@ignore(?=\s|$)/;

const featuresDir = process.env.FEATURES_DIR;
const xrayToken = process.env.XRAY_TOKEN;
const projectKey = process.env.PROJECT_KEY || "MON";
if (!PROJECT_KEY_REGEX.test(projectKey)) {
  console.error(`ERROR: PROJECT_KEY is not a Jira project key: ${projectKey}`);
  process.exit(1);
}
// A key of the project used as an Xray Test reference, e.g. @MON-12345. An @REQ_<KEY>
// tag links a requirement, an environment tag such as @RHEL-9 links nothing, and the key
// must end the tag (@MON-123-flaky is not MON-123).
const JIRA_PROJECT_KEY_TAG_REGEX = new RegExp(`(?:^|\\s)@${projectKey}-\\d+(?![\\w-])`);
const dryRun = process.env.DRY_RUN === "true";
const untagged = [];

if (!featuresDir) {
  throw new Error("missing FEATURES_DIR");
}
if (!dryRun && !xrayToken) {
  throw new Error("missing XRAY_TOKEN (required unless DRY_RUN=true)");
}

const createTestMutation = loadGraphqlOperation(__dirname, "create-test");
const callXrayGraphql = createXrayGraphqlClient(xrayToken);

// Create one Cucumber Test in Xray and return its Jira key (e.g. "MON-12345").
async function createTest(summary, gherkin) {
  const result = await callXrayGraphql(createTestMutation, { projectKey, summary, gherkin }, { retry: false });
  const key = result.data?.createTest?.test?.jira?.key;
  if (!key) {
    throw new Error(`createTest failed for "${summary}": ${JSON.stringify(result)}`);
  }
  return key;
}

// Every *.feature file under a directory, recursively; links are not followed.
function listFeatureFiles(directory) {
  const files = [];
  for (const dirEntry of fs.readdirSync(directory, { withFileTypes: true })) {
    const entryPath = path.join(directory, dirEntry.name);
    if (dirEntry.isDirectory()) {
      files.push(...listFeatureFiles(entryPath));
    } else if (dirEntry.isFile() && dirEntry.name.endsWith(".feature")) {
      files.push(entryPath);
    }
  }
  return files;
}

const hasJiraKeyTag = (lines, lineIndex) =>
  tagLinesAbove(lines, lineIndex).some((line) => JIRA_PROJECT_KEY_TAG_REGEX.test(line));

// A scenario is ignored by its own @ignore or by the one of its Rule or Feature.
const isIgnored = (lines, lineIndex) =>
  [...tagLinesAbove(lines, lineIndex), ...inheritedTagLines(lines, lineIndex)].some((line) =>
    IGNORE_TAG_REGEX.test(line),
  );

// Create the missing Tests in one feature file and inject their tags. Walks bottom-up
// so inserting a tag never shifts a scenario line still to visit. Returns the count.
async function provisionFeatureFile(featureFile) {
  const lines = fs.readFileSync(featureFile, "utf8").split("\n");
  const shortPath = path.relative(featuresDir, featureFile);

  // Skip the whole file when the Feature itself is @ignore'd.
  const featureIndex = lines.findIndex((line) => FEATURE_REGEX.test(line));
  if (featureIndex !== -1 && isIgnored(lines, featureIndex)) {
    return 0;
  }

  let created = 0;
  // Bottom-up: a tag inserted above a scenario never shifts the lines still to visit.
  for (const index of scenarioLineIndexes(lines).reverse()) {
    if (hasJiraKeyTag(lines, index) || isIgnored(lines, index)) {
      continue;
    }
    const match = lines[index].match(SCENARIO_REGEX);

    const [, indent, name] = match;
    if (dryRun) {
      console.log(`[dry-run] ${shortPath}:${index + 1}  ${name}`);
      console.log(`::warning file=${featureFile},line=${index + 1}::Scenario without Xray Test tag: ${name}`);
      untagged.push({ location: `${shortPath}:${index + 1}`, name });
    } else {
      // Same definition as sync-gherkin writes, so a new Test is not rewritten on its next sync.
      const key = await createTest(name, normalizeGherkin(scenarioBlock(lines, index)));
      lines.splice(index, 0, `${indent}@${key}`);
      // Persist now so a later failure never re-creates a Test already made.
      fs.writeFileSync(featureFile, lines.join("\n"));
      console.log(`${shortPath}  ${key} <- ${name}`);
    }
    created++;
  }

  return created;
}

async function main() {
  const featureFiles = listFeatureFiles(featuresDir);
  console.log(`Scanning ${featureFiles.length} feature file(s)${dryRun ? " [dry-run]" : ""}.`);

  let total = 0;
  for (const featureFile of featureFiles) {
    total += await provisionFeatureFile(featureFile);
  }
  console.log(`Done: ${total} test(s) ${dryRun ? "to create" : "created + tagged"}.`);

  if (dryRun && untagged.length > 0 && process.env.GITHUB_STEP_SUMMARY) {
    const rows = untagged.map(({ location, name }) => `| \`${location}\` | ${name.replaceAll("|", "\\|")} |`);
    fs.appendFileSync(
      process.env.GITHUB_STEP_SUMMARY,
      ["### Scenarios without Xray Test", "", "| Location | Scenario |", "| --- | --- |", ...rows, ""].join("\n"),
    );
  }
}

main().catch((error) => {
  console.error(`ERROR: ${error.message}`);
  process.exit(1);
});
