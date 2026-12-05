#!/bin/sh
# Formats every Swift file in place with the toolchain's swift-format.
set -eu
cd "$(dirname "$0")/.."
swift format format --in-place --parallel --recursive Package.swift Sources Tests
