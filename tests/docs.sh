#!/usr/bin/env bash

set -eu -o pipefail

ASPECT_CLI="$(rlocation "${1#../}")"
cd "$(rlocation "$TEST_WORKSPACE")"
export HOME="$TEST_TMPDIR"
"$ASPECT_CLI" docs --check --tui=false
