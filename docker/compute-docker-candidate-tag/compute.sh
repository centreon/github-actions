#!/usr/bin/env bash
# Compute the Docker tags of a build: candidate refs push ci-<run_id>-<attempt>,
# other refs push their sanitized name, reserved names are rejected.
# Env: RAW_REF, REF_TYPE, MAJOR_VERSION, MINOR_VERSION, GITHUB_RUN_ID,
# GITHUB_RUN_ATTEMPT, GITHUB_OUTPUT.
set -euo pipefail

RAW_REF="${RAW_REF:-}"
REF_TYPE="${REF_TYPE:-}"
MAJOR_VERSION="${MAJOR_VERSION:-}"
MINOR_VERSION="${MINOR_VERSION:-}"

# Computed once so a re-run of failed jobs keeps the same candidate.
candidate_tag="ci-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}"
is_testing_tag=false
if [[ "$REF_TYPE" == "tag" && "$RAW_REF" =~ ^testing-(cloud|onprem)-(release|hotfix)-[0-9]{8}-[0-9]{2}\.[0-9]{2}-[1-9][0-9]*$ ]]; then
  is_testing_tag=true
fi
if [[ "$RAW_REF" == "develop" ]]; then
  tag="develop-${MAJOR_VERSION}"
  additional_tag="develop"
  candidate=true
  guard_ref="$RAW_REF"
elif [[ "$RAW_REF" =~ ^dev-[0-9]+\.[0-9]+\.x$ ]]; then
  tag="${MAJOR_VERSION}"
  additional_tag=""
  candidate=true
  guard_ref="$RAW_REF"
elif [[ "$RAW_REF" =~ ^(release|hotfix)-[0-9]+\.[0-9]+-next$ ]]; then
  tag="$RAW_REF"
  additional_tag=""
  candidate=true
  guard_ref="$RAW_REF"
else
  tag=$(printf '%s' "$RAW_REF" | sed -E 's#[^[:alnum:]_.-]+#-#g; s#^[.-]+##; s#-+#-#g' | cut -c1-128)
  if [[ -z "$tag" ]]; then
    echo "::error::Unable to derive a valid Docker tag from ref '$RAW_REF'"
    exit 1
  fi
  additional_tag=""
  guard_ref=""
  if [[ "$is_testing_tag" == "true" ]]; then
    candidate=true
  else
    candidate=false
    if [[ "$tag" =~ ^develop(-[0-9]+\.[0-9]+)?$ ||
          "$tag" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ||
          "$tag" =~ ^(release|hotfix)-[0-9]+\.[0-9]+-next$ ||
          "$tag" =~ ^testing-(cloud|onprem)- ||
          "$tag" =~ ^ci- ]]; then
      echo "::error::Ref '$RAW_REF' gives the Docker tag '$tag', which is reserved for validated or candidate images. Rename the branch."
      exit 1
    fi
  fi
fi
if [[ "$candidate" == "true" ]]; then
  push_tag="$candidate_tag"
else
  push_tag="$tag"
fi
{
  echo "tag=${tag}"
  echo "additional_tag=${additional_tag}"
  echo "push_tag=${push_tag}"
  echo "candidate=${candidate}"
  echo "guard_ref=${guard_ref}"
} >> "$GITHUB_OUTPUT"

if [[ "$RAW_REF" =~ ^(release|hotfix)-[0-9]+\.[0-9]+-next$ ||
      "$is_testing_tag" == "true" ]]; then
  echo "version_tag=${MAJOR_VERSION}.${MINOR_VERSION}" >> "$GITHUB_OUTPUT"
else
  echo "version_tag=" >> "$GITHUB_OUTPUT"
fi

if [[ "$is_testing_tag" == "true" &&
      "$RAW_REF" =~ ^testing-(cloud|onprem)-(release|hotfix)-[0-9]{8}-([0-9]{2}\.[0-9]{2})-[1-9][0-9]*$ ]]; then
  echo "line_tag=${BASH_REMATCH[2]}-${BASH_REMATCH[3]}-next" >> "$GITHUB_OUTPUT"
else
  echo "line_tag=" >> "$GITHUB_OUTPUT"
fi
