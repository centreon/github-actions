#!/usr/bin/env bash
# Apply PROMOTE_TAGS to IMAGE_BASE@DIGEST by digest, no rebuild, then check
# every tag resolves to DIGEST. Skipped when GUARD_REF is set and IS_HEAD is not true.
# Env: IMAGE_BASE, DIGEST, PROMOTE_TAGS, GUARD_REF, IS_HEAD, GITHUB_OUTPUT.
set -euo pipefail

IMAGE_BASE="${IMAGE_BASE:-}"
DIGEST="${DIGEST:-}"
PROMOTE_TAGS="${PROMOTE_TAGS:-}"
GUARD_REF="${GUARD_REF:-}"
IS_HEAD="${IS_HEAD:-}"

if [[ ! "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]]; then
  echo "::error::Invalid candidate digest '$DIGEST'"
  exit 1
fi
echo "promoted=false" >> "$GITHUB_OUTPUT"

if [[ -n "$GUARD_REF" && "$IS_HEAD" != "true" ]]; then
  echo "::notice::A newer $GUARD_REF commit will promote its own image: no tag promoted for $IMAGE_BASE@$DIGEST"
  exit 0
fi

read -r -d '' -a tags <<< "$PROMOTE_TAGS" || true

if [[ ${#tags[@]} -eq 0 ]]; then
  echo "::notice::No tag to promote for $IMAGE_BASE@$DIGEST"
  exit 0
fi

# Single source: imagetools copies the index as is, the digest is kept.
args=()
for tag in "${tags[@]}"; do
  args+=(--tag "$IMAGE_BASE:$tag")
done
docker buildx imagetools create "${args[@]}" "$IMAGE_BASE@$DIGEST"
for tag in "${tags[@]}"; do
  resolved=$(docker buildx imagetools inspect "$IMAGE_BASE:$tag" --format '{{json .Manifest}}' | jq -r '.digest // ""')
  if [[ "$resolved" != "$DIGEST" ]]; then
    echo "::error::$IMAGE_BASE:$tag resolves to $resolved, expected $DIGEST"
    exit 1
  fi
  echo "::notice::$IMAGE_BASE:$tag -> $DIGEST"
done
echo "promoted=true" >> "$GITHUB_OUTPUT"
