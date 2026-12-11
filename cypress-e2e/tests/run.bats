#!/usr/bin/env bats
# Arguments of cypress:run and handling of the timeout. pnpm and timeout are stand-ins.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../run/run.sh"
  BIN="${BATS_TEST_TMPDIR}/bin"
  SUITE="${BATS_TEST_TMPDIR}/suite"
  CALLS="${BATS_TEST_TMPDIR}/calls"
  mkdir -p "$BIN" "$SUITE"
  : > "$CALLS"

  # timeout <options> <duration> <command...>: records its own arguments, then runs
  # the command, or answers 124 as if the duration ran out
  cat > "${BIN}/timeout" << STUB
#!/usr/bin/env bash
echo "timeout \$1 \$2" >> "${CALLS}"
shift 2
[[ -e "${BATS_TEST_TMPDIR}/timed-out" ]] && exit 124
"\$@"
STUB

  # one argument per line, to tell "--spec" "features/**/a.feature" from a split value
  cat > "${BIN}/pnpm" << STUB
#!/usr/bin/env bash
echo "pnpm in \$PWD" >> "${CALLS}"
printf '%s\n' "\$@" >> "${CALLS}"
exit "\$(cat "${BATS_TEST_TMPDIR}/pnpm-status" 2> /dev/null || echo 0)"
STUB

  chmod +x "${BIN}"/*
}

run_feature() {
  run env -i PATH="${BIN}:${PATH}" WORKING_DIRECTORY="$SUITE" SPEC="features/**/Group/01-a.feature" \
    "$@" "$SCRIPT"
}

@test "runs the feature with electron and the suite's default tags" {
  run_feature
  [ "$status" -eq 0 ]
  expected="timeout --kill-after=1m 30m
pnpm in ${SUITE}
run
cypress:run
--browser
electron
--spec
features/**/Group/01-a.feature"
  [ "$(cat "$CALLS")" = "$expected" ]
  [ -d "${SUITE}/results/cucumber-logs" ]
}

@test "passes the browser, the timeout and the tags to --env and --expose" {
  run_feature BROWSER=chrome TIMEOUT_MINUTES=45 TEST_TAGS="not @ignore and @smoke"
  [ "$status" -eq 0 ]
  grep -qx "timeout --kill-after=1m 45m" "$CALLS"
  [ "$(sed -n '/^--browser$/{n;p;}' "$CALLS")" = "chrome" ]
  [ "$(sed -n '/^--env$/{n;p;}' "$CALLS")" = "tags=not @ignore and @smoke" ]
  [ "$(sed -n '/^--expose$/{n;p;}' "$CALLS")" = "tags=not @ignore and @smoke" ]
}

@test "returns the status of a failing run" {
  echo 3 > "${BATS_TEST_TMPDIR}/pnpm-status"
  run_feature
  [ "$status" -eq 3 ]
  [[ "$output" != *"::error::"* ]]
}

@test "reports a run stopped by the timeout" {
  touch "${BATS_TEST_TMPDIR}/timed-out"
  run_feature TIMEOUT_MINUTES=5
  [ "$status" -eq 124 ]
  [[ "$output" == *"::error::Cypress was stopped after 5 minutes on features/**/Group/01-a.feature"* ]]
}

@test "refuses a timeout that is not a number of minutes" {
  run_feature TIMEOUT_MINUTES=30m
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::timeout_minutes must be a positive number of minutes"* ]]
  [ ! -s "$CALLS" ]
}

@test "refuses to run without a working directory" {
  run env -i PATH="${BIN}:${PATH}" SPEC="features/**/a.feature" "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::WORKING_DIRECTORY and SPEC are required"* ]]
}
