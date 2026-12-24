#!/usr/bin/env bash
# Prints the version of the whole website (actions/component-release).
set -euo pipefail
cd "$(dirname "$0")/.."

jq --raw-output --exit-status .version config/release.json
