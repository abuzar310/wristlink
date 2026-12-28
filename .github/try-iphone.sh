#!/bin/bash
# Opens the app in the iPhone simulator and takes pictures, first as new, then with made-up readings.
# The simulator has no Bluetooth: this shows that the app starts and how it looks, not the link.
set -euo pipefail
mkdir -p shots
step() { echo "$(date +%T) $*"; }
step "building"
cd ios
xcodebuild -project WristLink.xcodeproj -scheme WristLink -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build-sim build > sim.log 2>&1 || { grep error: sim.log | head; exit 1; }
DEVICE=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [d for r, ds in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in ds if "Pro Max" in d["name"]]
print(found[-1]["udid"])')
step "starting the virtual iPhone"
xcrun simctl boot "$DEVICE"
xcrun simctl bootstatus "$DEVICE" -b | tail -3
step "installing"
xcrun simctl install "$DEVICE" build-sim/Build/Products/Debug-iphonesimulator/WristLink.app
APP=com.abuzar.wristlink
step "opening"
xcrun simctl launch "$DEVICE" $APP; sleep 15
xcrun simctl io "$DEVICE" screenshot ../shots/01-new.png
xcrun simctl terminate "$DEVICE" $APP
PID=$(xcrun simctl launch "$DEVICE" $APP -demo | awk '{print $NF}')
sleep 10
xcrun simctl io "$DEVICE" screenshot ../shots/02-after-10s.png
# Where the app spends its time, in case it is stuck
sample "$PID" 3 -file ../shots/02-sample.txt >/dev/null 2>&1 || true
sleep 45
xcrun simctl io "$DEVICE" screenshot ../shots/02-connected.png
xcrun simctl ui "$DEVICE" appearance dark; sleep 3
xcrun simctl io "$DEVICE" screenshot ../shots/03-dark.png
xcrun simctl spawn "$DEVICE" launchctl list | grep $APP
