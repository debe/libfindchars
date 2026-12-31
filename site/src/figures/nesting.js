import { utf8 } from "./library.js";
import { button, choice, clip, dye, esc, field, glyph } from "./figure.js";

const W = 16, SHIFTS = [1, 2, 4, 8], X = 44, LEFT = 104, ROW = 58, BLOCK = 24;
const MODES = {
  json: ["JSON", "{\"a\":[1,{\"b\":2}],\"[c\":3,\"d\":[[4],5]}"],
  toml: ["TOML", "a = [1, [2, 3]]\nb = {c = \"]\", d = [4]}\n"],
  calls: ["Brackets", "f(a,(b,[c,d]),e),g(h,(i)),j"],
  xor: ["Quotes only", "7,\"Ada, Countess of L, UK\",1815,x"],
};
/** The bytes, with those inside quotes blanked: the first network's work. */
export function unquoted(data) {
  let inside = 0;
  return data.map(b => { if (b === 34) inside ^= 1; return inside && b !== 34 ? 0 : b; });
}
/** What a byte adds: +1 pushes, -1 pops. A quote only switches between two states. */
export const step = (b, mode) => mode === "xor" ? +(b === 34)
  : "([{".includes(String.fromCharCode(b)) ? 1 : ")]}".includes(String.fromCharCode(b)) ? -1 : 0;
/** The rows of the network: after shifts by 1, 2, 4 and 8, a lane has combined all before it. */
export const network = (first, mode) => SHIFTS.reduce((rows, n) => {
  const last = rows.at(-1);
  return [...rows, last.map((v, i) => { const u = i >= n ? last[i - n] : 0; return mode === "xor" ? v ^ u : v + u; })];
}, [first]);

