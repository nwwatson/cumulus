# 0118 — The guides site also has each guide as Markdown, and an `llms.txt` that lists them

**Status:** accepted · 2026-12-28 · M6, epic #560 · follows 0117

An agent working in a Cumulus app reads the guides on disk (ADR 0117). An agent
that has no app yet has only the site, where a page is HTML with a menu and
colored code around the text. The owner asked for the guides as plain Markdown
on 2026-12-28.

## What a reader gets

`bin/guides build` writes two more kinds of file:

- `writes.md` beside `writes.html`, for every guide.
- `llms.txt`: what Cumulus is, three notes for an agent, and a link to every
  guide's Markdown with its summary, in the groups of the front page.

To use them, give an agent <https://www.nickonsoftware.com/cumulus/llms.txt>. A
guide's page names its Markdown, and every page names `llms.txt`, in `<link>`
elements. The front page also has a line with the link, because many tools that
turn a page into text drop the `<link>` elements.

**Rails analogue:** the Rails Guides are written in Markdown too. **Divergence:** a
guide's source cannot be published as it is, because it holds the lines that
are compiled and not shown (ADR 0098).

## Decisions

1. **A code block is what the page shows.** Hidden lines are left out and the
   shared indentation is removed, by the same rules as the page. A block that is
   all hidden is dropped. A block that is meant to fail says so before its code,
   with its error, so that an agent does not copy it.
2. **The rest is copied from the source,** not written out again from the parsed
   document. Links between guides already end in `.md`, so they work unchanged.
3. **The path stays after the block's language,** as in
   ```` ```swift app/models/Post.swift ````. `llms.txt` explains it.
4. **The names follow <https://llmstxt.org> v2.1:** `page.md` for `page.html`,
   and the relations `alternate` and `describedby`.
5. **`llms.txt` is at `/cumulus/`,** and not at the root of the domain, which
   belongs to another repository, `nwwatson.github.io`. The convention allows a
   path and says that the file covers the addresses under it. A tool that looks
   only at the root does not find it, which is why the pages link to it.
6. **Its links are relative,** like the rest of the site (ADR 0113), and the
   convention allows that.
7. **Compiled code inside a list or a box is refused,** with its line. No guide
   has any, and the Markdown would need its indentation put back.

Nothing is published by this. The site is still off until launch.

## Rejected

- **One file with every guide, `llms-full.txt`.** It would be about 375 KB, most
  of it not about the task at hand, and the convention does not mention it.
- **Links to the source files on GitHub.** They have the hidden lines.
- **The rules from `AGENTS.md` in `llms.txt`.** They would be in two places.
  `cumulus new` writes them into the app, and `llms.txt` says so.

## Not checked yet

GitHub Pages has to send the `.md` files as text. That can only be seen once the
site is up, so it is part of the last launch step in ADR 0113.
