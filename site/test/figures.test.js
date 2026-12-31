// The figures draw a scan step by step. This checks that what they draw is what
// the library does.
import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import { test } from "node:test";
import * as L from "../src/figures/library.js";
import presets from "../generated/presets.js";
import spec from "../generated/spec.json" with { type: "json" };
import { ASIDE, LABELS, PLACES } from "../src/figures/proofs.js";
import { carries, prefix } from "../src/figures/quotes.js";
import { network, step, unquoted } from "../src/figures/nesting.js";

const lib = await L.load(await readFile(new URL("../generated/findchars.wasm", import.meta.url)));
let seed = 7;
const random = n => (seed = seed * 1103515245 + 12345 & 0x7FFFFFFF) % n;
const pick = list => list[random(list.length)];

test("tables, lanes and matches agree with the library", () => {
  const ascii = Array.from({ length: 128 }, (_, i) => String.fromCharCode(i)), others = [..."éñüƩ€£한あ😀🥂"];
  let split = 0, chars = 0;
  for (let round = 0; round < 400; round++) {
    const pool = [...ascii], targets = [];
    for (let k = 1 + random(9); k > 0; k--) {
      const c = random(3) ? "" : pick(others);
      if (c) { if (!targets.includes(c)) targets.push(c); continue; }
      targets.push(Array.from({ length: 1 + random(4) }, () => pool.splice(random(pool.length), 1)[0]).join(""));
    }
    const alphabet = [...targets.join(""), ...others, "x", "\xBF"];
    const data = L.utf8(Array.from({ length: random(90) }, () => pick(alphabet)).join(""));
    const plan = L.direct(targets), { found, error } = lib.scan(targets, plan, data), { chars: gates } = L.needs(targets);
    assert.equal(error, undefined, JSON.stringify(targets));
    assert.equal(L.write(L.parse(L.write(plan))), L.write(plan));
    const own = lib.solve(targets);
    if (own.ok) assert.equal(L.write(plan), own.text); else split++;
    chars += gates.length;
    for (const w of L.WIDTHS) for (let i = 0; i < data.length; i++) {
      assert.equal(L.lane(plan, w, gates, data, i).stored, found.has(i) ? found.get(i) + 1 : 0, `${JSON.stringify(targets)} ${w} ${i}`);
    }
  }
  assert.ok(split > 50 && chars > 200);
});

test("an edited table is wrong exactly where the figure draws a cross", () => {
  let refused = 0;
  for (const p of presets) for (let k = 0; k < 60; k++) {
    // The browser runs the portable backend; find out which width it checks.
    const plan = L.parse(p.tables), w = pick(L.WIDTHS), g = pick(plan[w].flat());
    pick([g.lo, g.hi])[random(16)] ^= 1 << random(8);
    const wrong = Array.from({ length: 256 }, (_, b) => L.look(g, b, w).wrong).some(Boolean);
    const { error } = lib.scan(p.targets, { 16: plan[w], 32: plan[w], 64: plan[w] }, []);
    if (w === 16) { assert.equal(!!error, wrong, error); refused += wrong; }
  }
  assert.ok(refused > 10);
});

test("the prefix network finds what lies inside quotes", () => {
  for (let k = 0; k < 200; k++) {
    const data = Array.from({ length: 48 }, () => random(4) ? 44 : 34), carry = carries(data);
    let inside = 0;
    data.forEach((b, i) => {
      if (b === 34) inside ^= 1;
      const c = i >> 4, row = prefix(data.slice(c * 16, c * 16 + 16).map(x => +(x === 34))).at(-1);
      assert.equal(row[i % 16] ^ carry[c], inside);
    });
  }
});

test("brackets inside strings do not count", () => {
  assert.equal(String.fromCharCode(...unquoted(L.utf8('{"[a":"]"}')).map(b => b || 95)), '{"__":"_"}');
});

test("the sum network computes the stack height, and XOR is its lowest bit", () => {
  for (let k = 0; k < 200; k++) {
    const data = Array.from({ length: 16 }, () => pick([40, 41, 44, 34, 97]));
    let depth = 0;
    const sums = network(data.map(b => step(b, "sum")), "sum").at(-1);
    data.forEach((b, i) => { depth += b === 40 ? 1 : b === 41 ? -1 : 0; assert.equal(sums[i], depth); });
    const quotes = data.map(b => step(b, "xor"));
    assert.deepEqual(network(quotes, "sum").at(-1).map(v => v & 1), network(quotes, "xor").at(-1));
  }
});

test("every figure draws at build time, and every module is on the map", async () => {
  for (const file of await readdir(new URL("../src/figures/", import.meta.url))) {
    const { default: figure } = await import(`../src/figures/${file}`);
    if (!figure) continue;
    const html = figure.view(structuredClone(figure.state), lib);
    assert.ok(html.length > 1000 && !/undefined|NaN|\[object/.test(html), file);
  }
  for (const m of spec.modules) assert.ok(ASIDE.includes(m.name) || PLACES[m.name] && LABELS[m.name], `no place for ${m.name}`);
});
