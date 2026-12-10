#!/usr/bin/env bats
# Outcome of a pulp task as the delivery scripts read it, against a curl
# stand-in that serves a scripted sequence of task states.

setup() {
  export STUB_DIR="${BATS_TEST_TMPDIR}/stub"
  mkdir -p "${STUB_DIR}/bin"
  # each poll consumes the first line of the sequence; the last one repeats
  cat > "${STUB_DIR}/bin/curl" <<'STUB'
#!/usr/bin/env bash
body=$(head -n 1 "${STUB_DIR}/tasks")
if (($(wc -l < "${STUB_DIR}/tasks") > 1)); then
  sed -i 1d "${STUB_DIR}/tasks"
fi
[[ "$body" == "unreachable" ]] && exit 7
echo "$body"
STUB
  chmod +x "${STUB_DIR}/bin/curl"
}

# wait_task <budget env...> : poll a task with the scripted states, no real sleep
wait_task() {
  run env PATH="${STUB_DIR}/bin:${PATH}" STUB_DIR="$STUB_DIR" PULP_URL=https://pulp.invalid PULP_DOMAIN=plugins \
    PULP_TOKEN=placeholder PULP_TOKEN_ISSUED_AT="$(date +%s)" "$@" \
    bash -c 'source "$1"; sleep() { command sleep 0.2; }; wait_task_race /pulp/api/v3/tasks/1/' _ "${BATS_TEST_DIRNAME}/../lib/api.sh"
}

states() {
  printf '%s\n' "$@" > "${STUB_DIR}/tasks"
}

@test "a completed task succeeds" {
  states '{"state": "completed"}'
  wait_task
  [ "$status" -eq 0 ]
}

@test "a task is polled through waiting and running until it completes" {
  states '{"state": "waiting"}' '{"state": "running"}' '{"state": "completed"}'
  wait_task
  [ "$status" -eq 0 ]
}

@test "a failed task fails with its error" {
  states '{"state": "failed", "error": {"description": "bad package"}}'
  wait_task
  [ "$status" -eq 1 ]
  [[ "$output" == *"bad package"* ]]
}

@test "a lost repository-version race is reported as retryable" {
  states '{"state": "failed", "error": {"description": "duplicate key value violates core_repositoryversion"}}'
  wait_task
  [ "$status" -eq 2 ]
}

@test "a version removed by a concurrent delivery is reported as retryable" {
  states '{"state": "failed", "error": {"description": "RepositoryVersion matching query does not exist."}}'
  wait_task
  [ "$status" -eq 2 ]
}

@test "a task whose worker went missing is reported as retryable" {
  states '{"state": "canceled", "reason": "Worker has gone missing"}'
  wait_task
  [ "$status" -eq 2 ]
}

@test "a failed poll does not fail the task" {
  states unreachable '{"state": "completed"}'
  wait_task
  [ "$status" -eq 0 ]
}

@test "a task that stays queued fails once its waiting budget is spent" {
  states '{"state": "waiting", "pulp_created": "2026-01-01T00:00:00Z", "unblocked_at": "2026-01-01T00:00:01Z"}'
  wait_task PULP_TASK_WAITING_TIMEOUT=1
  [ "$status" -eq 1 ]
  [[ "$output" == *"still waiting for its resources"* ]]
}

@test "a task that keeps running fails once its running budget is spent" {
  states '{"state": "running"}'
  wait_task PULP_TASK_RUNNING_TIMEOUT=1
  [ "$status" -eq 1 ]
  [[ "$output" == *"still running"* ]]
}

# resolve_with_reupload <resolve outcomes...>: each resolve consumes one outcome
# (a content href, or "none"); every upload is counted
reupload() {
  printf '%s\n' "$@" > "${STUB_DIR}/resolves"
  run bash -c 'source "$1"
    resolve() {
      local line; line=$(head -n 1 "$STUB_DIR/resolves"); sed -i 1d "$STUB_DIR/resolves"
      echo "$1" >> "$STUB_DIR/resolved"
      [[ "$line" != none ]] && echo "$line"
    }
    upload() { echo upload >> "$STUB_DIR/uploads"; echo "/tasks/$(wc -l < "$STUB_DIR/uploads")/"; }
    resolve_with_reupload /tasks/0/ resolve upload' _ "${BATS_TEST_DIRNAME}/../lib/api.sh"
}

@test "a resolved upload is not uploaded again" {
  reupload /content/1/
  [ "$status" -eq 0 ]
  [ "$output" = /content/1/ ]
  [ ! -e "${STUB_DIR}/uploads" ]
}

@test "an upload that produced no content is uploaded again" {
  reupload none /content/1/
  [ "$status" -eq 0 ]
  [[ "$output" == *"uploading again (attempt 2/3)"* ]]
  [ "${lines[-1]}" = /content/1/ ]
  [ "$(wc -l < "${STUB_DIR}/uploads")" -eq 1 ]
  [ "$(tail -n 1 "${STUB_DIR}/resolved")" = /tasks/1/ ]
}

