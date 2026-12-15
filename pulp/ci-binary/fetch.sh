#!/usr/bin/env bash
# Download one file of the ci-binaries file repository with the OIDC token of the job,
# verify its checksum and write it to DESTINATION. A file that cannot be served (no
# token, not published, Pulp down, wrong checksum) sets source=none and a warning: the
# caller falls back to its own download, unless FAIL_ON_ERROR is true.
# Runs in minimal containers: bash, sed and coreutils, curl or wget, no jq.
# Inputs (env): CI_BINARY_PATH, CHECKSUM, DESTINATION, PULP_CONTENT_URL, AUDIENCE,
# FAIL_ON_ERROR.
set -euo pipefail

CI_BINARY_PATH="${CI_BINARY_PATH:-}"
CHECKSUM="${CHECKSUM:-}"
DESTINATION="${DESTINATION:-}"
PULP_CONTENT_URL="${PULP_CONTENT_URL:-}"
AUDIENCE="${AUDIENCE:-}"
FAIL_ON_ERROR="${FAIL_ON_ERROR:-false}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/null}"

BASE_PATH="default/installers-internal/ci-binaries"
ATTEMPTS=3
RETRY_WAIT=5
MAX_REDIRECTS=5

# a malformed input is a bug of the caller: fail whatever FAIL_ON_ERROR says
# the layout accepted by the publisher (deliver-ci-binary.sh in delivery-tooling)
if [[ ! "$CI_BINARY_PATH" =~ ^[a-z0-9-]+/[0-9]+\.[0-9]+\.[0-9]+/[a-z0-9-]+/[A-Za-z0-9._-]+$ ]]; then
  echo "::error::path '${CI_BINARY_PATH}' is not <tool>/<x.y.z>/<platform>/<file>"
  exit 1
fi
CHECKSUM="${CHECKSUM,,}"
if [[ ! "$CHECKSUM" =~ ^(sha256:[0-9a-f]{64}|sha512:[0-9a-f]{128})$ ]]; then
  echo "::error::checksum must be sha256:<64 hex> or sha512:<128 hex>"
  exit 1
fi
ALGORITHM="${CHECKSUM%%:*}"
EXPECTED="${CHECKSUM#*:}"
if [[ -z "$DESTINATION" || "$DESTINATION" == */ ]]; then
  echo "::error::destination must be a file path"
  exit 1
fi
if [[ "$FAIL_ON_ERROR" != "true" && "$FAIL_ON_ERROR" != "false" ]]; then
  echo "::error::fail_on_error must be true or false"
  exit 1
