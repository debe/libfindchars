// Drawings that several figures use.
import { hex, look } from "./library.js";
import { dye, esc, glyph } from "./figure.js";

/** The target a class of round `r` is coloured by. */
export const colour = c => dye(c.value);

/** The bits of a table entry as threads, coloured by the target they stand for. */
export function threads(value, group, n) {
  return `<span class="threads">${Array.from({ length: n }, (_, b) => {
    const owner = group?.classes.find(c => c.internal === 1 << b);
    return `<i class="${value >> b & 1 ? `on ${owner ? colour(owner) : "plain"}` : ""}"></i>`;
  }).join("")}</span>`;
}

const X = 20, KNOT = 13;
/** Both tables of a group around the grid of all 256 bytes. */
export function draft(g, width, { byte = -1, edit = false, label } = {}) {
  const used = [...g.lo, ...g.hi].reduce((a, b) => a | b, 0);
  const n = Math.max(4, 32 - Math.clz32(used)), edge = n * KNOT + 18, size = edge + 16 * X + 2;
  const at = i => edge + i * X;
  let o = "";
  // A thread has a colour of its own only if each target has one bit.
  const single = g.classes.every(c => !(c.internal & c.internal - 1));
  if (byte >= 0) o += `<rect class="cloth" x="${at(byte & 15)}" y="0" width="${X}" height="${at(byte >> 4)}"/>
    <rect class="cloth" x="0" y="${at(byte >> 4)}" width="${at(byte & 15)}" height="${X}"/>`;
  for (let i = 0; i < 16; i++) {
    const m = at(i) + X / 2;
    o += `<text class="soft" x="${m}" y="${edge - 5}">${hex(i, 1)}</text><text class="soft" x="${edge - 9}" y="${m + 4}">${hex(i, 1)}</text>`;
    for (let b = 0; b < n; b++) {
      const far = edge - 18 - b * KNOT - KNOT / 2;
      const owner = single && g.classes.find(c => c.internal === 1 << b);
      for (const [t, x, y] of [["lo", m, far], ["hi", far, m]]) {
        const on = g[t][i] >> b & 1;
        o += `<g${edit ? ` data-do="flip ${t} ${i} ${b}"` : ""}><rect class="hit" x="${x - 7}" y="${y - 7}" width="14" height="14"/>
          <circle class="knot ${on ? `on ${owner ? colour(owner) : ""}` : ""}" cx="${x}" cy="${y}" r="${on ? 5 : 1.6}"/></g>`;
      }
    }
  }
  for (let b = 0; b < 256; b++) {
    const x = at(b & 15) + 1, y = at(b >> 4) + 1, r = look(g, b, width);
    o += `<g data-do="byte ${b}"><rect class="cell ${r.mine ? colour(r.mine) : ""}" x="${x}" y="${y}" width="18" height="18" rx="2.5"/>`;
    if (r.wrong) o += `<g class="wrong"><rect x="${x + 1}" y="${y + 1}" width="16" height="16" rx="2"/><path d="M${x + 5} ${y + 5}l8 8m0-8l-8 8"/></g>`;
    else if (glyph(b)) o += `<text class="${r.mine ? `on ${colour(r.mine)}` : "soft"}" x="${x + 9}" y="${y + 13}">${esc(glyph(b))}</text>`;
    if (r.raw && !r.mine && !r.wrong) o += `<path class="rest" d="M${x + 16} ${y - .2}l2 2-2 2-2-2z"/>`;
    o += "</g>";
  }
  if (byte >= 0) o += `<rect class="cursor" x="${at(byte & 15)}" y="${at(byte >> 4)}" width="${X}" height="${X}" rx="3"/>`;
  return `<svg class="draft${edit ? " edit" : ""}" viewBox="0 0 ${size} ${size}" tabindex="0" role="application" data-keys="move" aria-label="${esc(label ?? "All 256 bytes as a grid of 16 by 16. Arrow keys move the selected byte.")}">${o}</svg>`;
}

/** Moves the selected byte in a grid. */
export const move = (s, dx, dy) => { s.byte = (s.byte & 240) + (dy << 4) + ((s.byte + dx) & 15) & 255; };

/** A row of lanes with a label at its left. */
export const lanes = (label, cells, note = "") =>
  `<div class="lanerow${note ? ` ${note}` : ""}"><b>${label}</b><div class="cells">${cells.join("")}</div></div>`;