@test "an upload is retried twice at most" {
  reupload none none none none
  [ "$status" -eq 1 ]
  [ "$(wc -l < "${STUB_DIR}/uploads")" -eq 2 ]
  [ "$(wc -l < "${STUB_DIR}/resolved")" -eq 3 ]
}

# repository_show <failures> : pulp-cli fails <failures> times, then answers;
# the sleeps are recorded, not slept
repository_show() {
  local bin="${STUB_DIR}/show-bin"
  mkdir -p "$bin"
  echo "$1" > "${STUB_DIR}/failures"
  cat > "${bin}/pulp" <<'STUB'
#!/usr/bin/env bash
echo "pulp $*" >> "${STUB_DIR}/pulp_calls"
left=$(cat "${STUB_DIR}/failures")
if ((left > 0)); then
  echo $((left - 1)) > "${STUB_DIR}/failures"
  echo "Error: <html>502 Bad Gateway</html>" >&2
  exit 1
fi
echo '{"pulp_href": "/pulp/default/api/v3/repositories/deb/apt/1/", "latest_version_href": "/pulp/default/api/v3/repositories/deb/apt/1/versions/3/"}'
STUB
  printf '#!/bin/sh\necho "$1" >> "%s"\n' "${STUB_DIR}/sleeps" > "${bin}/sleep"
  chmod +x "${bin}/pulp" "${bin}/sleep"
  run env PATH="${bin}:${PATH}" STUB_DIR="$STUB_DIR" PULP_URL=https://pulp.invalid \
    PULP_TOKEN=placeholder PULP_TOKEN_ISSUED_AT="$(date +%s)" \
    bash -c 'source "$1"; pulp_repository_show deb apt-stable' _ "${BATS_TEST_DIRNAME}/../lib/api.sh"
}

@test "a repository read that fails three times is retried until it answers" {
  repository_show 3
  [ "$status" -eq 0 ]
  [ "$(jq -r .pulp_href <<< "${lines[-1]}")" = /pulp/default/api/v3/repositories/deb/apt/1/ ]
  [ "$(grep -c "pulp deb repository show --name apt-stable" "${STUB_DIR}/pulp_calls")" -eq 4 ]
  [ "$(tr '\n' ' ' < "${STUB_DIR}/sleeps")" = "5 10 15 " ]
}

@test "a repository read that never answers fails after four tries" {
  repository_show 4
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::Cannot read repository apt-stable after 4 attempts"* ]]
  [ "$(wc -l < "${STUB_DIR}/pulp_calls")" -eq 4 ]
}

# get <status...> : each GET consumes the first status of the sequence (000 is a
# network error); the sleeps are recorded, not slept
get() {
  local bin="${STUB_DIR}/get-bin"
  mkdir -p "$bin"
  printf '%s\n' "$@" > "${STUB_DIR}/statuses"
  cat > "${bin}/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl ${*: -1}" >> "${STUB_DIR}/curl_calls"
status=$(head -n 1 "${STUB_DIR}/statuses")
sed -i 1d "${STUB_DIR}/statuses"
case "$status" in
  000) exit 28 ;;
  2*) printf '%s\n%s' '{"results": []}' "$status" ;;
  *) printf '%s\n%s' "<html>$status</html>" "$status" ;;
esac
STUB
  printf '#!/bin/sh\necho "$1" >> "%s"\n' "${STUB_DIR}/sleeps" > "${bin}/sleep"
  chmod +x "${bin}/curl" "${bin}/sleep"
  run env PATH="${bin}:${PATH}" STUB_DIR="$STUB_DIR" PULP_URL=https://pulp.invalid \
    PULP_TOKEN=placeholder PULP_TOKEN_ISSUED_AT="$(date +%s)" \
    bash -c 'source "$1"; get_json https://pulp.invalid/api/v3/content/' _ "${BATS_TEST_DIRNAME}/../lib/api.sh"
}

@test "a GET that hits gateway errors and a timeout is retried with a single body" {
  get 502 000 503 200
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = '{"results": []}' ]
  [ "$(wc -l < "${STUB_DIR}/curl_calls")" -eq 4 ]
  [ "$(tr '\n' ' ' < "${STUB_DIR}/sleeps")" = "5 10 15 " ]
}

@test "a GET that keeps failing fails after four tries" {
  get 502 502 502 502
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::GET https://pulp.invalid/api/v3/content/ failed after 4 attempts (HTTP 502)"* ]]
}

@test "a GET answered with a 4xx is not retried" {
  get 404 200
  [ "$status" -eq 1 ]
  [[ "$output" == *"answered HTTP 404"* ]]
  [ "$(wc -l < "${STUB_DIR}/curl_calls")" -eq 1 ]
  [ ! -e "${STUB_DIR}/sleeps" ]
}
