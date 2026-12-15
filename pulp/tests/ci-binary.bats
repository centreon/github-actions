#!/usr/bin/env bats
# Download of a ci-binaries file: the verified file from Pulp, source=none otherwise.
# The PATH holds only the tools a minimal container has, plus stand-ins for curl and
# wget that answer through the same fake server.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../ci-binary/fetch.sh"
  BIN="${BATS_TEST_TMPDIR}/bin"
  CALLS="${BATS_TEST_TMPDIR}/calls"
  WORKDIR="${BATS_TEST_TMPDIR}/work"
  DESTINATION="${BATS_TEST_TMPDIR}/out/maven/apache-maven-3.9.16-bin.tar.gz"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
  export SERVER_DIR="$BATS_TEST_TMPDIR"
  mkdir -p "$BIN" "$WORKDIR"
  : > "$CALLS"
  : > "${BATS_TEST_TMPDIR}/sleeps"

  local tool
  for tool in bash env sed mktemp mv rm mkdir cat head tail sha256sum sha512sum; do
    ln -s "$(command -v "$tool")" "${BIN}/${tool}"
  done

  printf 'placeholder archive\n' > "${BATS_TEST_TMPDIR}/payload"
  SHA256=$(sha256sum "${BATS_TEST_TMPDIR}/payload" | sed 's/ .*//')
  SHA512=$(sha512sum "${BATS_TEST_TMPDIR}/payload" | sed 's/ .*//')

  printf '#!/usr/bin/env bash\necho "$1" >> "%s"\n' "${BATS_TEST_TMPDIR}/sleeps" > "${BIN}/sleep"

  # serve <url> <authorization> <output>: prints "<status> <location>", writes the body.
  # content-statuses holds the statuses of the next content requests, one per line.
  cat > "${BIN}/serve" << 'STUB'
#!/usr/bin/env bash
url="$1" authorization="$2" output="$3" status=200 location=""
case "$url" in
  https://token.example.invalid/*)
    echo "token ${url} auth=${authorization}" >> "${SERVER_DIR}/calls"
    status=$(cat "${SERVER_DIR}/token-status" 2> /dev/null || echo 200)
    [[ "$status" != 200 ]] || echo '{"count":1,"value":"placeholder-token"}' > "$output"
    ;;
  https://content.example.invalid/*)
    echo "content ${url} auth=${authorization}" >> "${SERVER_DIR}/calls"
    if [[ -s "${SERVER_DIR}/content-statuses" ]]; then
      status=$(head -n 1 "${SERVER_DIR}/content-statuses")
      tail -n +2 "${SERVER_DIR}/content-statuses" > "${SERVER_DIR}/rest"
      mv "${SERVER_DIR}/rest" "${SERVER_DIR}/content-statuses"
    fi
    [[ "$status" != 302 ]] || location=$(cat "${SERVER_DIR}/redirect-location")
    [[ "$status" != 200 ]] || cat "${SERVER_DIR}/payload" > "$output"
    ;;
  https://storage.example.invalid/*)
    echo "storage ${url} auth=${authorization}" >> "${SERVER_DIR}/calls"
    if [[ -n "$authorization" ]]; then
      status=400
    else
      cat "${SERVER_DIR}/payload" > "$output"
    fi
    ;;
  *) status=404 ;;
esac
echo "${status} ${location}"
STUB

  # curl -sS ... -o <file> -w '%{http_code} %{redirect_url}' [-H <header>] <url>
  cat > "${BIN}/curl" << 'STUB'
#!/usr/bin/env bash
output="" authorization=""
while (($# > 1)); do
  case "$1" in
    -o) output="$2"; shift ;;
    -H) authorization="${2#Authorization: }"; shift ;;
  esac
  shift
done
read -r status location < <(serve "$1" "$authorization" "$output")
[[ "$status" != 000 ]] || { echo "curl: (7) Failed to connect" >&2; printf '000 '; exit 7; }
printf '%s %s' "$status" "$location"
STUB

  # wget -q -S ... -O <file> [--header <header>] <url>: response headers on stderr
  cat > "${BIN}/wget.stub" << 'STUB'
#!/usr/bin/env bash
output="" authorization=""
while (($# > 1)); do
  case "$1" in
    -O) output="$2"; shift ;;
    --header) authorization="${2#Authorization: }"; shift ;;
    --max-redirect=0) echo "wget no-follow" >> "${SERVER_DIR}/calls" ;;
  esac
  shift
done
read -r status location < <(serve "$1" "$authorization" "$output")
[[ "$status" != 000 ]] || exit 4
echo "  HTTP/1.1 ${status} Something" >&2
[[ -z "$location" ]] || echo "  Location: ${location}" >&2
[[ "$status" == 200 ]] || exit 8
STUB

  chmod +x "${BIN}/sleep" "${BIN}/serve" "${BIN}/curl" "${BIN}/wget.stub"
}

