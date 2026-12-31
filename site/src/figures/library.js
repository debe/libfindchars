// What the figures share: the library as WebAssembly, and the steps of a scan
// spelled out so that they can be drawn. The library checks every table and
// finds every match; test/figures.test.js compares its results with these steps.

export const WIDTHS = [16, 32, 64];
export const hex = (n, w = 2) => n.toString(16).toUpperCase().padStart(w, "0");
export const utf8 = s => [...new TextEncoder().encode(s)];
const isChar = target => [...target][0] > "\x7F";
const unhex = s => (s.match(/../g) ?? []).map(h => parseInt(h, 16));

/** The library. `source` is the content of findchars.wasm. */
export async function load(source) {
  const { instance: { exports: wasm } } = await WebAssembly.instantiate(source);
  const call = (request, data) => {
    const r = new TextEncoder().encode(request), d = data ?? [];
    const at = wasm.alloc(r.length + d.length);
    new Uint8Array(wasm.memory.buffer).set(r, at);
    new Uint8Array(wasm.memory.buffer).set(d, at + r.length);
    const packed = BigInt.asUintN(64, wasm.call(at, r.length, data ? d.length : -1));
    const reply = new TextDecoder().decode(new Uint8Array(
      wasm.memory.buffer, Number(packed >> 32n), Number(packed & 0xFFFFFFFFn)));
    const cut = reply.indexOf("\n");
    return { ok: reply.slice(0, cut) === "ok", text: reply.slice(cut + 1) };
  };
  const request = targets => targets.map(t => isChar(t)
    ? `char ${t.codePointAt(0)}\n`
    : `bytes ${utf8(t).map(b => hex(b)).join("")}\n`).join("");
  return {
    /** Tables from the library itself, which has no z3 here. */
    solve: targets => call(request(targets)),
    /** The library's matches as a map from position to target. */
    scan(targets, plan, data) {
      const r = call(request(targets) + write(plan), data);
      if (!r.ok) return { error: r.text };
      return { found: new Map(r.text ? r.text.split(" ").map(m => m.split(":").map(Number)) : []) };
    },
  };
}

/* Tables: { 16: rounds, 32: rounds, 64: rounds }, a round is a list of groups. */

export function parse(text) {
  const lines = text.trim().split("\n"), rounds = +lines[1].split(" ")[1];
  const plan = Object.fromEntries(WIDTHS.map(w => [w, Array.from({ length: rounds }, () => [])]));
  for (const line of lines.slice(2)) {
    const [, w, r, lo, hi, ...classes] = line.split(" ");
    plan[w][r].push({ lo: unhex(lo), hi: unhex(hi), classes: classes.map(c => {
      const [value, internal, bytes] = c.split(":");
      return { value: +value, internal: +internal, bytes: unhex(bytes) };
    }) });
  }
  return plan;
}

export function write(plan) {
  const text = list => list.map(b => hex(b)).join("").toLowerCase();
  return `findchars-tables 1\nrounds ${plan[16].length}\n` + WIDTHS.flatMap(w =>
    plan[w].flatMap((groups, r) => groups.map(g => `group ${w} ${r} ${text(g.lo)} ${text(g.hi)}` +
      g.classes.map(c => ` ${c.value}:${c.internal}:${text(c.bytes)}`).join("") + "\n"))).join("");
}

/** Which bytes need which value, per round. As `Needs::new` in plan.rs. */
export function needs(targets) {
  const rounds = [[]], chars = [];
  targets.forEach((t, i) => {
    const value = i + 1;
    if (!isChar(t)) {
      rounds[0].push({ value, bytes: [...new Set(utf8(t))].sort((a, b) => a - b) });
      return;
    }
    const values = utf8([...t][0]).map((b, r) => {
      const round = rounds[r] ??= [];
      const known = round.find(c => c.bytes.length === 1 && c.bytes[0] === b);
      if (!known) round.push({ value, bytes: [b] });
      return known?.value ?? value;
    });
    chars.push({ value, values });
  });
  return { rounds, chars };
}

/** Rows of the byte grid that use the same columns stay together. */
export function rectangles(c) {
  const parts = new Map();
  for (let row = 0; row < 16; row++) {
    const bytes = c.bytes.filter(b => b >> 4 === row);
    if (!bytes.length) continue;
    const columns = bytes.map(b => b & 15).join();
    if (!parts.has(columns)) parts.set(columns, { value: c.value, bytes: [] });
    parts.get(columns).bytes.push(...bytes);
  }
  return [...parts.values()];
}

const table = parts => {
  const g = { lo: Array(16).fill(0), hi: Array(16).fill(0), classes: parts.map((p, k) => ({ ...p, internal: 1 << k })) };
  for (const c of g.classes) for (const b of c.bytes) { g.lo[b & 15] |= c.internal; g.hi[b >> 4] |= c.internal; }
  return g;
};

/** Bits of a value at a vector width: the rectangles that fit into one group. */
export const bits = width => Math.log2(width);

function solveRound(width, classes) {
  if (!classes.length) return [];
  const parts = classes.flatMap(rectangles), n = bits(width);
  if (parts.length <= n) return [table(parts)];
  if (classes.length === 1) return parts.flatMap((_, i) => i % n ? [] : [table(parts.slice(i, i + n))]);
  const half = classes.length >> 1;
  return [...solveRound(width, classes.slice(0, half)), ...solveRound(width, classes.slice(half))];
}

/** Tables without z3: direct construction, and halves where that has no room. */
export function direct(targets) {
  const { rounds } = needs(targets);
  return Object.fromEntries(WIDTHS.map(w => [w, rounds.map(classes => solveRound(w, classes))]));
}

/** What one group makes of a byte. */
export function look(g, b, width) {
  const low = g.lo[b & 15], high = g.hi[b >> 4], raw = low & high;
  const mine = g.classes.find(c => c.bytes.includes(b));
  const hit = g.classes.find(c => c.internal === (raw & (width - 1)));
  return { low, high, raw, mine, wrong: mine ? raw !== mine.internal : !!hit, value: hit?.value ?? 0 };
}

/** One lane of a scan: the value of each round, and the stored match. */
export function lane(plan, width, chars, data, i) {
  const values = plan[width].map((groups, r) => {
    const b = data[i + r];
    return b === undefined ? 0 : groups.reduce((v, g) => v | look(g, b, width).value, 0);
  });
  // A lead byte of a character has a value too, but is no match on its own.
  const single = data[i] < 0x80 ? values[0] : 0;
  const char = chars.find(c => c.values.every((v, r) => values[r] === v) && data[i] >= 0x80);
  return { values, stored: char?.value ?? single };
}
