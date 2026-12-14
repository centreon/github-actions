#!/usr/bin/env bats
# Features listed for a run: tags given to cucumber, changed files, AI or full selection.
# cucumber is a stand-in.

setup() {
  DIR="${BATS_TEST_DIRNAME}/../test-list"
  BIN="${BATS_TEST_TMPDIR}/bin"
  WORK="${BATS_TEST_TMPDIR}/work"
  CALLS="${BATS_TEST_TMPDIR}/calls"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
  mkdir -p "$BIN" "${WORK}/centreon/tests/e2e/features/Hosts" "${WORK}/centreon/tests/e2e/features/Login"
  touch "${WORK}/centreon/tests/e2e/features/Hosts/01-create.feature" \
    "${WORK}/centreon/tests/e2e/features/Login/01-login.feature"
  : > "$CALLS" "$GITHUB_OUTPUT"

  # cucumber <dir> [--tags <expr>]... -f json: one argument per line, then two
  # features, one of them listed twice
  cat > "${BIN}/cucumber" << STUB
#!/usr/bin/env bash
printf '%s\n' "\$@" >> "${CALLS}"
echo '[{"uri":"tests/e2e/features/Login/01-login.feature"},{"uri":"tests/e2e/features/Hosts/01-create.feature"},{"uri":"tests/e2e/features/Login/01-login.feature"}]'
STUB
  chmod +x "${BIN}/cucumber"
}

output_of() {
  sed -n "s/^${1}=//p" "$GITHUB_OUTPUT"
}

multiline_output_of() {
  sed -n "/^${1}<<__SPECS_EOF__$/,/^__SPECS_EOF__$/p" "$GITHUB_OUTPUT" | sed '1d;$d'
}

list_features() {
  cd "$WORK"
  run env -i PATH="${BIN}:${PATH}" GITHUB_OUTPUT="$GITHUB_OUTPUT" MODULE_NAME=centreon \
    FEATURE_DIRECTORY=tests/e2e/features "$@" "${DIR}/list-features.sh"
  [ "$status" -eq 0 ]
}

select_specs() {
  cd "$WORK"
  env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" "$@" "${DIR}/select-specs.sh"
}

@test "lists the features once each, without the directory and the extension" {
  list_features TAGS_INPUT="not @ignore"
  [ "$(output_of features_json)" = '["Hosts/01-create","Login/01-login"]' ]
}

@test "turns the tag expression into cucumber options and cucumber-js syntax" {
  list_features TAGS_INPUT="not @ignore and @smoke and not @update"
  expected="tests/e2e/features
--tags
~@ignore
--tags
@smoke
--tags
~@update
-f
json"
  [ "$(cat "$CALLS")" = "$expected" ]
  [ "$(output_of tags)" = "~@ignore&&@smoke&&~@update" ]
}

@test "lists every feature without tags" {
  list_features TAGS_INPUT=""
  [ "$(cat "$CALLS")" = "tests/e2e/features
-f
json" ]
  [ "$(output_of tags)" = "" ]
}

@test "turns the changed files into a JSON array" {
  run env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" ALL_CHANGED_FILES="centreon/a.php centreon/b.tsx" \
    "${DIR}/changed-files.sh"
  [ "$status" -eq 0 ]
  [ "$(output_of changed)" = "true" ]
  [ "$(output_of changed_files_json)" = '["centreon/a.php","centreon/b.tsx"]' ]
}

@test "reports no change without changed files" {
  run env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" "${DIR}/changed-files.sh"
  [ "$status" -eq 0 ]
  [ "$(output_of changed)" = "false" ]
  [ "$(output_of changed_files_json)" = "[]" ]
}

@test "runs every feature without an AI answer" {
  run select_specs FEATURES_JSON='["Hosts/01-create","Login/01-login"]'
  [ "$status" -eq 0 ]
  [ "$(output_of decision)" = "FULL" ]
  [ "$(output_of has_features)" = "true" ]
  [ "$(multiline_output_of specs)" = '["Hosts/01-create","Login/01-login"]' ]
}

@test "has no feature when none matches the tags" {
  run select_specs FEATURES_JSON='[]'
  [ "$status" -eq 0 ]
  [ "$(output_of has_features)" = "false" ]
  [ "$(multiline_output_of specs)" = "[]" ]
}

@test "uses the primary AI answer in the form of the list, once each" {
  run select_specs FEATURES_JSON='["Hosts/01-create","Login/01-login"]' \
    AI_PRIMARY_RESPONSE='["/Login/01-login.feature","Login/01-login","Hosts/01-create.feature"]'
  [ "$status" -eq 0 ]
  [ "$(output_of decision)" = "AI" ]
  [ "$(multiline_output_of specs)" = '["Login/01-login","Hosts/01-create"]' ]
}

@test "leaves out the features the tags excluded or that do not exist" {
  run select_specs FEATURES_JSON='["Hosts/01-create","Login/01-login"]' \
    AI_PRIMARY_RESPONSE='["Login/01-login","Hosts/02-ignored","Missing/01-nothing"]'
  [ "$status" -eq 0 ]
  [ "$(output_of decision)" = "AI" ]
  [ "$(multiline_output_of specs)" = '["Login/01-login"]' ]
  [[ "$output" == *"left out: Hosts/02-ignored, Missing/01-nothing"* ]]
}

@test "falls back to the second AI answer, then to every feature" {
  run select_specs FEATURES_JSON='["Hosts/01-create","Login/01-login"]' \
    AI_PRIMARY_RESPONSE='["Missing/01-nothing"]' AI_FALLBACK_RESPONSE='["/Hosts/01-create"]'
  [ "$(output_of decision)" = "AI" ]
  [ "$(multiline_output_of specs)" = '["Hosts/01-create"]' ]

  : > "$GITHUB_OUTPUT"
  run select_specs FEATURES_JSON='["Hosts/01-create","Login/01-login"]' \
    AI_PRIMARY_RESPONSE='not json' AI_FALLBACK_RESPONSE='[]'
  [ "$(output_of decision)" = "FULL" ]
  [ "$(multiline_output_of specs)" = '["Hosts/01-create","Login/01-login"]' ]
  [[ "$output" == *"AI answer is not a JSON array of strings."* ]]
  [[ "$output" == *"AI answer names none of the listed features."* ]]
}