fetch_file() {
  run env -i PATH="$BIN" GITHUB_OUTPUT="$GITHUB_OUTPUT" SERVER_DIR="$SERVER_DIR" \
    bash -c 'cd "$1" && shift && exec env "$@"' _ "$WORKDIR" "$@" "$SCRIPT"
}

with_token() {
  fetch_file CI_BINARY_PATH=maven/3.9.16/noarch/apache-maven-3.9.16-bin.tar.gz \
    CHECKSUM="sha512:${SHA512}" DESTINATION="$DESTINATION" \
    PULP_CONTENT_URL=https://content.example.invalid/ AUDIENCE=https://pulp.example.invalid \
    ACTIONS_ID_TOKEN_REQUEST_URL="https://token.example.invalid/token?api-version=2.0" \
    ACTIONS_ID_TOKEN_REQUEST_TOKEN=placeholder-request "$@"
}

wget_only() {
  rm "${BIN}/curl"
  mv "${BIN}/wget.stub" "${BIN}/wget"
}

served() {
  grep -qx "source=pulp" "$GITHUB_OUTPUT"
  grep -qx "file=${DESTINATION}" "$GITHUB_OUTPUT"
  cmp -s "${BATS_TEST_TMPDIR}/payload" "$DESTINATION"
}

not_served() {
  grep -qx "source=none" "$GITHUB_OUTPUT"
  grep -qx "file=" "$GITHUB_OUTPUT"
  [ ! -e "$DESTINATION" ]
  [ -z "$(find "${BATS_TEST_TMPDIR}/out" -name '.ci-binary.*' 2> /dev/null)" ]
}

@test "a file served by pulp and matching its sha512 is written to the destination" {
  with_token
  [ "$status" -eq 0 ]
  served
  grep -qx "token https://token.example.invalid/token?api-version=2.0&audience=https%3A%2F%2Fpulp.example.invalid auth=bearer placeholder-request" "$CALLS"
  grep -qx "content https://content.example.invalid/default/installers-internal/ci-binaries/maven/3.9.16/noarch/apache-maven-3.9.16-bin.tar.gz auth=Bearer placeholder-token" "$CALLS"
}

@test "a sha256 checksum is verified with sha256sum, whatever its case" {
  with_token CHECKSUM="SHA256:${SHA256^^}"
  [ "$status" -eq 0 ]
  served
}

@test "a relative destination is resolved from the working directory" {
  DESTINATION="${WORKDIR}/maven/apache-maven.zip"
  with_token DESTINATION=maven/apache-maven.zip
  [ "$status" -eq 0 ]
  served
}

@test "the token is not printed" {
  with_token
  [ "$(grep -c placeholder-token <<< "$output")" -eq 1 ]
  [[ "$output" == *"::add-mask::placeholder-token"* ]]
}

@test "a file pulp does not serve sets source to none without retrying" {
  echo 404 > "${BATS_TEST_TMPDIR}/content-statuses"
  with_token
  [ "$status" -eq 0 ]
  not_served
  [[ "$output" == *"::warning::"*"answered 404"* ]]
  [ "$(grep -c "^content" "$CALLS")" -eq 1 ]
  [ ! -s "${BATS_TEST_TMPDIR}/sleeps" ]
}

@test "a server error is retried" {
  printf '503\n200\n' > "${BATS_TEST_TMPDIR}/content-statuses"
  with_token
  [ "$status" -eq 0 ]
  served
  [ "$(grep -c "^content" "$CALLS")" -eq 2 ]
  [ "$(tr '\n' ' ' < "${BATS_TEST_TMPDIR}/sleeps")" = "5 " ]
}

@test "a server that keeps failing sets source to none after 3 attempts" {
  printf '502\n503\n500\n' > "${BATS_TEST_TMPDIR}/content-statuses"
  with_token
  [ "$status" -eq 0 ]
  not_served
  [[ "$output" == *"answered 500"* ]]
  [ "$(grep -c "^content" "$CALLS")" -eq 3 ]
  [ "$(tr '\n' ' ' < "${BATS_TEST_TMPDIR}/sleeps")" = "5 10 " ]
}

@test "a server that cannot be reached sets source to none" {
  printf '000\n000\n000\n' > "${BATS_TEST_TMPDIR}/content-statuses"
  with_token
  [ "$status" -eq 0 ]
  not_served
  [[ "$output" == *"answered 000"* ]]
}

@test "a job without OIDC token sets source to none without any request" {
  with_token ACTIONS_ID_TOKEN_REQUEST_URL= ACTIONS_ID_TOKEN_REQUEST_TOKEN=
  [ "$status" -eq 0 ]
  not_served
  [[ "$output" == *"::warning::"*"no OIDC token"* ]]
  [ ! -s "$CALLS" ]
}

