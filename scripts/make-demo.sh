#!/bin/zsh
# Films all eight road tests: docs/road-tests.mp4, and docs/road-tests.gif, which plays by itself in the README.
# Takes about four minutes. The app opens in front of other windows while it films, and only its own
# window is recorded. The terminal needs Screen Recording permission. macOS 15 or later.
#
#   ./scripts/make-demo.sh             film and cut
#   ./scripts/make-demo.sh --cut-only  cut the last film again
set -euo pipefail
cd "${0:A:h}/.."
[[ -d /Library/Developer/CommandLineTools ]] && export DEVELOPER_DIR=${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}
swift build -c release --product Netmettle
work=.build/demo; mkdir -p $work docs
cp scripts/demo.swift $work/main.swift
swiftc -O -suppress-warnings $work/main.swift -o $work/demo
$work/demo .build/release/Netmettle $work docs "$@"
find docs -name "*.sb-*" -delete # left behind by the film writer
ls -lh docs
