#!/usr/bin/env bash
# Lint the workflows and the composite actions of a repository with jactionlint.
#
# The configuration of the organisation (runner labels, SHA pinning, shellcheck severity)
# is written here and inherited by the one of the repository, when it has one.
# Inputs (env): JACTIONLINT_VERSION, CONFIG_FILE, EXTRA_RUNNER_LABELS, EXTRA_REF_PINNED,
# ARGUMENTS.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)

error() {
  echo "::error::$*" >&2
  exit 3
}

# the lines of the shared file and of an input, without comments nor blank lines
entries() {
  local line
  { cat "$1"; printf '%s\n' "${2:-}"; } | while IFS= read -r line; do
    line="${line%%#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -n "$line" ]] && printf '%s\n' "$line"
  done
}

WORK=$(mktemp -d "${RUNNER_TEMP:-/tmp}/jactionlint.XXXXXX")
trap 'rm -rf "${WORK:?}"' EXIT

{
  echo "# written by centreon/github-actions/lint/workflows"
  echo "profile: correctness"
  echo "baseline: auto"
  echo "self-hosted-runner:"
  echo "  labels:"
  while IFS= read -r label; do
    [[ "$label" =~ ^[A-Za-z0-9_.*?-]+$ ]] || error "runner label '${label}' holds unexpected characters"
    echo "    - \"${label}\""
  done < <(entries "${HERE}/runner-labels.txt" "${EXTRA_RUNNER_LABELS:-}")
  echo "rules:"
  echo "  unpinned-uses:"
  echo "    level: error"
  echo "    policies:"
  while IFS= read -r pattern; do
    [[ "$pattern" =~ ^[A-Za-z0-9_.*/-]+$ ]] || error "pattern '${pattern}' holds unexpected characters"
    echo "      \"${pattern}\": ref-pin"
  done < <(entries "${HERE}/ref-pinned.txt" "${EXTRA_REF_PINNED:-}")
  echo "shellcheck:"
  echo "  args: [\"--severity=error\"]"
} > "${WORK}/organisation.yaml"

# the configuration of the repository comes last: its keys win
{
  echo "extends:"
  echo "  - \"${WORK}/organisation.yaml\""
  if [[ -n "${CONFIG_FILE:-}" ]]; then
    [[ -f "$CONFIG_FILE" ]] || error "the configuration file '${CONFIG_FILE}' does not exist"
    echo "  - \"$(cd "$(dirname "$CONFIG_FILE")" && pwd)/$(basename "$CONFIG_FILE")\""
  elif [[ -f .github/jactionlint.yaml ]]; then
    echo "  - \"${PWD}/.github/jactionlint.yaml\""
  fi
} > "${WORK}/jactionlint.yaml"

# pyflakes is off, so that the result does not depend on what a runner has installed;
# an argument of the caller comes later and wins
jactionlint() {
  "${HERE}/../lib/python-tool.sh" jactionlint "${JACTIONLINT_VERSION:?}" jactionlint \
    --config-file "${WORK}/jactionlint.yaml" --pyflakes= "$@"
}

# extra arguments, split on purpose
# shellcheck disable=SC2206
ARGS=(${ARGUMENTS:-})

status=0
jactionlint --color=always "${ARGS[@]}" || status=$?
if [[ "$status" -eq 1 && "${GITHUB_ACTIONS:-}" == "true" ]]; then
  # the findings again, as annotations on the files
  jactionlint --format github "${ARGS[@]}" || true
fi
exit "$status"
