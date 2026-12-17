#!/bin/bash
# Runs the bundler's offline tests (bundler/tests/run.sh): no game, no GPU, no network. Exit 0 = all passed.
#   scripts/test-bundler.sh [name-filter]       NPS5_TEST_BUNDLE=<assembled bundle dir> also runs the native-build check on it.
set -uo pipefail
cd "$(dirname "$0")/.."
bash -n bundler/tools/*.sh bundler/tools/files/play bundler/t5/*.command || { echo "test-bundler: syntax error in a bundler script" >&2; exit 1; }
exec bundler/tests/run.sh "$@"
