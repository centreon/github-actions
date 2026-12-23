#!/usr/bin/env bash
# Delete one tag of a Harbor repository, not its artifact. A missing tag is
# not an error.
# Env: REGISTRY_URL, HARBOR_USERNAME, HARBOR_TOKEN, IMAGE_NAME, TAG, DIGEST.
set -euo pipefail

REGISTRY_URL="${REGISTRY_URL:-}"
HARBOR_USERNAME="${HARBOR_USERNAME:-}"
HARBOR_TOKEN="${HARBOR_TOKEN:-}"
IMAGE_NAME="${IMAGE_NAME:-}"
TAG="${TAG:-}"
DIGEST="${DIGEST:-}"

# Repository path is double URL-encoded in the Harbor API.
registry="${REGISTRY_URL#*://}"
registry="${registry%/}"
host="${registry%%/*}"
path="${registry#"$host"}"
path="${path#/}"
project="${path%%/*}"
if [[ -z "$project" ]]; then
  echo "::error::Unable to derive the Harbor project from the registry URL"
  exit 1
fi
subpath="${path#"$project"}"
subpath="${subpath#/}"
repository="${subpath:+$subpath/}$IMAGE_NAME"
repository="${repository//\//%252F}"
reference="${DIGEST:-$TAG}"
response=$(mktemp)
code=$(curl -sS --retry 3 --retry-all-errors -o "$response" -w '%{http_code}' \
  -u "$HARBOR_USERNAME:$HARBOR_TOKEN" \
  -X DELETE \
  "https://${host}/api/v2.0/projects/${project}/repositories/${repository}/artifacts/${reference}/tags/${TAG}")
case "$code" in
  200) echo "::notice::Deleted the tag $IMAGE_NAME:$TAG" ;;
  404) echo "::notice::Tag $IMAGE_NAME:$TAG already gone" ;;
  *)
    cat "$response" || true
    echo "::error::Harbor answered HTTP $code when deleting $IMAGE_NAME:$TAG"
    exit 1
    ;;
esac
