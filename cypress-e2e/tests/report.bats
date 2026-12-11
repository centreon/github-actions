#!/usr/bin/env bats
# Merge of the reports of a run and summary of its retried tests. npx is a stand-in.

setup() {
  DIR="${BATS_TEST_DIRNAME}/../report"
  BIN="${BATS_TEST_TMPDIR}/bin"
  WORK="${BATS_TEST_TMPDIR}/work"
  CALLS="${BATS_TEST_TMPDIR}/calls"
  SUMMARY="${BATS_TEST_TMPDIR}/summary"
  mkdir -p "$BIN" "${WORK}/reports"
  : > "$CALLS" "$SUMMARY"

  cat > "${BIN}/npx" << STUB
#!/usr/bin/env bash
echo "npx \$*" >> "${CALLS}"
echo '{"stats":{}}'
STUB
  chmod +x "${BIN}/npx"
}

merge() {
  cd "$WORK"
  run env -i PATH="${BIN}:${PATH}" REPORTS_DIRECTORY=reports "${DIR}/merge-reports.sh"
}

summarize() {
  cd "$WORK"
  run env -i PATH="$PATH" GITHUB_STEP_SUMMARY="$SUMMARY" RETRIES_FILE=retries.json "${DIR}/retries-summary.sh"
}

@test "merges the mochawesome reports with a pinned mochawesome-merge" {
  merge
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "npx --yes mochawesome-merge@5.1.1 reports/**/*-report.json" ]
  [ "$(cat "${WORK}/mochawesome.json")" = '{"stats":{}}' ]
}

@test "merges the retries of every feature" {
  echo '{"Hosts>Create a host": 1}' > "${WORK}/reports/Hosts-01-create-retries.json"
  echo '{"Login>Log in": 2}' > "${WORK}/reports/Login-01-login-retries.json"
  merge
  [ "$status" -eq 0 ]
  [ "$(jq -c -S . "${WORK}/retries.json")" = '{"Hosts>Create a host":1,"Login>Log in":2}' ]
}

@test "writes an empty retries file when no test was retried" {
  merge
  [ "$(cat "${WORK}/retries.json")" = "{}" ]
}

@test "stays silent when no test was retried" {
  echo '{}' > "${WORK}/retries.json"
  summarize
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$SUMMARY" ]
}

@test "warns with the JSON on escaped lines and summarizes each retried test" {
  echo '{"Hosts>Create a host": 1, "Login>Log in>with SSO": 2}' > "${WORK}/retries.json"
  summarize
  [ "$status" -eq 0 ]
  [ "$output" = '::warning title=2 tests were retried during execution::{%0A  "Hosts>Create a host": 1,%0A  "Login>Log in>with SSO": 2%0A}' ]
  grep -qxF '| Hosts | Create a host | 1 |' "$SUMMARY"
  grep -qxF '| Login | Log in>with SSO | 2 |' "$SUMMARY"
}

@test "escapes the table separator in test names" {
  echo '{"Hosts>Create a | host": 1}' > "${WORK}/retries.json"
  summarize
  grep -qxF '| Hosts | Create a \| host | 1 |' "$SUMMARY"
}
