#!/usr/bin/env bash
# Installs the Spice packages, runs the Spice unit tests (native), builds the wasm module and, if a throw-away MySQL
# database is configured, the end-to-end tests.
#   E2E_DB_HOST/E2E_DB_PORT/E2E_DB_USER/E2E_DB_PASSWORD/E2E_DB_NAME  (the name must end in "_test"; all tables in it are dropped!)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SPICE="${SPICE:-spice}"
SHAKER="${SHAKER:-spice-shaker}"
(cd "$ROOT/src" && "$SHAKER" sync)
# `spice test` would also check every other file below src/, including the wasm-only libc.spice, which only compiles
# freestanding. So build the test main for what tests.spice imports and run it.
"$SPICE" build --test-main "$ROOT/src/tests.spice" -o "$ROOT/build/tests"
"$ROOT/build/tests"
"$ROOT/scripts/build-wasm.sh"
(cd "$ROOT/host" && npm test)
