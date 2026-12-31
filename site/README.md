# Website

[debe.github.io/libfindchars](https://debe.github.io/libfindchars/), built with Astro Starlight.
Every push to `main` publishes it.

```bash
npm ci
npm run generate            # needs Rust with wasm32-unknown-unknown, z3 and Lean
npm run dev                 # http://localhost:4321/libfindchars/
npm run build && node scripts/links.mjs
npm test                    # do the figures draw what the library does?
node scripts/snippets.mjs   # do the examples compile? Needs the compiled Java classes
```

| Path | Content |
|---|---|
| `src/content/docs/` | The pages |
| `src/figures/` | The interactive figures. `figure.js` explains how one is written |
| `src/markdown.js` | The pages as plain Markdown, `llms.txt` and `llms-full.txt` |
| `wasm/` | The Rust library for the browser |
| `generated/` | Not in git: WebAssembly, tables from z3, the specification from Lean |

Figures never compute a match themselves without a test that compares them with the library.
A new page must also be listed in `astro.config.mjs` and `src/markdown.js`.
