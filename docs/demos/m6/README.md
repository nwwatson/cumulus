# M6 demo: Getting Started on a clean machine

On 2026-12-28 the published
[Installing Cumulus](https://www.nickonsoftware.com/cumulus/installing-cumulus.html)
and [Getting Started](https://www.nickonsoftware.com/cumulus/getting-started.html)
guides were followed to the end on a fresh Ubuntu 24.04 system, and their code
steps on macOS with an empty home folder. No code in them had to be corrected.
This is the demo of epic [#560](https://github.com/nwwatson/cumulus/issues/560).

A script copied the guide's code blocks in exactly as published, and checked
most pages by filling in their forms. The comment form, first sign-up and a new
post in production were also done in a Chrome-based browser. So the run shows
that the instructions work. It does not show how long a person needs to read
them, and it is not a first-time reader's opinion.

## What was found

| Found | Fixed by |
| --- | --- |
| With Tailwind, fields had no border, and headings, links and buttons looked like plain text. The production image always has Tailwind, so every reader saw this in the last step. | Base styles in a new app's `app/assets/tailwind/application.css` |
| After the first sign-up you land on `/admin`, which had no link to the blog. | A "Back to the site" link, and a sentence in Getting Started |
| On Ubuntu, `docker compose up` stops with "permission denied" until the user is in the `docker` group. | Both guides say so |
| The guides asked for 10 GB of disk space. Docker held 12 GB more after two apps were built. | Both guides name the Docker space |

The finished blog with Tailwind after the fix, in a Chrome-based browser on
2026-12-30:

![A post on the finished blog, with bordered fields, visible buttons and underlined links](finished-blog.jpg)

Three smaller points were fixed afterwards (2026-12-30):

- When port 8080 was taken, `cumulus dev` printed a raw `Address already in use`
  warning and then waited for a file change. It now says that another program
  uses the port and what to do.
- Getting Started called `.env` "a file that git ignores", but never had the
  reader run `git init`. It now does, right after `cumulus new`.
- The generators printed `swift run App db prepare` where the guide says
  `cumulus db prepare`. They now print `cumulus db prepare`.

## Ubuntu 24.04

ARM, 4 processor cores, 8 GB of memory, a normal user with `sudo`, its own
MongoDB and Docker, no GitHub login and no earlier build files.

| Step | Result | Time |
| --- | --- | --- |
| Install curl, git and gnupg | Worked | 10 s |
| Install Swift 6.4.4 with Swiftly | Worked | not recorded |
| Install the system packages Swiftly names | Worked | 9 s |
| Install and start MongoDB 9.0.9 | Worked | 18 s |
| Install Docker, from Docker's own page | Worked; the user then needed the `docker` group | 11 s |
| Install Tailwind 4.3.5 | Worked | 3 s |
| Clone Cumulus and run `bin/install` | Worked without a login | 39 s |
| `cumulus new hello`, `bin/setup` | "Setup complete." | 206 s |
| `cumulus dev`, then Control-C | Page shown; stopped cleanly | 14 s to the first page |
| `cumulus new blog`, `bin/setup` | "Setup complete." | 146 s |
| Change the greeting | Shown | 8 s rebuild |
| Misspell `greeting` | The error named the file and line; the old page stayed up | |
| Scaffold posts | Create, show, edit and delete worked | 11 s rebuild |
| Length rule | Empty and 101-character titles refused; the body was kept | 7 s rebuild |
| Header, heading and date | Shown | 11 s rebuild |
| Comments | Added; a blank name was refused and the comment kept | 13 s rebuild |
| `swift test` | 21 tests passed | 19 s |
| `cumulus g auth`, protect posts, show the writer | Worked | 9 to 15 s per rebuild |
| `bin/check` | 47 tests passed | 17 s |
| `docker compose up -d --wait` for the blog | Healthy; sign-up and a new post worked | 302 s |
| `docker compose down`, then up again | The post was still there | 12 s |

How it differs from a new computer: it was a container on a Mac, with fewer
packages than a normal Ubuntu. Its base image stops services from starting
during an install, so Docker was started by hand once. Docker and Tailwind were
installed before the `cumulus` command, so the message about adding a folder to
`PATH` did not appear.

## macOS 27.2.1

Apple chip, an empty home folder with its own settings, caches and Cumulus
checkout, and git's saved logins switched off. Xcode and Homebrew were already
there, and MongoDB ran in a container, as "Use a MongoDB somewhere else"
describes.

| Step | Result | Time |
| --- | --- | --- |
| Clone Cumulus and run `bin/install` | Worked without a login | 70 s |
| Install Tailwind 4.3.5 | Worked | 3 s |
| `bin/setup` for `hello` | "Setup complete." | 150 s |
| `bin/setup` for `blog` | "Setup complete." | 137 s |
| `swift test` after comments | 21 tests passed | 18 s |
| `bin/check` on the finished blog | 47 tests passed | 13 s |
| Pages of the finished blog, without Tailwind | Sign-up, posting, comments and sign-out worked | |

Some steps on the two systems ran at the same time, so a machine doing one thing
may be faster.

## Docker without a GitHub login

[#655](https://github.com/nwwatson/cumulus/issues/655) passes. On the Ubuntu
system, with no GitHub login, `docker compose build` built an unchanged
`cumulus new` app in 390 s, `docker compose up -d --wait` reported it healthy in
20 s, and `/up` answered `ok`.

## Not tested

Installing Xcode, MongoDB through Homebrew, Docker Desktop on a Mac, the
container step on macOS, Intel and AMD machines, and Safari.
