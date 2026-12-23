#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/fixtures
say -v Tingting -o .build/fixtures/meeting.aiff "今天我们讨论播客改版。第一期先做十分钟，不对，改为十五分钟。小陈负责在周五之前交提纲。要不要加一段音乐，还没有决定。"
afconvert .build/fixtures/meeting.aiff .build/fixtures/meeting.wav -f WAVE -d LEI16@16000 -c 1
afconvert .build/fixtures/meeting.aiff .build/fixtures/meeting.m4a -f m4af -d aac
afconvert .build/fixtures/meeting.aiff .build/fixtures/recording.caf -f caff -d LEI16@24000 -c 1
mp3="${1:-/System/Library/PrivateFrameworks/PersonalAudio.framework/Versions/A/Resources/Enrollment_1.mp3}"
inputs=(.build/fixtures/meeting.wav .build/fixtures/meeting.m4a)
if [[ -r "$mp3" ]]; then inputs+=("$mp3"); else echo "未提供 MP3 样本，跳过该格式"; fi
swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -module-cache-path .build/ModuleCache Sources/{Library,AppStore,Engine}.swift Tests/Integration.swift -o .build/Integration
.build/Integration "${inputs[@]}"
