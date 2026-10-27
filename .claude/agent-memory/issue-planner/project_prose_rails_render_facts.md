---
name: prose-rails-render-facts
description: Verified Action Text / Active Storage / port-importer facts for any plan that reads Prose's rendered rich text, images, or the #122 importer contract — wrapper survives sanitizer, HTML4 sanitizer, variant URLs, where Rails-side code lives, escape-hatch rules for app writes
metadata:
  type: project
---

Verified 2026-10-27 while planning #122 (actiontext-8.1.2 under rbenv 3.4.4).

- `ActionText::ContentHelper#render_action_text_attachments` keeps the
  `<action-text-attachment sgid=…>` node and sets its `inner_html`; the
  app's `action_text.rb` allow-list keeps tag + sgid through the sanitizer.
  So Rails *serves* the wrapper — any export must unwrap it explicitly.
- The sanitizer is `Rails::HTML4::Sanitizer.safe_list_sanitizer` (same file)
  → re-parse with `Nokogiri::HTML.fragment`, as `TocExtractor` does.
- Inline images go through `optimized_blob_image_tag` → variant redirect
  URLs + WebP srcset; avatars/featured use `.variant(...)` too. Originals
  only in M1 (PRD §6) means stripping srcset and mapping URL → blob.
- prose-rails has **no data**: `storage/` is `.keep`, no SQLite file; real
  content exists only in the owner's production Prose. Proofs here use
  fixtures (+ `db:seed` in a scratch copy); real-data runs are #127's.
- prose-swift's CLAUDE.md calls prose-rails "read-only reference copy":
  Rails-side code for the port is tracked in prose-swift
  (`script/rails-export/`) and copied into a scratch rsync of prose-rails to
  run Minitest (`bundle check` passes there; vips at /opt/homebrew/bin).
- App-side Mongo writes beyond insert: ADR 0013 §12 sanctions `db.mongo`
  (importer's `--replace`) with an explicit MongoKitten package dep in the
  app, one file only (ADR 0015). Index creation stays `db prepare`'s (§8);
  an app can invoke it in-process via `app.asyncCommands.commands["db"]`
  with `CommandInput(["App","prepare"])` (it `exit(1)`s on conflict).
- Local mongod is 8.0.26 (dropping a missing collection is a no-op).

**Why:** #122 needed all of this re-derived from gem source and two repos.
**How to apply:** cite for #123–#127 (body HTML shape, `.trix-content`
wrapper, `/uploads/` paths) and any M2+ re-export. Related:
[[cumulus-port-repo-facts]], [[cumulus-vapor-command-facts]].
