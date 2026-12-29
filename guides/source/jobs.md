# Jobs

This guide shows how to do work in the background, so that a visitor does not
wait for it, and how to repeat work on a schedule.

After reading this guide, you will know:

- how to write a job, and start it from an action
- how to write a job that does no harm when it runs twice
- what happens when a job fails
- how to run a job later, or at the same time every day
- how to test your jobs

## Before you start

Read [Models basics](models-basics.md) and [Writes](writes.md) first, or know
how to declare a model and change one field of it. The examples use a blog's
`Post`:

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post {
    enum Status: String, Codable, Sendable {
        case draft, published
    }

    var id: ObjectID
    var title: String
    var status: Status = .draft
    var publishAt: Date?
    var announcedAt: Date?

    static var readonlyFields: [PartialKeyPath<Post>] { [\.announcedAt] }
}
#
# extension Post {
#     init() { self.init(id: ObjectID(), title: "") }
# }
```

```swift app/config/routes.swift
# import CumulusCore
# import CumulusData
#
# enum Routes: RouteDefinition {
#     static let posts = Resources(show: PostsController.show)
#     static var body: some RouteContent {
#         Group(before: StartFormToken()) { posts }
#     }
# }
```

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
# }
```

## Write a job

When a post is published, the blog tells another service, such as a chat room.
That service can be slow, or not answer at all, and the writer should not wait
for it. So the action stores a note that says what to do, called a job, and
answers at once. A worker, a part of your app that runs in the background, picks
up the job and does it.

Make one with the generator:

```bash
cumulus g job AnnouncePost post:references
```

This writes `app/jobs/AnnouncePostJob.swift`, and a test for it. Fill in
`perform`:

```swift app/jobs/AnnouncePostJob.swift
import CumulusCore
import CumulusData
import CumulusQueue
import Vapor

struct AnnouncePostJob: Job {
    var postID: ObjectID

    func perform(_ job: JobContext) async throws {
        guard let address = Environment.get("ANNOUNCE_URL") else { return }
        guard let post = try await Post.where(\.id == postID).first(on: job.db),
            post.status == .published, post.announcedAt == nil
        else { return }

        let link = job.application.cumulus.baseURL.absolute(Routes.posts.path(post.id))
        let response = try await job.application.client.post(URI(string: address)) { request in
            try request.content.encode(["text": "\(post.title): \(link)"])
        }
        guard response.status == .ok else {
            throw AnnouncementFailed(status: response.status)
        }

        try await Post.where(\.id == post.id)
            .updateAll(.set(\.announcedAt, to: job.now), on: job.db)
    }
}

struct AnnouncementFailed: Error {
    var status: HTTPResponseStatus
}
```

- The fields of the struct are what the job needs to know. They are stored in
  MongoDB until the job runs.
- A job has no request, so `job` takes its place. `job.db` is the database,
  `job.logger` writes to the log, and `job.now` is the time when the job was
  picked up.
- `client`, which comes from Vapor, sends a request to another site.
- `baseURL` is the address of your own site. In production it comes from
  `APP_URL`.

> **Note:** store the id of a post and not the post. The job may run later, and
> then it should see the post as it is at that time. The post can also be gone,
> which is not an error here: there is nothing left to announce.

> **Note:** every file with a job needs `import CumulusQueue`. Without it, the
> compiler finds another `Job` that belongs to Swift, and says that `Job` is
> deprecated.

> **Coming from Rails:** this is a class in `app/jobs`, and the queue is like
> Solid Queue, with MongoDB as its store. The arguments are fields with types,
> so there is no `perform(post_id)` and no GlobalID.

### List your jobs

Tell the app about the job, in `app/config/configure.swift`:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import CumulusQueue
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
    app.cumulus.queue.jobs = [AnnouncePostJob.self]
#     try app.cumulus.secrets.configure()
#     try app.cumulus.routes(Routes.self)
# }
```

This also starts the workers. They run inside the app itself, so there is no
second program to start or to deploy. Run `cumulus db prepare` once, which adds
an index that lets a worker find its next job quickly.

If you forget to list a job, `enqueue` below throws an error that names it.

## Start a job from an action

`enqueue` stores a job and returns. The action does not wait for the job to run.
[Routing](routing.md#an-action-of-your-own) shows how to give an action like
this one its address:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import CumulusQueue
# import Vapor
#
# struct PostsController: Controller {
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
#
    func publish(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        var post = try await Post.find(\.id, id, on: req.db)
        post.status = .published
        try await post.save(on: req.db)
        try await req.queue.enqueue(AnnouncePostJob(postID: post.id))
        return .redirect(to: Routes.posts.path(post.id), notice: "The post is published.")
    }
# }
```

A worker that has nothing to do starts the job at once. When all workers are
busy, the job waits. If you run the app on several servers, a job that another
one stored is noticed within about a second.

Save first and enqueue afterwards. The other way round, a worker could look for
the change before it is there.

> **Coming from Rails:** this is `AnnouncePostJob.perform_later(post.id)`.

## Let a job run twice

