#!/usr/bin/env bash
# Check the synopsis and the summary of the nfpm package definitions of a repository.
#
# The first line of the description of a package is the synopsis of a deb (apt search,
# apt show), rpm.summary the one of an rpm. Both must be unique within the repository.
# Input (env): PATHS, the files to check; empty for every tracked YAML file.
set -euo pipefail

command -v yq > /dev/null || {
  echo "::error::yq is needed to read the package definitions"
  exit 1
}

if [[ -n "${PATHS//[[:space:]]/}" ]]; then
  # a list of paths, split on purpose
  # shellcheck disable=SC2206
  FILES=($PATHS)
else
  mapfile -t FILES < <(git ls-files '*.yaml' '*.yml')
fi

# what the check reads of a definition, one value per line: its name, its synopsis,
# whether it sets an rpm summary, the first line of that summary, and a closing word that
# keeps the empty values before it. In yq a comma binds less than a pipe, hence the list.
# shellcheck disable=SC2016
READ='
  select(tag == "!!map") | select(has("name") and has("arch") and has("version"))
  | [
      (.name | tostring),
      ((.description // "" | tostring | split("\n") | map(trim) | map(select(. != "")) | .[0]) // ""),
      ((.rpm.summary // "" | tostring | length) > 0 | tostring),
      ((.rpm.summary // "" | tostring | split("\n") | map(trim) | map(select(. != "")) | .[0]) // ""),
      "end"
    ]
  | .[]
'

ERRORS=0
PACKAGES=0
declare -A OWNERS_SYNOPSIS=() OWNERS_SUMMARY=()
declare -a SHARED_KEYS=()

error() {
  echo "::error file=$1::$2"
  ERRORS=$((ERRORS + 1))
}

# records who uses a synopsis or a summary, and checks a debuginfo package names its package
record() {
  local field=$1 path=$2 name=$3 value=$4 key base words
  key="${field}"$'\t'"${value,,}"
  if [[ "$field" == "synopsis" ]]; then
    OWNERS_SYNOPSIS[$key]+="${path}"$'\t'"${name}"$'\n'
  else
    OWNERS_SUMMARY[$key]+="${path}"$'\t'"${name}"$'\n'
  fi
  SHARED_KEYS+=("$key")
  if [[ "$name" == *-debuginfo ]]; then
    base=${name%-debuginfo}
    words=" ${value//,/ } "
    words="${words%"${words##*[![:space:].]}"} "
    [[ "$words" == *" ${base} "* ]] || error "$path" "${name}: the ${field} does not mention ${base}: '${value}'"
  fi
}

mapfile -t SORTED < <(printf '%s\n' "${FILES[@]}" | LC_ALL=C sort)
for path in "${SORTED[@]}"; do
  [[ -n "$path" && "/${path%/*}/" == */packaging/* ]] || continue
  # read apart from mapfile: a file yq cannot read fails the check
  values=$(yq --unwrapScalar "$READ" "$path") || {
    echo "::error file=${path}::this file cannot be read as YAML"
    exit 1
  }
  mapfile -t fields <<< "$values"
  [[ ${#fields[@]} -eq 5 ]] || continue
  PACKAGES=$((PACKAGES + 1))
  name=${fields[0]}
  synopsis=${fields[1]}
  if [[ "${fields[2]}" == "true" ]]; then
    summary=${fields[3]:-}
  else
    # nfpm uses the first description line when rpm.summary is not set
    summary=$synopsis
  fi

  if [[ -z "$synopsis" ]]; then
    error "$path" "${name}: the description is empty"
    continue
  fi
  if [[ -z "$summary" ]]; then
    error "$path" "${name}: the rpm summary is blank"
    continue
  fi
  record "synopsis" "$path" "$name" "$synopsis"
  record "rpm summary" "$path" "$name" "$summary"
done

if ((PACKAGES == 0)); then
  echo "::error::no nfpm package definition found"
  exit 1
fi

# a synopsis or a summary used by several packages is an error for each of them
declare -A REPORTED=()
for key in "${SHARED_KEYS[@]}"; do
  [[ -z "${REPORTED[$key]:-}" ]] || continue
  REPORTED[$key]=1
  field=${key%%$'\t'*}
  if [[ "$field" == "synopsis" ]]; then
    owners=${OWNERS_SYNOPSIS[$key]}
  else
    owners=${OWNERS_SUMMARY[$key]}
  fi
  mapfile -t lines <<< "${owners%$'\n'}"
  ((${#lines[@]} > 1)) || continue
  names=""
  for line in "${lines[@]}"; do
    names+="${names:+, }${line#*$'\t'}"
  done
  for line in "${lines[@]}"; do
    error "${line%%$'\t'*}" "${line#*$'\t'}: the ${field} is shared by several packages (${names})"
  done
done

echo "${PACKAGES} package definitions checked, ${ERRORS} error(s)"
((ERRORS == 0))
