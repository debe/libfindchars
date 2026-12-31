import { direct, hex, look, parse, utf8, write } from "./library.js";
import { button, choice, clip, dye, esc, field, glyph, show } from "./figure.js";
import { draft, move } from "./draw.js";
import presets from "../../generated/presets.js";

const planOf = s => s.tables ? parse(s.tables) : direct(s.targets.filter(Boolean));
const at = s => planOf(s)[s.width][s.round];
const settle = s => {
  s.round = 0; s.group = 0; s.past = [];
  const first = at(s)[0]?.classes[0]?.bytes[0];
  if (first !== undefined) s.byte = first;
};
const solvable = targets => {
  const t = targets.filter(Boolean);
  return t.length > 0 && t.every(x => [...x][0] > "\x7F" || !/[^\x00-\x7F]/.test(x));
};

export default {
  state: { targets: presets[0].targets, text: presets[0].text, tables: presets[0].tables, width: 16, round: 0, group: 0, byte: 0x2C, past: [] },
  share: ["targets", "text", "tables", "width"],
  on: {
    preset(s, i) { const { targets, text, tables } = presets[i]; Object.assign(s, { targets: [...targets], text, tables }); settle(s); },
    target(s, i, v) { s.targets[i] = v; s.tables = ""; if (solvable(s.targets)) settle(s); },
    add(s) {
      const next = [..."-;|#@/=&.+*%"].find(c => !s.targets.join("").includes(c));
      if (next) s.targets.push(next);
      s.tables = ""; settle(s);
    },
    remove(s, i) { s.targets.splice(+i, 1); s.tables = ""; if (s.targets.length) settle(s); },
    width(s, w) { s.width = +w; s.group = 0; },
    pick(s, r, g) { s.round = +r; s.group = +g; s.byte = at(s)[s.group].classes[0].bytes[0]; },
    byte(s, b) { s.byte = +b; },
    move,
    flip(s, t, i, bit) {
      const plan = planOf(s);
      s.past.push(write(plan));
      plan[s.width][s.round][s.group][t][i] ^= 1 << bit;
      s.tables = write(plan);
    },
    undo(s) { s.tables = s.past.pop(); },
    text(s, v) { s.text = clip(v, 96); },
  },
  view(s, lib) {
    const ok = solvable(s.targets), targets = s.targets.filter(Boolean), data = utf8(s.text);
    const plan = ok ? planOf(s) : null, rounds = plan?.[s.width] ?? [], g = rounds[s.round]?.[s.group];
    const r = ok ? lib.scan(targets, plan, data) : { error: "Give every target at least one ASCII character, or one other character." };
    // The library checks the tables for 16 lanes, which it uses here. This is the same check for the others.
    const bad = rounds.flat().flatMap(x => Array.from({ length: 256 }, (_, i) => i).filter(i => look(x, i, s.width).wrong));
    if (!r.error && bad.length) r.error = `Byte 0x${hex(bad[0])} gets a wrong value.`;
    const b = s.byte, l = g && look(g, b, s.width), name = glyph(b) ? `${esc(glyph(b))} ` : "";
    const editable = (t, i) => [7, 6, 5, 4, 3, 2, 1, 0].map(k => button(`flip ${t} ${i} ${k}`, g[t][i] >> k & 1, { on: g[t][i] >> k & 1, title: `Bit ${k} of the ${t === "lo" ? "low" : "high"} table` })).join("");
    const several = rounds.length > 1 || rounds.some(x => x.length > 1);
    const wants = l?.mine && (rounds.length > 1 ? "a byte of a character" : `target ${l.mine.value}`);
    const verdict = !l ? "" : l.wrong
      ? l.mine ? `Wrong: ${l.raw} is not ${l.mine.internal}, the value for ${wants}.` : `Wrong: ${l.raw & s.width - 1} belongs to a target, but this byte is none.`
      : l.mine ? `${l.raw} means ${wants}.`
      : l.raw ? `${l.raw} means nothing, so the third lookup turns it into zero.` : "Zero: no match.";
    const note = r.error ? r.error : s.past.length ? "Changed by you, and still correct for all 256 bytes." : "Solved, and checked for all 256 bytes.";
    return `<div class="two"><div>
        <h4>Targets</h4>
        <div class="row">${presets.map((p, i) => button(`preset ${i}`, p.name, { on: p.targets.join() === s.targets.join() })).join("")}</div>
        <div class="targets">${s.targets.map((t, i) => `<div><i class="${dye(i + 1)}"></i><input data-in="target ${i}" aria-label="Target ${i + 1}" value="${esc(show(t))}" autocomplete="off" autocapitalize="off" spellcheck="false">${button(`remove ${i}`, "×", { title: `Remove target ${i + 1}`, off: s.targets.length < 2 })}</div>`).join("")}</div>
        <div class="row">${button("add", "Add target", { off: s.targets.length > 11 })}${button("undo", "Undo", { off: !s.past.length })}</div>
        <p class="note ${r.error ? "bad" : ""}" role="status">${esc(note)}</p>
        ${l ? `<h4>Byte ${name}0x${hex(b)}</h4>
        <div class="sum"><code>low[${hex(b & 15, 1)}]</code><div class="bits">${editable("lo", b & 15)}</div>
          <code>high[${hex(b >> 4, 1)}]</code><div class="bits">${editable("hi", b >> 4)}</div>
          <code>AND</code><div class="bits">${[7, 6, 5, 4, 3, 2, 1, 0].map(k => `<b class="${l.raw >> k & 1 ? "on" : ""}">${l.raw >> k & 1}</b>`).join("")}</div></div>
        <p class="note">${verdict}</p>` : ""}
      </div><div>
        <div class="row">${choice("Lanes", [[16, "16 lanes"], [32, "32"], [64, "64"]], "width", s.width)}</div>
        ${several ? `<div class="row">${rounds.flatMap((gs, i) => gs.map((_, k) => button(`pick ${i} ${k}`,
          (rounds.length > 1 ? `Byte ${i + 1}` : "") + (gs.length > 1 ? ` Group ${k + 1}` : ""), { on: i === s.round && k === s.group }))).join("")}</div>` : ""}
        ${g ? draft(g, s.width, { byte: b, edit: true }) : ""}
        <p class="legend"><span><i class="k1"></i>target</span><span><i class="k2"></i>leftover, cleared by the third lookup</span><span><i class="k3"></i>wrong</span></p>
      </div></div>
      ${field("text", "Try a text", s.text)}
      <div class="strip">${data.map((x, i) => `<button type="button" data-do="byte ${x}" class="lane ${!r.error && r.found.has(i) ? dye(r.found.get(i) + 1) : ""} ${x === b ? "sel" : ""}" aria-label="Position ${i}, byte ${hex(x)}">${esc(glyph(x)) || "·"}<small>${hex(x)}</small></button>`).join("")}</div>
      <p class="note">${r.error ? "The library checks every table before it searches, and refuses these." : `${r.found.size} ${r.found.size === 1 ? "match" : "matches"} in ${data.length} bytes.`}</p>`;
  },
};
