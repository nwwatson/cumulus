# 0110 — The guides site: the Sky look, six groups, a menu at the top, and full-text search

**Status:** accepted · 2026-12-27 · M6, epic #560

ADR 0098 settled how the site is built and ADR 0099 what a guide contains.
This record settles how the site looks, the order of the guides, and how a
reader gets from one to another. The owner chose the look, the order, the menu
and the search one at a time, then approved mockups of the whole design
(2026-12-27).

## What a guide's author writes

One line, in the generator's list of groups:

```swift
GuideGroup("Models", ["models-basics", "queries", "validations-and-callbacks", …]),
```

A slug is a guide's file name without `.md`. The place in the list decides the
guide's group, its place in the menu, and which guides its "Previous" and
"Next" links name. The guide's Markdown says nothing about order (ADR 0099: no
front matter).

- A guide in `source/` that is in no group is an error with its file name, so
  no guide is published that a reader cannot find.
- A slug with no file is a guide that is not written yet. It is left out of the
  site, and a group with no guides is left out too.

**Rails analogue:** `documents.yaml`, which lists the Rails Guides by section.
**Divergence:** Rails' file repeats each guide's title and description. Ours
holds only the order: the title is the guide's `#` heading, and the description
is the first sentence of its introduction.

## Decisions

1. **The look is "Sky".** A blue sky with white cumulus clouds behind the title
   and the introduction, and plain text on a plain background below. System
   fonts, so there is no font file to load. Light and dark follow the reader's
   setting. The sky's gradient is dark enough for white text: 4.5:1 or more
   everywhere, as for all other text.
2. **The guides are in six groups, models first,** the order an app is built in:

   | Group | Guides |
   |---|---|
   | Start here | Getting Started; Installing Cumulus |
   | Models | Models basics; Queries; Validations and callbacks; Writes; Indexes, migrations and seeds |
   | Views | The template language; Layouts and components; Forms; Non-HTML templates; Rich text |
   | Controllers | Routing; Controllers; Sessions and sign-in; Turbo |
   | Adding features | Assets; Jobs; Mail; Attachments |
   | Shipping your app | Testing; Security; The command line; Configuring; Deploying |

3. **The front page lists the groups,** each guide with its description.
4. **An "All guides" menu at the top of each guide** opens a panel with the six
   groups. It is a `<details>` element, so it needs no JavaScript, and it is
   the same on a phone.
5. **"On this page" lists the `##` sections.** On a wide screen it is beside
   the text and stays in view. On a narrow one it comes before the text. `###`
   sections are left out: Getting Started has twelve of them.
6. **"Previous" and "Next" links end each guide.** They follow the order above
   across groups. "What's next" stays the author's own choice of two or three.
7. **Search covers all the text,** the shown code included, so a method's name
   finds every section that uses it. A result names the section and its guide,
   shows the line that matched, and links to the section. A section matches when
   it has every word typed. Sections with the words in their heading come first.

## How search works

- The generator writes `search-index.js`: the text of each section, as a plain
  script that sets one variable. `search.js`, in `guides/assets/`, is ours and
  has no dependency.
- The index loads when a reader first uses the search box, not with the page.
- It is a script and not a JSON file because the site must also work from a
  local folder. Tried in Chrome on 2026-12-27 on a `file:` page: `fetch` and a
  module script failed, and a plain script loaded.
- With Getting Started alone the index is 30 KB, 9 KB compressed. If all 25
  guides were that long, it would be about 230 KB compressed.

**Without JavaScript** the search box is not shown. Everything else works: the
front page, the menu, the links and the colored code.

## What this touches

Only `guides/`: the layouts, the styles, `search.js`, the list of groups and
the index in the generator, and the tests. No framework target changes and
there is no new dependency.

## Rejected

- **A plain look, or a "Cloud atlas" of engraved clouds.** Both were mocked up;
  the owner chose Sky.
- **One "Everything else" group** for the last nine guides, as the epic has
  them. It is long, and its name helps no one find a guide.
- **Controllers before models.** The controller guides would use models before
  the reader has met them.
- **A sidebar with every guide.** Always in view, but a busier page, and a
  narrow screen would need the menu as well.
- **Search of titles and headings only.** Smaller, but a method's name is found
  only when a heading has it.
- **Pagefind** and other search tools. Pagefind is a separate program to
  install, and it fetches its index, which fails from a local folder.
- **An order in each guide's front matter.** ADR 0099 has none, and moving one
  guide would mean editing several.

## Not covered

Where the site is published, and its address (ADR 0098, decision 10).