A job runs at least once, and sometimes more than once. If the server loses its
power after the message is sent, and before the job is marked as done, another
worker runs the job again. So write each job in a way that a second run does no
harm.

`AnnouncePostJob` does this with `announcedAt`. It stops if the post is already
announced, and sets the date when the message has been sent. One small gap is
left: if the app stops between those two steps, the message goes out twice.

You can also set the date first, as [Writes](writes.md#do-something-only-once)
does. Then nothing is sent twice, but a message is lost if sending fails. No
order gives you both, so choose which mistake is the smaller one. Some services
help: they accept a key with each request, and ignore a second request with the
same key. Use the id of the post for it.

## Decide what happens when a job fails

A job fails when `perform` throws an error. Cumulus writes the error to the log
and tries again later. It tries five times in all, and waits longer each time:
3 seconds, then 18, then 83, and then a little over four minutes. That is enough
for a service that is down for a moment.

Choose other numbers in the job:

```swift app/jobs/CheckLinksJob.swift
# import CumulusData
# import CumulusQueue
#
struct CheckLinksJob: Job {
    var postID: ObjectID

    static let maxAttempts = 3

    static func retryDelay(after attempt: Int) -> Duration {
        .seconds(600 * attempt)
    }
#
#     func perform(_ job: JobContext) async throws {}
#
    // …
}
```

Sometimes trying again cannot help, for example when the service says that your
password is wrong. Throw an error that conforms to `UnretryableError`, and the
job fails at once:

```swift app/jobs/AccessRefused.swift
import CumulusQueue

struct AccessRefused: UnretryableError {}
```

> **Note:** return from `perform` when there is nothing to do, and throw only
> when something is wrong. A job that throws because a post was deleted is tried
> five times for nothing.

> **Coming from Rails:** these are `retry_on` and `discard_on`, but every job
> tries again unless you say otherwise. A job that has failed for good is kept,
> not discarded.

### Find failed jobs

A job that worked is deleted. One that failed for good stays in the collection
`cumulus_jobs`, with its error. Look at them with `mongosh`, the MongoDB shell.
The database of an app called `blog` is `blog_development`:

```bash
mongosh blog_development --eval 'db.cumulus_jobs.find({ state: "failed" })'
```

Cumulus has no page that lists jobs, and no command that runs a failed one
again. Fix the cause and enqueue a new job. Failed jobs are never deleted by
themselves, so remove the old ones when you have read them.

In production the log shows warnings and errors, and so each failure. To see the
jobs that worked as well, set `LOG_LEVEL` to `info`.

## Run a job later

Give `enqueue` a time, and the job does not run before it. This leaves the
writer ten minutes to correct a mistake in the title:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import CumulusQueue
# import Vapor
#
# struct PostsController: Controller {
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
#
#     func publish(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         var post = try await Post.find(\.id, id, on: req.db)
#         post.status = .published
#         try await post.save(on: req.db)
        let inTenMinutes = Date.now.addingTimeInterval(600)
        try await req.queue.enqueue(AnnouncePostJob(postID: post.id), at: inTenMinutes)
#         return .redirect(to: Routes.posts.path(post.id), notice: "The post is published.")
#     }
# }
```

The time is the earliest moment and not a promise. The job runs when a worker is
free after it.

You cannot take a job back. Let the job check that it is still wanted. If the
writer makes the post a draft again, `AnnouncePostJob` sees that it is not
published, and does nothing.

## Repeat a job on a schedule

A writer can give a post a date in `publishAt`. This job publishes the posts
whose time has come:

```swift app/jobs/PublishDuePostsJob.swift
import CumulusData
import CumulusQueue

struct PublishDuePostsJob: Job {
    func perform(_ job: JobContext) async throws {
        let due = Post.where(\.status == .draft, \.publishAt <= job.now)
        for post in try await due.all(on: job.db) {
            try await job.queue.enqueue(
                AnnouncePostJob(postID: post.id), at: job.now.addingTimeInterval(60))
            try await Post.where(\.id == post.id)
                .updateAll(.set(\.status, to: .published), on: job.db)
        }
    }
}
```

A job can enqueue other jobs, with `job.queue`. The order is chosen for the case
that the app stops halfway. The post is then still a draft, so the next run
does both steps again, and the second announcement finds nothing to do.

Say how often it runs, in `app/config/configure.swift`:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import CumulusQueue
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
    app.cumulus.queue.jobs = [AnnouncePostJob.self]
    app.cumulus.queue.recurring = [
        .everyMinute(PublishDuePostsJob())
    ]
#     try app.cumulus.secrets.configure()
#     try app.cumulus.routes(Routes.self)
# }
```

A job in `recurring` does not have to be in `jobs` too.

A job can also run once a day, once a week or once a month. When you have
several, keep the list in a file of its own, and write
`app.cumulus.queue.recurring = recurring` in `configure.swift`:

```swift app/config/recurring.swift
# import CumulusData
# import CumulusQueue
#
# struct DeleteOldDraftsJob: Job {
#     func perform(_ job: JobContext) async throws {}
# }
#
# struct WeeklySummaryJob: Job {
#     func perform(_ job: JobContext) async throws {}
# }
#
# struct MonthlyReportJob: Job {
#     func perform(_ job: JobContext) async throws {}
# }
#
let recurring: [Recurring] = [
    .everyMinute(PublishDuePostsJob()),
    .daily(hour: 3, DeleteOldDraftsJob()),
    .weekly(on: .monday, hour: 8, minute: 30, WeeklySummaryJob()),
    .monthly(on: 1, hour: 8, MonthlyReportJob()),
]
```

> **Warning:** hours are in UTC, not in the time of your server or your
> visitors. In a place with summer time, a daily job moves by an hour twice a
> year.

- The day of a month is from 1 to 28, because every month has those. Another
  day stops the app when it starts.
- If the app was not running at the time, the job runs once when the app is
  back. That is true however many times it missed.
- A schedule that is new starts with its next time. A daily job for 3 o'clock
  that you deploy at noon first runs the next night.

> **Coming from Rails:** this is `config/recurring.yml` of Solid Queue. The
> schedule is Swift and not a text such as `every day at 3am`, so a job that you
> deleted does not compile.

## Know how jobs run in production

An app runs up to ten jobs at the same time. Most jobs wait for another service,
such as the one that sends your mail, and a waiting job costs little. If your
jobs keep the processor busy instead, for example with long calculations, allow
fewer:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import CumulusQueue
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#     app.cumulus.queue.jobs = [AnnouncePostJob.self]
#     app.cumulus.queue.recurring = [.everyMinute(PublishDuePostsJob())]
    app.cumulus.queue.concurrency = 2
#     try app.cumulus.secrets.configure()
#     try app.cumulus.routes(Routes.self)
# }
```

You can run the app on several servers with one database. Each job goes to one
of them, and a schedule still starts its job once each time. Keep the clocks of
the servers in step, because a server whose clock is a minute ahead can start a
job that another one is still running.

Jobs share the server with your visitors. Cumulus has no command that runs only
jobs, so a job that keeps the processor busy for minutes also makes pages
slower.

When you deploy, the old version of the app stops. Its workers take no new jobs,
and those that are running have eight seconds to finish. After that they are
stopped, and run again from the beginning in the new version. This does not
count as one of the five tries. A long job should do its work in small steps and
remember how far it got, or it may never finish.

### Change a job that is waiting

A deploy can meet jobs that the old version stored.

- **A new field.** Make it optional. A stored job does not have the field, and
  without a value for it the job fails.
- **A new name.** A job is stored under the name of its type. Keep the old name
  when you rename the type:

```swift app/jobs/SpreadTheWordJob.swift
# import CumulusData
# import CumulusQueue
#
struct SpreadTheWordJob: Job {
    static let name = "AnnouncePostJob"

    var postID: ObjectID
#
#     func perform(_ job: JobContext) async throws {}
#
    // …
}
```

- **A job you delete.** Jobs of that type that are still waiting fail, and stay
  in the list of failed jobs.

## Test a job

Workers do not run in tests. A test runs the waiting jobs itself, when it is
ready, with `performEnqueued` from the module `CumulusTesting`. Put this one in
`Tests/AppTests/PublishDuePostsJobTests.swift`, with the same `import` lines at
the top as the test that the generator wrote:

```swift Tests/AppTests/PublishDuePostsJobTests.swift
# import CumulusCore
# import CumulusData
# import CumulusQueue
# import CumulusTesting
# import Foundation
# import Testing
# import Vapor
# import VaporTesting
#
# struct PublishDuePostsJobTests {
    @Test("a post is published when its time has come")
    func publishesDuePosts() async throws {
        try await withApp(configure: configure) { app in
            let db = try #require(app.cumulus.database.current)
            try await app.cumulus.queue.reset()
            let eight = Date(timeIntervalSince1970: 1_800_000_000)
            var post = Post()
            post.title = "Hello"
            post.publishAt = eight
            try await post.create(on: db)

            try await app.cumulus.queue.runRecurring(at: eight)
            try await app.cumulus.queue.performEnqueued(at: eight)

            let stored = try await Post.find(\.id, post.id, on: db)
            #expect(stored.status == .published)
            let waiting = try await app.cumulus.queue.enqueued(AnnouncePostJob.self)
            #expect(waiting.map(\.postID) == [post.id])
        }
    }
# }
```

- `runRecurring` does what the schedule does at that time, so you do not have to
  wait for it.
- `performEnqueued` runs every job that may run at that time. If a job throws,
  this line throws the same error, and the test fails.
- `enqueued` gives the jobs of one type that are waiting. The announcement is
  for a minute later, so it has not run.
- `reset` empties the queue, which other tests may have filled.

> **Note:** tests in different suites run at the same time and share one
> database. If two suites use `reset`, one can delete the jobs of the other. Put
> all tests that use the queue in one suite, marked with
> `@Suite(.serialized)`.

## What's next

- [Writes](writes.md) explains the changes that make a second run harmless.
- [Mail](mail.md) shows how to send an email, which runs as a job of its own.
- [Turbo](turbo.md#update-a-page-that-is-already-open) shows how a job can
  change a page that someone has open.
