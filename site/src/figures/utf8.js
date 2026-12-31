import { direct, hex, lane, look, needs, utf8 } from "./library.js";
import { button, clip, dye, esc, field, glyph } from "./figure.js";
import { lanes } from "./draw.js";

const W = 16;
const targetsOf = s => [...new Set([...s.find].filter(c => c > "\x7F"))].slice(0, 4);
const length = s => Math.max(...targetsOf(s).map(c => utf8(c).length), 2);
const chunks = s => Math.max(1, Math.ceil(utf8(s.text).length / W));

export default {
  state: { find: "éñ€", text: "José, Señor 5€ für ü", chunk: 0, step: 3, at: 15 },
  share: ["find", "text"],
  pace: 1500,
  on: {
    find(s, v) { if ([...v].some(c => c > "\x7F")) { s.find = v; s.step = Math.min(s.step, length(s)); } },
    text(s, v) { s.text = clip(v, 96); s.chunk = 0; },
    at(s, i) { s.at = +i; },
    begin(s) { s.step = 0; },
    tick(s) { if (s.step >= length(s)) return false; s.step++; },
    next(s) { s.step = s.step >= length(s) ? 0 : s.step + 1; },
    chunk(s) { s.chunk = (s.chunk + 1) % chunks(s); },
  },
  view(s, lib) {
    const targets = targetsOf(s), { chars } = needs(targets), plan = direct(targets), rounds = plan[W];
    const data = utf8(s.text), from = s.chunk * W, all = Array.from({ length: W }, (_, i) => i);
    const { found } = lib.scan(targets, plan, data);
    // The character a byte belongs to, to print it above its bytes.
    const starts = []; let p = 0;
    for (const c of s.text) { starts[p] = c; p += utf8(c).length; }
    const open = (i, upto) => chars.filter(c => c.values.slice(0, upto).every((v, r) => {
      const b = data[from + i + r];
      return b !== undefined && rounds[r].reduce((x, g) => x | look(g, b, W).value, 0) === v;
    }));
    const row = r => {
      const live = s.step > r;
      return lanes(`Byte ${r + 1}`, all.map(i => {
        const b = data[from + i + r], fits = (live && b !== undefined ? open(i, r + 1) : []).filter(c => c.values.length > r);
        const ahead = i + r >= W;
        return `<button type="button" data-do="at ${i}" class="lane ${fits.length ? dye(fits[0].value) : ""} ${fits.length > 1 ? "both" : ""} ${ahead ? "ahead" : ""} ${i === s.at ? "sel" : ""}" ${fits.length > 1 ? `style="--other:var(--d${(fits[1].value - 1) % 12})"` : ""} aria-label="Lane ${i}, byte ${b === undefined ? "none" : hex(b)}"><small>${b === undefined ? "" : hex(b)}</small></button>`;
      }), s.step === r + 1 ? "now" : live ? "" : "later");
    };
    const done = s.step >= rounds.length, i = s.at, hit = lane(plan, W, chars, data, from + i).stored;
    const names = list => list.map(c => targets[c.value - 1]).join(" or ");
    const story = rounds.map((_, r) => open(i, r + 1)).slice(0, s.step);
    const closed = story.findIndex(x => !x.length);
    const say = !s.step ? "Press play. Each round looks at the byte one place further."
      : closed === 0 ? `Lane ${i}: ${data[from + i] === undefined ? "the text has ended" : `${hex(data[from + i])} starts no target`}.`
      : closed > 0 ? `Lane ${i}: could be ${names(story[closed - 1])} after ${closed} ${closed === 1 ? "byte" : "bytes"}, but byte ${closed + 1} does not fit.`
      : done && hit ? `Lane ${i}: all bytes fit. ${targets[hit - 1]} starts at position ${from + i}.${i + utf8(targets[hit - 1]).length > W ? " Its last bytes belong to the next chunk; the scan reads up to three bytes ahead." : ""}`
      : `Lane ${i}: still ${names(story.at(-1))}.`;
    return `<div class="controls">${field("find", "Characters (not ASCII, up to four)", s.find)}${field("text", "In this text", s.text)}</div>
      <div class="bench" style="--lanes:${W}" tabindex="0" role="region" aria-label="Lanes, scrollable">
        ${lanes("Text", all.map(i => `<span class="lane sign">${esc(starts[from + i] === undefined ? "" : glyph(data[from + i]) || starts[from + i])}</span>`))}
        ${rounds.map((_, r) => row(r)).join("")}
        ${lanes("Match", all.map(i => { const v = done ? (found.has(from + i) ? found.get(from + i) + 1 : 0) : 0; return `<span class="lane sign ${v ? dye(v) : ""}">${v ? esc(targets[v - 1]) : ""}</span>`; }), done ? "now" : "later")}
      </div>
      <div class="scrub">${button("play", s.playing ? "Pause" : "Play")}${button("next", "Next round")}${chunks(s) > 1 ? button("chunk", "Next 16 bytes") : ""}<span class="soft">Bytes ${from} to ${Math.min(from + W, data.length) - 1} of ${data.length}</span></div>
      <p class="say" role="status">${esc(say)}</p>
      <p class="legend"><span><i class="k4"></i>read ahead from the next chunk</span><span><i class="k5"></i>two characters still possible</span></p>`;
  },
};
