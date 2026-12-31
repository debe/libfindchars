#!/usr/bin/env bash
# Compiles the library for the browser and solves the presets. Needs z3.
set -euo pipefail
cd "$(dirname "$0")/wasm"
cargo build --release --lib --target wasm32-unknown-unknown
out="${CARGO_TARGET_DIR:-target}/wasm32-unknown-unknown/release/findchars_site.wasm"
{
  echo "// The findchars library as WebAssembly. Written by site/build.sh. Do not edit."
  echo "const WASM = \"$(base64 < "$out" | tr -d '\n')\";"
} > ../matrix/wasm.js
cargo run --release --quiet > ../matrix/presets.js
