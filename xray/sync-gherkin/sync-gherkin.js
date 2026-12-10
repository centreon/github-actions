// Sync the Gherkin definition of Xray Tests with the e2e scenarios tagged @<KEY>.
// The Cucumber import links results to existing Tests through their tag but never
// rewrites their definition, so a Test created empty or whose scenario changed stays
// stale. For each tagged scenario not marked @ignore, compare its normalized steps
// with the Test's and rewrite the Test when they differ (switching a non-Gherkin Test
// Type first).
//
// Required env: FEATURES_DIR, XRAY_TOKEN (unless DRY_RUN=true)
// Optional env: PROJECT_KEY (default MON), DRY_RUN, TEST_KEYS,
//               GHERKIN_TEST_TYPE (default Cucumber), JIRA_URL
//
// DRY_RUN without XRAY_TOKEN only parses the features (no network call at all).

const fs = require("node:fs");
const path = require("node:path");
const {
  createXrayGraphqlClient,
  loadGraphqlOperation: loadGraphqlFile,
  PROJECT_KEY_REGEX,
} = require("../lib/xray-client");
const {
  COMMENT_REGEX,
  DOC_STRING_DELIMITER_REGEX,
  SCENARIO_REGEX,
  FEATURE_REGEX,
  EXAMPLES_REGEX,
  TAG_REGEX,
  docStringLines,
  scenarioLineIndexes,
  tagLinesAbove,
  inheritedTagLines,
  scenarioBlock,
  normalizeGherkin,
} = require("../lib/gherkin");

// The @ignore tag itself, not a tag that starts with it such as @ignore-firefox.
const IGNORE_TAG_REGEX = /(?:^|\s)@ignore(?=\s|$)/;
const BATCH_SIZE = 100;

const {
  FEATURES_DIR,
  XRAY_TOKEN = "",
  PROJECT_KEY = "MON",
  DRY_RUN = "false",
  TEST_KEYS = "",
  GHERKIN_TEST_TYPE = "Cucumber",
} = process.env;

if (!PROJECT_KEY_REGEX.test(PROJECT_KEY)) {
  console.error(`ERROR: PROJECT_KEY is not a Jira project key: ${PROJECT_KEY}`);
  process.exit(1);
}

const dryRun = DRY_RUN === "true";
// The key must end the tag: @MON-123-flaky is not MON-123.
const keyTagRegex = () => new RegExp(`@(${PROJECT_KEY}-\\d+)(?![\\w-])`, "g");

// Comparison form of a normalized definition: Xray re-indents Examples, aligns tables
// and collapses spaces on its side, so layout alone must not trigger a rewrite. Doc
// string content is text: its blank lines and its indentation, relative to the opening
// delimiter, are kept.
function comparisonKey(gherkin) {
  const lines = gherkin.split("\n");
  const inDocString = docStringLines(lines);
  const indentOf = (line) => line.length - line.trimStart().length;
  const kept = [];
  let docIndent = null;
  lines.forEach((line, index) => {
    if (inDocString.has(index)) {
      if (docIndent === null) {
        docIndent = indentOf(line);
        kept.push(line.trim());
      } else if (DOC_STRING_DELIMITER_REGEX.test(line) && !inDocString.has(index + 1)) {
        docIndent = null;
        kept.push(line.trim());
      } else {
        kept.push(line.slice(Math.min(indentOf(line), docIndent)).trimEnd());
      }
      return;
    }
    const trimmed = line.trim().replace(/\s+/g, " ");
    if (trimmed === "") return;
    kept.push(trimmed.startsWith("|") ? trimmed.split("|").map((cell) => cell.trim()).join("|") : trimmed);
  });
  return kept.join("\n");
}

