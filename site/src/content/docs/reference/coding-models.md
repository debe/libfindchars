---
title: Coding models
description: How to give Claude, Codex and other coding models what they need to use libfindchars.
---

Most models know nothing about 1.0, and some remember the 0.x API. Give them one of these:

| Address | Content |
|---|---|
| [`/llms.txt`](/libfindchars/llms.txt) | Rules and an index, about a page |
| [`/llms-full.txt`](/libfindchars/llms-full.txt) | All guides and the reference in one file |
| Any page with `index.md` appended | That page as Markdown |

For example, in `CLAUDE.md` or `AGENTS.md`:

```text
Before using libfindchars, read https://debe.github.io/libfindchars/llms.txt
```

For Claude Code, there is a plugin with the rules as a skill:

```text
/plugin install findchars --marketplace debe/libfindchars
```

Other agents can copy its file, [`SKILL.md`](https://github.com/debe/libfindchars/blob/main/plugins/findchars/skills/findchars/SKILL.md).

The documentation inside the packages is complete as well, so a model without network access can read it in `~/.cargo/registry` or in the sources jar.

## What helps them

- **Every build error states its remedy**, with a stable code. A model that runs the code can usually repair it from the message alone.
- **Mistakes are errors, not surprises.** Overlapping targets, unknown names and stale tables fail when the engine is built.
- **Both languages use the same words**, so an example in one helps with the other.

## Ask for these in a review

1. Is the engine built once, outside of the loop?
2. Are positions used as byte offsets, not as indices into a `String`?
3. Does the configuration need z3 on the smallest CPU it runs on? If so, are the [tables saved](../../guides/without-z3/)?
4. If quotes matter, can they be escaped with a backslash? Then `suppress_quoted` is not enough; use an [automaton](../../guides/automata/).
