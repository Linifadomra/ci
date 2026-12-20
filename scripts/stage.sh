#!/usr/bin/env bash
set -euo pipefail
dir=$1 zip=$2
[ -d "$dir" ] || {
  echo "::error::no build output at $dir" >&2
  exit 1
}

stage=$(mktemp -d "${RUNNER_TEMP:-/tmp}/ci.XXXXXX")
find "$dir" -maxdepth 1 -type f \( -name '*.AppImage' -o -name '*.apk' -o -name '*.ipa' -o -name '*.debug' \) -exec cp {} "$stage" \;
if [ -z "$(find "$stage" -type f ! -name '*.debug' | head -1)" ] && [ -n "$(find "$dir" -type f ! -name '*.debug' | head -1)" ]; then
  (cd "$dir" && env -u ZIP -u ZIPOPT zip -qr "$stage/$zip" . -x '*.debug')
fi
echo "$stage"
