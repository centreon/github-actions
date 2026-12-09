// Gherkin parsing shared by the actions that write a Test definition (provision-tests)
// and compare with it (sync-gherkin), so both read a scenario the same way.

// A scenario line, with its indentation and name. "Example" is a synonym of "Scenario"
// and "Scenario Template" of "Scenario Outline".
const SCENARIO_REGEX = /^(\s*)(?:Scenario Outline|Scenario Template|Scenario|Example):\s*(.+?)\s*$/;
const FEATURE_REGEX = /^\s*Feature:/;
const RULE_REGEX = /^\s*Rule:/;
// Lines that start the next section, ending a scenario.
const SECTION_REGEX = /^\s*(?:Scenario Outline|Scenario Template|Scenario|Example|Feature|Rule|Background):/;
const EXAMPLES_REGEX = /^\s*(?:Examples|Scenarios):/;
const TAG_REGEX = /^\s*@/;
const COMMENT_REGEX = /^\s*#/;
const DOC_STRING_DELIMITER_REGEX = /^\s*("""|```)/;

// Index of every line inside a doc string, delimiters included: their content is
// text, never a keyword, a tag or a comment.
function docStringLines(lines) {
  const inside = new Set();
  let delimiter = null;
  lines.forEach((line, index) => {
    const match = line.match(DOC_STRING_DELIMITER_REGEX);
    if (delimiter) {
      inside.add(index);
      if (match && match[1] === delimiter) delimiter = null;
    } else if (match) {
      inside.add(index);
      delimiter = match[1];
    }
  });
  return inside;
}

// Index of every scenario line of a file, doc strings excluded.
function scenarioLineIndexes(lines) {
  const inDocString = docStringLines(lines);
  return lines.map((line, index) => index).filter((index) => !inDocString.has(index) && SCENARIO_REGEX.test(lines[index]));
}

// The tag lines of the keyword at `lineIndex`: the tag lines above it, across blank and
// comment lines, which Gherkin allows between tags and their keyword.
function tagLinesAbove(lines, lineIndex) {
  const tagLines = [];
  for (let index = lineIndex - 1; index >= 0; index--) {
    const line = lines[index];
    if (TAG_REGEX.test(line)) tagLines.unshift(line);
    else if (!COMMENT_REGEX.test(line) && line.trim() !== "") break;
  }
  return tagLines;
}

// The tag lines a scenario inherits from its Feature and its Rule, if any.
function inheritedTagLines(lines, scenarioIndex) {
  const inDocString = docStringLines(lines);
  const tagLines = [];
  let ruleSeen = false;
  for (let index = scenarioIndex - 1; index >= 0; index--) {
    if (inDocString.has(index)) continue;
    if (RULE_REGEX.test(lines[index]) && !ruleSeen) {
      ruleSeen = true;
      tagLines.push(...tagLinesAbove(lines, index));
    } else if (FEATURE_REGEX.test(lines[index])) {
      tagLines.push(...tagLinesAbove(lines, index));
      break;
    }
  }
  return tagLines;
}

// The scenario block: its line down to the next section, or to the tags of the next
// section (tags of an Examples block stay in the scenario), Examples included.
function scenarioBlock(lines, scenarioIndex) {
  const inDocString = docStringLines(lines);
  let blockEnd = scenarioIndex + 1;
  for (; blockEnd < lines.length; blockEnd++) {
    if (inDocString.has(blockEnd)) continue;
    const line = lines[blockEnd];
    if (SECTION_REGEX.test(line)) break;
    if (TAG_REGEX.test(line)) {
      let next = blockEnd + 1;
      while (next < lines.length && (TAG_REGEX.test(lines[next]) || COMMENT_REGEX.test(lines[next]) || lines[next].trim() === "")) {
        next++;
      }
      if (next >= lines.length || !EXAMPLES_REGEX.test(lines[next])) break;
    }
  }
  return lines.slice(scenarioIndex, blockEnd).join("\n");
}

// Xray stores only the scenario steps (and Examples): drop a leading Scenario line and
// comment lines (commented-out code must not reach Xray, a "#" inside a doc string is
// content), dedent, strip trailing spaces and surrounding blank lines, LF line endings.
function normalizeGherkin(text) {
  const rawLines = (text || "").split(/\r?\n/).map((line) => line.replace(/\s+$/, ""));
  const inDocString = docStringLines(rawLines);
  const lines = rawLines.filter((line, index) => inDocString.has(index) || !COMMENT_REGEX.test(line));
  while (lines.length > 0 && lines[0] === "") lines.shift();
  if (lines.length > 0 && SCENARIO_REGEX.test(lines[0])) lines.shift();
  while (lines.length > 0 && lines[0] === "") lines.shift();
  while (lines.length > 0 && lines[lines.length - 1] === "") lines.pop();
  const indents = lines.filter((line) => line !== "").map((line) => line.match(/^\s*/)[0].length);
  const commonIndent = indents.length > 0 ? Math.min(...indents) : 0;
  return lines.map((line) => line.slice(commonIndent)).join("\n");
}

module.exports = {
  COMMENT_REGEX,
  DOC_STRING_DELIMITER_REGEX,
  SCENARIO_REGEX,
  FEATURE_REGEX,
  SECTION_REGEX,
  EXAMPLES_REGEX,
  TAG_REGEX,
  docStringLines,
  scenarioLineIndexes,
  tagLinesAbove,
  inheritedTagLines,
  scenarioBlock,
  normalizeGherkin,
};
