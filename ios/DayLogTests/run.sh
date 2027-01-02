#!/usr/bin/env bash
# 하루 기록 순수 로직(일정·처리 조건·자동 쉬기·말소리 감지·보관·대본·목소리 추정·검색·요약·알림) 시험 — Swift 툴체인 필요
set -euo pipefail
cd "$(dirname "$0")/.."
if command -v swiftc >/dev/null; then S=$(command -v swiftc); else
  S="${SWIFTC:-$(ls -d ~/.local/swift/*/usr/bin 2>/dev/null | head -1)/swiftc}"
fi
OUT="${TMPDIR:-/tmp}/malgeul-daylog-tests"
"$S" Malgeul/DayLog/DayLogPolicy.swift Malgeul/DayLog/DayTranscript.swift Malgeul/DayLog/DaySummary.swift Malgeul/DayLog/DayASRLogic.swift Malgeul/OnDevice/Aligner.swift DayLogTests/main.swift -o "$OUT"
"$OUT"
