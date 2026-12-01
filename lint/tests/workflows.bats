#!/usr/bin/env bats

load fixture

setup() {
  lint_fixture
  LINT="${BATS_TEST_DIRNAME}/../workflows/lint.sh"
  printf 'name: ci\non: push\njobs:\n  build:\n    runs-on: centreon-ubuntu-26.04-small\n    steps:\n      - run: echo ok\n        shell: bash\n' > .github/workflows/ci.yml
}

# runs lint.sh with the stand-in of uvx, and the given NAME=value variables
lint() {
  run env -i PATH="$BIN" RUNNER_TEMP="$RUNNER_TEMP" JACTIONLINT_VERSION=2.7.0 "$@" "$LINT"
}

# runs lint.sh with the real jactionlint
real_lint() {
  run env PATH="$REAL_PATH" RUNNER_TEMP="$RUNNER_TEMP" JACTIONLINT_VERSION=2.7.0 "$@" "$LINT"
}

@test "jactionlint runs pinned, with the configuration written for the run" {
  lint
  [ "$status" -eq 0 ]
  grep -qx -- "jactionlint==2.7.0" "${CALLS}/args-0"
  grep -qx -- "--config-file" "${CALLS}/args-0"
  [ -z "$(ls -A "$RUNNER_TEMP")" ]
}

@test "the configuration of the organisation holds its runner labels and its pinning policy" {
  lint
  grep -qx '    - "centreon-\*"' "${CALLS}/organisation-0"
  grep -qx '      "centreon/security-tools/\*": ref-pin' "${CALLS}/organisation-0"
  grep -qx '      "centreon/github-actions/\*": ref-pin' "${CALLS}/organisation-0"
  grep -qx 'profile: correctness' "${CALLS}/organisation-0"
  grep -q 'severity=error' "${CALLS}/organisation-0"
}

@test "extra labels and patterns are added to the ones of the organisation" {
  lint EXTRA_RUNNER_LABELS=$'documentation\n\n  my-runner-*  # mine\n' EXTRA_REF_PINNED="acme/tools/*"
  [ "$status" -eq 0 ]
  grep -qx '    - "centreon-\*"' "${CALLS}/organisation-0"
  grep -qx '    - "documentation"' "${CALLS}/organisation-0"
  grep -qx '    - "my-runner-\*"' "${CALLS}/organisation-0"
  grep -qx '      "acme/tools/\*": ref-pin' "${CALLS}/organisation-0"
}

@test "a label or a pattern that could alter the configuration is refused" {
  lint EXTRA_RUNNER_LABELS='x"]'
  [ "$status" -eq 3 ]
  [[ "$output" == *"holds unexpected characters"* ]]
  lint EXTRA_REF_PINNED='acme/tools": any'
  [ "$status" -eq 3 ]
  [ -z "$(ls "$CALLS")" ]
}

@test "the configuration of the repository is inherited last, so its keys win" {
  echo "profile: default" > .github/jactionlint.yaml
  lint
  [ "$(sed -n '2p' "${CALLS}/config-0")" != "" ]
  [[ "$(sed -n '2p' "${CALLS}/config-0")" == *"organisation.yaml\"" ]]
  [ "$(sed -n '3p' "${CALLS}/config-0")" = "  - \"${REPO}/.github/jactionlint.yaml\"" ]
}

@test "config_file names another configuration, which must exist" {
  mkdir ci
  echo "profile: default" > ci/lint.yaml
  lint CONFIG_FILE=ci/lint.yaml
  [ "$(sed -n '3p' "${CALLS}/config-0")" = "  - \"${REPO}/ci/lint.yaml\"" ]
  lint CONFIG_FILE=nowhere.yaml
  [ "$status" -eq 3 ]
  [[ "$output" == *"does not exist"* ]]
}

@test "without configuration in the repository only the organisation one is inherited" {
  lint
  [ "$(wc -l < "${CALLS}/config-0")" -eq 2 ]
}

@test "arguments are passed to jactionlint, after the options of the action" {
  lint ARGUMENTS="--profile default --pyflakes=pyflakes .github/workflows/ci.yml"
  grep -qx -- "--profile" "${CALLS}/args-0"
  grep -qx -- ".github/workflows/ci.yml" "${CALLS}/args-0"
  # pyflakes is off unless the caller turns it on: the last option wins
  [ "$(grep -n -x -- "--pyflakes=" "${CALLS}/args-0" | cut -d: -f1)" -lt "$(grep -n -x -- "--pyflakes=pyflakes" "${CALLS}/args-0" | cut -d: -f1)" ]
}

@test "findings fail the step, and are printed again as annotations in a workflow" {
  lint STUB_EXIT=1 GITHUB_ACTIONS=true
  [ "$status" -eq 1 ]
  grep -qx -- "github" "${CALLS}/args-1"
  rm "${CALLS}"/*
  lint STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ ! -e "${CALLS}/args-1" ]
}

@test "a failure of jactionlint itself is not taken for findings" {
  lint STUB_EXIT=3 GITHUB_ACTIONS=true
  [ "$status" -eq 3 ]
  [ ! -e "${CALLS}/args-1" ]
}

@test "real run: a workflow on an organisation runner, calling what the organisation releases, passes" {
  real_runner || skip "no uv nor pipx"
  printf '      - uses: centreon/github-actions/pulp/setup-cli@pulp/v1\n      - uses: centreon/security-tools/.github/actions/x@main\n' >> .github/workflows/ci.yml
  real_lint
  [ "$status" -eq 0 ]
}

@test "real run: an action that is not pinned to a commit fails" {
  real_runner || skip "no uv nor pipx"
  printf '      - uses: actions/checkout@v4\n' >> .github/workflows/ci.yml
  real_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"unpinned-uses"* ]]
  real_lint EXTRA_REF_PINNED="actions/checkout"
  [ "$status" -eq 0 ]
}

@test "real run: an unknown runner label fails until it is declared" {
  real_runner || skip "no uv nor pipx"
  sed -i 's/centreon-ubuntu-26.04-small/my-own-runner/' .github/workflows/ci.yml
  real_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *'label "my-own-runner" is unknown'* ]]
  real_lint EXTRA_RUNNER_LABELS="my-own-runner"
  [ "$status" -eq 0 ]
}

@test "real run: a composite action is linted too" {
  real_runner || skip "no uv nor pipx"
  mkdir -p .github/actions/broken
  printf 'name: broken\ndescription: no runs section\n' > .github/actions/broken/action.yml
  real_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"action.yml"* ]]
}

@test "real run: the baseline of the repository hides the findings it records" {
  real_runner || skip "no uv nor pipx"
  printf '      - uses: actions/checkout@v4\n' >> .github/workflows/ci.yml
  real_lint ARGUMENTS="--baseline-write"
  [ -f .github/jactionlint-baseline.json ]
  real_lint
  [ "$status" -eq 0 ]
}
