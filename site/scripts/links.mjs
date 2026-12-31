// Fails on a link within the built site that leads nowhere. /api/ is added on deployment.
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
const BASE = "/libfindchars/", files = readdirSync("dist", { recursive: true }).filter(f => /\.(html|md|txt)$/.test(f));
let count = 0, bad = 0;
// The page for unknown addresses is served as 404.html.
const own = p => p.endsWith("/404/");
const target = path => { const f = "dist/" + path; return existsSync(f) && statSync(f).isDirectory() ? f.replace(/\/?$/, "/index.html") : f; };
for (const file of files) {
  const text = readFileSync(`dist/${file}`, "utf8"), page = new URL(file.replace(/index\.(html|md)$/, ""), "https://debe.github.io" + BASE);
  const links = file.endsWith(".html") ? [...text.matchAll(/ (?:href|src)="([^"]*)"/g)] : [...text.matchAll(/\]\(([^)\s]+)\)/g)];
  for (const [, link] of links) {
    const url = new URL(link.replaceAll("&amp;", "&"), page);
    if (url.host !== "debe.github.io" || !url.pathname.startsWith(BASE) || url.pathname.startsWith(BASE + "api/")) continue;
    if (own(url.pathname)) continue;
    count++;
    const f = target(decodeURIComponent(url.pathname.slice(BASE.length))), id = decodeURIComponent(url.hash.slice(1));
    const ok = existsSync(f) && (!id || !f.endsWith(".html") || readFileSync(f, "utf8").includes(`id="${id}"`));
    if (!ok) { bad++; console.error(`${file}: ${link}`); }
  }
}
console.log(`${count} links, ${bad} broken`);
process.exit(bad ? 1 : 0);
