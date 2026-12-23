#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
fixture="${1:-.build/speakers/chinese.wav}"
if [[ ! -f "$fixture" ]]; then
  echo "需要本地四人中文测试音频路径，详见 Docs/Speakers.md。" >&2
  exit 1
fi
mkdir -p .build
.venv/bin/python3 -B Tests/SpeakerReturns.py "$fixture"
swiftc -swift-version 5 -target arm64-apple-macos14.0 -parse-as-library -module-cache-path .build/ModuleCache \
  Sources/Library.swift Sources/Engine.swift Tests/SpeakerIntegration.swift -o .build/SpeakerIntegration
.build/SpeakerIntegration "$fixture"
