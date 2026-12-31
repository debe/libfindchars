import { direct, hex, parse, rectangles, needs, utf8 } from "./library.js";
import { button, dye, esc, glyph } from "./figure.js";
import { draft, move } from "./draw.js";
import presets from "../../generated/presets.js";
import script from "../../generated/smt.js";

const json = presets.find(p => p.name === "JSON"), W = 16;
const z3 = parse(json.tables)[W][0][0], split = direct(json.targets)[W][0];
const lines = script.split("\n");

export default {
  state: { byte: 0x2C, side: "z3", group: 0 },
  share: ["byte"],
  on: {
    byte(s, b) { s.byte = +b; },
    move,
    side(s, v) { s.side = v; if (v === "direct") s.group = 0; },
    group(s, k) { s.side = "direct"; s.group = +k; },
  },
  view(s) {
    const b = s.byte, at = `(bvand lo${b & 15} hi${b >> 4}`;
    const about = lines.filter(l => l.includes(`${at})`) || l.includes(`${at} `));
    const mine = json.targets.findIndex(t => utf8(t).includes(b)) + 1;
    const g = s.side === "z3" ? z3 : split[s.group];
    const parts = needs(json.targets).rounds[0].flatMap(rectangles).length;
    return `<div class="row">${button("side z3", "z3: one group", { on: s.side === "z3" })}${split.map((_, k) =>
        button(`group ${k}`, `Direct: group ${k + 1}`, { on: s.side === "direct" && s.group === k })).join("")}</div>
      <div class="two"><div>
        <p class="say"><b>${s.side === "z3" ? "z3 shares bits." : "One bit per target."}</b> ${s.side === "z3"
          ? "A target may use any combination of bits, as long as no other byte arrives at the same one. All six JSON targets fit into one group."
          : `Simple, and found without a search. ${parts} targets need ${parts} bits, but 16 lanes leave four, so this takes ${split.length} groups.`}</p>
        <table class="values"><thead><tr><th>Target</th><th>Value</th><th>Bits</th></tr></thead><tbody>${g.classes.map(c =>
          `<tr><td><i class="${dye(c.value)}"></i><code>${esc(c.bytes.map(glyph).join(" "))}</code></td><td>${c.internal}</td><td><code>${c.internal.toString(2).padStart(4, "0")}</code></td></tr>`).join("")}</tbody></table>
        <h4>What z3 is told about ${esc(glyph(b))} 0x${hex(b)}</h4>
        <pre class="smt" tabindex="0">${about.map(l => esc(l)).join("\n")}</pre>
        <p class="note">${mine ? `This byte must yield v${mine - 1}, the value of target ${mine}.` : "This byte must not yield any target's value in its lower four bits."} The whole script has ${lines.length.toLocaleString("en")} lines, for all 256 bytes.</p>
      </div><div>${draft(g, W, { byte: b })}</div></div>`;
  },
};
