---
name: release
description: Release libfindchars to crates.io (Rust) and Maven Central (Java) under one version. Use when cutting a release or asking how versioning and tagging work in this repo.
---

# Releasing libfindchars

Publishing cannot be undone. Ask before every step that publishes, tags or pushes.

```bash
scripts/release.sh --dry-run 1.0.0-rc.1   # tests and packages both languages, changes nothing
scripts/release.sh 1.0.0-rc.1             # publishes, tags v1.0.0-rc.1, creates the GitHub release
```

| | |
|---|---|
| Version | Semver, the same for both languages. `X.Y.Z-rc.N` for candidates |
| Crates | `findchars`, `findchars-csv` |
| Maven, group `org.knownhosts` | `libfindchars`, `libfindchars-csv`, and their parent |

Needed for a real release: `cargo login`, a server `central` in `~/.m2/settings.xml`
(Central Portal token), a GPG key in the agent, `gh auth login`, z3 and JDK 25.

## Before

1. CI is green on `main`, including macOS.
2. On an x86 machine with AVX-512: `cargo test` and `./mvnw verify`.
3. `CHANGELOG.md` has a section `[X.Y.Z]` with a date.
4. For a final version: a candidate was used from empty Cargo and Maven projects.

## After

Change how to install it, wherever that is written:
`README.md`, `site/src/content/docs/start.mdx`, `guides/csv.mdx` and `src/pages/llms.txt.js`,
`plugins/findchars/skills/findchars/SKILL.md`.

If crates.io succeeded and Maven failed, fix it and run only the Maven command from the script.
