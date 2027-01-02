#!/bin/bash
# Opens the app in the iPhone simulator and takes pictures, first as new, then with made-up readings.
# The simulator has no Bluetooth: this shows that the app starts and how it looks, not the link.
set -euo pipefail
mkdir -p shots
step() { echo "$(date +%T) $*"; }
step "building"
cd ios
xcodebuild -project WristLink.xcodeproj -scheme WristLink -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build-sim build > sim.log 2>&1 || { grep error: sim.log | sort -u | head -40; exit 1; }
DEVICE=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
found = [dict(d, os=[int(n) for n in re.findall(r"\d+", r)]) for r, ds in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in ds if "Pro Max" in d["name"]]
print(sorted(found, key=lambda x: x["os"])[-1]["udid"])')
step "starting the virtual iPhone"; xcrun simctl list devices available | grep -B12 "$DEVICE" | grep -E "^--|$DEVICE" | tail -2
xcrun simctl boot "$DEVICE"
xcrun simctl bootstatus "$DEVICE" -b | tail -3
step "installing"
xcrun simctl install "$DEVICE" build-sim/Build/Products/Debug-iphonesimulator/WristLink.app
APP=com.abuzar.wristlink
shot() { xcrun simctl io "$DEVICE" screenshot "../shots/$1.png" 2>/dev/null; }
open_with() { # name, seconds, arguments
  local name="$1" wait="$2"; shift 2
  step "$name"
  xcrun simctl terminate "$DEVICE" $APP 2>/dev/null || true
  xcrun simctl launch "$DEVICE" $APP "$@" >/dev/null
  sleep "$wait"; shot "$name"
  # A start that takes longer than the wait leaves an empty white picture, far smaller than any screen: look again
  if [ "$(stat -f %z "../shots/$name.png")" -lt 120000 ]; then step "$name again"; sleep 12; shot "$name"; fi
}
open_with 01-welcome 25
open_with 02-searching 8 -screen searching
# As the real app, with a watch it knows but no readings: the readings file has to be there afterwards
open_with 02-no-readings 10 -watchID 00000000-0000-0000-0000-000000000000
FILE="$(xcrun simctl get_app_container "$DEVICE" $APP data)/Library/Application Support/readings.sqlite"
ls -l "$FILE"; sqlite3 "$FILE" .tables
# From here on with made-up readings, first only two days of them
open_with 03-first-days-sample 15 -demo 1 -days 2
open_with 03-today-sample 15 -demo 1
# The first start with a month of made-up readings has come out blank once: a second look tells a slow start from a stuck one
sleep 15; shot 03-today-sample-later
xcrun simctl spawn "$DEVICE" log show --last 40s --predicate 'process == "WristLink"' --style compact 2>/dev/null | tail -25 || true
open_with 04-heart-sample 8 -demo 1 -screen heart
open_with 05-sleep-sample 8 -demo 1 -screen sleep
open_with 06-watch-sample 8 -demo 1 -screen watch
open_with 10-recovery-sample 8 -demo 1 -screen recovery
open_with 11-workouts-sample 8 -demo 1 -screen workouts
open_with 12-workout-sample 8 -demo 1 -screen workout
open_with 14-strength-sample 8 -demo 1 -screen strength
open_with 15-calories-sample 8 -demo 1 -screen calories
open_with 24-effort-sample 8 -demo 1 -screen effort
# The week report: the week that is running, then the one that ended last
open_with 27-week-sample 8 -demo 1 -screen week -week 0
open_with 28-last-week-sample 8 -demo 1 -screen week -week 1
# Further down the report: the effort of each day, then the averages and the sets for each muscle group
open_with 29-week-effort-sample 9 -demo 1 -screen week -week 0 -part effort
open_with 30-week-strength-sample 9 -demo 1 -screen week -week 0 -part averages
# A workout running on the watch: the card on the Workouts tab, and the screen to read from a distance
open_with 31-live-card-sample 8 -demo 1 -screen workouts-live-card
open_with 32-live-sample 8 -demo 1 -screen workouts-live
# The coach without a key, then with a made-up answer: the simulator has no key, and nothing is sent
open_with 16-coach-sample 8 -demo 1 -screen coach
open_with 17-coach-answer-sample 8 -demo 1 -screen coach-answer
# Asking the coach for plans, and the plans it might write
open_with 25-coach-plan-sample 8 -demo 1 -screen coach-plan
open_with 26-coach-plans-sample 8 -demo 1 -screen coach-plans
# Apple Health turned on before workouts could be copied: the screen and the card that ask for them
open_with 19-health-sample 8 -demo 1 -screen health
open_with 20-workouts-offer-sample 8 -demo 1 -screen workouts-offer
# A plan, one of its lines, and the list of exercises to add from
open_with 21-plan-sample 8 -demo 1 -screen plan-open
open_with 22-plan-line-sample 8 -demo 1 -screen plan-item
open_with 23-plan-exercise-sample 8 -demo 1 -screen plan-exercise
xcrun simctl ui "$DEVICE" appearance dark
open_with 07-today-dark-sample 8 -demo 1
open_with 08-watch-dark-sample 8 -demo 1 -screen watch
open_with 09-heart-dark-sample 8 -demo 1 -screen heart
open_with 13-workouts-dark-sample 8 -demo 1 -screen workouts
open_with 18-coach-dark-sample 8 -demo 1 -screen coach-answer
xcrun simctl spawn "$DEVICE" launchctl list | grep $APP
