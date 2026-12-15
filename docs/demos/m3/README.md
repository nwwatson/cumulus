# M3 demo: a scheduled newsletter reaches a real inbox, production-shaped

<!-- SKELETON. Written by the build stage of #314 before the live run. Every
     "TODO(live run)" marker below is filled in from the recorded run and
     removed; none may survive into the PR. -->

The walkthrough of epic [#20](https://github.com/nwwatson/cumulus/issues/20)'s
acceptance line, from a fresh clone to `demo: ok`. [`demo`](demo) (beside this
file) performs the run with `curl`, cookie jars and `mongosh`, and **pauses
for the owner** at four checkpoints because a real inbox is read by a person.
[`transcript.txt`](transcript.txt) is its standard output, from a real run,
with the recipient address masked and every secret scanned for before it was
written. This page quotes no timings from memory. Where this file and the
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

TODO(live run): the table from the transcript header: prose-swift commit
(default `1ec2550`), cumulus commit, Docker server, compose, curl, image size.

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
- A chrome or Firefox browser for the confirmation link (not Safari: the POST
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

The override file the script generates sets three things on `app`: the image,
the loopback port, `APP_URL` (a literal in `compose.yaml`, and the origin mail
links are built from) and `LOG_LEVEL: info`. Production's default level
(`notice`) hides the scheduler's "enqueued for its tick" lines and the job
runner's "job succeeded" lines, which are the evidence.

**"With nobody touching the app."** Between each schedule POST and the end of
its wait the script sends the app no HTTP request. It reads MongoDB through
`mongosh` and the log through `docker compose logs`. Compose's own
healthcheck keeps asking `GET /up` throughout; that is the only traffic.

## Expected output, step by step

TODO(live run): one short block per step quoting the transcript, as the M2
README does: deploy (`app` and `mongo` healthy, `created N indexes`, the two
`queue: running` lines); admin setup and sign-in (and the answer of `GET /`
on an empty database before the first admin: recorded, not asserted); the
subscribe and the confirmation mail's job; the segment and its count of 1; the
two schedule POSTs and the scheduled time; the restart; the state changes;
the queue log lines; the three times side by side; the admin's sent row; the
unsubscribe; the second newsletter's positive control; the secrets counts.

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

TODO(live run): what a rejected key or an unverified sender looks like (the
confirmation job fails and `cumulus_jobs.lastError` is printed redacted), the
expired link, the restart overrunning the scheduled time (re-run), a mail in
spam.

## The SendGrid record (#306)

#306 was closed at the owner's request with its record not written; this is
that record. TODO(live run), none of it a secret:

| What | Value |
| --- | --- |
| SendGrid account (name only) | TODO(live run) |
| Sending domain or single sender | TODO(live run) |
| `MAIL_FROM` | TODO(live run) |
| Where the key is set | the owner's mode-600 env file, outside both repositories, named by `DEMO_ENV_FILE`; read by the script, passed to compose through the environment |
| SPF / DKIM / DMARC | TODO(live run) (owner-reported, step 9) |
| Click tracking | sent **off** by `SendGridDelivery` (ADR 0042); TODO(live run): confirmed by the link's origin at checkpoint B |
| Pre-flight sandbox send (`SendGrid live` suite) | TODO(live run) |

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
recipient address (TODO(live run): 0) and a read-through of the diff before
staging.

## Tests

TODO(live run): `bin/check` in cumulus (result), `swift test` in prose-swift at
the demo'd commit (result), both also in the PR body. Mongo-dependent suites
that skipped, if any.

## Gaps found

TODO(live run): each fault the run found, with its `kind:gap` issue number and
the re-run that followed; faults deliberately left open and the criterion each
touches (stated as not met rather than worked around). Candidates the plan
named: the public pages' answer on an empty production database, job lines
invisible at production's default log level, the mail landing in spam, a
browser refusing the `Secure` cookie on `http://localhost`.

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