// An Xray definition holding more than one scenario's steps (Feature, Background, Rule,
// tags outside Examples, several scenarios) would lose content if overwritten: leave it
// for a human. Doc string content is text, not structure.
function holdsMoreThanSteps(xrayGherkin) {
  const allLines = (xrayGherkin || "").split(/\r?\n/);
  const inDocString = docStringLines(allLines);
  const lines = allLines.map((line) => line.trim()).filter((line, index) => !inDocString.has(index));
  const scenarioLines = lines.filter((line) => SCENARIO_REGEX.test(line)).length;
  const isScenarioTag = (index) => {
    let next = index + 1;
    while (next < lines.length && (TAG_REGEX.test(lines[next]) || COMMENT_REGEX.test(lines[next]) || lines[next] === "")) next++;
    return next >= lines.length || !EXAMPLES_REGEX.test(lines[next]);
  };
  return (
    scenarioLines > 1 ||
    lines.some((line, index) => /^(?:Feature|Background|Rule):/.test(line) || (TAG_REGEX.test(line) && isScenarioTag(index)))
  );
}

// Every *.feature file under a directory, recursively, in a stable order; links are not followed.
function listFeatureFiles(directory) {
  const files = [];
  const entries = fs.readdirSync(directory, { withFileTypes: true });
  entries.sort((a, b) => a.name.localeCompare(b.name));
  for (const dirEntry of entries) {
    const entryPath = path.join(directory, dirEntry.name);
    if (dirEntry.isDirectory()) {
      files.push(...listFeatureFiles(entryPath));
    } else if (dirEntry.isFile() && dirEntry.name.endsWith(".feature")) {
      files.push(entryPath);
    }
  }
  return files;
}

// A scenario is ignored by its own @ignore or by the one of its Rule or Feature.
const isIgnored = (lines, lineIndex) =>
  [...tagLinesAbove(lines, lineIndex), ...inheritedTagLines(lines, lineIndex)].some((line) =>
    IGNORE_TAG_REGEX.test(line),
  );

// Tagged scenarios of every feature file: [{ key, name, gherkin, location }].
function extractTaggedScenarios(featuresDir) {
  const scenarios = [];
  let ignoredCount = 0;
  for (const featureFile of listFeatureFiles(featuresDir)) {
    const lines = fs.readFileSync(featureFile, "utf8").split(/\r?\n/);
    const shortPath = path.relative(featuresDir, featureFile);
    const featureIndex = lines.findIndex((line) => FEATURE_REGEX.test(line));
    const featureIgnored = featureIndex !== -1 && isIgnored(lines, featureIndex);

    for (const index of scenarioLineIndexes(lines)) {
      const match = lines[index].match(SCENARIO_REGEX);
      const tags = tagLinesAbove(lines, index).join(" ");
      const keys = [...new Set([...tags.matchAll(keyTagRegex())].map((m) => m[1]))];
      if (keys.length === 0) continue;
      if (featureIgnored || isIgnored(lines, index)) {
        ignoredCount++;
        continue;
      }
      const gherkin = normalizeGherkin(scenarioBlock(lines, index));
      for (const key of keys) {
        scenarios.push({ key, name: match[2], gherkin, location: `${shortPath}:${index + 1}` });
      }
    }
  }
  return { scenarios, ignoredCount };
}

// Group scenarios by key; a key shared by scenarios with different names or bodies is
// a conflict (writing either one would flip-flop the Test).
function groupByKey(scenarios) {
  const byKey = new Map();
  for (const scenario of scenarios) {
    if (!byKey.has(scenario.key)) byKey.set(scenario.key, []);
    byKey.get(scenario.key).push(scenario);
  }
  const resolved = new Map();
  const conflicts = new Map();
  for (const [key, entries] of byKey) {
    const names = new Set(entries.map((entry) => entry.name));
    const bodies = new Set(entries.map((entry) => comparisonKey(entry.gherkin)));
    if (names.size > 1 || bodies.size > 1) {
      conflicts.set(key, entries);
    } else {
      resolved.set(key, entries[0]);
    }
  }
  return { resolved, conflicts };
}

const loadGraphqlOperation = (operationName) => loadGraphqlFile(__dirname, operationName);
const callXrayGraphql = createXrayGraphqlClient(XRAY_TOKEN);

