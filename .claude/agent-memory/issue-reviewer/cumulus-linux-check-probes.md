---
name: cumulus-linux-check-probes
description: PR #577 (#564, bin/linux-check persistent Linux cache) no Blocking — local no-container recipe for the embedded sync script, the three sync/lock defects found, and what to re-check on any follow-up
metadata:
  type: project
---

PR #577 (issue #564, `bin/linux-check`, reviewed 2026-12-17 at `c1baedb`):
all four criteria met, no Blocking, five Should Fix.

**No-container probe recipe for the sync script.** The sync logic is a
heredoc (`read -r -d '' SYNC <<'EOF'`). Extract it with
`awk '/^read -r -d .. SYNC/{f=1;next} f&&/^EOF$/{exit} f'`, `sed` the
`/tmp/stage.XXXXXX` path into the scratchpad and swap
`chmod --reference="$s" "$d"` for `chmod $(stat -f %Lp "$s") "$d"` (BSD has
no `--reference`), then feed it `find … -print0 | tar --no-xattrs --null -T
- -cf -` from a scratch `src/` into a scratch `dest/`. Runs in seconds under
`/bin/bash` 3.2 and needs no Docker. Case-only renames cannot be probed this
way (APFS stage is case-insensitive).

**Defects found (check whether a follow-up fixed them):**
- File replaced by a same-named directory: `mkdir -p` fails, sync exits 1 on
  every run until `--clean`. Directory to file works.
- Symlink-to-directory replaced by a real directory: copy writes through the
  old symlink, the delete pass removes it again, exit 0, mirror wrong.
- Lock race: the container-name check precedes the sync and the named
  container exists only after it; the loser's `cleanup` (`STARTED=1` set
  before `docker run`) does `docker rm -f <name>` and kills the winner.
- CLAUDE.md tells you to `--drop` after the worktree is removed; `--drop`
  resolves the directory first, so only `docker volume rm` works then.

**Safe to run in review:** `bash -n`, every bad invocation (all die before a
container starts), and `--list` (only `docker volume ls`/`inspect`). There is
no `--help`. zsh needs `${=a}` to word-split an argument string in a loop.

**Why:** the caller forbade container runs (shared gate queue), so reading
alone would have missed the two sync defects; the local replica found both.

**How to apply:** on any follow-up to `bin/linux-check`, rerun the replica
with the type-change cases (file↔dir, symlink↔dir) first. Related:
[[cumulus-bench-script-probes]], [[cumulus-deploy-template-probes]].
