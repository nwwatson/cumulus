# 0115 — `App assets build` writes a gzip copy of each text asset, and `/assets/` serves it

**Status:** accepted · 2026-12-28 · M6 · changes 0011, which left compressed
assets out of scope

Nothing between a Cumulus app and its visitors compresses: the generated
`compose.yaml` publishes the app directly, and the Kamal proxy that Prose is
deployed behind has no compression that we know of. So a first visit downloads every
script and stylesheet whole. Turbo is 102 KB and would be 27 KB, Stimulus 45 KB
and 11 KB, the Lexxy editor 675 KB and 206 KB; together about a third.

## What an app developer does

Nothing. The generated `Dockerfile` already runs `App assets build`, which
prints one line more:

```
compressed 5 files with gzip
assets: 18 files, manifest written
```

Rails analogue: Sprockets wrote `.gz` files at `assets:precompile`; Propshaft
dropped that, and Rails 8 puts Thruster, a proxy that compresses, in front of
the app. Cumulus has no such proxy, so it does the older thing.

## Decisions

1. **The build writes the copies.** For each digested `.css`, `.js`, `.mjs`,
   `.json`, `.map` and `.svg` file of 1 KB or more, `App assets build` writes
   `<name>.gz` beside it. The manifest does not change. Old copies are pruned
   with their files.
2. **The system's `gzip` makes them,** as the Tailwind program makes the CSS.
   The Swift images and macOS have it, so there is no new dependency. When it is
   missing the build says so and goes on: the app works, with larger downloads.
   When it fails the build fails.
3. **Production serves the copy to a browser that accepts gzip,** with
   `Content-Encoding: gzip`. Both forms carry `Vary: Accept-Encoding`, so a
   cache in between keeps them apart. A request for a byte range gets the file
   itself. Which files have copies is read once, at boot.
4. **Only `/assets/`, never pages.** A page holds the form token, and
   compressing a secret together with text a visitor can choose lets an attacker
   guess it from the size (BREACH). Development serves files as they are.

## Rejected

- **Compress while serving,** which Vapor can do with one line. It costs
  processor time for each new visitor, about 1.7 ms for Turbo alone, on the
  thread that also answers other requests; the copies cost less than the files
  they replace.
- **Brotli.** Roughly a tenth to a fifth smaller than gzip, but neither Swift
  nor the build image has an encoder, so it would be a new dependency.
- **Leave it to a proxy or CDN,** as Rails 8 does. Right for an app that has
  one, and still possible: a proxy passes on what is compressed already. It is
  one more thing to set up for an app that does not.
- **A setting to turn it off.** No app needs one yet.
