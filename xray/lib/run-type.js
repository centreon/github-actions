// Run type of a workflow run, shared by the Test Plan summary (test-plan-summary) and
// the Test Execution fields (test-execution-fields) so both name a run the same way.
//
// Scheduled runs are NIGHTLY. Otherwise the branch or tag decides: hotfix-* and
// release-* branches, and the testing-<cloud|onprem>-<hotfix|release>-* tags a testing
// bundle is built from, give HOTFIX and RELEASE. Everything else is COMMON.
const REF_RUN_TYPES = [
  [/^(?:testing-(?:cloud|onprem)-)?hotfix/, "HOTFIX"],
  [/^(?:testing-(?:cloud|onprem)-)?release/, "RELEASE"],
];

// forced: a run type given by the caller (e.g. a manual run flagged as nightly), used as is.
function resolveRunType({ forced = "", eventName = "", refName = "" } = {}) {
  if (forced) return forced;
  if (eventName === "schedule") return "NIGHTLY";
  const match = REF_RUN_TYPES.find(([pattern]) => pattern.test(refName));
  return match ? match[1] : "COMMON";
}

module.exports = { resolveRunType };
