#!/bin/bash

# Per-worktree instance control. Each git worktree gets its own Postgres + Redis
# containers (dev and test) and its own server port, so parallel worktrees don't
# share (or clobber) one database stack. See docs/Swiftarr/Development.md.
#
# Ports are allocated in "slots". Slot 0 is the shared stack that scripts/instance.sh
# runs on the default ports. Slot N (N >= 1) uses:
#   postgres      5432 + N*10        postgres-test 5433 + N*10
#   redis         6379 + N*10        redis-test    6380 + N*10
#   server        3050 + (N-1)*10
# A slot is chosen once, by `init`, and recorded in
# "Sources/swiftarr/seeds/Private Swiftarr Config/instance.env" (gitignored).
#
# Usage: scripts/worktree.sh <command> [args]
#   init              Reserve a slot and write instance.env (no containers started).
#   up                Start this worktree's postgres, redis, postgres-test, redis-test.
#   env [--test]      Print export lines for the dev server (or tests), for eval.
#   migrate [--test]  Start containers and run migrations (dev, or testing).
#   serve [args]      Start containers, migrate, and run `swift run swiftarr serve`.
#   test [args]       Start containers, migrate testing, and run `swift test [args]`.
#   status            Show the slot, ports, and container state.
#   compose [args]    Run docker compose against this worktree's project.
#   down              Stop and remove containers, keeping data volumes.
#   teardown          Remove containers and volumes, and release the slot.

set -euo pipefail

GIT_ROOT=$(git rev-parse --show-toplevel)
cd "$GIT_ROOT"

COMPOSE_FILE="scripts/docker-compose-instance.yml"
CONFIG_DIR="Sources/swiftarr/seeds/Private Swiftarr Config"
STATE_FILE="$GIT_ROOT/$CONFIG_DIR/instance.env"
SERVICES=(postgres redis postgres-test redis-test)
MAX_SLOT=50

log() { echo "worktree.sh: $*" >&2; }
die() { log "$*"; exit 1; }

port_in_use() {
	lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
}

slot_ports() {
	local n=$1
	echo "$((5432 + n * 10)) $((6379 + n * 10)) $((5433 + n * 10)) $((6380 + n * 10)) $((3050 + (n - 1) * 10))"
}

# Slots recorded in other worktrees' state files, one per line.
reserved_slots() {
	local path
	git worktree list --porcelain | sed -n 's/^worktree //p' | while read -r path; do
		[[ "$path" == "$GIT_ROOT" ]] && continue
		[[ -f "$path/$CONFIG_DIR/instance.env" ]] && sed -n 's/^SLOT=//p' "$path/$CONFIG_DIR/instance.env"
	done
	return 0
}

