#!/bin/sh
# Fails on any formatting difference or lint finding.
set -eu
cd "$(dirname "$0")/.."
swift format lint --strict --parallel --recursive Package.swift Sources Tests
swiftlint lint --strict --quiet