// Results of a paged `key in (...)` query over the given keys, by batches. Jira rejects
// the whole JQL when one key does not exist (deleted, typo): such a batch is read again
// key by key, and a key that still fails is left out, as if it matched nothing.
async function queryByKeys(operationName, entity, keys) {
  const query = loadGraphqlOperation(operationName);
  const readBatch = async (batch) => {
    const results = [];
    const jql = `key in (${batch.join(",")})`;
    for (let start = 0; ; start += BATCH_SIZE) {
      const json = await callXrayGraphql(query, { jql, limit: BATCH_SIZE, start });
      const page = json.data?.[entity];
      results.push(...(page?.results || []));
      if (start + BATCH_SIZE >= (page?.total || 0)) break;
    }
    return results;
  };
  // Jira names the key it cannot find ("An issue with key 'X' does not exist"); any
  // other error (permission, rate limit, query) is not about a key and fails the sync.
  const isUnknownKey = (error) =>
    error.message.startsWith("Xray GraphQL error") && /does not exist/i.test(error.message);

  const results = [];
  for (let index = 0; index < keys.length; index += BATCH_SIZE) {
    const batch = keys.slice(index, index + BATCH_SIZE);
    try {
      results.push(...(await readBatch(batch)));
    } catch (error) {
      if (!isUnknownKey(error)) throw error;
      const unknownKeys = [];
      for (const key of batch) {
        try {
          results.push(...(await readBatch([key])));
        } catch (keyError) {
          if (!isUnknownKey(keyError)) throw keyError;
          unknownKeys.push(key);
        }
      }
      for (const key of unknownKeys) console.log(`  ${key}: not found in Jira, skipped`);
    }
  }
  return results;
}

// Current Xray definition of the given keys: Map key -> { issueId, gherkin, testType }.
async function fetchXrayTests(keys) {
  const tests = new Map();
  for (const test of await queryByKeys("get-tests", "getTests", keys)) {
    if (test?.jira?.key) tests.set(test.jira.key, test);
  }
  return tests;
}

// Jira issue type of tagged keys that are not Xray Tests: Map key -> type name. A key that
// is neither a Test nor a coverable issue (deleted key, typo) is absent from the map.
async function fetchNonTestIssueTypes(keys) {
  const types = new Map();
  for (const issue of await queryByKeys("get-coverable-issues", "getCoverableIssues", keys)) {
    if (issue?.jira?.key) types.set(issue.jira.key, issue.jira.issuetype?.name || "unknown type");
  }
  return types;
}

// Switch a non-Gherkin Test to the Gherkin Test Type, retrying once when it does not stick.
async function ensureGherkinTestType(issueId) {
  const mutation = loadGraphqlOperation("update-test-type");
  for (let attempt = 1; attempt <= 2; attempt++) {
    const json = await callXrayGraphql(mutation, { id: issueId, t: GHERKIN_TEST_TYPE });
    if (json.data?.updateTestType?.testType?.kind === "Gherkin") return;
    console.log(`  test type did not switch to ${GHERKIN_TEST_TYPE} (attempt ${attempt}/2)`);
  }
  throw new Error(`test type did not switch to ${GHERKIN_TEST_TYPE}`);
}

