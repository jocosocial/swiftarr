# AGENTS.md

Notes for AI coding agents (Claude Code, Codex, etc.) working on swiftarr contributions.

## Style

- **Don't add ABOUTME header comments.** Some agents have a global rule to prefix
  source files with `// ABOUTME: ...` headers — these don't belong in swiftarr.
- **Prefer `Int` over `Int32`.** Use plain `Int` for counts, indices, days, offsets, and
  other general integers (including DTO and model fields). Only use a fixed-width type
  when an external format or C API requires it. The database column width doesn't matter;
  Fluent converts between `Int` and the column type.
- **Match existing indentation.** This codebase uses tabs (see `.swift-format`).
- **Don't enumerate callers or cases in field/parameter doc comments.** Describe what a field means and when it's
  nil, not every enum case, notification type, or call site that sets it (e.g. "the author of the content that
  triggered this notification", not "set for `.forumMention`, `.twarrtMention`, ..."). Such lists go stale as
  soon as a new case or caller is added.
  - Exception: a DTO's type-level doc comment may list the endpoints that use it, in the existing standardized
    form: `Required by:` / `Returned by:` / `See:` followed by the routes (e.g. `` `POST /api/v3/user/add` ``).

## Access levels

- **Admin can do everything.** Any action available to any user, role, or lower access level is also available to `.admin`. When adding a
  role-gated feature, make sure the gate (route middleware, handler checks, and Leaf conditions) lets admin through.
- **TwitarrTeam and THO get at least read-only visibility** into every feature, even ones gated on a role they don't hold.
- Compute the gate once (a rule on `UserCacheData`, a flag on `TrunkContext`) and reuse it, rather than repeating role/level checks in each
  controller and template. `UserCacheData.canAccessCommunitySupport` and `TrunkContext.userCanAccessCommunitySupport` are the model.

## Commits & PRs

- **No agent attribution.** No "Generated with Claude Code" footers, no
  "Co-Authored-By: Claude", and no equivalent tool credits in commit messages or
  PR descriptions. Commits should describe the change, not the tool that produced it.
- **Don't include agent-tooling files in PRs.** `.claude/`, agent plan/spec documents,
  and similar working files should stay out of commits (use `.git/info/exclude`).

## API changes

- **Update the changelog for client-facing changes.** When a PR changes the client API
  specification in a way that requires client alterations to consume, add a brief entry
  to `docs/Swiftarr/API Changelist.md` under today's date. Examples: adding a new
  controller, or adding/removing/modifying endpoints, query parameters, or DTOs
  (including moderator endpoints). No need to enumerate every new endpoint
  one-by-one — a short summary of the new controller/feature and any
  moderator-facing change is enough.
- **Keep changelog entries terse — an announcement, not a design doc.** List only what
  changed in the client-facing contract: new/changed/removed routes and DTOs (or DTO
  fields and query parameters). Leave out implementation details, design rationale,
  behavior walkthroughs, and the reasoning behind choices. One short bullet per
  controller/feature is usually enough.
- **Skip the changelog for non-spec changes.** Bug fixes and internal changes that
  don't alter the client API specification (e.g. fixing corrupted QR code images)
  don't need an entry.

## Running tests

**In a git worktree, use `scripts/worktree.sh`.** It gives this worktree its own
Postgres/Redis containers (dev and test) and server port, recorded in `Private Swiftarr Config/instance.env`,
so it never touches the shared stack or other worktrees' databases.

```sh
scripts/worktree.sh test --filter PhotostreamControllerTests   # starts containers, migrates the test db, runs swift test
scripts/worktree.sh serve        # migrates and runs the dev server; prints its URL (run in the background)
scripts/worktree.sh status       # slot, ports, container state
scripts/worktree.sh teardown     # remove this worktree's containers and volumes
```

`worktree.sh test` re-runs the testing migration each time, so a failed run's `autoRevert`
needs no manual cleanup. Orca runs `init`/`teardown` automatically via `orca.yaml`.

**Outside a worktree (the shared stack):** tests need the dedicated test Postgres (port 5433) and Redis (port 6380) from the
instance compose stack. Use `scripts/instance.sh`, which wraps
`scripts/docker-compose-instance.yml`. Don't point tests at the dev `postgres`/`redis`
services (5432/6379), and feel free to stop/start or recreate the test services as often as needed.

```sh
scripts/instance.sh up -d postgres-test redis-test
export REDIS_PASSWORD=password                       # redis-test requires a password
swift run swiftarr migrate --env testing --yes       # first run against an empty test database
swift test --filter PhotostreamControllerTests       # or omit --filter; CI skips SettingsTests
scripts/instance.sh stop postgres-test redis-test    # when finished
```

- **Run tests in the background** (e.g. `run_in_background`) and check the output when they finish; a full run takes minutes and shouldn't block the main
  conversation.
- A failing test triggers `autoRevert`, which drops the schema; re-run the `migrate`
  step before the next run.
- Use `scripts/instance.sh rm -sfv postgres-test redis-test` to stop the test services and discard their volumes.

## Setup & docs

For build, test, and environment setup, see [docs/Swiftarr/](docs/Swiftarr/) — notably
`Development.md` and `Contributing.md`. This file intentionally doesn't duplicate the Docs.
