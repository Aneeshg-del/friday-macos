#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -D ORB_CHECK -swift-version 6 -parse-as-library Sources/Core/*.swift Sources/App/*.swift Scripts/orb-check.swift -o build/orb-check
build/orb-check
