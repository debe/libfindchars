// The pages as plain Markdown, for coding models: /llms.txt, /llms-full.txt and
// index.md next to every page.
import { getCollection } from "astro:content";
import { readFile } from "node:fs/promises";

export const SITE = "https://debe.github.io/libfindchars/";
const ORDER = ["start", "guides/targets", "guides/unicode", "guides/quotes-and-filters", "guides/automata", "guides/csv", "guides/without-z3",
  "reference/errors", "migration", "how-it-works", "how-it-works/tables", "how-it-works/groups", "how-it-works/characters",
  "how-it-works/quotes", "how-it-works/nesting", "proofs", "proofs/requirements", "reference/speed", "reference/coding-models"];

export const slug = page => page.id === "index" ? "" : page.id.replace(/\/index$/, "");

export async function pages() {
  const all = (await getCollection("docs")).filter(p => p.id !== "404" && slug(p) !== "");
  const place = p => ORDER.indexOf(slug(p));
  const missing = all.filter(p => place(p) < 0);
  if (missing.length) throw new Error(`src/markdown.js does not list ${missing.map(p => p.id)}`);
  return all.sort((a, b) => place(a) - place(b));
}

async function requirements() {
  const spec = JSON.parse(await readFile("generated/spec.json", "utf8"));
  return spec.requirements.map(r => `- **${r.id}** (${r.kind}): ${r.text.replace(/\s+/g, " ")}`).join("\n");
}

/** A page without its components. */
export async function markdown(page) {
  const url = new URL(`${slug(page)}/`, SITE);
  let text = page.body
    .replace(/^import .* from ".*";\n/gm, (line, at, all) => (all.slice(0, at).match(/^```/gm)?.length ?? 0) % 2 ? line : "")
    .replace(/<Requirements \/>/, await requirements())
    .replace(/<Figure name="(.*?)" title="(.*?)" text="(.*?)" \/>/g, (_, name, title, about) => `*Interactive figure "${title}" at ${url}#figure-${name}: ${about}*`)
    .replace(/<TabItem label="(.*?)">/g, "**$1**").replace(/<\/?(Tabs|TabItem)[^>]*>\n?/g, "")
    .replace(/<h2 id=".*?">(.*?)<\/h2>/g, "## $1")
    .replace(/\]\((\.[^)]*|\/libfindchars[^)]*)\)/g, (_, to) => `](${new URL(to, url)})`);
  return `# ${page.data.title}\n\n${page.data.description}\n\n${text.replace(/\n{3,}/g, "\n\n").trim()}\n`;
}
export const reply = text => new Response(text, { headers: { "Content-Type": "text/plain; charset=utf-8" } });
