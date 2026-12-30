# 0113 — The guides are published on GitHub Pages, by a workflow that is off until launch

**Status:** accepted · 2026-12-28 · M6, epic #560 · settles 0098 decision 10
and what 0110 left open · launched 2026-12-28

The owner chose GitHub Pages on 2026-12-28. The address is
<https://www.nickonsoftware.com/cumulus/>. This record first gave the default one,
<https://nwwatson.github.io/cumulus/>. That one redirects, because the owner's
`nwwatson.github.io` repository has a domain of its own, and GitHub uses it for
all of the owner's Pages sites.

## Decisions

1. **A workflow builds and publishes the site,** `.github/workflows/guides.yml`,
   on each push to `master` that touches the guides, or by hand. It is apart
   from `ci.yml`, which stays disabled.
2. **Nothing is published before launch.** The workflow's jobs are skipped until
   the repository variable `GUIDES_SITE_LIVE` is `true`. Until then neither a
   merge nor a run by hand publishes anything. Pages itself is also off.
3. **It does not compile the guides' code.** `bin/check` did, before the merge.
   A change to the framework alone does not publish, because the pages come from
   `guides/`.
4. **The site needs no change for the address.** Its links are relative (0098),
   so it works under `/cumulus/`, and would at the root of a domain.

## At launch

Each step needs the owner's approval, in this order:

1. Make the repository public. Pages is free only for a public repository.
2. In Settings, Pages, set the source to "GitHub Actions".
3. Set the variable: `gh variable set GUIDES_SITE_LIVE --body true`.
4. Run it: `gh workflow run guides.yml`. Later changes publish by themselves.
5. Check the site at its address, and that `llms.txt` and a guide's `.md` open
   as text (ADR 0118). Then link the site from README.md and from the
   repository's page.

To stop later changes from publishing, delete the variable. The published site
stays up until Pages is turned off in Settings.

## Rejected

- **`bin/guides publish`, which pushes a `gh-pages` branch from a Mac.** It
  needs no Actions minutes, but those are free for a public repository, and the
  site would be as old as the last time someone remembered to run it.
- **A workflow with only a manual trigger.** It needs no variable, but a second
  pull request at launch to make it automatic, or a site that falls behind.
- **Publishing as soon as the repository is public.** Going public and
  publishing are two approvals.
