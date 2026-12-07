#!/usr/bin/env bash
# Lint YAML files with yamllint and the rules of the organisation.
# Inputs (env): YAMLLINT_VERSION, PATHS, CONFIG_FILE.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)

CONFIG="${CONFIG_FILE:-${HERE}/rules.yml}"
if [[ ! -f "$CONFIG" ]]; then
  echo "::error::the configuration file '${CONFIG}' does not exist" >&2
  exit 3
fi

# a list of paths and globs, split and expanded on purpose; a glob matching nothing is dropped
shopt -s nullglob
# shellcheck disable=SC2206
TARGETS=(${PATHS:-.github/workflows .github/actions})
shopt -u nullglob

FOUND=()
for target in "${TARGETS[@]}"; do
  if [[ -e "$target" ]]; then
    FOUND+=("$target")
  else
    echo "Skipping ${target}: it does not exist"
  fi
done
if [[ ${#FOUND[@]} -eq 0 ]]; then
  echo "::error::none of the paths to lint exists" >&2
  exit 3
fi

exec "${HERE}/../lib/python-tool.sh" yamllint "${YAMLLINT_VERSION:?}" yamllint --config-file "$CONFIG" "${FOUND[@]}"