export default {
  state: { mode: "json", text: MODES.json[1], chunk: 0, step: 5, at: 9 },
  share: ["mode", "text"],
  pace: 1200,
  on: {
    mode(s, m) { Object.assign(s, { mode: m, text: MODES[m][1], chunk: 0 }); },
    text(s, v) { s.text = clip([...v].filter(c => c <= "\x7F").join(""), 64); s.chunk = 0; },
    chunk(s, k) { s.chunk = +k; },
    at(s, i) { s.at = +i; },
    begin(s) { s.step = 0; },
    tick(s) { if (s.step >= 5) return false; s.step++; },
    next(s) { s.step = (s.step + 1) % 6; },
  },
  view(s) {
    const xor = s.mode === "xor", data = utf8(s.text), from = s.chunk * W;
    const signs = xor ? data : unquoted(data), all = Array.from({ length: W }, (_, i) => i);
    const text = all.map(i => data[from + i] ?? 0), here = all.map(i => signs[from + i] ?? 0);
    const before = signs.slice(0, from).reduce((d, b) => xor ? d ^ step(b, "xor") : d + step(b, "sum"), 0);
    const rows = network(here.map(b => step(b, s.mode)), s.mode);
    const depth = rows.at(-1).map(v => xor ? v ^ before : v + before), live = s.step >= 5;
    // A closing bracket is the last sign of its level, so it is drawn on it.
    const level = depth.map((d, i) => Math.max(0, d + (step(here[i], s.mode) < 0 ? 1 : 0)));
    const tall = Math.min(8, Math.max(2, ...level)), signed = v => v > 0 && !xor ? `+${v}` : v < 0 ? `−${-v}` : v;
    const x = i => LEFT + i * X + X / 2, y = r => 74 + r * ROW, ground = y(5) + 22 + tall * BLOCK, height = ground + 46;
    const node = (v, i, r, on) => `<g class="num ${on && v ? v > 0 ? dye(v) : "minus" : ""} ${on ? "" : "later"}"><rect x="${x(i) - 17}" y="${y(r) - 13}" width="34" height="26" rx="5"/><text x="${x(i)}" y="${y(r) + 5}">${on ? signed(v) : ""}</text></g>`;
    let o = text.map((b, i) => `<g data-do="at ${i}"><rect class="key ${i === s.at ? "sel" : ""} ${b && !here[i] ? "in" : ""}" x="${x(i) - 19}" y="8" width="38" height="38" rx="4"/><text class="big ${step(here[i], s.mode) ? "strong" : ""}" x="${x(i)}" y="33">${esc(glyph(b))}</text></g>`).join("");
    [xor ? "Switch" : "Push, pop", "Shift 1", "Shift 2", "Shift 4", "Shift 8", "+ carry"].forEach((label, r) => {
      const on = s.step >= r, row = r === 5 ? depth : rows[r];
      o += `<text class="label" x="0" y="${y(r) + 5}">${label}</text>`;
      if (r) row.forEach((_, i) => {
        const wire = (a, n) => `<line class="wire ${on && rows[r - 1][a] ? "on" : ""}" x1="${x(a)}" x2="${x(i)}" y1="${y(r - 1) + 13}" y2="${y(r) - 13}"/>`;
        o += wire(i);
        if (r < 5 && i >= SHIFTS[r - 1]) o += wire(i - SHIFTS[r - 1]);
      });
      row.forEach((v, i) => { o += node(v, i, r, on); });
    });
    o += `<text class="label" x="0" y="${ground - 8}">${xor ? "State" : "Stack"}</text>`;
    level.forEach((d, i) => {
      for (let k = 0; k < Math.min(d, 8); k++) o += `<rect class="block ${dye(k + 1)} ${live ? "" : "later"}" x="${x(i) - X / 2 + .5}" y="${ground - (k + 1) * BLOCK}" width="${X - 1}" height="${BLOCK - 2}"/>`;
      const cut = xor ? d && here[i] !== 34 : !here[i], part = !xor && live && d && ",:=".includes(String.fromCharCode(here[i])) ? dye(d) : "";
      o += `<g class="sign ${part}"><rect x="${x(i) - 15}" y="${ground + 8}" width="30" height="30" rx="4"/><text class="big ${live && cut ? "cut" : ""}" x="${x(i)}" y="${ground + 29}">${esc(glyph(text[i]))}</text></g>`;
    });
    o += `<line class="ground" x1="${LEFT}" x2="${LEFT + W * X}" y1="${ground}" y2="${ground}"/>`;
    const b = text[s.at], quoted = b && !here[s.at], d = step(here[s.at], s.mode), now = depth[s.at], count = Math.max(1, Math.ceil(data.length / W));
    const story = !b ? "The text has ended." : xor
      ? `The automaton reads ${glyph(b) || "a byte"} and ${d ? `switches ${now ? "to inside" : "to outside"}` : `stays ${now ? "inside" : "outside"}`}. It never uses its stack.`
      : quoted ? `${glyph(b) || "This byte"} is inside a string, so it does not count.`
      : `The automaton reads ${glyph(b) || "a byte"} and ${d > 0 ? "pushes" : d < 0 ? "pops" : "leaves the stack alone"}. ${now < 0 ? "More brackets were closed than opened." : `The stack is ${now} high.`}`;
    return `<div class="controls">${choice("Example", Object.entries(MODES).map(([m, [name]]) => [m, name]), "mode", s.mode)}${field("text", "Text", s.text)}
        ${choice("Chunk", Array.from({ length: count }, (_, k) => [k, `Chunk ${k + 1}`]), "chunk", s.chunk)}</div>
      <div class="bench plain" tabindex="0" role="region" aria-label="The network and the stack, scrollable"><svg class="net" viewBox="0 0 ${LEFT + W * X + 4} ${height}" role="img" aria-label="Four steps compute the height of the stack in every lane at once">${o}</svg></div>
      <div class="carry"><span class="${before ? "on" : ""}">Carry in: ${before}</span><span class="${depth[W - 1] ? "on" : ""}">Carry out: ${from + W > data.length ? "none, end of input" : depth[W - 1]}</span></div>
      <div class="scrub">${button("play", s.playing ? "Pause" : "Play")}${button("next", "Next step")}</div>
      <p class="say" role="status"><b>Lane ${s.at}.</b> ${esc(story)}</p>`;
  },
};
