#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -D ORB_CHECK -D WORKLOAD -swift-version 6 -parse-as-library Sources/Core/*.swift Sources/App/*.swift Scripts/workload.swift -o build/workload
build/workload "$@"
