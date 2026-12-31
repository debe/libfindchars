import { direct, hex, lane, look, needs, utf8 } from "./library.js";
import { button, choice, clip, dye, esc, field, glyph } from "./figure.js";
import { lanes, threads } from "./draw.js";

const STEPS = [
  ["Load", w => `One instruction loads ${w} bytes.`],
  ["Split", () => "Each byte becomes two numbers from 0 to F: its high half and its low half."],
  ["Low table", w => `The low half selects an entry of the first table, in all ${w} lanes at once. Every thread is a target that is still possible.`],
  ["High table", () => "The high half selects an entry of the second table."],
  ["AND", () => "Only threads present in both entries remain. They name the target."],
  ["Clean", () => "A third lookup turns the thread into the target's number, and anything else into zero."],
  ["Positions", () => "The lanes that are not zero become positions, and the next bytes follow."],
];
/** Up to four ASCII characters, each its own target. */
const targetsOf = s => [...new Set([...s.find].filter(c => c <= "\x7F"))].slice(0, 4);
const chunks = s => Math.max(1, Math.ceil(utf8(s.text).length / s.width));
const forward = s => {
  if (s.step < STEPS.length - 1) s.step++;
  else if (s.chunk < chunks(s) - 1) { s.chunk++; s.step = 0; }
  else return false;
};

export default {
  state: { find: ",\"\n;", text: "id,name;city\n7,\"Ada, Countess\";London\n8,Grace;New York\n", width: 16, step: 4, chunk: 0 },
  share: ["find", "text", "width"],
  pace: 1300,
  on: {
    find(s, v) { s.find = v; },
    text(s, v) { s.text = clip(v, 256); s.chunk = 0; },
    width(s, v) { s.width = +v; s.chunk = 0; },
    step(s, v) { s.step = +v; },
    begin(s) { if (s.step === STEPS.length - 1 && s.chunk === chunks(s) - 1) s.chunk = 0; s.step = 0; },
    tick: forward,
    next(s) { if (forward(s) === false) { s.step = 0; s.chunk = 0; } },
    back(s) { if (s.step) s.step--; else if (s.chunk) { s.chunk--; s.step = STEPS.length - 1; } },
  },
  view(s, lib) {
    const targets = targetsOf(s), data = utf8(s.text), w = s.width;
    const { chars } = needs(targets), plan = direct(targets), g = plan[w][0][0];
    const from = s.chunk * w, all = Array.from({ length: w }, (_, i) => i);
    const cell = (i, inner, value = 0, extra = "") => {
      const past = from + i >= data.length;
      return `<span class="lane ${value ? dye(value) : ""} ${past ? "past" : ""} ${extra}">${past ? "" : inner}</span>`;
    };
    const seen = all.map(i => {
      const b = data[from + i];
      return b === undefined || !g ? null : { b, ...look(g, b, w), value: lane(plan, w, chars, data, from + i).stored };
    });
    const row = (label, at, inner, value) => lanes(label, all.map(i => {
      const l = seen[i];
      return cell(i, l && s.step >= at ? inner(l) : "", l && s.step >= at ? value?.(l) : 0);
    }), s.step === at ? "now" : s.step < at ? "later" : "");
    const final = s.step >= 5;
    const found = lib.scan(targets, plan, data);
    const upto = [...(found.found ?? [])].filter(([p]) => p < from + (s.step === 6 ? w : 0));
    return `<div class="controls">${field("find", "Find (up to four)", s.find)}${field("text", "In this text", s.text)}
        ${choice("Lanes", [[16, "16 lanes"], [32, "32"], [64, "64"]], "width", w)}</div>
      <div class="bench" style="--lanes:${w}" tabindex="0" role="region" aria-label="Lanes, scrollable">
        ${lanes("Bytes", all.map(i => cell(i, esc(glyph(data[from + i])) || "·", final ? seen[i]?.value : 0, "sign")), s.step === 0 ? "now" : "")}
        ${row("High, low", 1, l => `<small>${hex(l.b >> 4, 1)}</small><small>${hex(l.b & 15, 1)}</small>`)}
        ${row("Low table", 2, l => threads(l.low, g, 4))}
        ${row("High table", 3, l => threads(l.high, g, 4))}
        ${row("AND", 4, l => threads(l.raw, g, 4))}
        ${row("Target", 5, l => l.value || "0", l => l.value)}
      </div>
      <div class="scrub">
        ${button("play", s.playing ? "Pause" : "Play")}${button("back", "‹", { title: "Step back" })}
        <input type="range" data-in="step" min="0" max="6" value="${s.step}" aria-label="Step of the scan" aria-valuetext="${STEPS[s.step][0]}">
        ${button("next", "›", { title: "Next step" })}
        <span class="soft">Bytes ${from} to ${Math.min(from + w, data.length) - 1} of ${data.length}</span>
      </div>
      <p class="say" role="status"><b>${STEPS[s.step][0]}.</b> ${STEPS[s.step][1](w)}</p>
      <p class="found" aria-label="Matches so far">${upto.map(([p, t]) => `<span class="${dye(t + 1)}">${esc(glyph(data[p]))} ${p}</span>`).join("") || "<em>Positions appear here.</em>"}</p>`;
  },
};
