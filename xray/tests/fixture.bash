# Shared helpers: stand-ins first on the PATH, sleeps recorded instead of waited.

PACKAGE="${BATS_TEST_DIRNAME}/.."

stub_bin() {
  BIN="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "$BIN"
  printf '#!/bin/sh\necho "$1" >> "%s/sleeps"\n' "$BATS_TEST_TMPDIR" > "$BIN/sleep"
  chmod +x "$BIN/sleep"
}

# curl answers the scripted "<http code> <body>" lines in order, one per call,
# and records its arguments
stub_curl() {
  stub_bin
  printf '%s\n' "$@" > "${BATS_TEST_TMPDIR}/answers"
  cat > "$BIN/curl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${BATS_TEST_TMPDIR}/curl.calls"
echo call >> "${BATS_TEST_TMPDIR}/curl.count"
line=\$(head -n 1 "${BATS_TEST_TMPDIR}/answers")
sed -i.bak 1d "${BATS_TEST_TMPDIR}/answers"
printf '%s\n%s' "\${line#* }" "\${line%% *}"
STUB
  chmod +x "$BIN/curl"
}

curl_calls() {
  if [[ -f "${BATS_TEST_TMPDIR}/curl.count" ]]; then wc -l < "${BATS_TEST_TMPDIR}/curl.count" | tr -d ' '; else echo 0; fi
}

# Local HTTP stand-in of the Xray and Jira APIs, answering the given JSON list of
# [status, body] in order; requests are logged to $LOG
serve() {
  LOG="${BATS_TEST_TMPDIR}/requests"
  : > "$LOG"
  printf '%s' "$1" > "${BATS_TEST_TMPDIR}/answers.json"
  node "${BATS_TEST_DIRNAME}/stub-server.js" "${BATS_TEST_TMPDIR}/answers.json" "$LOG" \
    "${BATS_TEST_TMPDIR}/port" &
  SERVER_PID=$!
  for _ in $(seq 50); do [[ -s "${BATS_TEST_TMPDIR}/port" ]] && break; sleep 0.1; done
  STUB_URL="http://127.0.0.1:$(cat "${BATS_TEST_TMPDIR}/port")"
  export XRAY_GRAPHQL_URL="${STUB_URL}/graphql"
}

stop_server() {
  [[ -n "${SERVER_PID:-}" ]] && kill "$SERVER_PID" 2> /dev/null || true
}
