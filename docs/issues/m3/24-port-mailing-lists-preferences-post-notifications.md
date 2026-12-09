---
title: "Port: mailing lists, email preferences, and new-post notification mail"
labels: [complexity:high, area:port, kind:feature]
depends_on: [07-odm-atomic-update-and-batches, 08-odm-after-write-hooks, 12-mail-deliver-later, 20-port-unsubscribe, 22-port-newsletters-compose-send-schedule, 23-port-scheduled-post-publishing]
---
## Milestone & why now
M3. The M2 ledger fenced "mailing lists, notification mail" here. Prose
added mailing lists after the PRD was written (the PRD says "segments/
labels" only): a subscriber picks lists and a frequency on a public
page; a post is emailed to its lists' subscribers the first time it
goes live; a campaign can target one list. This is not needed for the
M3 acceptance line; it is here because it shares every M3 mechanism and
has no better milestone. If the owner disagrees, delete this draft and
draft 25 and note the carry on epic #21.

Rails sources: `models/mailing_list.rb`, `mailing_list_subscription.rb`,
`mailing_list_post.rb`, `subscriber/list_subscribable.rb`,
`subscriber/email_preferences.rb`, `post/notifiable.rb`,
`email_preferences_controller.rb`, `views/email_preferences/show.html.erb`,
`admin/mailing_lists_controller.rb`, `views/admin/mailing_lists/*`,
`jobs/send_post_notifications_job.rb`,
`mailers/post_notification_mailer.rb`, `views/post_notification_mailer/*`.

## App-developer API
```swift
@Model("subscribers") struct Subscriber {
  …
  @References(MailingList.self) var mailingListIDs: [ObjectID]   // Rails: mailing_list_subscriptions
  var emailFrequency: EmailFrequency = .immediate
  var lastDigestAt: Date?
}
@Model("posts") struct Post {
  …
  @References(MailingList.self) var mailingListIDs: [ObjectID]   // Rails: mailing_list_posts
  var subscribersNotifiedAt: Date?
}
```

## Rails analogue / deliberate divergence
As the Rails files above. Decisions:
1. Both join tables become id arrays (document-native).
2. `selected_mailing_list_ids=` replaces only *active* lists and leaves
   inactive ones so reactivation restores them; the port keeps that
   rule in one explicit method.
3. The notify trigger is "status became published and
   `subscribersNotifiedAt` is nil", claimed by a conditional update
   before enqueue (draft 07), reached from the admin save and from
   `PublishScheduledPostsJob` by the mechanism draft 08 landed.
4. `MailingList` is `Sluggable` from its name: #254 (`parameterized`
   differs from Rails) applies to non-ASCII list names; the port notes
   it and does not block on it.
5. The digest branch of `email_frequency` is stored and editable here
   but only `immediate` sends anything until draft 25.

## Acceptance Criteria
- [ ] Admin mailing lists: index with confirmed-subscriber counts, new,
      edit, delete; name required, unique case-insensitively, at most
      100 characters; each failure is a 422 with its message.
- [ ] Deleting a list removes its id from every subscriber and post and
      nulls it on newsletters.
- [ ] A new subscriber joins every active subscribe-by-default list;
      test `newSubscriberJoinsDefaultLists`.
- [ ] Email preferences opens with a valid 30-day token and with a
      subscriber session and no token; an expired, altered or
      wrong-purpose token with no session redirects home with the
      invalid-link alert; tests for each.
- [ ] Saving preferences replaces the active-list selection, leaves
      memberships of inactive lists untouched, and stores the
      frequency; unchecking every list saves an empty selection; tests
      `preferencesReplaceActiveListsOnly`, `uncheckingAllIsRespected`.
- [ ] Switching frequency moves `lastDigestAt` as
      `move_digest_cursor` does (immediate→digest: now; none→digest:
      nil; digest→digest: unchanged); one test per row.
- [ ] The admin post form shows list checkboxes; a new post starts on
      the default lists; unchecking all saves none.
- [ ] Publishing a post from the admin enqueues one notification job;
      saving it again, or unpublishing and republishing, enqueues none;
      tests `firstPublishNotifiesOnce`, `republishDoesNotNotify`.
- [ ] A scheduled post published by the job notifies the same way.
- [ ] The job mails exactly: confirmed subscribers, on one of the
      post's active lists, with frequency `immediate`; test
      `notificationAudience` seeds one subscriber outside each
      condition.
- [ ] Each notification mail has both parts, the post link, the
      unsubscribe and preferences links and the `List-Unsubscribe`
      headers.
- [ ] A campaign with a mailing list goes to that list's confirmed
      subscribers, narrowed by its segment if it has one; the
      newsletter form offers active lists plus the one already chosen.
- [ ] Every framework gap met is filed here as `kind:gap` and added to
      the M3 ledger.

## Tests
prose-swift `AppTests`, as draft 22.

## Out of scope
- Digests (draft 25). Featured images in mail (M5, image variants).
- Federation and webhooks on publish.
