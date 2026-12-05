#!/bin/sh
# Fails on any formatting difference or lint finding. Run before every pull request; CI runs the same.
set -eu
cd "$(dirname "$0")/.."
swift format lint --strict --parallel --recursive Package.swift Sources Tests
swiftlint lint --strict --quiet

# Unused imports and declarations need type information, so the analyzer reads a full build log.
# Slower; run with --analyze before a pull request (CI always does).
if [ "${1:-}" = "--analyze" ]; then
    # A build folder of its own, built from nothing, so the log names every file; your usual build stays.
    log="$(mktemp -t gmsb-build-log)"
    rm -rf .build/analyze
    swift build --build-tests -v --scratch-path .build/analyze >"$log" 2>&1
    # The analyzer echoes compiler banners on stderr; show them only when it fails.
    swiftlint analyze --strict --quiet --compiler-log-path "$log" 2>"$log.stderr" || { cat "$log.stderr" >&2; exit 1; }
fi
