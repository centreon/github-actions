#!/usr/bin/env bats
# Xray authentication: token on success, retries on transient failures only.

load fixture

setup() {
  SCRIPT="${PACKAGE}/auth/auth.sh"
}

authenticate() {
  run env -i PATH="${BIN}:${PATH}" CLIENT_ID=placeholder-id CLIENT_SECRET="${CLIENT_SECRET:-placeholder-secret}" "$SCRIPT"
}

@test "the token is printed without quotes" {
  stub_curl '200 "aaa.bbb.ccc"'
  authenticate
  [ "$status" -eq 0 ]
  [ "$output" = "aaa.bbb.ccc" ]
}

@test "a 5xx and a 429 are retried" {
  stub_curl '503 unavailable' '429 slow down' '200 "aaa.bbb.ccc"'
  authenticate
  [ "$status" -eq 0 ]
  [ "$(curl_calls)" -eq 3 ]
  [[ "$output" == *"aaa.bbb.ccc"* ]]
}

@test "bad credentials fail at once" {
  stub_curl '401 {"error":"unauthorized"}'
  authenticate
  [ "$status" -ne 0 ]
  [ "$(curl_calls)" -eq 1 ]
  [[ "$output" == *"HTTP 401"* ]]
}

@test "retries stop after the last attempt" {
  stub_curl '500 a' '500 b' '500 c' '500 d' '500 e' '500 f' '500 g'
  authenticate
  [ "$status" -ne 0 ]
  [ "$(curl_calls)" -eq 6 ]
}

@test "a stalled call times out instead of hanging" {
  stub_curl '200 "aaa.bbb.ccc"'
  authenticate
  [ "$status" -eq 0 ]
  grep -q -- "--max-time 60" "${BATS_TEST_TMPDIR}/curl.calls"
}

@test "the credentials stay off the command line and are sent as valid JSON" {
  stub_curl '200 "aaa.bbb.ccc"'
  # Keep what curl reads on stdin, then answer as the stand-in does.
  mv "$BIN/curl" "$BIN/curl-answer"
  printf '#!/usr/bin/env bash\ncat > "%s/body"\nexec "%s/curl-answer" "$@"\n' "$BATS_TEST_TMPDIR" "$BIN" > "$BIN/curl"
  chmod +x "$BIN/curl"
  CLIENT_SECRET='pla"ce\holder' authenticate
  [ "$status" -eq 0 ]
  [ "$(grep -c 'pla"ce' "${BATS_TEST_TMPDIR}/curl.calls")" -eq 0 ]
  [ "$(jq -r .client_secret "${BATS_TEST_TMPDIR}/body")" = 'pla"ce\holder' ]
}
