#!/usr/bin/env bash
set -euo pipefail

# Official https://github.com/rorkai/App-Store-Connect-CLI/releases/tag/7.12.0
readonly version=7.12.0
readonly sha=c9eeb466952095a3263f3af4380672e54d3498f64c1f52cbcaa130fc35725a47
[[ "$(uname -s):$(uname -m)" == Linux:x86_64 ]]
bin="$(mktemp -d "${RUNNER_TEMP:?}/kimis-asc.XXXXXXXX")"
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
  --max-time 120 --output "$bin/asc" \
  "https://github.com/rorkai/App-Store-Connect-CLI/releases/download/$version/asc_${version}_linux_amd64"
printf '%s  %s\n' "$sha" "$bin/asc" | sha256sum --check --strict
chmod 0755 "$bin/asc"
printf '%s\n' "$bin" >> "${GITHUB_PATH:?}"
