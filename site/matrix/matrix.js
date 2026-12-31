// The figure. Tables, checks and matches come from the library (wasm.js); this
// file only draws them and lets the reader change table bits.
{
const $ = id => document.getElementById(id);
const DYES = [["#d0382b","#fff"],["#f2bd1d","#151c3a"],["#128a86","#fff"],["#8a3fa0","#fff"],
  ["#f07f24","#151c3a"],["#3468e0","#fff"],["#ee6f9f","#151c3a"],["#5b9a2e","#fff"]];
const hex = (n, w = 2) => n.toString(16).toUpperCase().padStart(w, "0");
const esc = s => s.replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
const NAMES = {9: "⇥", 10: "↵", 13: "␍", 32: "␣"};
const glyph = b => NAMES[b] ?? (b > 32 && b < 127 ? String.fromCharCode(b) : "");
const show = s => s.replace(/\\/g, "\\\\").replace(/\n/g, "\\n").replace(/\r/g, "\\r").replace(/\t/g, "\\t");
const read = s => s.replace(/\\(.)/g, (_, c) => ({n: "\n", r: "\r", t: "\t"})[c] ?? c);

/* The library. */
const wasm = new WebAssembly.Instance(new WebAssembly.Module(
  Uint8Array.from(atob(WASM), c => c.charCodeAt(0)))).exports;
function call(request, data) {
  const r = new TextEncoder().encode(request), d = data ?? new Uint8Array();
  const at = wasm.alloc(r.length + d.length);
  new Uint8Array(wasm.memory.buffer).set(r, at);
  new Uint8Array(wasm.memory.buffer).set(d, at + r.length);
  const packed = BigInt.asUintN(64, wasm.call(at, r.length, data ? d.length : -1));
  const reply = new TextDecoder().decode(new Uint8Array(
    wasm.memory.buffer, Number(packed >> 32n), Number(packed & 0xFFFFFFFFn)));
  const cut = reply.indexOf("\n");
  return {ok: reply.slice(0, cut) === "ok", text: reply.slice(cut + 1)};
}
const request = targets => targets.map(t => {
  const c = [...t][0] ?? "";
  return c > "\x7F" ? `char ${c.codePointAt(0)}\n`
    : `bytes ${[...new TextEncoder().encode(t)].map(b => hex(b)).join("")}\n`;
}).join("");

/* Saved tables, 16 lanes: one group per round is all that these examples need. */
const unhex = s => s.match(/../g).map(h => parseInt(h, 16));
const parse = text => text.split("\n").filter(l => l.startsWith("group 16 ")).map(l => {
  const [, , round, lo, hi, ...classes] = l.split(" ");
  return {round: +round, lo: unhex(lo), hi: unhex(hi), classes: classes.map(c => {
    const [value, internal, bytes] = c.split(":");
    return {value: +value, internal: +internal, bytes: unhex(bytes)};
  })};
});
const write = groups => `findchars-tables 1\nrounds ${1 + Math.max(...groups.map(g => g.round))}\n` +
  [16, 32, 64].flatMap(w => groups.map(g => `group ${w} ${g.round} ` +
    [g.lo, g.hi].map(t => t.map(b => hex(b)).join("")).join(" ") + g.classes.map(c =>
      ` ${c.value}:${c.internal}:${c.bytes.map(b => hex(b)).join("")}`).join(""))).join("\n").toLowerCase() + "\n";

/* What a group makes of a byte. */
function look(g, b) {
  const raw = g.lo[b & 15] & g.hi[b >> 4];
  const mine = g.classes.find(c => c.bytes.includes(b));
  const hit = g.classes.find(c => c.internal === (raw & 15));
  const wrong = mine ? raw !== mine.internal : !!hit;
  return {raw, mine, wrong, value: hit?.value ?? 0};
}

let s = {targets: [], text: "", tables: "", error: "", round: 0, byte: 0x2C, past: []};
const groups = () => parse(s.tables);
/* A round's values are target numbers in round 0, and only stand-ins for bytes of
   characters elsewhere. Colour by the first target that has the byte there. */
function dye(g, c) {
  const i = s.targets.findIndex(t => new TextEncoder().encode(t).length && ([...t][0] > "\x7F"
    ? new TextEncoder().encode([...t][0])[g.round] === c.bytes[0]
    : g.round === 0 && new TextEncoder().encode(t).includes(c.bytes[0])));
  return DYES[Math.max(i, 0) % 8];
}

function solve() {
  const r = call(request(s.targets));
  s.tables = r.ok ? r.text : ""; s.error = r.ok ? "" : r.text; s.past = []; s.round = 0;
}
function load(p) {
  s = {...s, targets: [...p.targets], text: p.text, tables: p.tables, error: "", round: 0, past: [],
    byte: new TextEncoder().encode(p.targets[0])[0]};
}

function flip(table, index, bit) {
  s.past.push(s.tables);
  const all = groups();
  all[s.round][table][index] ^= 1 << bit;
  s.tables = write(all);
  draw();
}

const X = 20, KNOT = 13;
function draft(g) {
  const used = g ? [...g.lo, ...g.hi].reduce((a, b) => a | b, 0) : 0;
  const n = Math.max(4, 32 - Math.clz32(used)), edge = n * KNOT + 18, size = edge + 16 * X + 2;
  const at = i => edge + i * X, lo = s.byte & 15, hi = s.byte >> 4;
  let o = `<rect x="${at(lo)}" y="0" width="${X}" height="${at(hi)}" fill="var(--cloth)"/>
    <rect x="0" y="${at(hi)}" width="${at(lo)}" height="${X}" fill="var(--cloth)"/>`;
  for (let i = 0; i < 16; i++) {
    const m = at(i) + X / 2;
    o += `<text x="${m}" y="${edge - 5}" text-anchor="middle" font-size="11" fill="var(--soft)">${hex(i, 1)}</text>
      <text x="${edge - 9}" y="${m + 4}" text-anchor="middle" font-size="11" fill="var(--soft)">${hex(i, 1)}</text>`;
    for (let b = 0; g && b < n; b++) {
      const far = edge - 18 - b * KNOT - KNOT / 2;
      for (const [t, x, y] of [["lo", m, far], ["hi", far, m]]) {
        const on = g[t][i] >> b & 1;
        o += `<g data-knot="${t},${i},${b}" style="cursor:pointer"><rect x="${x - 7}" y="${y - 7}" width="14" height="14" fill="#0000"/>
          <circle cx="${x}" cy="${y}" r="${on ? 5 : 1.6}" fill="${on ? "var(--ink)" : "var(--line)"}"/></g>`;
      }
    }
  }
  for (let b = 0; b < 256; b++) {
    const x = at(b & 15) + 1, y = at(b >> 4) + 1, mid = X / 2 - 1;
    const r = g && look(g, b), [fill, on] = r?.mine ? dye(g, r.mine) : ["var(--cloth)", "var(--soft)"];
    o += `<g data-byte="${b}" style="cursor:pointer"><rect x="${x}" y="${y}" width="18" height="18" rx="2.5" fill="${fill}"/>`;
    if (r?.wrong) o += `<rect x="${x + 1}" y="${y + 1}" width="16" height="16" rx="2" fill="var(--bg)" stroke="var(--bad)" stroke-width="2"/>
      <path d="M${x + 5} ${y + 5}l8 8m0-8l-8 8" stroke="var(--bad)" stroke-width="2.5"/>`;
    else if (glyph(b)) o += `<text x="${x + mid}" y="${y + 13}" text-anchor="middle" font-size="11" font-weight="${r?.mine ? 700 : 500}" fill="${on}">${esc(glyph(b))}</text>`;
    if (r && r.raw && !r.mine && !r.wrong)
      o += `<path d="M${x + 16} ${y - .2}l2 2-2 2-2-2z" fill="var(--soft)"/>`;
    o += "</g>";
  }
  o += `<rect x="${at(lo)}" y="${at(hi)}" width="${X}" height="${X}" rx="3" fill="none" stroke="var(--ink)" stroke-width="2.5"/>`;
  $("draft").setAttribute("viewBox", `0 0 ${size} ${size}`);
  $("draft").innerHTML = o;
}

function trace(g) {
  const b = s.byte, name = glyph(b) ? `${glyph(b)}  ` : "";
  $("traceTitle").textContent = `Byte ${name}0x${hex(b)}`;
  if (!g) { $("trace").innerHTML = ""; $("verdict").textContent = ""; return; }
  const r = look(g, b), eight = [7, 6, 5, 4, 3, 2, 1, 0];
  const edit = (t, i) => eight.map(k => `<button id="${t}-${k}" data-knot="${t},${i},${k}" aria-pressed="${!!(g[t][i] >> k & 1)}" aria-label="bit ${k}">${g[t][i] >> k & 1}</button>`).join("");
  $("trace").innerHTML = `<code>low[${hex(b & 15, 1)}]</code><div class="bits">${edit("lo", b & 15)}</div>
    <code>high[${hex(b >> 4, 1)}]</code><div class="bits">${edit("hi", b >> 4)}</div>
    <code>AND</code><div class="bits">${eight.map(k => `<b class="${r.raw >> k & 1 ? "on" : ""}">${r.raw >> k & 1}</b>`).join("")}</div>`;
  const wants = r.mine && (g.round ? "a needed byte" : `target ${r.mine.value}`);
  $("verdict").textContent = r.wrong
    ? (r.mine ? `Wrong: ${r.raw} is not ${r.mine.internal}, the value for ${wants}.` : `Wrong: ${r.raw & 15} belongs to a target, but this byte is none.`)
    : r.mine ? `${r.raw} means ${wants}.`
    : r.raw ? `${r.raw} means nothing, so the third lookup turns it into zero.` : "Zero: no match.";
}

function strip() {
  const bytes = new TextEncoder().encode(read(s.text)), r = s.error ? null : call(request(s.targets) + s.tables, bytes);
  const found = new Map(r?.ok && r.text ? r.text.split(" ").map(m => m.split(":").map(Number)) : []);
  $("strip").innerHTML = [...bytes].slice(0, 96).map((b, i) => {
    const d = found.has(i) && DYES[found.get(i) % 8];
    return `<button data-byte="${b}" class="${b === s.byte ? "sel" : ""}" ${d ? `style="background:${d[0]};color:${d[1]}"` : ""} aria-label="position ${i}, byte ${hex(b)}">${esc(glyph(b)) || "·"}<small>${hex(b)}</small></button>`;
  }).join("");
  const n = found.size;
  $("said").textContent = !r ? "No tables, no search." : r.ok
    ? `${n} ${n === 1 ? "match" : "matches"} in ${bytes.length} bytes${bytes.length > 96 ? "; the first 96 are shown" : ""}.`
    : "The library checks every table before it searches, and refuses these.";
  return r;
}

function draw() {
  const gs = s.error ? [] : groups(), g = gs[s.round];
  draft(g); trace(g);
  const r = strip();
  $("note").className = s.error || !r.ok ? "bad" : "";
  $("note").textContent = s.error.startsWith("FC009")
    ? "One bit per target no longer fits: 16 lanes leave four bits. z3 finds denser tables, as in the JSON example, but it cannot run in a browser."
    : s.error ? s.error : !r.ok ? r.text
    : s.past.length ? "Changed by you, and still correct for all 256 bytes."
    : "Solved, and checked for all 256 bytes.";
  $("undo").disabled = !s.past.length;
  $("rounds").innerHTML = gs.length < 2 ? "" : gs.map((g, i) =>
    `<button id="round-${i}" data-round="${i}" aria-pressed="${i === s.round}">Byte ${g.round + 1} of a character</button>`).join("");
}
function form() {
  $("text").value = s.text;
  $("targets").innerHTML = s.targets.map((t, i) => `<div class="t"><i style="background:${DYES[i % 8][0]}"></i>
    <input id="target-${i}" data-target="${i}" aria-label="Target ${i + 1}" value="${esc(show(t))}" autocomplete="off" spellcheck="false">
    <button data-remove="${i}" aria-label="Remove target ${i + 1}">×</button></div>`).join("");
  $("add").disabled = s.targets.length > 7;
}

$("presets").innerHTML = PRESETS.map((p, i) => `<button id="preset-${i}" data-preset="${i}">${p.name}</button>`).join("");
addEventListener("click", e => {
  const el = e.target.closest("[data-knot],[data-byte],[data-round],[data-remove],[data-preset]");
  if (!el) return;
  const d = el.dataset, id = el.id;
  if (d.knot) { const [t, i, b] = d.knot.split(","); flip(t, +i, +b); }
  else if (d.byte) { s.byte = +d.byte; draw(); }
  else if (d.round) {
    s.round = +d.round;
    s.byte = groups()[s.round].classes[0].bytes[0]; draw();
  } else if (d.preset) { const p = PRESETS[d.preset]; load({...p, text: show(p.text)}); form(); draw(); }
  else { s.targets.splice(+d.remove, 1); solve(); form(); draw(); }
  if (id) $(id)?.focus({preventScroll: true});
});
$("add").onclick = () => { s.targets.push(["-", ";", "|", "#", "@", "/", "=", "&"].find(c => !s.targets.join("").includes(c)) ?? "x"); solve(); form(); draw(); $(`target-${s.targets.length - 1}`).select(); };
$("undo").onclick = () => { s.tables = s.past.pop(); draw(); };
$("reset").onclick = () => {
  const p = PRESETS.find(p => p.targets.join("\0") === s.targets.join("\0"));
  if (p) Object.assign(s, {tables: p.tables, error: "", past: []}); else solve();
  draw();
};
$("targets").oninput = e => { s.targets[e.target.dataset.target] = read(e.target.value); solve(); draw(); };
$("text").oninput = e => { s.text = e.target.value; strip(); };
$("draft").onkeydown = e => {
  const step = {ArrowLeft: -1, ArrowRight: 1, ArrowUp: -16, ArrowDown: 16}[e.key];
  if (step) { e.preventDefault(); s.byte = (s.byte + step) & 255; draw(); }
};

const start = saved => {
  if (saved?.targets) s = saved; else load({...PRESETS[0], text: show(PRESETS[0].text)});
  form(); draw();
};
self.claude?.hot?.snapshot(() => s);
if (self.claude?.hot?.ready) self.claude.hot.ready(start); else start();
}
