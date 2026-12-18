#!/usr/bin/env bash
# Run check-descriptions.py, with PyYAML installed aside when the runner has none.
# Input (env): PATHS, the files to check; empty for every tracked YAML file.
set -euo pipefail

# renovate: datasource=pypi depName=pyyaml
PYYAML_VERSION="6.0.4"

python="python3"
if ! python3 -c "import yaml" 2> /dev/null; then
  environment=$(mktemp -d "${RUNNER_TEMP:-/tmp}/check-descriptions.XXXXXX")
  if ! python3 -m venv "$environment" > /dev/null 2>&1 \
    || ! "${environment}/bin/pip" install --quiet --disable-pip-version-check "pyyaml==${PYYAML_VERSION}"; then
    echo "::error::PyYAML is needed: install it (python3-yaml, or pip install pyyaml) before this step"
    exit 1
  fi
  echo "PyYAML ${PYYAML_VERSION} installed in a temporary environment"
  python="${environment}/bin/python"
fi

# a list of paths, split on purpose
# shellcheck disable=SC2086
exec "$python" "$(dirname "$0")/check-descriptions.py" ${PATHS:-}
