---
name: agent-memory-is-versioned
description: .claude/agent-memory/** is committed to the repo on purpose (planner and reviewer memories ride in plan/implementation commits); never plan a .gitignore for it, and tell implementers to stage explicit paths
metadata:
  type: project
---

`.claude/agent-memory/<agent>/` directories are checked in and shared via
git. Plan commits carry the planner's memory; the reviewer commits its own
probe notes. Only `.claude/worktrees/` is ignored.

**Why:** A review nit on PR #40 flagged that an implementation commit had
swept the reviewer's memory file in. The maintainer's framing was "repo
hygiene", and the right answer is staging discipline, not `.gitignore` —
ignoring the directory would drop the shared-memory convention entirely.

**How to apply:** When a plan's final step is "commit/PR", say "stage the
files in Files to Touch explicitly, never `git add -A` or `commit -a`". Do
not list `.gitignore` in Files to Touch for this reason. If a maintainer
wants a repo-wide rule it belongs in CLAUDE.md's Workflow section as its own
change.
