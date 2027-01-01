import { esc } from "./figure.js";
import spec from "../../generated/spec.json" with { type: "json" };
import sources from "../../generated/sources.js";

/* Column and row of each module. Arrows point down, to what a module rests on. */
export const PLACES = {
  Csv: [2.5, 0], Correct: [2.5, 1], "Vpa.PrefixScan": [4, 1],
  "Rust.Neon": [0, 2], "Rust.Avx2": [1, 2], "Rust.Avx512": [2, 2], "Rust.Portable": [3, 2], "Java.Loop": [4, 2], "Vpa.Quotes": [5, 2],
  "Rust.X86": [1.5, 3], "Vpa.Pushdown": [3.5, 3], "Rust.Loop": [1.5, 4],
  Engine: [4.5, 4], Solve: [4, 5], Derive: [5, 5],
  Pack: [2, 5], Bits: [2, 6], Needs: [4.5, 6],
  Plan: [3, 7], Config: [5, 7],
  "Vpa.Automaton": [2.5, 8], Tables: [3.5, 8], Utf8: [5, 8],
  Spec: [3.5, 9],
};
/** What a module is about, in the words of the project. */
export const LABELS = {
  Csv: "CSV parser", Correct: "Main theorem", "Vpa.PrefixScan": "VPA: xor, sum",
  "Rust.Neon": "NEON", "Rust.Avx2": "AVX2", "Rust.Avx512": "AVX-512", "Rust.Portable": "Portable", "Java.Loop": "Scan loop", "Vpa.Quotes": "VPA: quotes",
  "Vpa.Pushdown": "VPA: any rules",
  "Rust.X86": "x86, shared", "Rust.Loop": "Scan loop",
  Engine: "Engine", Solve: "Solver", Derive: "Rounds", Pack: "Writing matches", Bits: "Registers", Needs: "Classes",
  Plan: "Plan", Config: "Valid targets", "Vpa.Automaton": "VPA: automaton", Tables: "Tables", Utf8: "UTF-8", Spec: "Naive search",
};
/** Modules that are not part of the proof. */
export const ASIDE = ["Req", "Tested"];
const path = name => `lean/Findchars/${name.replaceAll(".", "/")}.lean`;
const modules = spec.modules.filter(m => !ASIDE.includes(m.name));
const uses = name => modules.find(m => m.name === name).imports.filter(i => !ASIDE.includes(i));
const closure = (name, next, seen = new Set()) => {
  for (const n of next(name)) if (!seen.has(n)) { seen.add(n); closure(n, next, seen); }
  return seen;
};
const usedBy = name => modules.filter(m => m.imports.includes(name)).map(m => m.name);
const title = m => m.doc.split("\n")[0].replace(/^#+ /, "").replaceAll("`", "");
const code = s => esc(s).replace(/`([^`]+)`/g, "<code>$1</code>");
const body = m => m.doc.split("\n\n").slice(1).filter(p => !p.startsWith("#")).slice(0, 1).join(" ");
const REPO = "https://github.com/debe/libfindchars/blob/main/";
const W = 140, H = 44, at = name => { const [c, r] = PLACES[name] ?? name; return [6 + c * 148 + (c > 3.9 ? 10 : 0), 6 + r * 74 + (r > 1 ? 14 : 0) + (r > 4 ? 6 : 0)]; };

export default {
  state: { at: "Correct" },
  share: ["at"],
  on: { module(s, name) { s.at = name; } },
  view(s, lib) {
    const m = modules.find(x => x.name === s.at) ?? modules.find(x => x.name === "Correct");
    const below = closure(m.name, uses), above = closure(m.name, usedBy);
    const reqs = spec.requirements.filter(r => r.module === m.name), files = sources[m.name] ?? [];
    const mark = n => n === m.name ? "here" : below.has(n) ? "below" : above.has(n) ? "above" : "";
    const edges = modules.flatMap(x => uses(x.name).map(y => {
      const [a, b] = at(x.name), [c, d] = at(y), lit = (x.name === m.name || below.has(x.name)) ? "below" : (y === m.name || above.has(y)) ? "above" : "";
      return `<path class="${lit}" d="M${a + W / 2} ${b + H}C${a + W / 2} ${b + H + 24} ${c + W / 2} ${d - 24} ${c + W / 2} ${d}"/>`;
    })).join("");
    const frame = (text, from, to) => {
      const [a, b] = at(from), [c, d] = at(to);
      return `<rect class="frame" x="${a - 4}" y="${b - 22}" width="${c - a + W + 8}" height="${d - b + H + 28}" rx="8"/><text class="lang" x="${a + 6}" y="${b - 6}">${text}</text>`;
    };
    return `<div class="two map"><div class="bench plain" tabindex="0" role="region" aria-label="Map of the proof, scrollable"><svg class="graph" viewBox="0 0 902 742" role="group" aria-label="Modules of the proof">${edges}${frame("Rust", [0, 2], [3, 4])}${frame("Java", [4, 2], [4, 2])}${modules.map(x => {
        const [a, b] = at(x.name), n = spec.requirements.filter(r => r.module === x.name && r.kind !== "tested").length;
        return `<g class="${mark(x.name)}" data-do="module ${x.name}" role="button" tabindex="0" aria-label="${LABELS[x.name]}" aria-pressed="${x.name === m.name}"><rect x="${a}" y="${b}" width="${W}" height="${H}" rx="6"/><text x="${a + 12}" y="${b + 28}">${LABELS[x.name]}</text>${Array.from({ length: n }, (_, i) => `<circle cx="${a + W - 10 - i * 10}" cy="${b + 9}" r="3.5"/>`).join("")}</g>`;
      }).join("")}</svg></div>
      <div><h4>${LABELS[m.name]}</h4>
        <p><b>${esc(title(m))}.</b> <a href="${REPO}${path(m.name)}">${path(m.name).slice(15)}</a></p>
        <p>${code(body(m))}</p>
        ${files.length ? `<p class="soft">Models</p><ul>${files.map(f => `<li><a href="${REPO}${f}">${f.split("/").at(-1)}</a></li>`).join("")}</ul>` : ""}
        ${reqs.length ? `<p class="soft">Requirements</p><ul>${reqs.map(r => `<li><a href="${lib.base ?? "/"}proofs/requirements/#${r.id.toLowerCase()}">${r.id}</a> ${r.kind}</li>`).join("")}</ul>` : ""}
        <p class="note">${m.declarations} declarations. Rests on ${below.size} ${below.size === 1 ? "module" : "modules"}; ${above.size} rest on it.</p>
      </div></div>
      <p class="legend"><span><i class="k6"></i>a dot is a proved requirement or a definition</span></p>`;
  },
};