@test "an empty audience sets source to none without any request" {
  with_token AUDIENCE=
  [ "$status" -eq 0 ]
  not_served
  [ ! -s "$CALLS" ]
}

@test "a refused token request sets source to none" {
  echo 403 > "${BATS_TEST_TMPDIR}/token-status"
  with_token
  [ "$status" -eq 0 ]
  not_served
  [[ "$output" == *"could not obtain a GitHub OIDC token (403)"* ]]
  [ "$(grep -c "^content" "$CALLS")" -eq 0 ]
}

@test "a checksum mismatch sets source to none and leaves the destination untouched" {
  mkdir -p "${DESTINATION%/*}"
  echo previous > "$DESTINATION"
  with_token CHECKSUM="sha512:$(printf '0%.0s' {1..128})"
  [ "$status" -eq 0 ]
  [[ "$output" == *"does not match the sha512 checksum"* ]]
  grep -qx "source=none" "$GITHUB_OUTPUT"
  [ "$(cat "$DESTINATION")" = previous ]
}

@test "the token is not sent to the storage pulp redirects to" {
  echo 302 > "${BATS_TEST_TMPDIR}/content-statuses"
  echo "https://storage.example.invalid/blob?signature=placeholder" > "${BATS_TEST_TMPDIR}/redirect-location"
  with_token
  [ "$status" -eq 0 ]
  served
  grep -qx "storage https://storage.example.invalid/blob?signature=placeholder auth=" "$CALLS"
}

@test "the token is kept on a redirect to the same host" {
  printf '302\n200\n' > "${BATS_TEST_TMPDIR}/content-statuses"
  echo "https://content.example.invalid/blob?signature=placeholder" > "${BATS_TEST_TMPDIR}/redirect-location"
  with_token
  [ "$status" -eq 0 ]
  served
  grep -qx "content https://content.example.invalid/blob?signature=placeholder auth=Bearer placeholder-token" "$CALLS"
}

@test "wget alone downloads and verifies the file" {
  wget_only
  with_token
  [ "$status" -eq 0 ]
  served
  grep -qx "token https://token.example.invalid/token?api-version=2.0&audience=https%3A%2F%2Fpulp.example.invalid auth=bearer placeholder-request" "$CALLS"
  grep -qx "content https://content.example.invalid/default/installers-internal/ci-binaries/maven/3.9.16/noarch/apache-maven-3.9.16-bin.tar.gz auth=Bearer placeholder-token" "$CALLS"
}

@test "wget never follows a redirect itself and does not send the token to the storage" {
  wget_only
  echo 302 > "${BATS_TEST_TMPDIR}/content-statuses"
  echo "https://storage.example.invalid/blob?signature=placeholder" > "${BATS_TEST_TMPDIR}/redirect-location"
  with_token
  [ "$status" -eq 0 ]
  served
  [ "$(grep -c "^wget no-follow" "$CALLS")" -eq 3 ]
  grep -qx "storage https://storage.example.invalid/blob?signature=placeholder auth=" "$CALLS"
}

@test "wget reads the status of a missing file and of a server error" {
  wget_only
  printf '503\n404\n' > "${BATS_TEST_TMPDIR}/content-statuses"
  with_token
  [ "$status" -eq 0 ]
  not_served
  [[ "$output" == *"answered 404"* ]]
  [ "$(tr '\n' ' ' < "${BATS_TEST_TMPDIR}/sleeps")" = "5 " ]
}

@test "without curl nor wget source is none" {
  rm "${BIN}/curl"
  with_token
  [ "$status" -eq 0 ]
  not_served
  [[ "$output" == *"neither curl nor wget"* ]]
}

@test "fail_on_error fails the step when the file cannot be served" {
  echo 404 > "${BATS_TEST_TMPDIR}/content-statuses"
  with_token FAIL_ON_ERROR=true
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::"*"answered 404"* ]]
  not_served
}

@test "a malformed path fails the step" {
  with_token CI_BINARY_PATH=../maven/3.9.16/noarch/file.zip
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not <tool>/<x.y.z>/<platform>/<file>"* ]]
  [ ! -s "$CALLS" ]
}

@test "a malformed checksum fails the step" {
  with_token CHECKSUM="md5:0123456789abcdef0123456789abcdef"
  [ "$status" -eq 1 ]
  [[ "$output" == *"checksum must be"* ]]
  with_token CHECKSUM="sha256:${SHA512}"
  [ "$status" -eq 1 ]
  with_token CHECKSUM=
  [ "$status" -eq 1 ]
}

@test "a destination that is a directory fails the step" {
  with_token DESTINATION=out/
  [ "$status" -eq 1 ]
  [[ "$output" == *"destination must be a file path"* ]]
}
