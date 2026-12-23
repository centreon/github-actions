#!/usr/bin/env bats
# Promotion of a candidate by digest, its verification, and the race guard that
# keeps an older commit from moving the tags back, against stand-ins for curl
# and docker.

DIGEST="sha256:$(printf '1%.0s' {1..64})"
OTHER="sha256:$(printf '2%.0s' {1..64})"

setup() {
  GUARD="${BATS_TEST_DIRNAME}/../promote-docker-candidate/race-guard.sh"
  PROMOTE="${BATS_TEST_DIRNAME}/../promote-docker-candidate/promote.sh"
  export STUB_DIR="${BATS_TEST_TMPDIR}/stub"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
  mkdir -p "${STUB_DIR}/bin"
  : > "${STUB_DIR}/calls"
  : > "$GITHUB_OUTPUT"

  # curl stand-in: the compare api answers compare.json, or fails
  cat > "${STUB_DIR}/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl ${*: -1}" >> "${STUB_DIR}/calls"
[[ "${CURL_FAILS:-0}" == 1 ]] && exit 22
cat "${STUB_DIR}/compare.json"
STUB

  # docker stand-in: create is logged, inspect answers the digest of the tag
  # (MOVED_TAG resolves to another digest)
  cat > "${STUB_DIR}/bin/docker" <<STUB
#!/usr/bin/env bash
echo "docker \$*" >> "\${STUB_DIR}/calls"
if [[ "\$3" == inspect ]]; then
  if [[ -n "\${MOVED_TAG:-}" && "\$4" == *":\${MOVED_TAG}" ]]; then
    echo '{"digest": "${OTHER}"}'
  else
    echo '{"digest": "${DIGEST}"}'
  fi
fi
STUB
  chmod +x "${STUB_DIR}/bin/curl" "${STUB_DIR}/bin/docker"
}

# compare.json: status, then the changed files
compare() {
  local status=$1
  shift
  jq -n --arg s "$status" '{status: $s, commits: [{sha: "abc"}], files: [$ARGS.positional[] | {filename: .}]}' \
    --args "$@" > "${STUB_DIR}/compare.json"
}

GUARD_PATHS='
  .version
  broker/*

'

guard() {
  run env -i PATH="${STUB_DIR}/bin:${PATH}" STUB_DIR="$STUB_DIR" GITHUB_OUTPUT="$GITHUB_OUTPUT" \
    GITHUB_TOKEN=placeholder REPOSITORY=owner/repo SHA=0123abc GUARD_REF=develop \
    GUARD_PATHS="$GUARD_PATHS" "$@" "$GUARD"
}

promote() {
  run env -i PATH="${STUB_DIR}/bin:${PATH}" STUB_DIR="$STUB_DIR" GITHUB_OUTPUT="$GITHUB_OUTPUT" \
    IMAGE_BASE=registry.invalid/project/image DIGEST="$DIGEST" \
    PROMOTE_TAGS=$'develop-26.10\n  develop\n\n  \n' GUARD_REF="" IS_HEAD="" "$@" "$PROMOTE"
}

last_output() {
  local line
  line=$(grep "^$1=" "$GITHUB_OUTPUT" | tail -n 1)
  echo "${line#*=}"
}

@test "guard: the compare api is called for the commit against the branch" {
  compare identical
  guard
  [ "$status" -eq 0 ]
  grep -qx "curl https://api.github.com/repos/owner/repo/compare/0123abc...develop" "${STUB_DIR}/calls"
}

@test "guard: the head of the branch promotes" {
  compare identical
  guard
  [ "$status" -eq 0 ]
  [ "$(last_output is_head)" = true ]
}

@test "guard: newer commits outside the image paths still let it promote" {
  compare ahead docs/README.md tests/broker/foo.robot
  guard
  [ "$status" -eq 0 ]
  [ "$(last_output is_head)" = true ]
  [[ "$output" == *"without changes to the image paths"* ]]
}

@test "guard: a newer commit touching an image path blocks the promotion, the first one is named" {
  compare ahead docs/README.md broker/src/main.cc .version
  guard
  [ "$status" -eq 0 ]
  [ "$(last_output is_head)" = false ]
  [[ "$output" == *"with image path changes (broker/src/main.cc)"* ]]
}

@test "guard: an exact path matches" {
  compare ahead .version
  guard
  [ "$(last_output is_head)" = false ]
}

@test "guard: 300 changed files or more leave the tags to the next run" {
  local files=() i
  for i in $(seq 300); do files+=("docs/f${i}"); done
  compare ahead "${files[@]}"
  guard
  [ "$status" -eq 0 ]
  [ "$(last_output is_head)" = false ]
  [[ "$output" == *"300+ files"* ]]
}

@test "guard: a commit no longer on the branch does not promote" {
  compare diverged
  guard
  [ "$status" -eq 0 ]
  [ "$(last_output is_head)" = false ]
  [[ "$output" == *"0123abc is diverged compared to develop"* ]]
}

@test "guard: a failing compare api fails the step" {
  guard CURL_FAILS=1
  [ "$status" -ne 0 ]
  [ ! -s "$GITHUB_OUTPUT" ]
}

@test "promote: tags are applied by digest in one call, then each is verified" {
  promote
  [ "$status" -eq 0 ]
  [ "$(last_output promoted)" = true ]
  diff "${STUB_DIR}/calls" - <<EOF
docker buildx imagetools create --tag registry.invalid/project/image:develop-26.10 --tag registry.invalid/project/image:develop registry.invalid/project/image@${DIGEST}
docker buildx imagetools inspect registry.invalid/project/image:develop-26.10 --format {{json .Manifest}}
docker buildx imagetools inspect registry.invalid/project/image:develop --format {{json .Manifest}}
EOF
}

@test "promote: a tag resolving to another digest fails" {
  promote MOVED_TAG=develop
  [ "$status" -ne 0 ]
  [ "$(last_output promoted)" = false ]
  [[ "$output" == *"::error::registry.invalid/project/image:develop resolves to ${OTHER}, expected ${DIGEST}"* ]]
}

@test "promote: an invalid digest is rejected before any registry call" {
  local digest
  for digest in "" sha256:abc "${DIGEST}0" "sha256:$(printf 'A%.0s' {1..64})"; do
    promote DIGEST="$digest"
    [ "$status" -ne 0 ]
    [[ "$output" == *"::error::Invalid candidate digest"* ]]
  done
  [ ! -s "${STUB_DIR}/calls" ]
  [ ! -s "$GITHUB_OUTPUT" ]
}

@test "promote: no tag to apply is not an error" {
  promote PROMOTE_TAGS=$'\n  \n'
  [ "$status" -eq 0 ]
  [ "$(last_output promoted)" = false ]
  [ ! -s "${STUB_DIR}/calls" ]
}

@test "promote: a guard that did not confirm the head blocks the promotion" {
  local is_head
  for is_head in false ""; do
    promote GUARD_REF=develop IS_HEAD="$is_head"
    [ "$status" -eq 0 ]
    [ "$(last_output promoted)" = false ]
    [[ "$output" == *"A newer develop commit will promote its own image"* ]]
  done
  [ ! -s "${STUB_DIR}/calls" ]
}

@test "promote: a guard that confirmed the head promotes" {
  promote GUARD_REF=develop IS_HEAD=true
  [ "$status" -eq 0 ]
  [ "$(last_output promoted)" = true ]
}

@test "guard: without guard_paths, any newer commit lets it promote" {
  compare ahead broker/src/main.cc
  guard GUARD_PATHS=
  [ "$status" -eq 0 ]
  [ "$(last_output is_head)" = true ]
}
