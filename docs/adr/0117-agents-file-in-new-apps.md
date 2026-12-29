# 0117 — A new app has an `AGENTS.md` that sends coding agents to the guides on disk

**Status:** accepted · 2026-12-28 · M6, epic #560

A coding agent has not learned Cumulus: the repository is private until the
guides launch. A new app did not mention the guides, so an agent had the app's
README and code to go on, and its habits from Vapor, Fluent and Rails. The owner
asked how an agent can learn to build with Cumulus, and chose this first step
and a trial of it on 2026-12-28.

## What an app developer gets

`cumulus new blog` writes two more files:

- `AGENTS.md`: a table from task to guide, the rules an agent is likely to
  break, and the commands that check its work.
- `CLAUDE.md`: one line, `@AGENTS.md`. Claude Code reads `AGENTS.md` by itself
  only from version 2.1.277, and not in every session.

The table points into the Cumulus that the app builds with,
`.build/checkouts/cumulus/guides/source/`, or the checkout given to `--path`.

**Rails analogue:** none. Rails declined to generate one (rails/rails#57286),
because models already know Rails. **Divergence:** they do not know Cumulus.
Phoenix generates an `AGENTS.md`, and Next.js one that points to documentation
inside its package.

## Decisions

1. **Point to the guides; do not copy them.** SwiftPM already downloads the
   whole repository, so the guides are on disk, need no network, and are the
   ones for the app's version. Their code is compiled by the gate (ADR 0098).
2. **The file stays short.** An agent loads it in every session. A rule is there
   because an agent would otherwise go wrong, not to describe the framework.
3. **The gate checks the table.** `bin/guides check` fails when a guide is not in
   it, or when it names a guide that does not exist. The test is in `guides/`,
   because no framework test may read that directory (ADR 0098).
4. **It explains the hidden lines.** A guide's Markdown has lines that start with
   `# `, which the site hides. An agent reads the Markdown, so the file says what
   they are.
5. **It says to ignore this repository's own `CLAUDE.md`,** which is in the same
   checkout and is about changing Cumulus.
6. **The files belong to the app** once written, like the rest of the template.
   Nothing updates them later, and an app made before this has none.

## The trial (2026-12-28)

Four agents each built the same small app from the same request: books with
rules, a filtered list, sign-in for writing, comments, an email from a job, a
feed, and tests. Two used a mid-size model and two a small one; one of each had
the file. Each run was done once, so this is an impression, not a measurement.

- **All four finished,** and `bin/check` passed in each app when run again.
- **The file did not decide success.** The agents without it found the guides in
  `.build/checkouts` by themselves. In the first pair the instructions named that
  directory, which gave it away. In the second they did not, and the agent found
  it on its ninth step.
- **With the file they took fewer steps:** 25 against 29, and 43 against 57.
- **What went wrong became rules:** a bare `else` in a template, an unquoted
  `int?` in the shell, missing imports, generated tests left behind by a change,
  and a comment form that redirected and lost what the visitor typed. The last
  three were added after the final run and have not been tried.

The agents ran inside a session that had also loaded this repository's
`CLAUDE.md`. They were told to ignore it, but the trial was not a clean machine.

## Rejected

- **A skill or a plugin.** It works in fewer tools, and an agent has to choose to
  use it. It can be added for a job that agents keep getting wrong.
- **An MCP server.** The most work, and the command line, the tests and the
  guides cover much of it.
- **A `cumulus docs` command.** The files can be read without one.
- **An option to leave the files out.** Deleting two files is as easy.
