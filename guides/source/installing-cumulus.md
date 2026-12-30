# Installing Cumulus

This guide installs Cumulus and the tools it needs on a Mac or on Ubuntu, and
checks that they work together.

After reading this guide, you will know:

- how to install Swift and MongoDB
- how to install the `cumulus` command
- how to add Tailwind, if you want it to write your CSS
- how to check that everything works
- how to update Cumulus and the apps that use it

## Before you start

Cumulus runs on macOS 15 or later and on Ubuntu 24.04. Other Linux systems may
work but have not been tried. There is no version for Windows.

You will type commands in a terminal. Where macOS and Ubuntu differ, follow the
part for your system and skip the other one. On Ubuntu you need an account that
can use `sudo`.

You need about 10 GB of free disk space. Swift takes about 4 GB of it, and each
app you build takes 2 to 3 GB. Running an app in Docker, as the last step of
[Getting Started](getting-started.md) does, needs about 12 GB more.

If you already have Swift 6.2 or later and a running MongoDB, go to [Install the
cumulus command](#install-the-cumulus-command).

## Install Swift

Cumulus is written in Swift, and so are the apps you make with it. You need
Swift 6.2 or later.

### Swift on macOS

Install [Xcode](https://developer.apple.com/xcode/) 26 or later, which includes
Swift. Open it once, so that it can finish installing its parts.

### Swift on Ubuntu

Install the tools that the next steps use:

```bash
sudo apt-get update
sudo apt-get install -y curl git gnupg
```

Then install Swift with Swiftly, the Swift project's own installer:

```bash
curl -O https://download.swift.org/swiftly/linux/swiftly-$(uname -m).tar.gz
tar zxf swiftly-$(uname -m).tar.gz
./swiftly init
```

It downloads the latest Swift, about 1 GB, and ends by printing two commands for
you to run:

- An `apt-get install` command for system packages that Swift needs. Put `sudo`
  in front of it. Swift does not start without these packages.
- A command that lets this terminal find Swift. Other terminals find it after
  you have logged out and in again.

### Check Swift

On either system, ask Swift for its version:

```bash
swift --version
```

The number after "Swift version" has to be 6.2 or higher.

## Install MongoDB

MongoDB is the database that stores your app's data. It runs on your machine in
the background, and your app connects to it. Cumulus has no support for another
database, such as PostgreSQL or SQLite.

### MongoDB on macOS

Install MongoDB with [Homebrew](https://brew.sh), a package manager for macOS.
MongoDB keeps its packages in a collection of its own, which Homebrew calls a
tap. Add the tap, tell Homebrew that you trust it, and install:

```bash
brew tap mongodb/brew
brew trust mongodb/brew
brew install mongodb-community
```

Start it, now and each time you log in:

```bash
brew services start mongodb-community
```

### MongoDB on Ubuntu

Ubuntu's own packages do not include MongoDB. Add MongoDB's packages, starting
with the key they are signed with:

```bash
curl -fsSL https://pgp.mongodb.com/server-9.asc |
  sudo gpg -o /usr/share/keyrings/mongodb-server-9.gpg --dearmor
```

```bash
echo "deb [ arch=amd64,arm64 signed-by=/usr/share/keyrings/mongodb-server-9.gpg ] https://repo.mongodb.org/apt/ubuntu noble/mongodb-org/9.0 multiverse" |
  sudo tee /etc/apt/sources.list.d/mongodb-org-9.0.list
```

Then install MongoDB, and start it now and each time the machine starts:

```bash
sudo apt-get update
sudo apt-get install -y mongodb-org
sudo systemctl enable --now mongod
```

These commands install MongoDB 9.0. [MongoDB's own
instructions](https://www.mongodb.com/docs/manual/installation/) have the
commands for other versions.

### Check MongoDB

On either system, ask the database for its version. `mongosh` is MongoDB's
command line, and it was installed with the database:

```bash
mongosh --quiet --eval 'db.version()'
```

It prints a number such as `9.0.9`. If it prints `ECONNREFUSED` instead, MongoDB
is not running: start it again with the command above.

> **Warning:** this database has no password. It only accepts connections from
> your own machine, which is safe for development. Set up a user and a password
> before you let other machines connect to it.

## Install the cumulus command

The `cumulus` command makes new apps, writes code for you and runs your app
while you edit it. You build it from its source code. Go to the folder where you
want to keep that code, such as your home folder, and run:

```bash
git clone https://github.com/nwwatson/cumulus.git
cumulus/bin/install
```

The first build takes several minutes. The script then puts a link to the
command in `~/.local/bin`. To use another folder, put its name after the
command, as in `cumulus/bin/install ~/bin`.

Your shell looks for commands in the folders listed in its `PATH` setting. If
`~/.local/bin` is not one of them, the script prints a line to add. On macOS,
add that line to the file `~/.zshrc`, and on Ubuntu to `~/.bashrc`. Then open a
new terminal.

Check that your shell finds the command:

```bash
cumulus --version
```

> **Note:** keep the `cumulus` folder where it is. The command is a link into it
> and stops working if you move or delete the folder. To have it somewhere else,
> delete it, then clone and install again in the new place.

> **Coming from Rails:** this is `gem install rails`. There is no package to
> download, so you build the command yourself.

## Add Tailwind

[Tailwind](https://tailwindcss.com) writes a page's CSS from the class names in
your templates. It is optional: without it, an app runs and its pages have no
styling. You need Tailwind 4 or later. You do not need Node, because Tailwind
also comes as a single program.

Download the program for your machine into `~/.local/bin`. On a Mac with an
Apple chip:

```bash
program=tailwindcss-macos-arm64
curl -fL --create-dirs -o ~/.local/bin/tailwindcss \
  https://github.com/tailwindlabs/tailwindcss/releases/latest/download/$program
```

On another machine, change the name in the first line:

- `tailwindcss-macos-x64` for a Mac with an Intel chip
- `tailwindcss-linux-x64` for Ubuntu on an Intel or AMD chip
- `tailwindcss-linux-arm64` for Ubuntu on an ARM chip

Then allow it to run, and check its version:

```bash
chmod +x ~/.local/bin/tailwindcss
tailwindcss --help
```

The first line of the answer has the version, such as `tailwindcss v4.3.5`.

> **Note:** if it shows version 3, your shell found an older copy first. Put
> `~/.local/bin` before the other folders in `PATH`, or save the program as
> `bin/tailwindcss` in your app, where Cumulus looks first.

## Check that it all works

Make an app and set it up:

```bash
cumulus new hello
cd hello
bin/setup
```

`bin/setup` says which Swift, MongoDB and Tailwind it found. Then it builds the
app, runs its tests and prepares its database. The first build takes several
minutes. When everything works, it prints "Setup complete."

Start the app:

```bash
cumulus dev
```

Open [localhost:8080](http://localhost:8080). The page says "Hello from
Cumulus". Press Control-C in the terminal to stop the app.

You can delete the `hello` folder now, or keep it to try things out.

### If something goes wrong

- **"swift not found", or a version below 6.2.** Open a new terminal and run
  `swift --version`. On a Mac with more than one Xcode, choose the newest in
  Xcode's settings, under Locations.
- **"no MongoDB answered".** MongoDB is not running, or it is on another
  machine. Start it as [Install MongoDB](#install-mongodb) shows, or see the
  next section.
- **"no tailwindcss found".** This is a warning, and the app still runs. See
  [Add Tailwind](#add-tailwind).

## Use a MongoDB somewhere else

You do not have to install MongoDB on your machine. If you have
[Docker](https://docs.docker.com/get-started/get-docker/), it can run MongoDB in
a container. On Ubuntu, first [add yourself to the `docker`
group](https://docs.docker.com/engine/install/linux-postinstall/), or `docker`
answers "permission denied".

```bash
docker run -d --name mongodb -p 127.0.0.1:27017:27017 \
  -v mongodb-data:/data/db mongo:9
```

`127.0.0.1` keeps other machines from connecting. The data is in the volume
`mongodb-data`, so it stays when you remove the container. After you restart
your machine, start it again with `docker start mongodb`.

An app looks for MongoDB at `localhost:27017`, so it finds this one without a
setting. For a database at another address, make the file `.env` in your app's
folder and put the address in it:

```text
MONGO_URL=mongodb://db.example.com:27017/hello_development
```

The app's tests use a database of their own and do not read `MONGO_URL`, so they
cannot change your data. If they need another address too, set
`CUMULUS_TEST_MONGO_URL` in your shell:

```bash
export CUMULUS_TEST_MONGO_URL=mongodb://db.example.com:27017/hello_test
```

## Update Cumulus

The command and your apps are updated separately. To update the command, go to
the `cumulus` folder, get the latest code and build it again:

```bash
git pull
bin/install
```

An app keeps the version of Cumulus it was first built with, which is written in
its `Package.resolved` file. To move an app to the latest version, run this in
the app's folder:

```bash
swift package update cumulus
bin/check
```

`bin/check` builds the app and runs its tests, so you see at once whether the
update broke something.

> **Note:** Cumulus has no numbered releases. An update can change how
> something works, so commit your app's code to git before you update it.

## What's next

- [Getting Started](getting-started.md) builds a blog with the tools you have
  now, from its first page to sign-in and tests.
- [Models basics](models-basics.md) shows how to describe the data your app
  stores.
