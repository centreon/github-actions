#!/usr/bin/env bash
# Run a command of a pinned PyPI package without installing it in the runner:
#   python-tool.sh <package> <version> <command> [arguments...]
# uv and pipx keep the package in their own cache; without them it goes in a temporary
# virtual environment.
set -euo pipefail

PACKAGE=${1:?package}
VERSION=${2:?version}
COMMAND=${3:?command}
shift 3

if [[ ! "$PACKAGE" =~ ^[A-Za-z0-9._-]+$ || ! "$VERSION" =~ ^[0-9][0-9A-Za-z.]*$ ]]; then
  echo "::error::'${PACKAGE}==${VERSION}' is not a package and a version" >&2
  exit 3
fi

if command -v uvx > /dev/null; then
  exec uvx --quiet --from "${PACKAGE}==${VERSION}" "$COMMAND" "$@"
fi
if command -v pipx > /dev/null; then
  exec pipx run --spec "${PACKAGE}==${VERSION}" "$COMMAND" "$@"
fi

ENVIRONMENT=$(mktemp -d "${RUNNER_TEMP:-/tmp}/${PACKAGE}.XXXXXX")
if ! python3 -m venv "$ENVIRONMENT" > /dev/null 2>&1 \
  || ! "${ENVIRONMENT}/bin/pip" install --quiet --disable-pip-version-check "${PACKAGE}==${VERSION}" >&2; then
  echo "::error::${PACKAGE} cannot be installed: this runner has neither uv, pipx nor a working python3 venv" >&2
  exit 3
fi
exec "${ENVIRONMENT}/bin/${COMMAND}" "$@"
