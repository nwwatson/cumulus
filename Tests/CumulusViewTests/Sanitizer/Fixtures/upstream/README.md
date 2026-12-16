# Upstream allowlists (vendored for the allowlist audit)

`SanitizerAllowlistAuditTests` reads these files. Each one holds the names
copied out of one upstream source, one name per line under a `[section]`
header. Lines starting with `#` are provenance comments. The lists were
extracted on 2026-12-04 by a throwaway script that read the exact line
ranges given below. None of the names was typed by hand.

The gems were downloaded from `https://rubygems.org/downloads/<name>.gem`.
The versions are the ones pinned in prose-rails' `Gemfile.lock`. Each
`.gem` was checked against the sha256 below before it was unpacked. All
four gems are MIT-licensed (each ships an `MIT-LICENSE` file).

| File | Source | `.gem` sha256 | Path and lines |
|---|---|---|---|
| `rails-html-sanitizer-1.7.1.txt` | rails-html-sanitizer 1.7.1 | `e797a7c9b01e567307e317c576b49ab4168017e63eea4dba9ce3cb587e2f22c2` | `lib/rails/html/sanitizer.rb` 83–127 (`DEFAULT_ALLOWED_TAGS`), 130–144 (`DEFAULT_ALLOWED_ATTRIBUTES`) |
| `loofah-2.25.2.txt` | loofah 2.25.2 | `2007f746959ac65552456e04b433e83deb22759ab38c838b4445c70e43425918` | `lib/loofah/html5/safelist.rb` 988–1016 (`ACCEPTABLE_PROTOCOLS`), 582–592 (`ATTR_VAL_IS_URI`) |
| `actiontext-8.1.3.1.txt` | actiontext 8.1.3.1 | `5da729d833d1a29cddb1eee938878e55e503d2613e00e735f5daf58c2ba98af2` | `app/helpers/action_text/content_helper.rb` 68–74 (`sanitizer_allowed_tags`, `sanitizer_allowed_attributes`); `lib/action_text/attachment.rb` 22 (`tag_name`), 24 (`ATTRIBUTES`) |
| `lexxy-0.9.32.txt` | lexxy 0.9.32 | `f4139804085bd87749fed1eab5f4c3b490105f480d5de8c2712ca3b8cd34c47c` | `lib/lexxy/engine.rb` 52–62 (initializer `lexxy.sanitization`); `app/assets/javascript/lexxy.js` 7843 (`ALLOWED_HTML_ATTRIBUTES`), 7850 (`DEFAULT_TAG_ATTRIBUTES`), 7909 (`FORBID_ATTR`), 16614–16615 (`ATTACHMENT_ATTRIBUTES`, section `[client-attachment-attributes]`, extracted 2026-12-16 for #443 from the same verified `.gem`) |
| `prose-action-text.txt` | prose-rails `config/initializers/action_text.rb` | n/a: prose-rails is not a git repository; the file's sha256 is `533f28f382f3e163436d9322b6a8784a9e042a0bfb4174b211bdb10118dcdee1` | whole file (7 lines); `ActionText::Attachment.tag_name` and `ATTRIBUTES` are resolved from actiontext 8.1.3.1 as above |
| `prose-comments-helper.txt` | prose-rails `app/helpers/comments_helper.rb` at commit `c176ff7` (#393, ADR 0065) | n/a: the file's sha256 is `41ddd063a435f9de92f784b0c85e504fe365198e0bdd34f3f422881f5993aac4` | lines 2 (`ALLOWED_TAGS`, 15 names) and 3 (`ALLOWED_ATTRIBUTES`); extracted on 2026-12-15 by a throwaway script reading the two `%w[…]` literals |

What the audit derives from these files, and every difference from our
allowlist, is written up in `docs/security/html-sanitizer-audit.md`.
