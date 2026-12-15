# M3 demo: a scheduled newsletter reaches a real inbox, production-shaped

The walkthrough of epic [#20](https://github.com/nwwatson/cumulus/issues/20)'s
acceptance line, from a fresh clone to `demo: ok`. [`demo`](demo) (beside this
file) performs the run with `curl`, cookie jars and `mongosh`, and **pauses
for the owner** at four checkpoints because a real inbox is read by a person.
[`transcript.txt`](transcript.txt) is its standard output, from a real run,
with the recipient address masked and every secret scanned for before it was
written; the one exception is the owner-reported `Date:` addendum at its end,
appended by hand after the run (step 9). This page quotes no timings from memory. Where this file and the
transcript disagree, the transcript is right.

Earlier M3 probes live beside this one and are not repeated here:
[`queue-claiming/`](queue-claiming/) (kill-mid-send and concurrent workers,
#305) and [`stop-budget/`](stop-budget/) (the 30 s stop budget, #345).

## What this proves

Epic #20's acceptance line:

> A scheduled newsletter reaches a real inbox from the Swift app.

Run against prose-swift's **production image** under its own `compose.yaml`
(`app` and `mongo`, from a clean volume), with SendGrid's HTTP API as the only
mail transport. Twelve steps: build and deploy, sign in to the admin, subscribe
a real address from the public page, confirm it from the real inbox, create a
segment containing the subscriber, compose a newsletter for the segment,
schedule it (and a post) two minutes ahead, restart the app during the wait,
watch both go out with nobody touching the app, report the mail's arrival,
unsubscribe from the mail's footer link, schedule a second newsletter that
must deliver nothing, and scan for secrets.

**There is no worker container.** The issue's "app, worker and Mongo" is read
through ADR 0040 section 7: `App serve` starts the workers and the scheduler
in the app container, and the compose file keeps two services. The run shows
`app` and `mongo` healthy and the app's log printing the two
`queue: running ...` lines.

## Versions

From the transcript's step 1 header (run id `31059-1797347466`, 2026-12-15).
The pins belong to these commits; a later prose-swift changes the admin and
the script's expected strings.

| What | Value |
| --- | --- |
| prose-swift | `1ec2550` (2026-12-14, Merge pull request #28, issue-25-stop-grace) |
| cumulus | `b4e8400` (2026-12-15) |
| Docker server | 29.8.2 (linux/arm64) |
| docker compose | 5.6.0 |
| curl | 8.7.1 (x86_64-apple-darwin26.0), SecureTransport |
| Host | Darwin arm64 |
| Image | `cumulus-314-m3`, 418978434 bytes, built in 3s from the build cache |
| Compose project / database | `cumulus-314-demo-31059` / `prose_swift_production` |
| App | `127.0.0.1:8314`, `APP_URL` `http://localhost:8314`, log level `info` (override) |

## Prerequisites

- Docker with the compose plugin; `curl`, `git`, `openssl`, and a terminal
  (the script reads the owner's answers from `/dev/tty`).
- A SendGrid account with a **verified sender or domain** and an API key with
  Mail Send access. A real mailbox that the person running the demo can read.
- A mode-600 file **outside both repositories** holding plain `KEY=value`
  lines (suggested `~/.config/cumulus-m3-demo.env`):

  ```
  SENDGRID_API_KEY=...
  MAIL_FROM=Prose <hello@your-verified-domain>
  DEMO_TO=you@your-real-inbox
  ```

  Never a `.env` inside a checkout, never a command-line argument. Exported
  shell variables work too. The script refuses a file inside either repository
  or one that is group- or world-readable.
- A Chrome or Firefox browser for the confirmation link (not Safari: the POST
  behind the "Sign in" button needs the `Secure` form-token cookie over plain
  `http://localhost`).
- Port 8314 free on the host (`DEMO_PORT`).

## How to run

The recorded run, exactly:

```sh
DEMO_ENV_FILE=~/.config/cumulus-m3-demo.env \
PROSE_REPO=/path/to/prose-swift \
  docs/demos/m3/demo > docs/demos/m3/transcript.txt
```

Standard output is the transcript; prompts, progress and the failure log dump
go to standard error. `docs/demos/m3/demo --help` prints the knobs
(`PROSE_M3`, `CUMULUS_M3`, `DEMO_PORT`, `DEMO_APP_URL`, `DEMO_TIMEOUT`,
`DEMO_REUSE_IMAGES`, `DEMO_HOLD`). The run sends **two real mails** (the
confirmation and the first newsletter; the second newsletter must send none).

The override file the script generates sets four things on `app`: the image,
the loopback port, `APP_URL` (a literal in `compose.yaml`, and the origin mail
links are built from) and `LOG_LEVEL: info`. Production's default level
(`notice`) hides the scheduler's "enqueued for its tick" lines and the job
runner's "job succeeded" lines, which are the evidence.

**"With nobody touching the app."** Between each schedule POST and the end of
its wait the script sends the app no HTTP request. It reads MongoDB through
`mongosh` and the log through `docker compose logs`. Compose's own
healthcheck keeps asking `GET /up` throughout; that is the only traffic.

## Expected output, step by step

One block per step, quoting [`transcript.txt`](transcript.txt) (the run's
ids and times are that run's; yours differ). Cookie values, tokens, the
password and the recipient address print as `<signed>`, `<token>`,
`<password>` and `<recipient>`.

**Step 1, header and build.** The versions table above, `MAIL_FROM:
FreedomsInk <no-reply@freedomsink.com>`, `recipient: <recipient> (masked: the
transcript is committed)`, and `cumulus-314-m3: built in 3s from prose-m3 +
cumulus-m3`.

**Step 2, deploy from a clean volume.** `(0 volumes)` before `docker compose
up -d --no-build --wait --wait-timeout 300`, which exits 0 with both
containers `Healthy`. Then `app  running  healthy` and `mongo  running
healthy`, and the app's log:

```
   created 26 indexes
   [ NOTICE ] Server started on http://0.0.0.0:8080
   [ INFO ] queue: running jobs in this process, concurrency 3, polling every 1.0 seconds
   [ INFO ] queue: running 4 recurring schedules in this process
```

followed by four `recurring ... seen for the first time` lines
(`PublishScheduledPostsJob` and `SendScheduledNewslettersJob` every minute,
`SendDigestsJob` weekly and monthly). Closing line: `app and mongo healthy;
the app container runs the workers and the scheduler`.

**Step 3, admin setup and sign-in.** `GET /` on the empty database, before
any admin or settings document exists, answered **500**: `answered 500
(recorded, not asserted: see the README)`. It is recorded as a finding (see
Gaps found), not asserted. Then `GET /admin` is 303 to `/admin/setup/new`;
`POST /admin/setup` is 303 to `/admin` and `/admin` shows `Welcome to Prose!
Your admin account has been created.`; sign out is 303 to
`/admin/session/new`; sign in is 303 to `/admin` and shows `Signed in
successfully.`; anonymous `GET /` is now 200 and carries the
`subscribe-form`.

**Step 4, subscribe from the public page.** `POST /subscriptions` is 303 to
`/`, which shows `Check your email for a sign-in link.` The subscribers
document has `confirmedAt: undefined`, `authTokenDigest: '<set>'` and
`unsubscribedAt: undefined`. The confirmation mail's job:

```
   [ INFO ] job succeeded in 664.4 ms [job.attempt: 1, job.id: 6b21589b99b230fcadea82c1, job.name: Cumulus.DeliverMail]
```

**Step 5, owner checkpoint B.** `owner-reported: the confirmation mail was in:
inbox`; `path taken: the script followed the pasted link`. `GET
/subscriber_session?token=<token>` is 200 with `Referrer-Policy: no-referrer;
Cache-Control: no-store` and the form action `/subscriber_session`; the POST
is 303 to `/`, which shows `You&#39;re now signed in.` (the page HTML-escapes
the apostrophe). Afterwards `confirmedAt` is set and `authTokenDigest` is
`null`: `confirmedAt set, authTokenDigest null`.

**Step 6, a segment containing that subscriber.** A label, the labeling of
the subscriber, then a segment (`labelMode=any_of`). The segment page lists
the subscriber, and `GET /admin/segments/<id>/count` shows
`data-testid="segment-count">1`.

**Step 7, compose the first newsletter.** `POST /admin/newsletters` with
`segmentID=<the segment>` is 303 to its edit page, which shows `Newsletter
created.`, the segment selected as `... (1)`, and `data-testid="audience-count">1`.

**Step 8, schedule the post and the newsletter.** Both scheduled for
`2026-12-15T15:13:42` (two minutes ahead). The post's document is `status:
'scheduled'`, `publishedAt: ISODate('2026-12-15T15:13:42.000Z')`; the
newsletter's is `status: 'scheduled'`, `scheduledFor:
ISODate('2026-12-15T15:13:42.000Z')`, `sentAt: undefined`,
`recipientsCount: Long('0')`. Then:

```
SCHEDULED FOR: 2026-12-15T15:13:42Z (scheduled at 2026-12-15T15:11:44Z; nothing touches the app from here)
```

**Step 9, restart during the wait, then watch.** State polls start at
`15:11:45Z  newsletter/post: scheduled/scheduled`. `docker compose restart
app` ran at 15:12:06Z, took 6 s, and the app was healthy again at 15:12:12Z,
90 s before the scheduled time; the restarted log shows the two `queue:
running` lines again. At `15:14:04Z` the state is `newsletter/post:
sent/published`.

The newsletter after the send: `status: 'sent'`, `sentAt:
ISODate('2026-12-15T15:14:00.852Z')`, `recipientsCount: Long('1')`, one
delivery row with `sentAt: ISODate('2026-12-15T15:14:01.855Z')`. The script's
arithmetic: `newsletters.sentAt - scheduled: 18s`; `delivery sentAt -
newsletters.sentAt: 1s`. The post is `status: 'published'` with `publishedAt`
equal to its scheduled time, `post first observed published 22s after its
scheduled time`.

The queue lines since the schedule POST show a tick enqueued for each of the
two recurring jobs at 15:12:00, 15:13:00 and 15:14:00, each followed by `job
succeeded`; the send itself:

```
   [ INFO ] job succeeded in 2.5 ms [job.attempt: 1, job.id: 6b21593810d521ea02bb0b27, job.name: SendScheduledNewslettersJob]
   [ INFO ] job succeeded in 5.7 ms [job.attempt: 1, job.id: 6b21593885bf6da763ebad0c, job.name: PublishScheduledPostsJob]
   [ INFO ] job succeeded in 1.0 ms [job.attempt: 1, job.id: 6b21593847f6fb4d77c98349, job.name: SendPostNotificationsJob]
   [ INFO ] job succeeded in 14.6 ms [job.attempt: 1, job.id: 6b215938721962a90fe52858, job.name: SendNewsletterJob]
   [ INFO ] job succeeded in 592.5 ms [job.attempt: 1, job.id: 6b2159391f57b1a962a0a69e, job.name: Cumulus.DeliverMail]
```

`exactly one SendNewsletterJob and one Cumulus.DeliverMail success since the
schedule POST; no failure; cumulus_jobs empty`.

Owner checkpoint C, as recorded: `folder: inbox`, `copies: 1`, `SPF: pass;
DKIM: pass; DMARC: pass`. The run recorded the `Date:` answer only as `yes`;
the owner read the header afterwards and the value is in the transcript's
addendum. The three times side by side:

| What | Value |
| --- | --- |
| Scheduled time | `2026-12-15T15:13:42Z` |
| Delivery row `sentAt` | `2026-12-15T15:14:01.855Z` |
| Mail `Date` header | `Tue, 15 Dec 2026 15:14:03 +0000 (UTC)` (owner-reported) |

The header is 1.1 s after the delivery row's `sentAt` and 21 s after the
scheduled time.

**Step 10, the admin shows it sent.** `GET /admin/newsletters?status=sent`
is 200 with the newsletter's row, the `Sent` badge and `1` in the Recipients
column; its show page has `data-testid="recipients">1`; its edit page says
`Delivered to <strong>1</strong> subscribers on December 15, 2026`; the post's
row in `/admin/posts` carries the Published badge.

**Step 11, unsubscribe, then a second newsletter.** `GET /unsubscribe?token=<token>`
(no cookie) is 200 and asks `Are you sure you want to unsubscribe
<strong><recipient></strong> from our newsletter?`; the POST is 200 with
`You've been unsubscribed`. The subscriber now has `unsubscribedAt:
ISODate('2026-12-15T15:29:47.962Z')`. The second newsletter for the same
segment shows the segment as `(0)` and `audience-count">0`, is scheduled for
15:31:48Z, and is `sent` at 15:32:00.021Z with `recipientsCount: Long('0')`
and `deliveries: 0`. Positive control: `the pipeline ran (one
SendNewsletterJob success)`; and `recipientsCount 0; no delivery row; no
Cumulus.DeliverMail success; cumulus_jobs empty`. Checkpoint E: `second
newsletter arrived: none`, then `transcript content approved`.

**Step 12, secrets scan.** Counts only: `0 matches` in `docker history
--no-trunc`, in the image env and labels, in `git log -p --all` of cumulus
and of the prose-swift clone, and in `git grep` of the cumulus tree; `0
matching files` in the prose-swift tree the image was built from. Last line:
`demo: ok`.

## Owner checkpoints

The script waits at each prompt with no timeout and starts neither scheduled
wait until the owner is present. The prompts, in order:

- **B, confirm** (step 5): open the mail "Confirm your subscription to Prose"
  in the real inbox, say which folder it was in, then follow the link in
  Chrome or Firefox and press Enter, or paste the link. The link works for 15
  minutes (`Subscriber.authTokenLifetime`); if it expired, the script posts
  the subscribe form once more and asks again. A pasted link that does not
  start with the app's origin means click tracking rewrote it, which is
  recorded (it is #306's last criterion) and fails the run.
- **C, the mail** (step 9): the folder, the **number of copies** (must be 1),
  the mail's `Date:` header, and the SPF, DKIM and DMARC results from "Show
  original". These are recorded as `owner-reported`.
- **D, unsubscribe** (step 11): click "Unsubscribe" in the mail's footer and
  then "Yes, unsubscribe me" (no cookie needed), press Enter; or paste the
  link and the script does both requests.
- **E, the second newsletter never arrived** (step 11): two minutes after it
  is marked sent, in the inbox and spam, answer `none`; then approve what the
  transcript shows (the from address printed, the recipient masked).

## Failure modes

**Not observed in the recorded run.** A rejected key or an unverified sender
did not occur, so there is no output to quote. What the script does in that
case: the step that needed the mail fails (`FAIL [<step>]: <what>` on standard
error) and the redacted app log is dumped after it, so the provider's refusal
is visible in `cumulus_jobs.lastError` and the job's failure line, with the
key, secret, password, tokens and recipient replaced.

Other failures the script handles by design: an expired confirmation link
(posts the subscribe form once more and asks again), the restart overrunning
the scheduled time (the run is not meaningful; re-run), and a mail in spam
(recorded as the folder at checkpoint C; the owner says where it was).

## The SendGrid record (#306)

#306 was closed at the owner's request with its record not written; this is
that record, none of it a secret:

| What | Value |
| --- | --- |
| SendGrid account (name only) | the owner's SendGrid account (#306); name not recorded |
| Sending domain or single sender | `freedomsink.com`, domain-authenticated (#306) |
| `MAIL_FROM` | `FreedomsInk <no-reply@freedomsink.com>` |
| Where the key is set | the owner's mode-600 env file, outside both repositories, named by `DEMO_ENV_FILE`; read by the script, passed to compose through the environment |
| SPF / DKIM / DMARC | pass / pass / pass (owner-reported, checkpoint C, step 9); folder: inbox; copies: 1; the confirmation mail also landed in the inbox |
| Click tracking | sent **off** by `SendGridDelivery` (ADR 0042); confirmed off: the confirmation link the owner pasted began with the app's own origin (`http://localhost:8314/subscriber_session?token=...`), not a SendGrid-rewritten URL, and the unsubscribe link likewise |
| Pre-flight sandbox send (`SendGrid live` suite) | not run for this demo; the live run's real delivery covers it |

## Secrets

`SENDGRID_API_KEY` and `SECRET_KEY_BASE` are absent from the transcript, the
image history and git. The script generates `SECRET_KEY_BASE` and the admin
password per run; the SendGrid key only ever lives in the owner's env file and
the process environment. Step 12 prints counts only, never matching text:
the buffered transcript, `docker history --no-trunc`, the image's env and
labels, `git log -p --all` of cumulus and of the prose-swift clone, and a grep
of both source trees. The redaction replaces the key, the secret, the admin
password, every `token=` value, cookie values and the recipient address.
By hand, after the run: `grep -c` of the committed transcript for the
recipient address (0 for the committed transcript) and a read-through of the diff before
staging.

## Tests

- `bin/check` in cumulus: **passed** (run on this branch before the live runs;
  re-run before the PR is marked ready).
- `swift test` in prose-swift at `1ec2550`: **passed**, 448 tests in 41 suites.

Both results are also in the PR body.

## Gaps found

**No fault in Cumulus; one in prose-swift, filed as #388 (below).** No fault
blocked a criterion.
Two bugs in the demo script stopped earlier runs; each was fixed in the
script and the demo re-run from a clean volume:

1. Run 1 stopped at step 5. The script expected `You're now signed in.`
   verbatim, but the page HTML-escapes the apostrophe (`&#39;`). Checkpoint
   B's folder prompt also took the link; it now asks for the folder alone
   (commit `afa3512`).
2. Run 2 stopped at step 9 although the send was correct (sentAt minus
   scheduled 46 s, one delivery, the restart survived): `mongosh` prints an
   Int64 as `Long('1')`, so the script's comparison failed. Fixed by reading
   it with `Number(...)` (commit `b4e8400`).

Run 3 (run id `31059-1797347466`, cumulus `b4e8400`) passed, and is the
recorded transcript.

One fault in prose-swift, recorded and not asserted: on an empty production
database, before the first admin exists, `GET /` answers 500
(`SiteSettingMissing`, step 3), where Rails' `first_or_create!` serves defaults.
No criterion depends on it (the script sets up the admin first); it is filed
as #388 (`kind:gap`, not blocking M3) and added to the M3 ledger.

## What is not in M3

- No Kamal, TLS, tunnel or public hostname; `http://localhost` only. The mail
  provider's one-click `List-Unsubscribe` POST cannot reach localhost and is
  not demonstrated; the footer link is.
- No mailing lists, digests, post-notification mail or email preferences in
  the run. The scheduled post is on no list on purpose, so it sends nothing.
- No seeding and no import of real Prose content (M5).
- No load and no deliverability work beyond recording SPF, DKIM, DMARC and the
  folder.
- Open ledger lines that are not blockers: #346 (upstream MongoKitten report)
  and #370 (SendGrid `custom_args`, M5).

## Throwaway credentials

The admin account (`demo-admin@example.com`) and its password exist for one run
in a project that `compose down -v` removes; the password is generated per run
and printed only by `DEMO_HOLD=1`, on standard error.