fi
[[ "$DESTINATION" == /* ]] || DESTINATION="${PWD}/${DESTINATION}"
DESTINATION_DIR="${DESTINATION%/*}"
DESTINATION_DIR="${DESTINATION_DIR:-/}"

WORK=""
cleanup() {
  [[ -z "$WORK" ]] || rm -rf "$WORK"
}
trap cleanup EXIT

if command -v curl > /dev/null; then
  CLIENT=curl
elif command -v wget > /dev/null; then
  CLIENT=wget
else
  CLIENT=""
fi

urlencode() {
  local LC_ALL=C value="$1" encoded="" char i
  for ((i = 0; i < ${#value}; i++)); do
    char="${value:i:1}"
    case "$char" in
      [A-Za-z0-9.~_-]) encoded+="$char" ;;
      *) printf -v char '%%%02X' "'$char" && encoded+="$char" ;;
    esac
  done
  printf '%s' "$encoded"
}

origin_of() {
  if [[ "$1" =~ ^([A-Za-z][A-Za-z0-9+.-]*://[^/?#]+) ]]; then
    printf '%s' "${BASH_REMATCH[1],,}"
  fi
}

# One GET without following redirects: sets STATUS (000 when no answer) and LOCATION.
# The authorization header is never printed; wget prints the response headers only.
request() {
  local url="$1" output="$2" authorization="$3" result
  STATUS="000"
  LOCATION=""
  if [[ "$CLIENT" == curl ]]; then
    local args=(-sS --connect-timeout 15 --max-time 900 -o "$output" -w '%{http_code} %{redirect_url}')
    [[ -z "$authorization" ]] || args+=(-H "Authorization: ${authorization}")
    result=$(curl "${args[@]}" "$url" 2> "${WORK}/client.log") || true
    STATUS="${result%% *}"
    LOCATION="${result#* }"
    [[ "$STATUS" =~ ^[0-9]{3}$ ]] || STATUS="000"
  else
    # wget sends the header again to the host it is redirected to: never let it follow
    local args=(-q -S --tries=1 --timeout=60 --max-redirect=0 -O "$output")
    [[ -z "$authorization" ]] || args+=(--header "Authorization: ${authorization}")
    wget "${args[@]}" "$url" 2> "${WORK}/client.log" || true
    result=$(sed -n 's/^[[:space:]]*HTTP\/[0-9.]* \([0-9][0-9][0-9]\).*/\1/p' "${WORK}/client.log")
    [[ -z "$result" ]] || STATUS="${result##*$'\n'}"
    LOCATION=$(sed -n 's/^[[:space:]]*[Ll]ocation:[[:space:]]*\([^[:space:]]*\).*/\1/p' "${WORK}/client.log")
    LOCATION="${LOCATION##*$'\n'}"
  fi
}

# GET with redirects and retries: sets STATUS. The authorization only goes to the
# origin of the url, as curl does: a presigned storage url refuses it.
fetch() {
  local url="$1" output="$2" authorization="$3" attempt hop current header origin
  origin=$(origin_of "$url")
  for ((attempt = 1; attempt <= ATTEMPTS; attempt++)); do
    current="$url"
    for ((hop = 0; hop <= MAX_REDIRECTS; hop++)); do
      header=""
      [[ "$(origin_of "$current")" != "$origin" ]] || header="$authorization"
      request "$current" "$output" "$header"
      [[ "$STATUS" =~ ^30[1278]$ && -n "$LOCATION" ]] || break
      [[ "$LOCATION" != /* ]] || LOCATION="$(origin_of "$current")${LOCATION}"
      current="$LOCATION"
    done
    case "$STATUS" in
      000 | 408 | 429 | 5??) ;;
      *) return 0 ;;
    esac
    if ((attempt < ATTEMPTS)); then
      echo "[WARN] attempt ${attempt}/${ATTEMPTS} answered ${STATUS}, retrying in $((RETRY_WAIT * attempt))s"
      sleep "$((RETRY_WAIT * attempt))"
    fi
  done
}

# Returns 1, with the reason in REASON, whenever the file cannot be served.
fetch_from_pulp() {
  if [[ -z "$PULP_CONTENT_URL" || -z "$AUDIENCE" ]]; then
    REASON="pulp_content_url or audience is empty"
    return 1
  fi
  if [[ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" || -z "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" ]]; then
    REASON="the job has no OIDC token (permissions: id-token: write, refused to forks)"
    return 1
  fi
  if [[ -z "$CLIENT" ]]; then
    REASON="neither curl nor wget is installed"
    return 1
  fi
  if ! command -v "${ALGORITHM}sum" > /dev/null; then
    REASON="${ALGORITHM}sum is not installed"
    return 1
  fi

  WORK=$(mktemp -d)
  local separator="?" token url actual partial
  [[ "$ACTIONS_ID_TOKEN_REQUEST_URL" != *\?* ]] || separator="&"
  fetch "${ACTIONS_ID_TOKEN_REQUEST_URL}${separator}audience=$(urlencode "$AUDIENCE")" "${WORK}/token.json" \
    "bearer ${ACTIONS_ID_TOKEN_REQUEST_TOKEN}"
  token=""
  if [[ "$STATUS" == 200 ]]; then
    token=$(sed -n 's/.*"value"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "${WORK}/token.json")
  fi
  rm -f "${WORK}/token.json"
  if [[ -z "$token" ]]; then
    REASON="could not obtain a GitHub OIDC token (${STATUS})"
    return 1
  fi
  echo "::add-mask::${token}"

  url="${PULP_CONTENT_URL%/}/${BASE_PATH}/${CI_BINARY_PATH}"
  fetch "$url" "${WORK}/file" "Bearer ${token}"
  if [[ "$STATUS" != 200 ]]; then
    REASON="${url} answered ${STATUS}"
    return 1
  fi

  actual=$("${ALGORITHM}sum" "${WORK}/file" | sed 's/[[:space:]].*//')
  if [[ "$actual" != "$EXPECTED" ]]; then
    REASON="${url} does not match the ${ALGORITHM} checksum (got ${actual})"
    return 1
  fi

  # a partial file never shows under the destination name
  if ! mkdir -p "$DESTINATION_DIR" || ! partial=$(mktemp "${DESTINATION_DIR}/.ci-binary.XXXXXX"); then
    REASON="${DESTINATION_DIR} is not writable"
    return 1
  fi
  if ! mv -f "${WORK}/file" "$partial" || ! mv -f "$partial" "$DESTINATION"; then
    rm -f "$partial"
    REASON="${DESTINATION} could not be written"
    return 1
  fi
}

REASON=""
if fetch_from_pulp; then
  echo "[INFO] ${CI_BINARY_PATH} downloaded from pulp to ${DESTINATION}, ${ALGORITHM} verified"
  echo "source=pulp" >> "$GITHUB_OUTPUT"
  echo "file=${DESTINATION}" >> "$GITHUB_OUTPUT"
  exit 0
fi

echo "source=none" >> "$GITHUB_OUTPUT"
echo "file=" >> "$GITHUB_OUTPUT"
if [[ "$FAIL_ON_ERROR" == "true" ]]; then
  echo "::error::${CI_BINARY_PATH} could not be downloaded from pulp: ${REASON}"
  exit 1
fi
echo "::warning::${CI_BINARY_PATH} could not be downloaded from pulp, the caller falls back: ${REASON}"
