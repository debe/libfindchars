import { bits, direct, hex, look, needs, rectangles, utf8 } from "./library.js";
import { button, choice, clip, dye, esc, field, glyph } from "./figure.js";
import { lanes } from "./draw.js";

const POOL = ",\";:={}[]<>|";
const targetsOf = s => [...new Set([...s.find].filter(c => c <= "\x7F"))].slice(0, POOL.length);

/* The grid of 256 bytes as a tilted plane; `lift` is its height in the stack. */
const A = 15, B = 7.5, LEFT = 262, GAP = 74;
const point = (col, row, y) => [LEFT + (col - row) * A, y + (col + row) * B];
const tile = (col, row, y, inset = .07) => [[inset, inset], [1 - inset, inset], [1 - inset, 1 - inset], [inset, 1 - inset]]
  .map(([a, b]) => point(col + a, row + b, y).map(v => v.toFixed(1)).join()).join(" ");
const plane = y => [[0, 0], [16, 0], [16, 16], [0, 16]].map(([c, r]) => point(c, r, y).join()).join(" ");

export default {
  state: { find: ",\";:={}[]", text: "a[i] = {x: 1, y: \"b;c\"};", width: 16, byte: 0x3A },
  share: ["find", "text", "width"],
  on: {
    find(s, v) { if ([...v].some(c => c <= "\x7F")) s.find = v; },
    text(s, v) { s.text = clip(v, 32); },
    width(s, w) { s.width = +w; },
    add(s) { s.find = targetsOf(s).join("") + ([...POOL].find(c => !s.find.includes(c)) ?? ""); },
    drop(s) { s.find = targetsOf(s).slice(0, -1).join(""); },
    byte(s, b) { s.byte = +b; },
  },
  view(s, lib) {
    const targets = targetsOf(s), w = s.width, plan = direct(targets), groups = plan[w][0], n = bits(w);
    const data = utf8(s.text), { found } = lib.scan(targets, plan, data);
    const shown = data.slice(0, 32), valueOf = b => targets.findIndex(t => utf8(t).includes(b)) + 1;
    const total = needs(targets).rounds[0].flatMap(rectangles).length;
    const bottom = 20 + groups.length * GAP + 20, height = bottom + 16 * 2 * B + 24;
    const layer = (y, colour, text, cls) => `<g class="plane ${cls}"><polygon points="${plane(y)}"/>${
      Array.from({ length: 256 }, (_, b) => colour(b) ? `<polygon class="cell ${dye(colour(b))}" data-do="byte ${b}" points="${tile(b & 15, b >> 4, y)}"/>` : "").join("")}
      <text x="${LEFT + 16 * A + 10}" y="${y + 16 * B + 5}">${text}</text></g>`;
    const beams = groups.map((g, k) => g.classes.flatMap(c => c.bytes).map(b => {
      const [x, y] = point((b & 15) + .5, (b >> 4) + .5, 20 + k * GAP), [, end] = point((b & 15) + .5, (b >> 4) + .5, bottom);
      return `<line class="beam ${dye(valueOf(b))}" x1="${x}" x2="${x}" y1="${y}" y2="${end}"/>`;
    }).join(""));
    const row = (label, value, note) => lanes(label, shown.map(b => `<span class="lane ${value(b) ? dye(value(b)) : ""}">${value(b) || ""}</span>`), note);
    return `<div class="controls">${field("find", "Targets, one per character", s.find)}
        ${choice("Lanes", [[16, "16 lanes"], [32, "32"], [64, "64"]], "width", w)}
        <div class="row">${button("add", "Add target", { off: targets.length >= POOL.length })}${button("drop", "Remove one", { off: targets.length < 2 })}</div></div>
      <div class="meters">${groups.map((g, k) => `<div><b>Group ${k + 1}</b><span class="meter">${Array.from({ length: n }, (_, i) =>
        `<i class="${g.classes[i] ? dye(g.classes[i].value) : ""}">${g.classes[i] ? esc(g.classes[i].bytes.map(glyph).join("")) : ""}</i>`).join("")}</span></div>`).join("")}</div>
      <p class="say" role="status">${groups.length === 1
        ? `<b>One group is enough.</b> ${w} lanes leave ${n} threads per group, and ${total} ${total === 1 ? "is" : "are"} used.`
        : `<b>${groups.length} groups.</b> ${total} targets need more than the ${n} threads that ${w} lanes leave. Each further group costs three more lookups per vector.`}</p>
      <svg class="stack" viewBox="0 0 ${LEFT + 16 * A + 95} ${height}" role="img" aria-label="${groups.length} layers, one per group, that merge into one result">
        ${groups.map((g, k) => layer(20 + k * GAP, b => g.classes.find(c => c.bytes.includes(b))?.value, `Group ${k + 1}`, "") + beams[k]).join("")}
        ${layer(bottom, valueOf, "Result", "sum")}</svg>
      ${field("text", "Try a text", s.text)}
      <div class="bench" style="--lanes:${shown.length}" tabindex="0" role="region" aria-label="Lanes, scrollable">
        ${lanes("Bytes", shown.map((b, i) => `<span class="lane sign ${found.has(i) ? dye(found.get(i) + 1) : ""}">${esc(glyph(b)) || "·"}</span>`))}
        ${groups.map((g, k) => row(`Group ${k + 1}`, b => look(g, b, w).value)).join("")}
        ${row("OR", b => groups.reduce((v, g) => v | look(g, b, w).value, 0), "now")}</div>`;
  },
};
