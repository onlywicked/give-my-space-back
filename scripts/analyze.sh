#!/bin/sh
# Unused imports and declarations. These need type information, so the analyzer reads the log of a full build.
# It builds the app, which needs macOS.
set -eu
cd "$(dirname "$0")/.."
# A build folder of its own, built from nothing, so the log names every file; your usual build stays.
log="$(mktemp -t gmsb-build-log)"
rm -rf .build/analyze
swift build --build-tests -v --scratch-path .build/analyze >"$log" 2>&1 || { tail -40 "$log" >&2; exit 1; }
# The analyzer echoes compiler banners on stderr; show them only when it fails.
swiftlint analyze --strict --quiet --compiler-log-path "$log" 2>"$log.stderr" || { cat "$log.stderr" >&2; exit 1; }