project_name() {
	local slug hash
	slug=$(basename "$GIT_ROOT" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_-' '_' | sed 's/_*$//')
	hash=$(printf '%s' "$GIT_ROOT" | cksum | cut -d' ' -f1)
	echo "swiftarr_wt_${slug}_$((hash % 100000))"
}

primary_checkout() {
	if [[ -n "${ORCA_ROOT_PATH:-}" ]]; then
		echo "$ORCA_ROOT_PATH"
	else
		git worktree list --porcelain | sed -n '1s/^worktree //p'
	fi
}

# Copy development.env from the primary checkout if this worktree has none.
# (Other env files, like production.env, are deliberately left behind.)
copy_dev_env() {
	local primary src
	primary=$(primary_checkout)
	[[ -z "$primary" || "$primary" == "$GIT_ROOT" ]] && return 0
	src="$primary/$CONFIG_DIR/development.env"
	if [[ -f "$src" && ! -f "$CONFIG_DIR/development.env" ]]; then
		cp "$src" "$CONFIG_DIR/"
		log "copied development.env from $primary"
	fi
}

cmd_init() {
	copy_dev_env
	if [[ -f "$STATE_FILE" ]]; then
		return 0
	fi

	# Serialize allocation across worktrees so two setups can't grab the same slot.
	local lock
	lock="$(git rev-parse --git-common-dir)/swiftarr-worktree-instance.lock"
	local tries=0
	until mkdir "$lock" 2>/dev/null; do
		tries=$((tries + 1))
		((tries > 100)) && die "couldn't acquire $lock (remove it if stale)"
		sleep 0.1
	done
	trap 'rmdir "$lock" 2>/dev/null || true' EXIT
	allocate_slot
	rmdir "$lock" 2>/dev/null || true
	trap - EXIT
}

allocate_slot() {
	local reserved n p free pg redis pgt redist server
	reserved=$(reserved_slots)
	for ((n = 1; n <= MAX_SLOT; n++)); do
		grep -qx "$n" <<<"$reserved" && continue
		free=1
		for p in $(slot_ports "$n"); do
			if port_in_use "$p"; then
				free=0
				break
			fi
		done
		((free)) || continue

		read -r pg redis pgt redist server <<<"$(slot_ports "$n")"
		cat >"$STATE_FILE" <<EOF
# Managed by scripts/worktree.sh. Delete with \`scripts/worktree.sh teardown\`.
SLOT=$n
COMPOSE_PROJECT=$(project_name)
POSTGRES_PORT=$pg
REDIS_PORT=$redis
POSTGRES_TEST_PORT=$pgt
REDIS_TEST_PORT=$redist
SWIFTARR_PORT=$server
EOF
		log "reserved slot $n (postgres $pg, redis $redis, test $pgt/$redist, server $server)"
		return 0
	done
	die "no free slot in 1..$MAX_SLOT"
}

load_state() {
	[[ -f "$STATE_FILE" ]] || cmd_init
	# shellcheck source=/dev/null
	source "$STATE_FILE"
}

compose() {
	POSTGRES_PORT=$POSTGRES_PORT REDIS_PORT=$REDIS_PORT \
		POSTGRES_TEST_PORT=$POSTGRES_TEST_PORT REDIS_TEST_PORT=$REDIS_TEST_PORT \
		docker compose -p "$COMPOSE_PROJECT" -f "$COMPOSE_FILE" "$@"
}

# Environment for the app. Shell values take precedence over the .env file.
app_env() {
	local mode=${1:-dev}
	echo "unset DATABASE_URL REDIS_URL"
	echo "export DATABASE_HOSTNAME=localhost REDIS_HOSTNAME=localhost"
	if [[ "$mode" == test ]]; then
		echo "export DATABASE_PORT=$POSTGRES_TEST_PORT REDIS_PORT=$REDIS_TEST_PORT REDIS_PASSWORD=password"
	else
		echo "export DATABASE_PORT=$POSTGRES_PORT REDIS_PORT=$REDIS_PORT REDIS_PASSWORD="
	fi
	echo "export SWIFTARR_PORT=$SWIFTARR_PORT"
}

use_env() {
	eval "$(app_env "$1")"
}

cmd_up() {
	load_state
	compose up -d --wait "${SERVICES[@]}"
}

cmd_migrate() {
	local mode=dev
	[[ "${1:-}" == --test ]] && mode=test
	cmd_up
	use_env "$mode"
	if [[ "$mode" == test ]]; then
		swift run swiftarr migrate --env testing --yes
	else
		swift run swiftarr migrate --yes
	fi
}

cmd_serve() {
	cmd_migrate
	log "serving at http://127.0.0.1:$SWIFTARR_PORT"
	exec swift run swiftarr serve "$@"
}

cmd_test() {
	# Re-run the testing migration every time: a failing test's autoRevert drops the schema.
	cmd_migrate --test
	exec swift test "$@"
}

cmd_status() {
	if [[ ! -f "$STATE_FILE" ]]; then
		echo "No instance reserved for this worktree (run: scripts/worktree.sh init)."
		return 0
	fi
	load_state
	echo "slot:          $SLOT"
	echo "project:       $COMPOSE_PROJECT"
	echo "postgres:      localhost:$POSTGRES_PORT"
	echo "redis:         localhost:$REDIS_PORT"
	echo "postgres-test: localhost:$POSTGRES_TEST_PORT"
	echo "redis-test:    localhost:$REDIS_TEST_PORT"
	echo "server:        http://127.0.0.1:$SWIFTARR_PORT"
	echo
	compose ps
}

cmd_teardown() {
	if [[ ! -f "$STATE_FILE" ]]; then
		log "nothing to tear down"
		return 0
	fi
	load_state
	compose down -v --remove-orphans
	rm -f "$STATE_FILE"
	log "released slot $SLOT"
}

command=${1:-}
shift || true
case "$command" in
init) cmd_init ;;
up) cmd_up ;;
env)
	load_state
	if [[ "${1:-}" == --test ]]; then app_env test; else app_env dev; fi
	;;
migrate) cmd_migrate "$@" ;;
serve) cmd_serve "$@" ;;
test) cmd_test "$@" ;;
status) cmd_status ;;
compose)
	load_state
	compose "$@"
	;;
down)
	load_state
	compose down
	;;
teardown) cmd_teardown ;;
"" | -h | --help | help) sed -n '3,25p' "$0" | sed 's/^# \{0,1\}//' ;;
*) die "unknown command '$command' (see: scripts/worktree.sh help)" ;;
esac
