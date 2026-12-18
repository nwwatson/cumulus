---
name: cumulus-linux-container-run-facts
description: Probed facts for any plan that runs builds or tests in swift:6.2-noble on the shared dev Mac (image tool list, source-sync method, Mongo reachability, machine gate wrapper, Docker VM limits)
metadata:
  type: project
---

Probed 2026-12-17 while planning #564 (`bin/linux-check`, persistent Linux
build cache). Check `bin/linux-check` exists before citing it; the plan may
not have merged.

- `swift:6.2-noble` has **no `rsync` and no `curl`**; it has GNU tar 1.35,
  `cmp`, `find`, `sha256sum`, `git`, runs as uid 0, sees 10 CPUs.
- Source sync without rsync: extract to a staging dir, then a `cmp -s` loop
  copying only differing files and deleting extras. 0.83 s for cumulus's
  1,841 files; unchanged files keep mtime and inode. A second `tar -x` of the
  same stream gives new inodes, so re-extracting defeats incremental builds.
- Host stream: `git ls-files -co --exclude-standard -z | COPYFILE_DISABLE=1
  tar --no-xattrs --null -T - -cf -` works on macOS bsdtar (0.36 s, 17.8 MB,
  no `.build`/`.git`/`._*`, zero GNU tar warnings). Works from a worktree.
- `host.docker.internal` resolves in the container on Docker Desktop with no
  flag. cumulus and prose-swift both read `CUMULUS_TEST_MONGO_URL`.
- prose-swift depends on cumulus as `path: "../cumulus"`, so an in-container
  layout needs the two trees side by side with cumulus named `cumulus`.
- Machine gate: `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh
  <label> <cmd…>` allows two heavy runs at once (mkdir slots, reclaimed when
  the owner pid is gone). It is machine-local, not in any repo.
- Docker VM: 7.75 GiB memory shared with per-session Mongo containers; a
  ~4 GiB build container got another session's Mongo OOM-killed. VM disk
  filled once (2026-12-16) and went read-only. Sibling sessions leave notes
  in the Claude side-session-notes directory.

**Why:** CI is disabled, so Linux proof is a local container run, and these
limits shape any plan that asks for one.

**How to apply:** Plans needing a Linux run should name the gate wrapper, a
`--memory` cap, a per-session Mongo URL, and a `docker system df` pre-check.
A planner told not to run Docker builds can still run sub-second
`docker run --rm --memory 256m` tool probes. Related:
[[cumulus-bench-and-timing-facts]], [[cumulus-swift62-existential-hang]].
