#!/usr/bin/env bash
set -e

# Currently only generating docs for the Service API parts of the code.
#swift doc generate --minimum-access-level private -n App Sources/swiftarr/Controllers Sources/swiftarr/Enumerations -o swiftdocs --base-url "https://github.com/challfry/swiftarr/wiki"
# Swift doc inserts zero-width-space Unicode chars that mess up [[MediaWikiLinks]]. Remove them, then convert <doc:Links> to [[Links]].
#perl -C -i -p -e 's/\x{200B}//g; s/<doc:([^<]*)>/[[$1]]/g' swiftDocs/*.md
#mv swiftDocs/Home.md swiftDocs/Types.md

USE_CACHE=false
OUTPUT_DIR=./docs/Output
SOURCEFILE=/tmp/doc.json
BATCH_SIZE=25

while [ -n "$1" ]; do
	case "$1" in
		-c) USE_CACHE=true ;;
    -o) OUTPUT_DIR=${2} ;;
    -s) SOURCEFILE=${2} ;;
	esac
	shift
done

# Sometimes we just want to rebuild the Jazzy skeleton, not the entire set
# of source code documentations.
if [ "${USE_CACHE}" = true ]; then
	echo "Using cached Sourcekitten file at ${SOURCEFILE}"
else
	echo "Generating new Sourcekitten file at ${SOURCEFILE}"
	# Document the module in batches via scripts/docs-driver rather than a single `sourcekitten doc --spm` run.
	# sourcekitd holds ~100 MB per documented file for the life of the process, so one process over the whole
	# module outgrows a GitHub-hosted runner's memory (the job is OOM-killed with exit 137). The driver restarts
	# a worker process every BATCH_SIZE files and emits the same JSON. It names the module explicitly because
	# SourceKitten 0.39+ with the swiftbuild backend (Swift 6.4+) otherwise guesses and can document a
	# dependency instead of swiftarr, producing nearly empty docs.
	swift build -c release --package-path scripts/docs-driver
	scripts/docs-driver/.build/release/docs-driver --module-name swiftarr --batch-size "${BATCH_SIZE}" \
		--output "${SOURCEFILE}"
fi

echo "Generating Jazzy docs to ${OUTPUT_DIR}"
jazzy --clean --sourcekitten-sourcefile "${SOURCEFILE}" -o "${OUTPUT_DIR}"

# Jazzy renders the Markdown docs but doesn't copy the images they reference.
cp -R docs/Swiftarr/UserGuide "${OUTPUT_DIR}/"

echo "Done"
