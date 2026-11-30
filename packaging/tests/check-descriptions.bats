#!/usr/bin/env bats

# The check runs in a small git repository holding nfpm package definitions.

setup() {
  CHECK="${BATS_TEST_DIRNAME}/../check-descriptions/check-descriptions.sh"
  REPO="${BATS_TEST_TMPDIR}/repository"
  mkdir -p "${REPO}/broker/packaging" "${REPO}/engine/packaging"
  git init --quiet "$REPO"
  definition broker/packaging/broker.yaml centreon-broker "Centreon Broker." "Centreon Broker"
  definition engine/packaging/engine.yaml centreon-engine "Centreon Engine." "Centreon Engine"
}

# definition <path> <name> <first description line> [rpm summary]
definition() {
  {
    printf 'name: "%s"\narch: "${ARCH}"\nversion: "${VERSION}"\n' "$2"
    printf 'description: |\n  %s\n  Commit: ${COMMIT_HASH}\n' "$3"
    if [[ $# -ge 4 ]]; then
      printf 'rpm:\n  summary: "%s"\n' "$4"
    fi
  } > "${REPO}/$1"
}

check() {
  git -C "$REPO" add -A
  cd "$REPO"
  run env PATHS="${PATHS:-}" "$CHECK"
}

@test "packages with their own synopsis and summary pass" {
  check
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 package definitions checked, 0 error(s)"* ]]
}

@test "the synopsis stands for a missing rpm summary" {
  definition engine/packaging/engine.yaml centreon-engine "Centreon Engine."
  check
  [ "$status" -eq 0 ]
}

@test "an empty description fails" {
  printf 'name: "centreon-engine"\narch: all\nversion: "1"\ndescription: ""\n' > "${REPO}/engine/packaging/engine.yaml"
  check
  [ "$status" -ne 0 ]
  [[ "$output" == *"::error file=engine/packaging/engine.yaml::centreon-engine: the description is empty"* ]]
}

@test "a blank rpm summary fails" {
  definition engine/packaging/engine.yaml centreon-engine "Centreon Engine." "   "
  check
  [ "$status" -ne 0 ]
  [[ "$output" == *"centreon-engine: the rpm summary is blank"* ]]
}

@test "a synopsis shared by two packages fails for both, whatever its case" {
  definition engine/packaging/engine.yaml centreon-engine "CENTREON BROKER." "Centreon Engine"
  check
  [ "$status" -ne 0 ]
  [[ "$output" == *"file=broker/packaging/broker.yaml::centreon-broker: the synopsis is shared by several packages (centreon-broker, centreon-engine)"* ]]
  [[ "$output" == *"file=engine/packaging/engine.yaml::centreon-engine: the synopsis is shared"* ]]
}

@test "an rpm summary shared by two packages fails" {
  definition engine/packaging/engine.yaml centreon-engine "Centreon Engine." "Centreon Broker"
  check
  [ "$status" -ne 0 ]
  [[ "$output" == *"centreon-engine: the rpm summary is shared by several packages"* ]]
}

@test "a debuginfo package must name the package it belongs to" {
  definition broker/packaging/debuginfo.yaml centreon-broker-debuginfo "Debug symbols." "Debug symbols"
  check
  [ "$status" -ne 0 ]
  [[ "$output" == *"centreon-broker-debuginfo: the synopsis does not mention centreon-broker"* ]]
  definition broker/packaging/debuginfo.yaml centreon-broker-debuginfo "Debug symbols for centreon-broker." "Debug symbols for centreon-broker"
  check
  [ "$status" -eq 0 ]
}

@test "YAML files that are not package definitions are ignored" {
  mkdir -p "${REPO}/.github/workflows"
  printf 'name: lint\non: push\n' > "${REPO}/.github/workflows/lint.yml"
  printf 'key: value\n' > "${REPO}/broker/packaging/other.yaml"
  # a definition outside a packaging directory is not one either
  definition broker/duplicate.yaml centreon-other "Centreon Broker." "Centreon Broker"
  check
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 package definitions checked"* ]]
}

@test "a definition using custom YAML tags is read" {
  printf 'include: !include other.yaml\n' >> "${REPO}/broker/packaging/broker.yaml"
  check
  [ "$status" -eq 0 ]
}

@test "untracked files are not checked by default" {
  git -C "$REPO" add -A
  definition engine/packaging/untracked.yaml centreon-untracked "Centreon Engine." "Centreon Engine"
  cd "$REPO"
  run env PATHS= "$CHECK"
  [ "$status" -eq 0 ]
}

@test "the paths input limits the check to the files it names" {
  definition engine/packaging/engine.yaml centreon-engine "Centreon Broker." "Centreon Broker"
  PATHS=$'broker/packaging/broker.yaml\n' check
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 package definitions checked"* ]]
  PATHS="broker/packaging/broker.yaml engine/packaging/engine.yaml" check
  [ "$status" -ne 0 ]
}

@test "a repository without any package definition fails" {
  rm -r "${REPO}/broker" "${REPO}/engine"
  check
  [ "$status" -ne 0 ]
  [[ "$output" == *"no nfpm package definition found"* ]]
}

@test "a definition that is not valid YAML fails, naming the file" {
  printf 'name: "broken\narch: [\n' > "${REPO}/engine/packaging/broken.yaml"
  check
  [ "$status" -ne 0 ]
  [[ "$output" == *"::error file=engine/packaging/broken.yaml::this file cannot be read as YAML"* ]]
}

@test "a multi-line summary is read by its first line" {
  printf 'name: "centreon-engine"\narch: all\nversion: "1"\ndescription: >\n  Centreon Engine\n  in two lines.\nrpm:\n  summary: |\n\n    Centreon Broker\n    and more\n' > "${REPO}/engine/packaging/engine.yaml"
  check
  [ "$status" -ne 0 ]
  [[ "$output" == *"centreon-engine: the rpm summary is shared by several packages (centreon-broker, centreon-engine)"* ]]
  [[ "$output" != *"the synopsis is shared"* ]]
}

@test "a runner without yq fails with its own message" {
  mkdir "${BATS_TEST_TMPDIR}/bin"
  for tool in bash git env sort; do
    ln -s "$(command -v "$tool")" "${BATS_TEST_TMPDIR}/bin/${tool}"
  done
  git -C "$REPO" add -A
  cd "$REPO"
  run env -i PATH="${BATS_TEST_TMPDIR}/bin" "$CHECK"
  [ "$status" -ne 0 ]
  [[ "$output" == *"yq is needed"* ]]
}
