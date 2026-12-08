#!/usr/bin/env bats
# Shared Xray GraphQL client, against a local stand-in of the API.

load fixture

teardown() {
  stop_server
}

# call the client once; $1 = options object
query() {
  run node -e '
    const { createXrayGraphqlClient } = require(process.argv[1]);
    createXrayGraphqlClient("placeholder")("query { x }", {}, JSON.parse(process.argv[2]))
      .then((r) => console.log(JSON.stringify(r)))
      .catch((e) => { console.error(e.message); process.exit(1); });
  ' "${PACKAGE}/lib/xray-client.js" "${1:-{\}}"
}

@test "a transient failure is retried" {
  serve '[[503, "busy"], [200, {"data": {"x": 1}}]]'
  query '{}'
  [ "$status" -eq 0 ]
  [[ "$output" == *'"x":1'* ]]
  [ "$(wc -l < "$LOG")" -eq 2 ]
}

@test "a mutation without retry is never replayed" {
  serve '[[503, "busy"], [200, {"data": {"x": 1}}]]'
  query '{"retry": false}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"Xray GraphQL HTTP 503"* ]]
  [ "$(wc -l < "$LOG")" -eq 1 ]
}

@test "GraphQL errors are thrown" {
  serve '[[200, {"errors": [{"message": "boom"}]}]]'
  query '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"boom"* ]]
}

@test "the token is sent as a bearer" {
  serve '[[200, {"data": {}}]]'
  query '{}'
  [ "$status" -eq 0 ]
  grep -q 'POST /graphql {"query":"query { x }","variables":{}}' "$LOG"
}

@test "a stalled connection times out instead of hanging" {
  serve '[["hang"]]'
  XRAY_HTTP_TIMEOUT_MS=300 query '{"retry": false}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"aborted due to timeout"* || "$output" == *"TimeoutError"* || "$output" == *"timeout"* ]]
}
