#!/usr/bin/env bash
set -euo pipefail

# The operation names a .graphql file next to this script.
if [[ -z "${GRAPHQL_FILE:-}" && -n "${GRAPHQL_OPERATION:-}" ]]; then
  [[ "$GRAPHQL_OPERATION" =~ ^[a-z-]+$ ]] || { echo "Invalid GRAPHQL_OPERATION: $GRAPHQL_OPERATION"; exit 1; }
  GRAPHQL_FILE="$(dirname "${BASH_SOURCE[0]}")/${GRAPHQL_OPERATION}.graphql"
fi

# Validate required environment variables
[[ -z "${GRAPHQL_FILE:-}" ]] && { echo "Missing GRAPHQL_OPERATION environment variable"; exit 1; }
[[ -z "${INPUT_VARIABLES:-}" ]] && { echo "Missing INPUT_VARIABLES environment variable"; exit 1; }
[[ -z "${XRAY_TOKEN:-}" ]] && { echo "Missing XRAY_TOKEN environment variable"; exit 1; }

# Parse input variables
PROJECT_KEY=$(jq -r '.projectKey // empty' <<<"$INPUT_VARIABLES")
SUMMARY=$(jq -r '.summary // empty' <<<"$INPUT_VARIABLES")
DESCRIPTION=$(jq -r '.description // empty' <<<"$INPUT_VARIABLES")
LIMIT=$(jq -r '.limit // 20' <<<"$INPUT_VARIABLES")
LABELS=$(jq -c '.labels // []' <<<"$INPUT_VARIABLES")
PRIORITY=$(jq -r '.priority // empty' <<<"$INPUT_VARIABLES")
# Jira stores a summary without its outer spaces: look up and create that same value.
SUMMARY="${SUMMARY#"${SUMMARY%%[![:space:]]*}"}"
SUMMARY="${SUMMARY%"${SUMMARY##*[![:space:]]}"}"
if [[ -n "$PROJECT_KEY" && ! "$PROJECT_KEY" =~ ^[A-Z][A-Z0-9_]*$ ]]; then
  echo "projectKey is not a Jira project key: $PROJECT_KEY"
  exit 1
fi
# The lookup reads the matching plans this many at a time.
PAGE_SIZE=100

# Determine operation from file name
OPERATION=$(basename "$GRAPHQL_FILE" .graphql)

# Build variables according to GraphQL operation.
# Test Executions are created at import time by the REST multipart endpoint
# (and linked to the Test Plan via xrayFields.testPlanKey), so only the
# Test Plan get-or-create operations go through GraphQL.
case "$OPERATION" in
  "get-test-plan")
    # A phrase search, with the reserved characters of the text search turned into
    # spaces: the text index splits words on them anyway, so the phrase still matches,
    # and the JQL stays valid. The exact comparison below uses the real summary.
    reserved='[][+&|!(){}^~*?:\\/"-]'
    phrase=${SUMMARY//$reserved/ }
    VARIABLES_JSON=$(jq -n \
      --arg jql "project = \"${PROJECT_KEY}\" AND summary ~ \"\\\"${phrase}\\\"\" ORDER BY created DESC" \
      --argjson limit "$PAGE_SIZE" \
      '{ jql: $jql, limit: $limit }')
    ;;
  "create-test-plan")
    VARIABLES_JSON=$(jq -n \
      --arg projectKey "$PROJECT_KEY" \
      --arg summary "$SUMMARY" \
      --arg description "$DESCRIPTION" \
      --argjson limit "$LIMIT" \
      --argjson labels "$LABELS" \
      --arg priority "$PRIORITY" \
      '{ projectKey: $projectKey, summary: $summary, description: $description, limit: $limit, labels: $labels }
        + (if $priority == "" then {} else { priority: $priority } end)')
    ;;
  *)
    echo "Unknown operation: $OPERATION"
    exit 1
    ;;
esac

# Read query
QUERY=$(<"$GRAPHQL_FILE")

# Transient transport failures are retried.
# The API occasionally answers 5xx: a single failed attempt must not be reported
# to the caller as a usable answer, so exhausted retries exit non-zero.
MAX_ATTEMPTS="${XRAY_MAX_ATTEMPTS:-3}"

# Validate before any arithmetic use: bash evaluates the *contents* of a variable
# referenced inside (( )), so a malformed value would break the loop bounds.
if [[ ! "$MAX_ATTEMPTS" =~ ^[1-9][0-9]{0,2}$ ]]; then
  echo "ERROR: XRAY_MAX_ATTEMPTS must be a positive integer, got '${MAX_ATTEMPTS}'"
  exit 1
fi

# A creation is never replayed: a failure may hide a plan that was created, and a second
# one would make every later lookup fail on duplicates.
if [[ "$OPERATION" == "create-test-plan" ]]; then
  MAX_ATTEMPTS=1
fi

RETRY_DELAYS=(5 15)

