---
name: cumulus-spawn-and-etxtbsy-facts
description: Linux facts for any test or code that writes a file and then executes it, or reasons about descriptors inherited by Process children - corelibs close-action list, Foundation writes lack O_CLOEXEC, probed ETXTBSY rates, why the retry cannot be test-only
metadata:
  type: project
---

Found 2026-12-17 planning #531. Source read from `release/6.2` on GitHub (worktrees have no
`.build/checkouts`); rates probed in `swift:6.2-noble` (6.2.4, glibc 2.39, arm64) with a scratch
program. Re-check before citing.

- **corelibs `Process.run()` on Linux** is `posix_spawn` with a *close file action per descriptor*
  from 3 to the highest one in `/proc/self/fd`, listed before the clone. A child therefore holds
  every inherited descriptor from the clone until its close action runs, and a descriptor opened by
  another thread after the list was made survives the exec unless it is `O_CLOEXEC`.
- **Foundation writes never set `O_CLOEXEC`** (`Data.write`, `String.write(atomically:)`,
  `FileManager.createFile`, which is an atomic `Data.write`). The atomic temp file is the inode
  that gets renamed, so rename does not help against ETXTBSY.
- **Probed ETXTBSY rates** (write a script, run it, 8 threads spawning `/bin/true`): Foundation
  writers 5-7% of rounds; `open(O_CLOEXEC)`+write+close+chmod 142/30000; a `/bin/sh` child writing
  the file (the test process never opens it for writing) 0/5000. `O_CLOEXEC` alone is not a fix.
- **The spawns that hit ETXTBSY are production code** (`ChildProcess.start`, `ChildCommand.run`,
  `Tailwind.build`), so "retry in the test helper" is not possible without a production change.
  Fix the writer instead.
- Running `sh script` instead of `./script` also avoids ETXTBSY (only a direct `execve` of the
  inode is refused), but only where the test owns the argv.
- Hundreds of thousands of concurrent `Process.run()` calls from nine threads in that probe did not
  crash: plain concurrent spawning does not reproduce #562's SIGSEGV alone.
- Seven write-then-run sites existed in Tests (DevRunner, FakeVips, three Tailwind stubs, the
  docker-entrypoint copy + App stub, the generated healthcheck); a generator writing `bin/` scripts
  in-process then run by a test is the easy one to miss.

**Why:** the issue proposed `O_CLOEXEC` + a test-side retry; the probe and the call graph showed
neither works as written.

**How to apply:** for any plan that executes a just-written file in tests, or that claims children
do or do not inherit a descriptor on Linux. Related: [[cumulus-process-and-watch-facts]],
[[cumulus-fixture-and-test-facts]], [[feedback-reprobe-issue-claims]].
