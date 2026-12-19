---
name: cumulus-production-deploy-probes
description: How prose-swift PR #81 (cumulus #477, Kamal 2.12 deploy, restic backups, restore drill, rehearsal) was reviewed — cheap Kamal probes on a scratch copy, the EXIT-trap errexit fact, and the operator-doc gaps that recur in deploy PRs
metadata:
  type: project
---

prose-swift PR #81 (cumulus #477, 2026-12-18): no Blocking, seven Should-fix.
Owner decision 10 let it merge on gates plus a local rehearsal, so host-only
criteria were graded "met by an owner check", judged on whether the check has
exact commands.

**Why:** a deploy PR is mostly shell and operator instructions; the gates
(`bin/check`) see none of it, and the heavy rehearsal must not be rerun.

**How to apply — on any PR touching `config/deploy.yml`, `.kamal/`, or
backup/restore scripts:**

- **Kamal probes are cheap and read-only on a scratch copy.** Copy
  `config/deploy.yml` and `.kamal/secrets` to the scratchpad, then
  `kamal config --version x` and `kamal secrets print` with dummy env vars
  (Kamal 2.12.0 is installed under rbenv 3.3.6). Confirmed: an unset
  `NAME=$NAME` secret resolves to an empty value, not an error; the image is
  `<registry.server>/<image>:<version>`; `kamal deploy --skip-push` runs
  `build:pull`, which logs in on the server itself. The host env file holds
  `env.secret` only; `env.clear` goes as `--env` arguments, so a drill's env
  file cannot be copied from the server.
- **A failing command inside an `EXIT` trap aborts the trap under `set -e`**
  (bash 3.2 and 5.2, probed). Look for a `cleanup` without `set +e`, and for a
  cleanup that removes a resource the run did not create (a "volume exists"
  guard followed by an unconditional `docker volume rm` in the trap).
  `docker run -v <missing named volume>:…` silently creates it empty.
- **Operator-doc gaps to look for:** a `restic init` line without the `-v`
  the script adds for a local-path repository; "cron mails failures" on a
  server with no MTA; drill inputs with no recipe; owner checks that live
  only in an unmerged ledger PR.
- **IPv6 and Docker's userland proxy:** an IPv4-only bridge network serves
  IPv6 clients through docker-proxy, so the proxy sees the bridge gateway;
  with `TRUSTED_PROXIES=172.16.0.0/12` every IPv6 client shares one address.
  Reasoned, not probed; raise it when an AAAA record is allowed.
- **"File a follow-up" in a plan's Non-Goals** was again unfiled
  (`ClientIP` TODO naming closed #439). Check `gh issue list` on the app repo.
- `docker images` showing a different tag than a script pins does not mean
  the script was not run; list all tags before drawing that conclusion.

Related: [[cumulus-deploy-template-probes]], [[cumulus-deploy-readme-probes]],
[[cumulus-review-workflow]], [[cumulus-stop-budget-probes]].