function writeStepSummary(markdown) {
  if (process.env.GITHUB_STEP_SUMMARY) {
    fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${markdown}\n`);
  }
}

async function main() {
  if (!FEATURES_DIR) throw new Error("missing FEATURES_DIR");
  if (!dryRun && !XRAY_TOKEN) throw new Error("missing XRAY_TOKEN (required unless DRY_RUN=true)");

  const { scenarios, ignoredCount } = extractTaggedScenarios(FEATURES_DIR);
  const { resolved, conflicts } = groupByKey(scenarios);
  const keyFilter = new Set(TEST_KEYS.split(/[\s,]+/).filter(Boolean));
  const targetKeys = [...resolved.keys()].filter((key) => keyFilter.size === 0 || keyFilter.has(key)).sort();
  const conflictKeys = [...conflicts.keys()].filter((key) => keyFilter.size === 0 || keyFilter.has(key)).sort();

  console.log(
    `Found ${scenarios.length} tagged scenario(s), ${resolved.size + conflicts.size} key(s), ` +
      `${conflicts.size} conflicting key(s), ${ignoredCount} @ignore scenario(s) skipped` +
      `${dryRun ? " [dry-run]" : ""}.`,
  );
  for (const key of conflictKeys) {
    console.log(`WARNING: ${key} is set on different scenarios, not synced:`);
    for (const entry of conflicts.get(key)) console.log(`  ${entry.location}  ${entry.name}`);
  }

  const summary = [
    "### Xray Gherkin sync" + (dryRun ? " (dry-run)" : ""),
    "",
    `- Tagged scenarios: ${scenarios.length} (${ignoredCount} @ignore skipped)`,
    `- Keys in scope: ${targetKeys.length}`,
    `- Conflicting keys (not synced): ${conflictKeys.length}`,
  ];

  if (!XRAY_TOKEN) {
    console.log("No XRAY_TOKEN: Xray comparison skipped.");
    summary.push("- Xray comparison skipped (no token)");
    writeStepSummary(summary.join("\n"));
    return;
  }

  // Conflicting keys are looked up too, so a ticket key set on several scenarios is still
  // reported; they stay out of the sync below.
  const xrayTests = await fetchXrayTests([...targetKeys, ...conflictKeys]);
  const missingKeys = [...targetKeys, ...conflictKeys].filter((key) => !xrayTests.has(key)).sort();
  // Diagnostic only: a failed lookup must not stop the sync of the known Tests.
  let nonTestTypes = new Map();
  let classificationFailed = false;
  if (missingKeys.length > 0) {
    try {
      nonTestTypes = await fetchNonTestIssueTypes(missingKeys);
    } catch (error) {
      classificationFailed = true;
      console.log(`::warning::Could not check the issue type of keys missing from Xray: ${error.message}`);
    }
  }
  const nonTestKeys = missingKeys.filter((key) => nonTestTypes.has(key));
  const unknownKeys = missingKeys.filter((key) => !nonTestTypes.has(key));
  const locationsOf = (key) => scenarios.filter((scenario) => scenario.key === key).map((scenario) => scenario.location);
  for (const key of nonTestKeys) {
    for (const location of locationsOf(key)) {
      const [file, line] = location.split(":");
      console.log(
        `::warning file=${path.join(FEATURES_DIR, file)},line=${line}::${key} is a ${nonTestTypes.get(key)}, not an Xray Test: tag this scenario with a Test key`,
      );
    }
  }
  const upToDateKeys = [];
  const outdatedKeys = [];
  const protectedKeys = [];
  const manualKeys = [];
  for (const key of targetKeys) {
    const test = xrayTests.get(key);
    if (!test) continue;
    if (comparisonKey(normalizeGherkin(test.gherkin)) === comparisonKey(resolved.get(key).gherkin)) {
      upToDateKeys.push(key);
    } else if (test.testType?.kind === "Steps" && (test.steps || []).length > 0) {
      // Converting would drop the manual steps: only an empty Manual Test is converted.
      console.log(`WARNING: ${key} is a Manual Test with steps in Xray, not overwritten`);
      manualKeys.push(key);
    } else if (holdsMoreThanSteps(test.gherkin)) {
      console.log(`WARNING: ${key} holds more than one scenario's steps in Xray, not overwritten`);
      protectedKeys.push(key);
    } else {
      outdatedKeys.push(key);
    }
  }

  const syncedKeys = [];
  const failedKeys = [];
  for (const key of outdatedKeys) {
    const test = xrayTests.get(key);
    const scenario = resolved.get(key);
    const typeNote = test.testType?.kind === "Gherkin" ? "" : ` (type ${test.testType?.name} -> ${GHERKIN_TEST_TYPE})`;
    if (dryRun) {
      console.log(`[dry-run] ${key} outdated${typeNote}  <- ${scenario.location}`);
      syncedKeys.push(key);
      continue;
    }
    try {
      if (test.testType?.kind !== "Gherkin") await ensureGherkinTestType(test.issueId);
      await callXrayGraphql(loadGraphqlOperation("update-gherkin"), { id: test.issueId, gherkin: scenario.gherkin });
      console.log(`${key} synced${typeNote}  <- ${scenario.location}`);
      syncedKeys.push(key);
    } catch (error) {
      console.log(`WARNING: ${key} not synced: ${error.message}`);
      failedKeys.push(key);
    }
  }

  const notFoundLabel = classificationFailed ? "Missing from Xray, type not checked" : "Neither a Test nor a coverable issue";
  const counts = [
    ["Up to date", upToDateKeys.length],
    [dryRun ? "To resync" : "Resynced", syncedKeys.length],
    ["Failed", failedKeys.length],
    ["Conflict, not synced", conflictKeys.length],
    ["Not a Test (ticket key used as a tag)", nonTestKeys.length],
    [notFoundLabel, unknownKeys.length],
    ["Not overwritten (Xray holds more than the steps)", protectedKeys.length],
    ["Not overwritten (manual Test with steps)", manualKeys.length],
  ];
  // One row per key that needs a look; up-to-date Tests are only counted.
  const conflictOnly = conflictKeys.filter((key) => !missingKeys.includes(key));
  const detailRows = [
    ...syncedKeys.map((key) => {
      const type = xrayTests.get(key).testType;
      return [key, dryRun ? "To resync" : "Resynced", type?.kind === "Gherkin" ? "" : `type ${type?.name} -> ${GHERKIN_TEST_TYPE}`];
    }),
    ...failedKeys.map((key) => [key, "Failed", "see the job log"]),
    ...conflictOnly.map((key) => [key, "Conflict, not synced", "same key on different scenarios"]),
    ...nonTestKeys.map((key) => [key, "Not a Test", `${nonTestTypes.get(key)} key: tag the scenario with a Test key`]),
    ...unknownKeys.map((key) => [key, notFoundLabel, classificationFailed ? "issue type lookup failed" : "deleted key, typo or non-coverable type"]),
    ...protectedKeys.map((key) => [key, "Not overwritten", "Feature, Background, Rule, tags or several scenarios in Xray"]),
    ...manualKeys.map((key) => [key, "Not overwritten", "Manual Test with steps: check the tag, or convert it by hand"]),
  ];
  const cell = (text) => String(text).replaceAll("|", "\\|");
  const jiraUrl = (process.env.JIRA_URL || "https://centreon.atlassian.net").replace(/\/+$/, "");
  const jiraLink = (key) => `[${key}](${jiraUrl}/browse/${key})`;
  const markdown = [
    ...summary,
    "",
    "| Result | Keys |",
    "| --- | ---: |",
    ...counts.map(([label, count]) => `| ${label} | ${count} |`),
  ];
  if (detailRows.length > 0) {
    markdown.push(
      "",
      "| Key | Result | Scenario | Detail |",
      "| --- | --- | --- | --- |",
      ...detailRows.map(([key, result, detail]) => `| ${jiraLink(key)} | ${result} | ${locationsOf(key).map((location) => `\`${cell(location)}\``).join("<br>")} | ${cell(detail)} |`),
    );
  }
  writeStepSummary(markdown.join("\n"));
  console.log(summary.slice(2).join("\n"));
  for (const [label, count] of counts) console.log(`- ${label}: ${count}`);

  if (failedKeys.length > 0) process.exit(1);
}

if (require.main === module) {
  main().catch((error) => {
    console.error(`ERROR: ${error.message}`);
    process.exit(1);
  });
}

module.exports = { normalizeGherkin, comparisonKey, holdsMoreThanSteps, extractTaggedScenarios, groupByKey };
