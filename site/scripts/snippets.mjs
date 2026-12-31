// Compiles every Rust and Java example of the site and the README against the
// library. A block that is not a program on its own has `nocheck` after its language.
// Needs the compiled Java classes: ./mvnw compile -pl libfindchars,libfindchars-csv
import { execFileSync } from "node:child_process";
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";

const docs = readdirSync("src/content/docs", { recursive: true }).filter(f => /\.mdx?$/.test(f)).map(f => `src/content/docs/${f}`);
const blocks = language => [...docs, "../README.md", "src/pages/llms.txt.js", "../plugins/findchars/skills/findchars/SKILL.md"].flatMap(file =>
  [...readFileSync(file, "utf8").replaceAll("\\`", "`").matchAll(new RegExp("^```" + language + "\\n([\\s\\S]*?)^```", "gm"))]
    .map(m => ({ file, code: m[1] })));

const rust = blocks("rust");
mkdirSync("wasm/tests", { recursive: true });
writeFileSync("wasm/tests/snippets.rs", "#![allow(unused)]\n" + rust.map(({ file, code }, i) =>
  `// ${file}\nfn s${i}(data: &[u8]) -> Result<(), Box<dyn std::error::Error>> {\n${code}\nOk(())\n}\n`).join("\n"));
execFileSync("cargo", ["check", "--tests", "--quiet", "--manifest-path", "wasm/Cargo.toml"], { stdio: "inherit" });

const java = blocks("java"), out = "generated/java";
mkdirSync(out, { recursive: true });
const files = java.map(({ file, code }, i) => {
  const imports = [...code.matchAll(/^import .*;$/gm)].map(m => m[0]).join("\n");
  const parameter = /\bdata =/.test(code) ? "" : "byte[] data";
  writeFileSync(`${out}/S${i}.java`, `// ${file}\n${imports}\nclass S${i} { static void run(${parameter}) throws Exception {\n${code.replace(/^import .*;$/gm, "")}\n} }\n`);
  return `${out}/S${i}.java`;
});
const classes = ["libfindchars", "libfindchars-csv"].map(m => `../java/${m}/target/classes`).join(":");
execFileSync("javac", ["--add-modules", "jdk.incubator.vector", "-Xlint:none", "-nowarn", "-cp", classes, "-d", `${out}/classes`, ...files], { stdio: "inherit" });
console.log(`${rust.length} Rust and ${java.length} Java examples compile`);
