import { utf8 } from "./library.js";
import { button, clip, esc, field, glyph } from "./figure.js";

const W = 16, SHIFTS = [1, 2, 4, 8], QUOTE = 34;
const X = 44, LEFT = 104, ROW = 62;

/** The bits after each step of the parallel prefix. */
export const prefix = first => SHIFTS.reduce((rows, n) =>
  [...rows, rows.at(-1).map((v, i) => v ^ (i >= n ? rows.at(-1)[i - n] : 0))], [first]);

const bytesOf = s => utf8(s.text).map((b, i) => s.flips.includes(i) ? (b === QUOTE ? 95 : QUOTE) : b).slice(0, 64);
/** The state before each chunk: 1 inside quotes. */
export function carries(data) {
  const out = [0];
  for (let i = 0; i < data.length; i++) if ((i + 1) % W === 0) out.push(data.slice(0, i + 1).filter(b => b === QUOTE).length & 1);
  return out;
}

export default {
  state: { text: "7,\"Ada, Countess of L, UK\",1815,\"a \"\"b\"\", c\",x", flips: [], chunk: 0, step: 5, at: 8 },
  share: ["text", "flips"],
  pace: 1100,
  on: {
    text(s, v) { s.text = clip([...v].filter(c => c <= "\x7F").join(""), 64); s.flips = []; s.chunk = 0; },
    quote(s, i) { i = +i; s.flips = s.flips.includes(i) ? s.flips.filter(x => x !== i) : [...s.flips, i]; s.at = i % W; },
    chunk(s, k) { s.chunk = +k; },
    begin(s) { s.step = 0; },
    tick(s) { if (s.step >= 5) return false; s.step++; },
    next(s) { s.step = (s.step + 1) % 6; },
  },
  view(s) {
    const data = bytesOf(s), from = s.chunk * W, here = data.slice(from, from + W), carry = carries(data);
    while (here.length < W) here.push(0);
    const rows = prefix(here.map(b => +(b === QUOTE))), inside = rows.at(-1).map(v => v ^ carry[s.chunk]);
    const x = i => LEFT + i * X + X / 2, y = r => 74 + r * ROW, height = y(5) + 24;
    const labels = ["Quotes", "Shift 1", "Shift 2", "Shift 4", "Shift 8"];
    let o = here.map((b, i) => `<g data-do="quote ${from + i}"><rect class="key" x="${x(i) - 19}" y="8" width="38" height="38" rx="4"/><text class="big ${b === QUOTE ? "strong" : ""}" x="${x(i)}" y="33">${esc(glyph(b))}</text></g>`).join("");
    rows.forEach((row, r) => {
      const live = s.step >= r;
      o += `<text class="label" x="0" y="${y(r) + 5}">${labels[r]}</text>`;
      if (r) row.forEach((_, i) => {
        const n = SHIFTS[r - 1];
        o += `<line class="wire ${live && rows[r - 1][i] ? "on" : ""}" x1="${x(i)}" x2="${x(i)}" y1="${y(r - 1) + 9}" y2="${y(r) - 9}"/>`;
        if (i >= n) o += `<line class="wire ${live && rows[r - 1][i - n] ? "on" : ""}" x1="${x(i - n)}" x2="${x(i)}" y1="${y(r - 1) + 9}" y2="${y(r) - 9}"/>`;
      });
      row.forEach((v, i) => { o += `<circle class="node ${live ? v ? "on" : "" : "later"}" cx="${x(i)}" cy="${y(r)}" r="9"/>`; });
    });
    const live = s.step >= 5, bottom = y(5);
    o += `<text class="label" x="0" y="${bottom + 5}">Inside</text>`;
    inside.forEach((v, i) => {
      const cut = live && v && here[i] !== QUOTE;
      o += `<line class="wire ${live && rows[4][i] ? "on" : ""}" x1="${x(i)}" x2="${x(i)}" y1="${y(4) + 9}" y2="${bottom - 19}"/>
        <rect class="key ${live && v ? "in" : ""}" x="${x(i) - 19}" y="${bottom - 19}" width="38" height="38" rx="4"/>
        <text class="big ${cut ? "cut" : here[i] === 44 ? "strong" : ""}" x="${x(i)}" y="${bottom + 6}">${esc(glyph(here[i]))}</text>`;
    });
    const count = Math.ceil(data.length / W);
    return `<div class="controls">${field("text", "CSV text", s.text)}<div class="choice" role="group" aria-label="Chunk">${Array.from({ length: count }, (_, k) => button(`chunk ${k}`, `Chunk ${k + 1}`, { on: k === s.chunk })).join("")}</div></div>
      <div class="bench plain" tabindex="0" role="region" aria-label="The network, scrollable"><svg class="net" viewBox="0 0 ${LEFT + W * X + 4} ${height}" role="img" aria-label="Four steps combine every lane with all lanes before it">${o}</svg></div>
      <div class="carry"><span class="${carry[s.chunk] ? "on" : ""}">Carry in: ${carry[s.chunk]}</span><span class="${carry[s.chunk + 1] ? "on" : ""}">Carry out: ${from + W > data.length ? "none, end of input" : carry[s.chunk + 1]}</span></div>
      <div class="scrub">${button("play", s.playing ? "Pause" : "Play")}${button("next", "Next step")}</div>
      <p class="say" role="status">${[
        "<b>Mark the quotes.</b> Click a character above to turn it into a quote or back.",
        "<b>Shift by one.</b> Every lane is XORed with its neighbour, so it covers two lanes.",
        "<b>Shift by two.</b> It now covers four.", "<b>Shift by four.</b> It covers eight.",
        "<b>Shift by eight.</b> Every lane now knows whether an odd number of quotes lies at or before it.",
        carry[s.chunk] ? "<b>Add the carry.</b> The chunk before ended inside quotes, so every lane flips. Matches inside are dropped."
          : "<b>Add the carry.</b> The chunk before ended outside quotes, so nothing changes. Matches inside are dropped."][s.step]}</p>
      <div class="whole">${data.map((b, i) => {
        const v = (data.slice(0, i + 1).filter(q => q === QUOTE).length & 1) && b !== QUOTE;
        return `<span class="${v ? "in" : ""} ${i % W === 0 && i ? "edge" : ""}">${esc(glyph(b))}</span>`; }).join("")}</div>`;
  },
};
