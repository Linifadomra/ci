#!/usr/bin/env bash
set -euo pipefail
here=$(dirname "$0")

pins_git() {
  local key path name sha mods
  [ -f "$1/.gitmodules" ] || return 0
  mods=$(git -C "$1" config -f .gitmodules --get-regexp '^submodule\..*\.path$') || [ $? = 1 ] || return 1
  [ -n "$mods" ] || return 0
  while read -r key path; do
    sha=$(git -C "$1" ls-tree HEAD -- "$path" | awk '$2 == "commit" { print $3 }')
    [ -n "$sha" ] || continue
    name="${key#submodule.}"
    name="${name%.path}"
    printf '%s\t%s\t%s\n' "$path" "$(git -C "$1" config -f .gitmodules "submodule.$name.url")" "$sha"
  done <<<"$mods"
}

request() {
  jq -n --arg url "$2" --arg sha "$3" '{url: $url, sha: $sha}' | bash "$here/ci_call.sh" "$1"
}

check_pin() {
  case "/$1/" in
    //* | */./* | */../*)
      echo "::error::submodule outside the repository: $1" >&2
      exit 1
      ;;
  esac
  [[ "$2" =~ ^[0-9a-f]{40}$ ]] || {
    echo "::error::submodule $1 is pinned to '$2', not a commit" >&2
    exit 1
  }
}

fill() {
  local dir="$1" pins="$2" path url sha nested
  [ -n "$pins" ] || return 0
  while IFS=$'\t' read -r path url sha; do
    check_pin "$path" "$sha"
    rm -rf "${dir:?}/$path"
    mkdir -p "$dir/$path"
    if [[ "$(tr '[:upper:]' '[:lower:]' <<<"$url")" == https://github.com/linifadomra/* ]]; then
      request archive "$url" "$sha" | tar -xzmf - --strip-components=1 -C "$dir/$path"
      nested="$(request deps "$url" "$sha" | jq -r '.submodules[] | [.path, .url, .sha] | @tsv')"
    else
      git -C "$dir/$path" init -q
      git -C "$dir/$path" remote add origin -- "$url"
      git -C "$dir/$path" fetch -q --depth 1 origin "$sha"
      git -C "$dir/$path" checkout -q FETCH_HEAD
      nested="$(pins_git "$dir/$path")"
    fi
    fill "$dir/$path" "$nested"
  done <<<"$pins"
}

restore() {
  local root=$1 pins=$2 name=$3 t0=$SECONDS tmp path url sha
  tmp="$(mktemp)"
  if ! cc_fetch "$name" "$tmp"; then
    rm -f "$tmp"
    cc_log "$name miss"
    return 1
  fi
  while IFS=$'\t' read -r path url sha; do
    check_pin "$path" "$sha"
    rm -rf "${root:?}/$path"
  done <<<"$pins"
  if zstd -dcq "$tmp" | tar -xm -C "$root"; then
    rm -f "$tmp"
    cc_log "$name hit $((SECONDS - t0))s"
    return 0
  fi
  rm -f "$tmp"
  cc_log "$name restore failed"
  return 1
}

root="${1:-.}"
pins="$(pins_git "$root")"
[ -n "$pins" ] || exit 0

. "$here/content_cache.sh"
name=""
if cc_enabled; then
  name="submodules-$(printf '%s\n%s\n' "$(declare -f fill)" "$pins" | sha256sum | cut -c1-64).tar.zst"
  if restore "$root" "$pins" "$name"; then
    exit 0
  fi
fi
fill "$root" "$pins"
if [ -n "$name" ]; then
  paths=()
  while IFS=$'\t' read -r path _; do paths+=("$path"); done <<<"$pins"
  cc_save_dir "$name" "$root" "${paths[@]}"
fi
