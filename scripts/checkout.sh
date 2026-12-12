#!/usr/bin/env bash
set -euo pipefail
url=$1 sha=$2 ws=$3 cache=${4-}

if [ -n "${TOKEN:-}" ]; then
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraheader
  GIT_CONFIG_VALUE_0="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$TOKEN" | base64 | tr -d '\n')"
  export GIT_CONFIG_VALUE_0
fi

refresh() {
  [ -d "$cache/objects" ] || git init -q --bare "$cache"
  find "$cache" -name '*.lock' -delete
  git -C "$cache" fetch -q --depth 1 --no-tags "$url" "$sha" || return 1
  git -C "$cache" update-ref refs/ci/head "$sha" || return 1
  git -C "$cache" -c gc.autoDetach=false gc --auto --quiet
}

mkdir -p "$ws"
find "$ws" -mindepth 1 -delete
git init -q "$ws"
git -C "$ws" remote add origin "$url"

if [ -n "$cache" ] && refresh; then
  git -C "$ws" fetch -q --depth 1 --no-tags "$cache" refs/ci/head
else
  [ -z "$cache" ] || echo "checkout: git cache at $cache is unusable, fetching without it" >&2
  git -C "$ws" fetch -q --depth 1 --no-tags origin "$sha"
fi
git -C "$ws" -c advice.detachedHead=false checkout -q --detach "$sha"
