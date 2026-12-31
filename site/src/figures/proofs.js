import { esc } from "./figure.js";
import spec from "../../generated/spec.json" with { type: "json" };
import sources from "../../generated/sources.js";

/* Column and row of each module. Arrows point down, to what a module rests on. */
export const PLACES = {
  Requirements: [2, 0],
  Csv: [1, 1], Prefix: [4, 1],
  Correct: [2, 2],
  Neon: [0, 3], Avx2: [1, 3], Avx512: [2, 3], Portable: [3, 3], Jvm: [4, 3],
  X86: [1.5, 4], Quotes: [4, 4],
  Main: [4, 5],
  Solve: [3, 6], Derive: [4, 6],
  Bits: [1.5, 7], Needs: [3.5, 7],
  Scan: [2, 8], Config: [4, 8],
  Kernel: [2, 9], Utf8: [4, 9],
  Tables: [2, 10], Spec: [3, 11],
};
const modules = spec.modules.filter(m => m.name !== "Req");
const uses = name => modules.find(m => m.name === name).imports.filter(i => i !== "Req");
const closure = (name, next, seen = new Set()) => {
  for (const n of next(name)) if (!seen.has(n)) { seen.add(n); closure(n, next, seen); }
  return seen;
};
const usedBy = name => modules.filter(m => m.imports.includes(name)).map(m => m.name);
const title = m => m.doc.split("\n")[0].replace(/^#+ /, "").replaceAll("`", "");
const code = s => esc(s).replace(/`([^`]+)`/g, "<code>$1</code>");
const body = m => m.doc.split("\n\n").slice(1).filter(p => !p.startsWith("#")).slice(0, 1).join(" ");
const REPO = "https://github.com/debe/libfindchars/blob/main/";
const W = 162, H = 44, at = name => { const [c, r] = PLACES[name]; return [4 + c * 178, 6 + r * 74]; };

export default {
  state: { at: "Correct" },
  share: ["at"],
  on: { module(s, name) { s.at = name; } },
  view(s, lib) {
    const m = modules.find(x => x.name === s.at) ?? modules[0];
    const below = closure(m.name, uses), above = closure(m.name, usedBy);
    const reqs = spec.requirements.filter(r => r.module === m.name), files = sources[m.name] ?? [];
    const mark = n => n === m.name ? "here" : below.has(n) ? "below" : above.has(n) ? "above" : "";
    const edges = modules.flatMap(x => uses(x.name).map(y => {
      const [a, b] = at(x.name), [c, d] = at(y), lit = (x.name === m.name || below.has(x.name)) ? "below" : (y === m.name || above.has(y)) ? "above" : "";
      return `<path class="${lit}" d="M${a + W / 2} ${b + H}C${a + W / 2} ${b + H + 24} ${c + W / 2} ${d - 24} ${c + W / 2} ${d}"/>`;
    })).join("");
    return `<div class="two map"><div class="bench plain" tabindex="0" role="region" aria-label="Map of the proof, scrollable"><svg class="graph" viewBox="0 0 882 870" role="group" aria-label="Modules of the proof">${edges}${modules.map(x => {
        const [a, b] = at(x.name), n = spec.requirements.filter(r => r.module === x.name && r.kind !== "tested").length;
        return `<g class="${mark(x.name)}" data-do="module ${x.name}" role="button" tabindex="0" aria-label="${x.name}" aria-pressed="${x.name === m.name}"><rect x="${a}" y="${b}" width="${W}" height="${H}" rx="6"/><text x="${a + 12}" y="${b + 28}">${x.name}</text>${Array.from({ length: n }, (_, i) => `<circle cx="${a + W - 13 - i * 13}" cy="${b + 22}" r="4.5"/>`).join("")}</g>`;
      }).join("")}</svg></div>
      <div><h4>${m.name}: ${esc(title(m))}</h4>
        <p>${code(body(m))}</p>
        ${files.length ? `<p class="soft">Models</p><ul>${files.map(f => `<li><a href="${REPO}${f}">${f.split("/").at(-1)}</a></li>`).join("")}</ul>` : ""}
        ${reqs.length ? `<p class="soft">Requirements</p><ul>${reqs.map(r => `<li><a href="${lib.base ?? "/"}proofs/requirements/#${r.id.toLowerCase()}">${r.id}</a> ${r.kind}</li>`).join("")}</ul>` : ""}
        <p class="note">${m.declarations} declarations. Rests on ${below.size} ${below.size === 1 ? "module" : "modules"}; ${above.size} rest on it.</p>
      </div></div>
      <p class="legend"><span><i class="k6"></i>a dot is a proved requirement or a definition</span></p>`;
  },
};
