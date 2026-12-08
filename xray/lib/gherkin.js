// Gherkin definition of a scenario as Xray stores it, shared by the actions that write
// one (provision-tests) and compare with it (sync-gherkin).

const SCENARIO_LINE_REGEX = /^\s*(?:Scenario|Scenario Outline):/;

// Xray stores only the scenario steps (and Examples): drop a leading Scenario line and
// comment lines (commented-out code must not reach Xray), dedent, strip trailing spaces
// and surrounding blank lines, LF line endings.
function normalizeGherkin(text) {
  const lines = (text || "")
    .split(/\r?\n/)
    .map((line) => line.replace(/\s+$/, ""))
    .filter((line) => !line.trimStart().startsWith("#"));
  while (lines.length > 0 && lines[0] === "") lines.shift();
  if (lines.length > 0 && SCENARIO_LINE_REGEX.test(lines[0])) lines.shift();
  while (lines.length > 0 && lines[0] === "") lines.shift();
  while (lines.length > 0 && lines[lines.length - 1] === "") lines.pop();
  const indents = lines.filter((line) => line !== "").map((line) => line.match(/^\s*/)[0].length);
  const commonIndent = indents.length > 0 ? Math.min(...indents) : 0;
  return lines.map((line) => line.slice(commonIndent)).join("\n");
}

module.exports = { normalizeGherkin };
