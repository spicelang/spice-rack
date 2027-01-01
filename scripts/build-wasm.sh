#!/usr/bin/env bash
# Compiles the Spice sources in src/ to build/rack.wasm.
#
# The Spice driver only compiles (one object file per module), wasm-ld links. The driver could link as well, but not with
# the exports and memory layout the host needs.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SPICE="${SPICE:-spice}"
WASM_LD="${WASM_LD:-$(command -v wasm-ld || ls /usr/bin/wasm-ld-* 2>/dev/null | head -1 || true)}"
OPT="${OPT:--O2}"
OUT="${1:-$ROOT/build/rack.wasm}"

[ -n "$WASM_LD" ] || { echo "wasm-ld not found (install lld)" >&2; exit 1; }

# Start from an empty directory, so that no object file of a module that no longer exists gets linked
OBJ_DIR="$ROOT/build/obj"
rm -rf "$OBJ_DIR"
mkdir -p "$(dirname "$OUT")" "$OBJ_DIR"
cd "$OBJ_DIR"

# wasm32-unknown-unknown is a target without OS, so this is a freestanding build
"$SPICE" build $OPT --no-entry --target=wasm32-unknown-unknown --output-container=obj "$ROOT/src/main.spice" -o rack.o
mapfile -t OBJECTS < <(find . -name '*.o' | sort)

# Everything the host may call is a public `rack*` function of the Spice sources
EXPORTS="$(grep -rhoE 'public (f<[^>]+>|p) rack[A-Za-z0-9]+' "$ROOT/src" | awk '{print "--export=" $NF}' | tr '\n' ' ')"

# shellcheck disable=SC2086
"$WASM_LD" --no-entry --allow-undefined $EXPORTS -z stack-size=1048576 --export=__heap_base --gc-sections --strip-all \
  --initial-memory="${INITIAL_MEMORY:-268435456}" --max-memory="${INITIAL_MEMORY:-268435456}" \
  -o "$OUT" "${OBJECTS[@]}"
echo "Built $OUT ($(wc -c < "$OUT") bytes)"
