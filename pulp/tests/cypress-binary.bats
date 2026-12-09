#!/usr/bin/env bats
# Source of the Cypress binary: the Pulp archive when it can be read, the publisher
# otherwise. curl, tar, node and cypress are stand-ins.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../cypress-binary/install.sh"
  BIN="${BATS_TEST_TMPDIR}/bin"
  PACKAGE="${BATS_TEST_TMPDIR}/package"
  CACHE="${BATS_TEST_TMPDIR}/cache"
  CALLS="${BATS_TEST_TMPDIR}/calls"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
  mkdir -p "$BIN" "${PACKAGE}/node_modules/.bin"
  : > "$CALLS"

  printf '#!/bin/sh\necho 15.0.0\n' > "${BIN}/node"
  printf '#!/bin/sh\necho "$1" >> "%s"\n' "${BATS_TEST_TMPDIR}/sleeps" > "${BIN}/sleep"

  # cypress <command> fails as many times as the "<command>-failures" file says
  cat > "${PACKAGE}/node_modules/.bin/cypress" << STUB
#!/usr/bin/env bash
echo "cypress \$*" >> "${CALLS}"
left=\$(cat "${BATS_TEST_TMPDIR}/\$1-failures" 2> /dev/null || echo 0)
((left > 0)) || exit 0
echo \$((left - 1)) > "${BATS_TEST_TMPDIR}/\$1-failures"
exit 1
STUB

  # the token request carries the audience, the download an output file
  cat > "${BIN}/curl" << STUB
#!/usr/bin/env bash
if [[ " \$* " == *" --data-urlencode "* ]]; then
  echo "curl token \$*" >> "${CALLS}"
  echo '{"value": "placeholder"}'
  exit 0
fi
echo "curl archive \${*: -1}" >> "${CALLS}"
[[ -e "${BATS_TEST_TMPDIR}/archive-missing" ]] && exit 22
exit 0
STUB

  # tar -C <cache folder> -I zstd -xf <archive>
  cat > "${BIN}/tar" << STUB
#!/usr/bin/env bash
echo "tar \$*" >> "${CALLS}"
[[ -e "${BATS_TEST_TMPDIR}/archive-broken" ]] && exit 2
mkdir -p "\$2/15.0.0/Cypress"
STUB

  chmod +x "${BIN}"/* "${PACKAGE}/node_modules/.bin/cypress"
}

install_binary() {
  run env -i PATH="${BIN}:${PATH}" GITHUB_OUTPUT="$GITHUB_OUTPUT" CYPRESS_CACHE_FOLDER="$CACHE" \
    WORKING_DIRECTORY="$PACKAGE" "$@" "$SCRIPT"
}

with_token() {
  install_binary PULP_CONTENT_URL=https://content.example.invalid/ AUDIENCE=pulp \
    ACTIONS_ID_TOKEN_REQUEST_URL=https://example.invalid ACTIONS_ID_TOKEN_REQUEST_TOKEN=placeholder "$@"
}

@test "the archive served by pulp is extracted into the cache folder" {
  with_token
  [ "$status" -eq 0 ]
  grep -qx "curl archive https://content.example.invalid/default/installers-internal/ci-binaries/cypress/15.0.0/linux-x64/cypress.tar.zst" "$CALLS"
  [ -d "${CACHE}/15.0.0/Cypress" ]
  [ "$(grep -c "cypress install" "$CALLS")" -eq 0 ]
  grep -qx "cypress verify" "$CALLS"
  grep -qx "source=pulp" "$GITHUB_OUTPUT"
}

@test "a job without OIDC token installs from the publisher" {
  install_binary PULP_CONTENT_URL=https://content.example.invalid AUDIENCE=pulp
  [ "$status" -eq 0 ]
  [ "$(grep -c "^curl" "$CALLS")" -eq 0 ]
  grep -qx "cypress install --force" "$CALLS"
  grep -qx "cypress verify" "$CALLS"
  grep -qx "source=publisher" "$GITHUB_OUTPUT"
}

@test "an empty audience installs from the publisher without requesting a token" {
  with_token AUDIENCE=
  [ "$status" -eq 0 ]
  [ "$(grep -c "^curl" "$CALLS")" -eq 0 ]
  grep -qx "source=publisher" "$GITHUB_OUTPUT"
}

@test "a version pulp does not serve installs from the publisher" {
  touch "${BATS_TEST_TMPDIR}/archive-missing"
  with_token
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not be downloaded"* ]]
  [ "$(grep -c "^tar" "$CALLS")" -eq 0 ]
  grep -qx "cypress install --force" "$CALLS"
  grep -qx "source=publisher" "$GITHUB_OUTPUT"
}

@test "an archive that cannot be extracted leaves no partial binary" {
  touch "${BATS_TEST_TMPDIR}/archive-broken"
  mkdir -p "${CACHE}/15.0.0/Cypress"
  with_token
  [ "$status" -eq 0 ]
  [ ! -e "${CACHE}/15.0.0" ]
  grep -qx "source=publisher" "$GITHUB_OUTPUT"
}

@test "the token is not printed" {
  with_token
  [ "$(grep -c placeholder <<< "$output")" -eq 1 ]
  [[ "$output" == *"::add-mask::placeholder"* ]]
}

@test "a failed publisher download is retried" {
  echo 2 > "${BATS_TEST_TMPDIR}/install-failures"
  install_binary
  [ "$status" -eq 0 ]
  [ "$(grep -c 'cypress install' "$CALLS")" -eq 3 ]
  [ "$(tr '\n' ' ' < "${BATS_TEST_TMPDIR}/sleeps")" = "30 30 " ]
  grep -qx "source=publisher" "$GITHUB_OUTPUT"
}

@test "a publisher that never answers fails the step" {
  echo 99 > "${BATS_TEST_TMPDIR}/install-failures"
  install_binary
  [ "$status" -eq 1 ]
  [ "$(grep -c 'cypress install' "$CALLS")" -eq 10 ]
  [[ "$output" == *"could not be downloaded from the publisher"* ]]
  [ "$(grep -c "cypress verify" "$CALLS")" -eq 0 ]
  [ ! -s "$GITHUB_OUTPUT" ]
}

@test "missing dependencies are reported" {
  rm "${PACKAGE}/node_modules/.bin/cypress"
  install_binary
  [ "$status" -eq 1 ]
  [[ "$output" == *"cypress is not installed"* ]]
}

@test "a failed verification is retried" {
  echo 2 > "${BATS_TEST_TMPDIR}/verify-failures"
  with_token
  [ "$status" -eq 0 ]
  [ "$(grep -c 'cypress verify' "$CALLS")" -eq 3 ]
  [ "$(grep -c 'cypress install' "$CALLS")" -eq 0 ]
  [ "$(tr '\n' ' ' < "${BATS_TEST_TMPDIR}/sleeps")" = "10 10 " ]
}

@test "a binary that never verifies fails the step" {
  echo 99 > "${BATS_TEST_TMPDIR}/verify-failures"
  with_token
  [ "$status" -eq 1 ]
  [ "$(grep -c 'cypress verify' "$CALLS")" -eq 3 ]
  [[ "$output" == *"could not be verified"* ]]
}
