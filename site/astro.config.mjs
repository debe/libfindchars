import { defineConfig } from "astro/config";
import starlight from "@astrojs/starlight";

export default defineConfig({
  site: "https://debe.github.io",
  base: "/libfindchars",
  trailingSlash: "always",
  integrations: [starlight({
    title: "libfindchars",
    description: "Finds bytes, ranges and UTF-8 characters in large inputs with SIMD instructions. For Java and Rust.",
    social: [{ icon: "github", label: "GitHub", href: "https://github.com/debe/libfindchars" }],
    editLink: { baseUrl: "https://github.com/debe/libfindchars/edit/main/site/" },
    customCss: [
      "@fontsource/familjen-grotesk/400.css", "@fontsource/familjen-grotesk/500.css", "@fontsource/familjen-grotesk/700.css",
      "@fontsource/jetbrains-mono/500.css", "@fontsource/jetbrains-mono/700.css",
      "./src/styles/site.css", "./src/styles/figures.css",
    ],
    sidebar: [
      { label: "Start", items: ["start", "migration"] },
      { label: "Guides", items: ["guides/targets", "guides/unicode", "guides/quotes-and-filters", "guides/automata", "guides/csv", "guides/without-z3"] },
      { label: "How it works", items: ["how-it-works", "how-it-works/tables", "how-it-works/groups", "how-it-works/characters", "how-it-works/quotes", "how-it-works/nesting"] },
      { label: "Proofs", items: ["proofs", "proofs/requirements"] },
      { label: "Reference", items: ["reference/errors", "reference/speed", "reference/coding-models",
        { label: "Rust API", link: "/api/rust/findchars/", attrs: { rel: "external" } },
        { label: "Java API", link: "/api/java/", attrs: { rel: "external" } }] },
    ],
  })],
});
