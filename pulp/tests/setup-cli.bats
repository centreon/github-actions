#!/usr/bin/env bats
# Guards of the pulp-cli setup that must fail before any token is requested.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../setup-cli/setup.sh"
  # a pulp binary on the PATH skips the installation
  mkdir -p "${BATS_TEST_TMPDIR}/bin"
  printf '#!/bin/sh\nexit 0\n' > "${BATS_TEST_TMPDIR}/bin/pulp"
  chmod +x "${BATS_TEST_TMPDIR}/bin/pulp"
  export GITHUB_ENV="${BATS_TEST_TMPDIR}/env"
}

setup_cli() {
  run env -i PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" GITHUB_ENV="$GITHUB_ENV" "$@" "$SCRIPT"
}

@test "empty audience is rejected" {
  setup_cli AUDIENCE= ACTIONS_ID_TOKEN_REQUEST_URL=https://example.invalid ACTIONS_ID_TOKEN_REQUEST_TOKEN=placeholder
  [ "$status" -ne 0 ]
  [[ "$output" == *"audience input is empty"* ]]
}

@test "missing id-token permission is reported" {
  setup_cli AUDIENCE=pulp
  [ "$status" -ne 0 ]
  [[ "$output" == *"permissions: id-token: write"* ]]
  [ ! -s "$GITHUB_ENV" ]
}

# pulp status answers the scripted outcomes in order (ok or an error text),
# with the OIDC token request and the sleeps stubbed
status_sequence() {
  local bin="${BATS_TEST_TMPDIR}/bin"
  printf '%s\n' "$@" > "${BATS_TEST_TMPDIR}/status"
  cat > "$bin/pulp" <<STUB
#!/usr/bin/env bash
[[ "\$1" == "status" ]] || exit 0
echo call >> "${BATS_TEST_TMPDIR}/status.calls"
line=\$(head -n 1 "${BATS_TEST_TMPDIR}/status")
sed -i 1d "${BATS_TEST_TMPDIR}/status"
[[ "\$line" == ok ]] && { echo '{}'; exit 0; }
echo "Error: \$line" >&2
exit 1
STUB
  cat > "$bin/curl" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "${BATS_TEST_TMPDIR}/curl.calls"
echo '{"value": "placeholder"}'
STUB
  printf '#!/bin/sh\necho "$1" >> "%s"\n' "${BATS_TEST_TMPDIR}/sleeps" > "$bin/sleep"
  chmod +x "$bin/pulp" "$bin/curl" "$bin/sleep"
}

setup_cli_status() {
  setup_cli AUDIENCE=pulp ACTIONS_ID_TOKEN_REQUEST_URL=https://example.invalid \
    ACTIONS_ID_TOKEN_REQUEST_TOKEN=placeholder RUNNER_TEMP="$BATS_TEST_TMPDIR"
}

@test "a transient pulp status failure is retried with backoff" {
  status_sequence "502 Bad Gateway" "502 Bad Gateway" ok
  setup_cli_status
  [ "$status" -eq 0 ]
  [ "$(grep -c 'pulp status attempt' <<< "$output")" -eq 2 ]
  [[ "$output" == *"attempt 1/5 failed: Error: 502 Bad Gateway"* ]]
  [[ "$output" != *"::error::"* ]]
  [ "$(cat "${BATS_TEST_TMPDIR}/sleeps" | tr '\n' ' ')" = "10 20 " ]
}

@test "an unreachable pulp server fails after 5 attempts" {
  status_sequence "502 Bad Gateway" "502 Bad Gateway" "502 Bad Gateway" "502 Bad Gateway" "503 Service Unavailable"
  setup_cli_status
  [ "$status" -eq 1 ]
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/status.calls")" -eq 5 ]
  [ "$(cat "${BATS_TEST_TMPDIR}/sleeps" | tr '\n' ' ')" = "10 20 40 60 " ]
  [ "$(grep -c '::error::' <<< "$output")" -eq 1 ]
  [[ "$output" == *"503 Service Unavailable"* ]]
  [[ "$output" == *"is not reachable"* ]]
}

@test "the OIDC token request is bounded" {
  status_sequence ok
  setup_cli_status
  [ "$status" -eq 0 ]
  grep -q -- "--connect-timeout 5 --max-time 15 --retry 5 " "${BATS_TEST_TMPDIR}/curl.calls"
}
