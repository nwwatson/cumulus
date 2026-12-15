# Issue #314: M3 demo: a scheduled newsletter reaches a real inbox, production-shaped

Planned 2026-12-14 against cumulus `48db242` (origin/master) and prose-swift
`1ec2550` (origin/master). Nothing in this plan was run: every status, string,
field name and log line below was **read from source, not observed**. The
script's job is to observe them; where one differs, decide whether it is a
script fault (fix the script) or a product fault (file a gap) using the rule in
"Faults" below.

## Understanding

Run the M3 acceptance line ("a scheduled newsletter reaches a real inbox from
the Swift app", PRD §5) against prose-swift's **production image** under its
own `compose.yaml`, and commit the script, its transcript and a README under
`docs/demos/m3/`, in the shape `docs/demos/m2/` already has (`demo`,
`transcript.txt`, `README.md`). This is a `kind:chore`: no framework code, no
new tests. The deliverable is a recorded run, plus an issue for every fault it
finds.

Unlike M1 and M2, this run cannot be fully unattended. A real inbox is read by
a person, so the script **pauses at owner checkpoints** (listed below) and the
owner supplies the secrets. An agent implements the script and drives the run;
the owner does the inbox steps.

### Interpretations and corrections this plan is written against

1. **There is no worker container. The issue's "app, worker and Mongo" is
   wrong; ADR 0040 §7 wins.** ADR 0040 §7: "`App serve` starts the workers and
   the scheduler … The generated compose file keeps two services, app and
   MongoDB", and it rejects a separate worker service. prose-swift's
   `compose.yaml` at `1ec2550` has exactly two services, `app` and `mongo`,
   and `configure.swift` sets `app.cumulus.queue.recurring` and `.jobs`.
   Criterion 1 is therefore read as: `docker compose up -d --wait` exits 0 from
   a clean volume with **`app` and `mongo` healthy**, and the app's log shows
   the workers and the scheduler started in that container. Do not add a
   worker service.
2. **prose-swift needs no change for the demo as far as reading shows.** Its
   compose already carries `stop_grace_period: 30s` (prose-swift#25, PR #28,
   merged; the comment on #314 asking for that line is satisfied), the
   SendGrid variables and the `/up` healthcheck. Changes to prose-swift happen
   only to fix a fault the run finds.
3. **The script lives in cumulus at `docs/demos/m3/demo`**, as the issue says
   ("a demo script and its transcript under `docs/demos/m3/`") and as M2's
   does. It builds from scratch copies and never writes inside a checkout.
4. **The demo starts from an empty database and does not seed.** "From a clean
   volume" plus real mail: the development seed must not put `example.com`
   subscribers in front of a real SendGrid account. One consequence, read from
   `LoadSiteContext`/`SiteSetting.single`: on an empty production database the
   public pages throw `SiteSettingMissing` until the first admin exists and an
   admin page has created the settings document. So **admin setup comes before
   the public subscribe**, and the script records `GET /` before and after.
   (If the "before" answer is judged a fault, it is a gap to file; it does not
   block the demo.)
5. **"Follow its link" for the confirmation mail is two requests**, not one:
   the mailed link is a GET that shows a "Sign in" button; the POST behind the
   button uses the link (cumulus ADR 0041 decision 2). The link works for
   **15 minutes** (`Subscriber.authTokenLifetime`). The unsubscribe link is the
   same shape (GET page, POST button) but needs no cookie.
6. **Production logs hide the evidence unless `LOG_LEVEL=info`.** Vapor's
   production default is `notice`; the scheduler's "enqueued for its tick" line
   and #336's "job succeeded in … ms" line are `info`. The script's compose
   override sets `LOG_LEVEL: info` on `app`. The README says so.
7. **The delivery-row count cannot prove "no duplicate".** `newsletter_deliveries`
   has a unique (newsletter, subscriber) index, so the count is at most 1
   whatever happens. The no-duplicate proof is: exactly one success line for
   the mail-delivery job for that newsletter, an empty `cumulus_jobs`
   afterwards, and the owner seeing exactly one copy (see step 9).
8. **#306's record is part of this issue.** #306 was closed at the owner's
   request with its record not written ("details are not yet recorded in
   `docs/demos/m3/README.md`"; the ledger says "to be recorded … with #314").
   The README carries that record: SendGrid account (name only), sending
   domain or single sender, from address, where the key is set, SPF/DKIM/DMARC
   results, and the click-tracking state.
9. **Closing epic #20 is an owner act.** The ledger ticks are in the PR. The
   epic's checklist edit and close are GitHub operations: the PR body carries
   `Closes #314` and `Closes #20`, and the implementer ticks #20's checklist
   (`gh issue edit 20 --body-file …`) only after the owner approves at the
   last checkpoint. Two ledger lines stay open and are not blockers; the owner
   is asked what to do with them: #346 (upstream MongoKitten report) and #370
   (M5). `prose-swift#25` is closed and merged but still unticked in the
   ledger: tick it in this PR.

Area:port rule check: the issue names no `prose-rails` file, and none is
needed. Nothing is ported here; the "Rails analogue" is Prose's Kamal deploy,
which the issue fences to M5. This is not the missing-source defect the
planner rule guards against.

## Milestone

M3 (PRD §5: "Every milestone ends with a running, deployable artifact and a
demo script"; epic #20's acceptance: "A scheduled newsletter reaches a real
inbox from the Swift app"). The Prose need is the whole M3 scope run end to
end in the deployed shape: subscriber signup and confirmation, segments,
newsletter compose and schedule, `SendScheduledNewslettersJob`,
`PublishScheduledPostsJob`, SendGrid delivery, unsubscribe.

## ADR Coverage

No new API surface. Settled decisions the demo exercises and must not
contradict:

- ADR 0040 §7 (workers run inside `App serve`; two compose services; stop
  budget 30 s), §6 (every-minute ticks, a missed tick runs once at start),
  §3 (a succeeded job is deleted, a failed one stays with `lastError`).
- ADR 0042 (mail; SendGrid HTTP only; `APP_URL` is the origin of mail links;
  click and open tracking are sent **off** by `SendGridDelivery`).
- ADR 0041 (magic link used by POST; unsubscribe without a form token).

If a fault needs a design decision, the next free ADR number is **0063**
(check `ls docs/adr` again first; 0053 and 0055 are skipped numbers, do not
reuse them without checking open PRs).

## Files to Touch

cumulus (this PR):

- `docs/demos/m3/demo` — new, executable bash (macOS bash 3.2 compatible).
  Builds the image, starts compose, drives the steps, pauses at owner
  checkpoints, scans for secrets, cleans up. Helpers copied from
  `docs/demos/m2/demo` (do not source or edit that file).
- `docs/demos/m3/transcript.txt` — new: the script's standard output from one
  complete real run, unedited.
- `docs/demos/m3/README.md` — new: what the run proves, versions, prerequisites,
  the steps with expected output, owner checkpoints, the #306 record, the
  secrets check, test results, gaps found, what is not in M3, and one line each
  pointing at the existing `queue-claiming/` and `stop-budget/` directories.
- `docs/demos/m3/*.png` — optional: one screenshot of the admin newsletter
  index showing the sent newsletter (see step 12; never the page that lists
  the recipient's address).
- `docs/issues/m3/README.md` — tick `#314`, `prose-swift#25` and (after owner
  approval) "Tick epic #20 and close it"; add one line per gap filed.
- `docs/plans/issue-314.md` — this plan.

prose-swift: **none planned.** If a fault is an app fault, its fix is a
separate prose-swift issue and PR, made in the sibling worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-314` (create it with
`git -C ../prose-swift worktree add ../prose-swift-314 -b <branch> origin/master`;
the main prose-swift checkout currently sits on the stale branch
`issue-307-subscribers`, so never read or build from it as-is).

## Order of Operations

### 0. Before anything

1. Pull the **main cumulus checkout** to master
   (`git -C /Users/nwwatson/Projects/full-stack-vapor/cumulus pull --ff-only`;
   it was 22 commits behind on 2026-12-14). prose-swift's `Package.swift`
   points at `../cumulus`, so `swift test` there builds against it.
2. Create the prose-swift worktree at `origin/master` (command above) and
   confirm its HEAD is `1ec2550` or later. Record the SHA: it is the script's
   default `PROSE_M3`.
3. **Owner checkpoint A (pre-flight, before the script exists is fine):**
   - The owner puts `SENDGRID_API_KEY`, `MAIL_FROM` and `DEMO_TO` (the real
     recipient address) in a mode-600 file **outside both repositories**
     (suggested `~/.config/cumulus-m3-demo.env`), named to the script with
     `DEMO_ENV_FILE`. Exported shell variables work too. Never a `.env` inside
     a checkout, never a command-line argument, never pasted into the agent's
     conversation.
   - The owner confirms the sender or domain shows as verified in SendGrid.
   - Sanity send (sandbox; validates the key and sender, delivers nothing):
     `CUMULUS_SENDGRID_LIVE=1 CUMULUS_SENDGRID_LIVE_TO=… CUMULUS_SENDGRID_LIVE_FROM=… swift test --filter "SendGrid live"`
     in cumulus, with `SENDGRID_API_KEY` exported. State the result in the
     README. The agent must run this without `set -x` and without echoing the
     environment.

### 1. Write `docs/demos/m3/demo`

Structure and conventions copied from `docs/demos/m2/demo`: tool pre-flight,
knobs printed in a header, `PROJECT="cumulus-314-demo-$$"`, scratch under
`mktemp -d`, prose-swift cloned from `PROSE_REPO` and both repositories
`git archive`d into scratch, `docker build --build-context cumulus=<scratch>`,
an override file, `step`/`fail`/`admin_get`/`admin_post`/`token`/`expect_*`/
`show_must` helpers, EXIT trap doing `compose down -v`, `docker rmi` of the
tags it built and `rm -rf` of scratch. One image only (`cumulus-314-m3`):
there is no upgrade leg.

Knobs: `PROSE_REPO`, `PROSE_M3` (default: the SHA from step 0.2), `CUMULUS_M3`
(default: this repository's HEAD), `DEMO_PORT` (default 8314, bound to
127.0.0.1), `DEMO_TIMEOUT`, `DEMO_REUSE_IMAGES`, `DEMO_HOLD`, `DEMO_ENV_FILE`,
`DEMO_APP_URL` (default `http://localhost:$DEMO_PORT`; only for a run behind a
public hostname, which is out of scope).

Required inputs, refused with a clear error when missing or empty:
`SENDGRID_API_KEY`, `MAIL_FROM`, `DEMO_TO`. The script generates
`SECRET_KEY_BASE` (`openssl rand -hex 64`) and the admin password per run, as
M2 does.

Override file (written to scratch, never to a checkout):

```yaml
services:
  app:
    image: cumulus-314-m3
    ports: !override
      - "127.0.0.1:<port>:8080"
    environment:
      APP_URL: <DEMO_APP_URL>
      LOG_LEVEL: info
```

`APP_URL` is a literal `http://localhost:8080` in prose-swift's compose file,
not a `${APP_URL}` reference, so exporting `APP_URL` does nothing: the override
replaces it by key. Mail links are built from it, so it must be the origin the
owner's browser and the script's curl both reach.

**Output rules (the secrets criterion depends on them):**

- The transcript is standard output. Prompts, progress notes and the failure
  log dump go to standard error. Owner input is read from `/dev/tty`.
- Never run `docker compose config`, `docker inspect` of the container's
  `Config.Env`, `env`, or `set -x`: each prints the key.
- Every line that reaches stdout or the failure dump passes a redaction that
  replaces: the `SENDGRID_API_KEY` value, the `SECRET_KEY_BASE` value, the
  admin password, any `token=<value>` query or form value (magic-link and
  unsubscribe tokens) with `token=<token>`, cookie values (`<signed>`, as M2),
  and the `DEMO_TO` address with `<recipient>`. The recipient is masked
  because the transcript is committed; `MAIL_FROM` is printed, because #306
  asks for the from address on record (owner confirms at checkpoint E).
- The run's stdout is **buffered to a file in scratch and scanned with the
  live values before it is emitted** (suggested: run the body with stdout to
  `$SCRATCH/transcript`, progress on stderr, then scan, then `cat` it). A
  transcript that contains a secret is never written to stdout; the script
  fails instead. The implementer may choose another mechanism that keeps this
  property.
- Secret values are matched with `grep -F -f <mode-600 pattern file in
  scratch>`, never passed as command-line arguments.

**Observation rule ("with nobody touching the app"):** between a schedule
POST and the end of its wait, the script sends **no HTTP request to the app**.
It observes through `compose exec -T mongo mongosh --quiet prose_swift_production --eval …`
and `compose logs app`, and reads container health with `docker inspect`
(compose's own healthcheck keeps asking `/up`; say so in the README). Print
dates with `.toISOString()`.

**Steps the script performs, in order** (each prints a heading, the requests
and the assertions):

1. **Header and build.** UTC date, host, Docker/compose/curl versions, both
   commits (`git log -1 --date=short --format='%h %ad %s'`), `MAIL_FROM`, the
   port, the knobs. Build `cumulus-314-m3`; print its size.
2. **Deploy from a clean volume.** Print that the project has no volumes
   (`docker volume ls --filter label=com.docker.compose.project=$PROJECT`),
   then `docker compose up -d --no-build --wait`; assert exit 0. Print
   `compose ps` (assert `app` and `mongo` both `healthy`, two services, no
   third). From the app log assert and print: `created N indexes` from the
   entrypoint's `db prepare`, `queue: running jobs in this process,
   concurrency 3`, and `queue: running 4 recurring schedules in this process`.
   That is criterion 1: the app container runs the workers.
3. **Admin setup and sign-in.** `GET /` anonymous first (record the status;
   expected to be an error before any settings document exists, see
   Understanding 4). Then as M2 step 1: `GET /admin` 303 to
   `/admin/setup/new`; `POST /admin/setup` (`displayName`, `email`,
   `password`, `passwordConfirmation`) 303 to `/admin`; the welcome flash.
   Then sign out and **sign in** (`POST /admin/session`, 303 to `/admin`,
   "Signed in successfully."), because the criterion says "sign in to the
   admin". `GET /` anonymous again: 200 `text/html`, with the subscribe form
   (`action="/subscriptions"`).
4. **Subscribe from the public page.** A second, anonymous cookie jar:
   `GET /` (form token from the page), `POST /subscriptions` with
   `email=$DEMO_TO`: 303 to `/`, then the page shows "Check your email for a
   sign-in link." Mongo: one `subscribers` document for the address with
   `confirmedAt` null. Wait until `cumulus_jobs` is empty (the confirmation
   mail's job succeeded and was deleted); if a job is still there after 30 s
   print its `state`, `attempts` and redacted `lastError`, and fail if any is
   `failed`. This is where a rejected key or an unverified sender shows.
   Print the mail job's "job succeeded" log line.
5. **Owner checkpoint B: confirm.** Prompt: open the mail "Confirm your
   subscription to Prose" in the real inbox (check spam, and say which folder
   it was in); paste the link, or follow it in Chrome or Firefox (not Safari:
   the POST needs the `Secure` form-token cookie over plain http) and press
   Enter. When a URL is pasted the script refuses one that does not start
   with the app's origin (a rewritten link means click tracking is on: record
   it, it is #306's last criterion), then with a third, fresh cookie jar:
   `GET` it (200, "Sign in to Prose", `Referrer-Policy: no-referrer`,
   `Cache-Control: no-store`), take the hidden `token` and the form token,
   `POST /subscriber_session` (303 to `/`, "You're now signed in."). Either
   way the assertion is Mongo: `confirmedAt` set, `authTokenDigest` null. If
   the link expired (15 minutes), post the subscribe form once more (a known
   address gets "Sign in to Prose", whose link also confirms) and ask again.
   The transcript records which path was taken and the folder.
6. **Segment containing that subscriber.** Signed in as the admin:
   `POST /admin/subscriber_labels` (`name`, `color`) 303, "Label created.";
   `POST /admin/subscribers/<id>/subscriber_labelings`
   (`subscriber_label_id`) 303; `POST /admin/segments` (`name`,
   `labelMode=any_of`, `labelIDs[]=<label id>`) 303 to `/admin/segments`,
   "Segment created."; `GET /admin/segments/<id>` lists the address (shown as
   `<recipient>`); `GET /admin/segments/<id>/count` shows 1. Ids come from
   mongosh (`db.<collection>.findOne({name: …})._id.toHexString()`).
7. **Compose the first newsletter for the segment.** `POST /admin/newsletters`
   with `title` (include the run id, e.g. `M3 demo <pid>-<epoch>: first`, so
   the owner can find exactly this mail), `bodyHTML`, `template=`,
   `accentColor=`, `preheaderText`, `mailingListID=`, `segmentID=<segment id>`:
   303 to `/admin/newsletters/<id>/edit`, "Newsletter created."; the edit page
   shows `data-testid="audience-count">1<` and the segment's name.
8. **Schedule both, two minutes ahead.** Compute `T = now + 120 s` as a UTC
   `yyyy-MM-ddTHH:mm:ss` (portable helper: `date -u -r <epoch>` on macOS,
   `date -u -d @<epoch>` on GNU).
   - Post: `POST /admin/posts` with `title`, `bodyHTML`, `status=scheduled`,
     `publishedAt=T`, no `mailingListIDs[]` (so it mails nobody): 303 to the
     edit page, "Post created."; Mongo shows `status: "scheduled"`.
   - Newsletter: `POST /admin/newsletters/<id>/schedule` with the edit page's
     hidden `mailingListID`/`segmentID` values and `scheduledFor=T`: 303 to
     `/admin/newsletters`, "Newsletter scheduled."; Mongo shows
     `status: "scheduled"` and `scheduledFor`. **Print the scheduled time.**
   From here to the end of step 9's wait the script sends the app nothing.
9. **Restart during the wait, then watch.**
   - About 20 s after scheduling: `docker compose restart app` (print the
     command, exit status and how long it took), then wait for the container's
     health to be `healthy` again via `docker inspect`. Fail with "the restart
     overran the scheduled time; re-run" (a script timing problem, not a
     fault) if the app is not healthy 15 s before `T`. Print the restarted
     container's first log lines (`db prepare` "nothing to do"/no new
     indexes, the two `queue: running …` lines).
   - Poll Mongo every 5 s and print one timestamped line per state change for
     the newsletter (`scheduled` → `sending` → `sent`) and the post
     (`scheduled` → `published`). Deadline: `T + 60 s` (one tick) `+ 30 s`.
   - When the newsletter is `sent`, print: `scheduledFor` (from step 8),
     `newsletters.sentAt`, the delivery row's `sentAt`,
     `recipientsCount`, and the two differences in seconds. **Assert**
     `0 <= newsletters.sentAt - T <= 65` (one every-minute tick plus the
     1-second poll and slack), delivery `sentAt >= newsletters.sentAt`,
     `recipientsCount == 1`, exactly one `newsletter_deliveries` row for the
     newsletter, and that its `subscriberID` is the subscriber's.
   - When the post is `published`: assert it happened by `T + 65 s`; print its
     document's `status` and `publishedAt`.
   - Wait for `cumulus_jobs` to be empty, then print the app log since the
     schedule POST, filtered to queue lines: the
     `queue: recurring SendScheduledNewslettersJob … enqueued for its tick at …`
     and `… PublishScheduledPostsJob …` lines and every `job succeeded in … ms`
     line with its `job.name` metadata. **No-loss / no-duplicate assertions:**
     exactly one success line whose `job.name` is `SendNewsletterJob` and
     exactly one whose `job.name` is `Cumulus.DeliverMail` since the schedule
     POST; no `job failed` and no `superseded` line; `cumulus_jobs` count 0.
     (If the console logger turns out not to print `job.name`, count success
     lines in the window instead and say so in the README; ConsoleKit's default
     fragment prints metadata at every level, read not run.)
   - **Owner checkpoint C: the mail.** Prompt for, and record verbatim in the
     transcript as "owner-reported": that the mail with the run's subject
     arrived, in which folder, **how many copies** (must be 1; anything else
     fails the run), the `Date:` header, and the SPF, DKIM and DMARC results
     from "Show original". The transcript then holds the three times the
     criterion names side by side: scheduled time, delivery row `sentAt`,
     mail `Date`.
10. **The admin shows it sent.** `GET /admin/newsletters?status=sent`: the row
    with the title, the "Sent" badge and Recipients `1`;
    `GET /admin/newsletters/<id>`: `data-testid="recipients">1<`; the edit
    page: "Delivered to <strong>1</strong> subscribers". Admin posts index:
    the post's row carries the "Published" badge.
11. **Unsubscribe, then a second newsletter.**
    - **Owner checkpoint D:** click "Unsubscribe" in the received mail's
      footer and then "Yes, unsubscribe me" (any browser; no cookie is
      needed), then press Enter; or paste the link and the script does the GET
      (200, "Are you sure you want to unsubscribe") and the POST (200,
      "You've been unsubscribed"; a 200, not a redirect). Assertion either
      way: Mongo `unsubscribedAt` set.
    - Compose a second newsletter for the same segment (subject `… : second`);
      its edit page shows audience count `0`. Schedule it two minutes ahead
      the same way; touch nothing; wait for `sent` (positive control: the
      pipeline ran, with one `SendNewsletterJob` success line). Assert
      `recipientsCount == 0`, **no** `newsletter_deliveries` row for it, **no**
      `Cumulus.DeliverMail` success line since its schedule POST, and
      `cumulus_jobs` empty.
    - **Owner checkpoint E:** two minutes after it is `sent`, the owner
      confirms no mail with the second subject arrived (inbox and spam), and
      approves what the transcript will show: the from address, and the
      recipient masked.
12. **Secrets scan, then `demo: ok`.** With the live values (pattern file):
    - the buffered transcript: no match;
    - `docker history --no-trunc cumulus-314-m3` and
      `docker image inspect -f '{{json .Config.Env}}{{json .Config.Labels}}' cumulus-314-m3`:
      no match (the build takes no `--build-arg` and no secret; the context is
      a `git archive`, so no untracked `.env` can be in it);
    - `git log -p --all` of cumulus and of the prose-swift clone, and
      `git grep` of both working trees: no match for the SendGrid key. Print
      only counts (`0 matches in …`), never the matching text.
    Print each check and its count; then `demo: ok`. With `DEMO_HOLD=1`, keep
    the stack up after this (M2's file-sentinel) for a screenshot.

### 2. Dry runs and faults

Run the script until it reaches `demo: ok`. Expect the first runs to stop on
script faults: every expected string above is read, not run.

**Faults.** A wrong expectation in the script (a string, a field name) is
fixed in the script. Anything else is a fault in the product: stop, and

1. file it: `gh issue create --label kind:gap` plus its `area:*` label,
   naming the step, the observed and the expected behaviour (no secret, no
   recipient address, no token in the issue text);
2. add a line for it to `docs/issues/m3/README.md` under Progress;
3. fix it: a framework fault through `/implement-issue <n>` in cumulus (its
   own PR, merged to master, then pull the main checkout and rebase this
   branch); an app fault through a prose-swift issue and PR from the
   `prose-swift-314` worktree, then bump the script's default `PROSE_M3`;
4. **re-run the whole demo from a clean volume.** A fault the owner decides
   not to fix in M3 stays in the README's "Gaps found" with its issue number,
   and the criterion it touches is stated as not met rather than worked
   around.

Likely candidates, so they are recognised rather than patched over: the
public pages' answer on an empty production database (Understanding 4); the
job lines being invisible at production's default log level; the mail landing
in spam; a browser refusing the `Secure` cookie on `http://localhost`.

### 3. The recorded run

One complete run, start to `demo: ok`, with no script edit in between:
`DEMO_ENV_FILE=… PROSE_REPO=… docs/demos/m3/demo > docs/demos/m3/transcript.txt`.
The README gives this exact line. Then, by hand and stated in the README:
`grep -c` of the committed transcript for the recipient address (0), and a
read-through of the diff before staging.

### 4. README, tests, ledger, PR

1. Write `docs/demos/m3/README.md` (sections as M2's: what this proves,
   versions table, prerequisites, how to run, expected output per step, owner
   checkpoints, failure modes, the #306 record, the secrets check and where
   the key is set, tests, gaps found, not in M3, throwaway credentials). No
   timings quoted from memory; "where this file and the transcript disagree,
   the transcript is right".
2. `bin/check` in cumulus on this branch; `swift test` in the `prose-swift-314`
   worktree at the demo'd SHA against a local MongoDB. State both results in
   the README and the PR body. This change touches no generator, so the
   `CUMULUS_GENERATOR_BUILD=1` run is not required.
3. Ledger: tick `#314` and `prose-swift#25`; gap lines added.
4. Open the PR (`Closes #314`, `Closes #20`), body stating both test results
   and listing the gaps.
5. **Owner checkpoint F:** the owner reviews the transcript and README, says
   what happens to #346 and #370, and approves closing the epic. Only then:
   tick the ledger's "Tick epic #20 and close it" line in this PR and tick
   every box in #20's body with `gh issue edit`. Merging closes #20 and #314.

## Test Strategy

No new automated tests, per the issue: this is a scripted, recorded manual
run, and faults become issues with tests of their own.

What stands in for tests:

- The script's assertions (each step fails with `FAIL [<step>]: …`), including
  positive controls so a negative cannot pass vacuously: the second newsletter
  must reach `sent` through the job pipeline before "nothing was delivered"
  counts, and the restart must show the workers starting again.
- `bin/check` in cumulus: must pass unchanged. No existing test or golden
  changes; `docs/demos/` is not linted or built. If `bin/check` fails on this
  docs-only branch, that is a pre-existing fault to file, not something to fix
  here.
- `swift test` in prose-swift at the demo'd SHA: must pass unchanged.
- The pre-flight `SendGrid live` suite (sandbox), opt-in, result stated.

## Non-Goals

- **No worker service, no second app container**, whatever the issue's first
  criterion says (ADR 0040 §7).
- No change to prose-swift's `compose.yaml`, `Dockerfile` or code to make the
  demo easier (no `${APP_URL}` interpolation, no baked `LOG_LEVEL`, no demo
  seed, no test-only route). The override file carries the demo's settings.
  If one of these looks like a real improvement, file it.
- No framework change in this PR. A framework fault is its own issue and PR.
- No seeding, no import of real Prose content (M5).
- No Kamal, TLS, tunnel or public hostname; `http://localhost` only. The mail
  provider's one-click `List-Unsubscribe` POST cannot reach localhost and is
  not demonstrated; the footer link is.
- No load, no deliverability work beyond recording SPF/DKIM/DMARC and the
  folder; no SendGrid API calls from the script (no Activity lookups, no extra
  key scopes).
- No kill-mid-send or concurrent-worker scenario: that is #305's recorded
  probe (`docs/demos/m3/queue-claiming/`). The restart here is the plain
  `docker compose restart app` during the wait.
- No edits to `docs/demos/m2/`, `docs/demos/m3/queue-claiming/` or
  `docs/demos/m3/stop-budget/`; no shared helper library for demo scripts
  (copy, as M2 did).
- No mailing lists, digests, post-notification mail or email preferences in
  the run; they are not in the acceptance line. (The scheduled post is on no
  list on purpose, so it sends nothing.)
- Do not expand M4 here.

## Risks

- **Everything expected is unobserved.** Flash strings, field names, BSON
  field spellings (`scheduledFor`, `sentAt`, `newsletterID`, `subscriberID`,
  `confirmedAt`, `unsubscribedAt`), log wording and metadata are read from
  source at the two SHAs above. Budget several dry runs; print the raw Mongo
  document after each write so a wrong name fails loudly.
- **A human is in the loop with deadlines.** The magic link dies after 15
  minutes; mail can take minutes; a spam-foldered mail is a finding. The
  script must wait at prompts without timing out, and the two scheduled waits
  must not start until the owner is present.
- **Secrets near an agent.** The key must reach the script only through the
  environment or the env file. The agent must not print the environment, run
  `compose config`, or enable tracing; the failure path dumps app logs, which
  go through the same redaction. `JobRunner` stores
  `String(describing: error)` in `cumulus_jobs.lastError`, so a failed mail
  job's error text is printed only redacted.
- **Privacy in a committed transcript.** Pages print the subscriber's address
  (segment page, unsubscribe pages, delivery log); the redaction must cover
  page bodies, not only request lines. Screenshots must avoid those pages.
- **Timing margins.** The restart must finish well before `T`; a slow host or
  a cold `db prepare` can overrun. The script detects that and asks for a
  re-run rather than reporting a fault. A restart that happens to span a
  minute tick is fine (ADR 0040 §6: a missed tick runs once at start).
- **Each run sends real mail** (two per complete run, more on retries) from
  the owner's SendGrid account and reputation. Keep re-runs deliberate.
- **Local machine state.** A `cumulus-test-mongo` container holds 27017 (the
  demo's Mongo publishes no port, so no clash); earlier demos found 8090 and
  5432 taken; Docker Desktop here is 29.8.2. A cold image build takes several
  minutes.
- **The main cumulus checkout lags master** and prose-swift's main checkout
  is on an old branch; both are fixed in step 0, and the image build is
  immune (it archives commits), but `swift test` in prose-swift is not.
- **Epic bookkeeping.** #20's checklist is entirely unticked and two ledger
  items stay open (#346, #370); closing the epic is the owner's decision at
  checkpoint F.

## Complexity Assessment

medium — no framework code and a known script shape to copy, but the run has
six owner checkpoints, real mail, a secrets-handling discipline the earlier
demos did not need, and expectations that are all unobserved until the first
dry run.