# Run the query with the given variables and leave the answer in GET_RESPONSE.
xray_call() {
  local variables_json="$1" attempt=1 curl_status retryable delay graphql_errors
  echo "GRAPHQL VARIABLES: $variables_json"

  while :; do
    # Bound every attempt: without this a stalled connection hangs the job instead
    # of becoming the retryable failure this loop exists to absorb.
    curl_status=0
    HTTP_CURL_CALL=$(curl -sS -w "\n%{http_code}" \
      --connect-timeout 10 --max-time 60 \
      -H "Content-Type: application/json" \
      -H "Authorization: Bearer ${XRAY_TOKEN}" \
      -X POST \
      -d "{\"query\": $(jq -Rs . <<< "$QUERY"), \"variables\": ${variables_json}}" \
      https://xray.cloud.getxray.app/api/v2/graphql) || curl_status=$?

    HTTP_CODE=$(echo "$HTTP_CURL_CALL" | tail -n1)
    RESPONSE_JSON=$(echo "$HTTP_CURL_CALL" | sed '$d')

    retryable=""
    if ((curl_status != 0)); then
      retryable="curl exited ${curl_status}"
    elif [[ "$HTTP_CODE" =~ ^5[0-9]{2}$ || "$HTTP_CODE" == "429" ]]; then
      retryable="HTTP $HTTP_CODE"
    elif [[ ! "$HTTP_CODE" =~ ^4[0-9]{2}$ ]]; then
      # Only a non-4xx body can hide a transient failure behind a 200; a client
      # error is final and is reported with its status after the loop.
      if echo "$RESPONSE_JSON" | grep -q "503 ERROR"; then
        retryable="Service Unavailable (503 ERROR)"
      elif ! jq -e '.' >/dev/null 2>&1 <<<"$RESPONSE_JSON"; then
        retryable="response is not valid JSON"
      fi
    fi

    if [[ -z "$retryable" ]]; then
      break
    fi

    if ((attempt >= MAX_ATTEMPTS)); then
      echo "ERROR: Xray API call failed after $attempt attempt(s): $retryable"
      echo "Response: $RESPONSE_JSON"
      exit 1
    fi

    delay="${RETRY_DELAYS[$((attempt - 1))]:-15}"
    echo "::warning::Xray API call failed ($retryable), retrying in ${delay}s (attempt $attempt/$MAX_ATTEMPTS)"
    sleep "$delay"
    attempt=$((attempt + 1))
  done

  echo "HTTP_CODE: $HTTP_CODE"

  # Client errors mean a malformed request or bad credentials: retrying will not help.
  if [[ "$HTTP_CODE" =~ ^4[0-9]{2}$ ]]; then
    echo "ERROR: HTTP $HTTP_CODE from Xray API"
    echo "Response: $RESPONSE_JSON"
    exit 1
  fi

  GET_RESPONSE=$(jq -c '.' <<<"$RESPONSE_JSON")

  # GraphQL returns HTTP 200 even when the query fails; surface those errors here.
  graphql_errors=$(jq -c '.errors // empty' <<<"$GET_RESPONSE")
  if [[ -n "$graphql_errors" ]]; then
    echo "ERROR: GraphQL response contains errors"
    echo "$graphql_errors"
    exit 1
  fi
}

if [[ "$OPERATION" == "get-test-plan" ]]; then
  # "summary ~" is a text search that also matches longer summaries: read every match,
  # page by page, then keep the plans whose summary is exactly the one asked. Comparing
  # only part of them could miss the plan and make the caller create a duplicate.
  plans='[]'
  read_count=0
  while :; do
    xray_call "$(jq --argjson start "$read_count" '. + { start: $start }' <<<"$VARIABLES_JSON")"
    # A missing total is an inconclusive answer, never "no plan": the caller would create one.
    matched=$(jq -r '.data.getTestPlans.total | if type == "number" then . else "missing" end' <<<"$GET_RESPONSE")
    page=$(jq -c '.data.getTestPlans.results // []' <<<"$GET_RESPONSE")
    page_count=$(jq 'length' <<<"$page")
    plans=$(jq -c --argjson page "$page" '. + $page' <<<"$plans")
    read_count=$((read_count + page_count))
    if [[ ! "$matched" =~ ^[0-9]+$ ]]; then
      echo "ERROR: the Test Plan lookup returned no numeric total: refusing to read it as no plan"
      exit 1
    fi
    if ((read_count >= matched)); then
      break
    fi
    if ((page_count == 0)); then
      echo "ERROR: the Test Plan lookup read ${read_count} of the ${matched} plans it matched"
      exit 1
    fi
  done
  GET_RESPONSE=$(jq -nc --arg summary "$SUMMARY" --argjson limit "$LIMIT" --argjson plans "$plans" '
    ($plans | map(select(.jira.summary == $summary))) as $exact
    | { data: { getTestPlans: { total: ($exact | length), results: $exact[:$limit] } } }')
else
  xray_call "$VARIABLES_JSON"
fi

# Write output correctly
{
  echo "response<<EOF"
  echo "$GET_RESPONSE"
  echo "EOF"
} >> "$GITHUB_OUTPUT"
