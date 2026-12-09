#!/usr/bin/env bash
# Install the Cypress binary of a package: the archive served by Pulp when the job can
# read it, the publisher download otherwise.
# Inputs (env): WORKING_DIRECTORY, PULP_CONTENT_URL, AUDIENCE.
set -euo pipefail

WORKING_DIRECTORY="${WORKING_DIRECTORY:-.}"
PULP_CONTENT_URL="${PULP_CONTENT_URL:-}"
AUDIENCE="${AUDIENCE:-}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/null}"
CACHE_FOLDER="${CYPRESS_CACHE_FOLDER:-${HOME:-}/.cache/Cypress}"

# <tool>/<version>/<platform>/<file> in the ci-binaries file repository
BASE_PATH="default/installers-internal/ci-binaries/cypress"
PLATFORM="linux-x64"

# the publisher download times out now and then
PUBLISHER_ATTEMPTS=10
PUBLISHER_TIMEOUT=300
PUBLISHER_RETRY_WAIT=30

# cypress verify times out now and then on a slow runner
VERIFY_ATTEMPTS=3
VERIFY_RETRY_WAIT=10

cd "$WORKING_DIRECTORY"
CYPRESS="./node_modules/.bin/cypress"
if [[ ! -x "$CYPRESS" ]]; then
  echo "::error::cypress is not installed in ${WORKING_DIRECTORY}, install the dependencies first"
  exit 1
fi
VERSION=$(node -p "require('cypress/package.json').version")

# Returns 1, with the reason on stdout, whenever the archive cannot be installed: a pull
# request from a fork has no token, and a new version is only published the next night.
install_from_pulp() {
  if [[ "$(uname -s)-$(uname -m)" != "Linux-x86_64" ]]; then
    echo "[INFO] no archive for $(uname -s)-$(uname -m)"
    return 1
  fi
  if [[ -z "$PULP_CONTENT_URL" || -z "$AUDIENCE" ]]; then
    echo "[INFO] pulp_content_url or audience is empty"
    return 1
  fi
  if [[ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" || -z "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" ]]; then
    echo "[INFO] the job has no OIDC token (permissions: id-token: write, refused to forks)"
    return 1
  fi

  local token url archive
  token=$(
    curl -fsSL --retry 5 --retry-delay 3 --retry-all-errors \
      -H "Authorization: bearer ${ACTIONS_ID_TOKEN_REQUEST_TOKEN}" \
      -G --data-urlencode "audience=${AUDIENCE}" \
      "${ACTIONS_ID_TOKEN_REQUEST_URL}" | jq -r '.value'
  ) || token=""
  if [[ -z "$token" || "$token" == "null" ]]; then
    echo "[INFO] could not obtain a GitHub OIDC token"
    return 1
  fi
  echo "::add-mask::${token}"

  url="${PULP_CONTENT_URL%/}/${BASE_PATH}/${VERSION}/${PLATFORM}/cypress.tar.zst"
  archive=$(mktemp)
  if ! curl -fsSL --retry 3 --connect-timeout 15 \
    -H "Authorization: Bearer ${token}" -o "$archive" "$url"; then
    rm -f "$archive"
    echo "[INFO] ${url} could not be downloaded"
    return 1
  fi

  # the archive holds <version>/Cypress, the layout of the Cypress cache folder
  rm -rf "${CACHE_FOLDER:?}/${VERSION}"
  mkdir -p "$CACHE_FOLDER"
  if ! tar -C "$CACHE_FOLDER" -I zstd -xf "$archive"; then
    rm -rf "$archive" "${CACHE_FOLDER:?}/${VERSION}"
    echo "[INFO] the archive of ${url} could not be extracted"
    return 1
  fi
  rm -f "$archive"
}

install_from_publisher() {
  local attempt
  for ((attempt = 1; attempt <= PUBLISHER_ATTEMPTS; attempt++)); do
    if timeout "$PUBLISHER_TIMEOUT" "$CYPRESS" install --force; then
      return 0
    fi
    if ((attempt < PUBLISHER_ATTEMPTS)); then
      echo "[WARN] cypress install attempt ${attempt}/${PUBLISHER_ATTEMPTS} failed, retrying in ${PUBLISHER_RETRY_WAIT}s"
      sleep "$PUBLISHER_RETRY_WAIT"
    fi
  done
  echo "::error::Cypress ${VERSION} could not be downloaded from the publisher"
  return 1
}

if install_from_pulp; then
  SOURCE="pulp"
else
  SOURCE="publisher"
  install_from_publisher
fi
echo "[INFO] Cypress ${VERSION} installed from ${SOURCE}"
echo "source=${SOURCE}" >> "$GITHUB_OUTPUT"

for ((attempt = 1; attempt <= VERIFY_ATTEMPTS; attempt++)); do
  if "$CYPRESS" verify; then
    exit 0
  fi
  if ((attempt < VERIFY_ATTEMPTS)); then
    echo "[WARN] cypress verify attempt ${attempt}/${VERIFY_ATTEMPTS} failed, retrying in ${VERIFY_RETRY_WAIT}s"
    sleep "$VERIFY_RETRY_WAIT"
  fi
done
echo "::error::Cypress ${VERSION} could not be verified"
exit 1
