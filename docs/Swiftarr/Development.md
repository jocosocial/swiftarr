Development
===========

These are the tools you'll need to get started building Swiftarr for yourself.

Swift
-----
Swift runs on MacOS or Linux. If you are unfamiliar with the language we suggest the [Codecademy Learn Swift](https://www.codecademy.com/learn/learn-swift) course.
It's free and pretty quick for those who have experience with languages such as Java or C.

MacOS
-----

### Requirements

There are five requirements for either running an instance of `swiftarr` or development itself.

* the [`libgd`](http://libgd.github.io) library
* a recent [Swift](https://swift.org) toolchain (recommend 5.6 or later)
* the [Vapor](http://vapor.codes) framework
* an instance of [PostgreSQL](https://www.postgresql.org)
* an instance of [Redis](https://redis.io)

A recent version of [Xcode](https://apps.apple.com/us/app/xcode/id497799835?mt=12) is also required for
development. (This is not strictly necessary, but if you walk your own Swift development path, add
"self-sufficiency" to the list.)

Swiftarr also uses libjpeg directly, but libjpeg should get installed when installing libgd.

### Quickstart - macOS

If running on macOS with Xcode installed, the easiest way to get an instance up and running is via
[Docker](https://www.docker.com/products/docker-desktop).

1. Install Docker.
2. Install `libgd`. With [Homebrew](https://brew.sh) installed, simply `brew install gd`.
3. If you're using an ARM-based Mac (and installed libgd using homebrew), add 

```shell
export PKG_CONFIG_PATH="/opt/homebrew/lib/pkgconfig"
```

to your .zshrc file to make xcodebuild find the ARM64 libs homebrew installs (in /opt/homebrew) instead of the X86 libs (in /usr/local/lib).
4. Download or clone the `swiftarr` [repository](https://github.com/jocosocial/swiftarr).
5. Run `scripts/instance.sh up -d redis postgres` from the `swiftarr` directory to create and launch postgres and redis
Docker containers.
6. Create your own `development.env` in `Sources/swiftarr/seeds/Private Swiftarr Config`. See [Configuration](configuration.html) for details.
7. Open the `Package.swift` file in Xcode and run the "Migrate" scheme to configure the databses, or from the command line:

```shell
xcodebuild -project "swiftarr.xcodeproj" -scheme "Migrate"
./DerivedData/swiftarr/Build/Products/Debug/swiftarr migrate
```

You'll be asked to approve a bunch of migrations; these mostly create database tables. 

8. Set the scheme to "Run/My Mac" in Xcode, hit Run, and `swiftarr` should shortly be available at http://localhost:8081.
To shut down the Docker containers, `scripts/instance.sh stop`.

Yes, that's a bunch the first time through and it does take some time. From here on out though, it's just a matter of
pulling the latest updates from the repository and regenerating the .xcodeproj file.

#### Using Xcode

One of the many Xcode quirks that confuses developers not used to it is that Xcode puts the built app and all the buildfiles
in the /DerivedData folder. This happens whether you build using the app or from the command line using xcodebuild. 
The Copy Files script (part of the build process) copies all the Leaf templates, javascript, css, images, into /DerivedData
on each build and the running app uses the copies, NOT the files in /Resources and /Seeds. But, the copy happens every build,
even if no sources changed. So, while running the server, you can edit a Leaf template or some JS, hit command-B to build, 
reload the page, and see the changes. 

Linux
-----

### Requirements

You will need to install the Swift compiler and runtime. This is probably available as a package
via your system packager (`swift-lang`) or via https://www.swift.org/download/. However we recommend
using [Swiftly](https://github.com/swift-server/swiftly) to install the particular version we use.
Swiftly is like RVM, NVM, or PyEnv in that it allows for multiple versions to be installed in parallel.
Consult the `.swift-version` file at the root of this repo to see which version you should install.

After that you will likely want the following tools:
* https://github.com/apple/swift-format
* https://github.com/jpsim/SourceKitten
* https://github.com/realm/jazzy/

Consult their READMEs for installation.

### Quickstart - Linux
If running on Linux with VSCode or in a terminal, the easiest way to get an instance up and running is via
[Docker](https://www.docker.com/products/docker-desktop).

1. Install Docker.
2. Install the various binary dependencies.
    * Fedora: gd-devel libjpeg-turbo-devel
    * Ubuntu: libgd-dev libjpeg-dev
3. Download or clone the `switarr` [repository](https://github.com/jocosocial/swiftarr).
4. Run `scripts/instance.sh up -d postgres redis` from the repo directory to create and launch Postgres and Redis
Docker containers. You can omit the `postgres redis` portion of the command to get additional instance containers.
5. Build the codebase using VSCode or in a terminal with `swift build`. This could take a while if it's the first time.
6. Create your own `development.env` in `Sources/swiftarr/seeds/Private Swiftarr Config`. See [Configuration](configuration.html) for details.
7. Perform an initial database migration. This only needs to be done once or whenever there are additional migrations to apply. `swift run swiftarr migrate [--yes]`. Note the two run's with differing case.
8. Start the app with `swift run swiftarr serve` and you should be greeted with a line akin to `Server starting on http://127.0.0.1:8081`.

### Per-worktree instances
When working in several git worktrees at once (for example, parallel agents in Orca
worktrees), `scripts/worktree.sh` gives each worktree its own Postgres and Redis containers (dev and test) and its own
server port, so the worktrees don't share or clobber one database stack.

Ports are allocated in slots. Slot 0 is the shared `scripts/instance.sh` stack on the default ports; slot N uses
Postgres `5432+N*10`, Redis `6379+N*10`, test Postgres `5433+N*10`, test Redis `6380+N*10`, and server `3050+(N-1)*10`.
`init` picks the lowest slot whose ports are free and that no other worktree has reserved, and records it in the
gitignored `instance.env` in `Sources/swiftarr/seeds/Private Swiftarr Config`. The script exports the matching `DATABASE_PORT`, `REDIS_PORT`,
`REDIS_PASSWORD`, and `SWIFTARR_PORT`, which take precedence over values in your `development.env`.

```shell
scripts/worktree.sh init          # reserve a slot (also copies development.env from the primary checkout if missing)
scripts/worktree.sh up            # start this worktree's containers
scripts/worktree.sh serve         # migrate and run the server on this worktree's port
scripts/worktree.sh test --filter PhotostreamControllerTests   # migrate the test db and run swift test
scripts/worktree.sh status        # show the slot, ports, and container state
eval "$(scripts/worktree.sh env)" # export this worktree's dev settings into your shell (--test for tests)
scripts/worktree.sh down          # stop containers, keeping data
scripts/worktree.sh teardown      # remove containers and volumes, and release the slot
```

The repo's `orca.yaml` runs `init` as the Orca worktree setup hook and `teardown` as the archive hook.
Containers start lazily, on the first `up`, `serve`, `migrate`, or `test`.
