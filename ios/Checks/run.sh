#!/bin/bash
# Checks the parts that need no phone: reading the watch's messages, and storing readings.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
swiftc -parse-as-library -o "$OUT/checks" WristLink/Protocol.swift WristLink/Workout.swift WristLink/Plan.swift WristLink/Recovery.swift \
  WristLink/ReadingStore.swift WristLink/Coach.swift WristLink/Week.swift Checks/ProtocolChecks.swift
"$OUT/checks"
