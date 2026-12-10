// Shared helpers for the Node scripts of the xray actions: Xray Cloud endpoint,
// retry policy on transient HTTP failures, GraphQL client and .graphql file loading.

const fs = require("node:fs");
const path = require("node:path");

const LOOPBACK_URL_REGEX = /^http:\/\/(?:127\.0\.0\.1|localhost)(?::\d+)?(?:\/|$)/;
const HTTPS_URL_REGEX = /^https:\/\/[A-Za-z0-9.-]+(?::\d+)?(?:\/|$)/;

// An endpoint the tokens are sent to: the default, or an override this check allows.
function checkedEndpoint(variableName, allowHttps, fallback) {
  const url = process.env[variableName] || fallback;
  if (url !== fallback && !LOOPBACK_URL_REGEX.test(url) && !(allowHttps && HTTPS_URL_REGEX.test(url))) {
    console.error(`ERROR: ${variableName} must be ${allowHttps ? "an https URL" : "a loopback URL (tests only)"}`);
    process.exit(1);
  }
  return url.replace(/\/+$/, "");
}

// Overridden by the tests only, with a loopback stand-in.
const XRAY_GRAPHQL_URL = checkedEndpoint("XRAY_GRAPHQL_URL", false, "https://xray.cloud.getxray.app/api/v2/graphql");
const jiraBaseUrl = () => checkedEndpoint("JIRA_URL", true, "https://centreon.atlassian.net");
// A Jira project key, as accepted in the inputs.
const PROJECT_KEY_REGEX = /^[A-Z][A-Z0-9_]*$/;
const MAX_HTTP_RETRIES = 5;
const RETRY_DELAY_MS = 2000;
// A stalled connection becomes a network error (retried like one) instead of hanging the job.
const HTTP_TIMEOUT_MS = Number(process.env.XRAY_HTTP_TIMEOUT_MS) || 60000;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const fetchWithTimeout = (url, options = {}) =>
  fetch(url, { ...options, signal: AbortSignal.timeout(HTTP_TIMEOUT_MS) });

// Backoff before retrying a transient failure. `status` is null on a network error.
// Return the delay in ms, or null to stop retrying.
function retryDelayMs(attempt, status) {
  if (attempt >= MAX_HTTP_RETRIES) return null;
  const isTransient = status === null || status === 429 || status >= 500;
  if (!isTransient) return null;
  return RETRY_DELAY_MS;
}

// Fetch with retry/backoff on transient failures (policy in retryDelayMs).
async function fetchWithRetry(operation, label) {
  for (let attempt = 0; ; attempt++) {
    let response = null;
    let networkError = null;
    try {
      response = await operation();
      if (response.ok) return response;
    } catch (error) {
      networkError = error;
    }
    const delay = retryDelayMs(attempt, networkError ? null : response.status);
    if (delay == null) {
      if (networkError) throw networkError;
      return response;
    }
    console.log(`  ${label}: transient failure, retry #${attempt + 1} in ${delay}ms`);
    await sleep(delay);
  }
}

// Xray GraphQL caller bound to a token -> parsed JSON. Throws on a GraphQL-level error
// array. `retry: false` is for non-idempotent mutations: a 5xx may hide a write that
// actually happened, and replaying it would duplicate the entity.
function createXrayGraphqlClient(xrayToken) {
  return async function callXrayGraphql(graphqlQuery, queryVariables, { retry = true } = {}) {
    const request = () =>
      fetchWithTimeout(XRAY_GRAPHQL_URL, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${xrayToken}`,
        },
        body: JSON.stringify({ query: graphqlQuery, variables: queryVariables }),
      });
    const response = retry ? await fetchWithRetry(request, "Xray GraphQL") : await request();
    if (!response.ok) {
      throw new Error(`Xray GraphQL HTTP ${response.status}: ${(await response.text()).slice(0, 500)}`);
    }
    const responseJson = await response.json();
    if (responseJson.errors && responseJson.errors.length > 0) {
      throw new Error(`Xray GraphQL error: ${JSON.stringify(responseJson.errors)}`);
    }
    return responseJson;
  };
}

// One GraphQL operation per .graphql file, next to the calling script.
function loadGraphqlOperation(directory, operationName) {
  return fs.readFileSync(path.join(directory, `${operationName}.graphql`), "utf8");
}

module.exports = {
  XRAY_GRAPHQL_URL,
  jiraBaseUrl,
  PROJECT_KEY_REGEX,
  fetchWithRetry,
  fetchWithTimeout,
  createXrayGraphqlClient,
  loadGraphqlOperation,
};
