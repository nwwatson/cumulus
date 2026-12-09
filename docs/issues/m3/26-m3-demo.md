---
title: "M3 demo: a scheduled newsletter reaches a real inbox, production-shaped"
labels: [complexity:medium, area:port, kind:chore]
depends_on: [16-cli-workers-in-dev-and-generated-app, 17-risk-claiming-under-concurrent-workers, 18-risk-real-inbox-deliverability, 22-port-newsletters-compose-send-schedule, 23-port-scheduled-post-publishing]
---
## Milestone & why now
M3. PRD §5: "Every milestone ends with a running, deployable artifact
and a demo script. *Accept: a scheduled newsletter reaches a real inbox
from the Swift app.*" As #127 and #219 did for M1 and M2, the demo runs
from the built image with a worker container, not from `cumulus dev`.

## App-developer API
None. A demo script and its transcript under `docs/demos/m3/`.

## Rails analogue / deliberate divergence
Prose's Kamal deploy with a `job` role. The demo uses the generated
compose shape (app + worker + mongo); Kamal polish is M5.

## Acceptance Criteria
- [ ] prose-swift's compose file has the worker service from draft 16
      and `docker compose up -d --wait` brings up app, worker and Mongo
      healthy from a clean volume.
- [ ] The script, run against the containers, does each step and
      records the output: sign in to the admin; subscribe the owner's
      real address from the public page; open the confirmation mail in
      the real inbox and follow its link; create a segment containing
      that subscriber; compose a newsletter for the segment; schedule
      it two minutes ahead.
- [ ] Within one scheduler tick of the scheduled time, with nobody
      touching the app, the newsletter arrives in the real inbox; the
      transcript records the scheduled time, the delivery row's
      `sentAt` and the mail's `Date` header.
- [ ] The received mail's unsubscribe link, clicked, unsubscribes the
      subscriber; scheduling a second newsletter then delivers nothing
      to that address.
- [ ] The admin shows the newsletter as sent with a recipient count
      of 1.
- [ ] A post scheduled two minutes ahead becomes `published` without
      intervention, in the same run.
- [ ] `docker compose restart worker` during the wait does not lose or
      duplicate the send.
- [ ] `SENDGRID_API_KEY` and `SECRET_KEY_BASE` are absent from the
      transcript, the image history and git.
- [ ] `bin/check` passes in cumulus, `swift test` passes in
      prose-swift, and both results are stated in the PR body.
- [ ] Every fault found is filed as a `kind:gap` issue and added to the
      M3 ledger; the demo is re-run after each fix.
- [ ] The ledger's demo box is ticked, epic #20's checklist is ticked
      and the epic is closed, in the same PR.

## Tests
A scripted, recorded manual run. No new automated tests; faults become
issues with their own.

## Out of scope
- Kamal, TLS, a public hostname beyond what the links in the mail need.
- Load. Deliverability beyond draft 18's checks.
