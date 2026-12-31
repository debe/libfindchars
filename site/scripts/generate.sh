#!/usr/bin/env bash
# Writes everything the site takes from the code to generated/: the library as
# WebAssembly, the figures' tables solved by z3, and the specification from Lean.
# Needs Rust with the target wasm32-unknown-unknown, z3 and Lean.
set -euo pipefail
cd "$(dirname "$0")/.."
site=$PWD
mkdir -p generated
rm -rf generated/smt

wasm() {
  cd "$site/wasm"
  cargo build --release --lib --target wasm32-unknown-unknown
  cp "${CARGO_TARGET_DIR:-target}/wasm32-unknown-unknown/release/findchars_site.wasm" "$site/generated/findchars.wasm"
  FINDCHARS_SMT_DUMP="$site/generated/smt" cargo run --release --quiet > "$site/generated/presets.js"
  # The first query of the JSON preset, 16 lanes, is the script that the solver figure shows.
  { echo -n 'export default '; node -e 'console.log(JSON.stringify(require("fs").readFileSync(0,"utf8")))'; } \
    < "$(grep -l 'bvult v5' "$site"/generated/smt/*.smt2 | head -1)" > "$site/generated/smt.js"
  rm -r "$site/generated/smt"
}

spec() {
  cd "$site/../lean"
  lake exe audit "$site/generated/spec.json"
  # Which files each Lean module models.
  node -e '
    const files = {};
    for (const line of require("fs").readFileSync("sources.lock", "utf8").trim().split("\n")) {
      const [, module, file] = line.split("  ");
      (files[module] ??= []).push(file);
    }
    console.log("export default " + JSON.stringify(files, null, 2) + ";");' > "$site/generated/sources.js"
}

wasm & w=$!
spec & s=$!
wait $w
wait $s
