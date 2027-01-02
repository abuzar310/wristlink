#!/bin/bash
# Installs the app on a Wear OS emulator, opens its screens and takes pictures. The emulator has no
# iPhone to pair with: this shows that the app starts and its screens work, not the Bluetooth link.
set -euo pipefail
APK="$1"
DEMO="$2" # the debug build, whose DemoActivity shows screens that need an iPhone
IMAGE="system-images;android-34;android-wear;x86_64"
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm.rules >/dev/null
sudo udevadm control --reload-rules && sudo udevadm trigger --name-match=kvm
PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
yes | sdkmanager --licenses >/dev/null || true
sdkmanager "$IMAGE" emulator platform-tools >/dev/null
# avdmanager and emulator otherwise disagree about where virtual devices live
export ANDROID_AVD_HOME="$HOME/.android/avd"
mkdir -p "$ANDROID_AVD_HOME"
echo no | avdmanager create avd -n watch -k "$IMAGE" -d wearos_large_round
emulator -avd watch -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot >emulator.log 2>&1 &
EMULATOR=$!
for i in $(seq 1 100); do
  [ "$(timeout 5 adb shell getprop sys.boot_completed 2>/dev/null | tr -d "\r")" = 1 ] && break
  kill -0 $EMULATOR 2>/dev/null || { echo "::error::The emulator stopped"; tail -40 emulator.log; exit 1; }
  sleep 3
done
echo "Started after about $((i * 3)) s"
sleep 20
APP=com.abuzar.wristlink
mkdir -p shots
adb install -r "$APK"
for p in BLUETOOTH_SCAN BLUETOOTH_CONNECT BLUETOOTH_ADVERTISE ACCESS_FINE_LOCATION POST_NOTIFICATIONS READ_PHONE_STATE ANSWER_PHONE_CALLS BODY_SENSORS ACTIVITY_RECOGNITION BODY_SENSORS_BACKGROUND; do
  adb shell pm grant $APP android.permission.$p || echo "not granted: $p"
done
adb logcat -c
shot() { sleep "${2:-3}"; adb exec-out screencap -p > "shots/$1.png"; }
tap_text() { # Scrolls until the text is on screen, then taps it
  for _ in 1 2 3 4 5 6 7 8; do
    timeout 20 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
    XY=$(adb shell cat /sdcard/ui.xml | python3 -c '
import re,sys
want=sys.argv[1]
m=[n for n in re.findall(r"<node[^>]*>", sys.stdin.read()) if re.search(rf"(?:text|content-desc)=\"{re.escape(want)}(?:\"|, |&#10;)", n)]
if m:
    b=list(map(int,re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", m[0]).groups()))
    y=(b[1]+b[3])//2
    if 60 < y < 400: print((b[0]+b[2])//2, y)' "$1")
    if [ -n "$XY" ]; then adb shell input tap $XY; return 0; fi
    adb shell input swipe 220 330 220 170 300; sleep 1
  done
  echo "::error::\"$1\" isn't on the screen"; return 1
}
on_screen() { # Looks further down too
  for _ in 1 2 3 4 5 6 7 8; do
    timeout 20 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
    if adb shell cat /sdcard/ui.xml | grep -q "$1"; then return 0; fi
    adb shell input swipe 220 330 220 170 300; sleep 1
  done
  echo "::error::\"$1\" isn't on the screen"; FAILED=1
}
adb shell am start -W -n $APP/.MainActivity
sleep 8
tap_text "Get Started"
shot 02-home 6
tap_text "Health sync"
shot 03-health 5
adb shell input keyevent BACK; sleep 2
tap_text "Settings"
shot 04-settings
adb shell input swipe 220 330 220 100 300; adb shell input swipe 220 330 220 100 300; shot 04-settings-down
adb shell input keyevent BACK; sleep 2
# What the watch says it can measure: the app's own screen, asking this virtual watch
adb shell am start -W -n $APP/.MainActivity -a $APP.CAN >/dev/null; shot 04-this-watch 10
on_screen "kinds of workout"
adb shell input keyevent BACK; sleep 2
for _ in 1 2 3 4 5; do adb shell input swipe 220 170 220 350 200; done; sleep 1
# Pairing starts the service that holds the Bluetooth link
tap_text "Connect"; shot 07-pairing 5
tap_text "Start Pairing"; shot 08-waiting 8
timeout 20 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
adb shell cat /sdcard/ui.xml | grep -c "Ready to Pair" || { echo "::error::The pairing screen didn't change"; FAILED=1; }
adb shell am start -n $APP/.ui.MediaActivity; shot 05-music
adb shell am start -n $APP/.ui.CameraRemoteActivity; shot 06-camera
adb shell am start -n $APP/.ui.RestTimerActivity; shot 09-timer
# The heart rate limits: the screen, and a high limit picked, so the readings from here on are checked against it
adb shell am start -n $APP/.ui.WorkoutActivity; sleep 4
tap_text "Heart alerts"; shot 09-heart-alerts
tap_text "High, at rest, higher"; sleep 1
adb shell input swipe 220 170 220 350 200; shot 09-heart-alerts-on 2
on_screen 'text="100"'
# Back to the menu, then out of it: the next look at the menu has to start from its top
adb shell input keyevent BACK; sleep 2
adb shell input keyevent BACK; sleep 2
# The heart rate for gym machines, turned on: the workout below then tries to offer it. A virtual watch
# has nobody to read it, so this shows only that a workout still records with it on.
adb shell am start -n $APP/.ui.WorkoutActivity; sleep 4
tap_text "Heart rate to machines"; shot 09-heart-rate-out
tap_text "Send heart rate"; shot 09-heart-rate-out-on 2
adb shell input keyevent BACK; sleep 2
adb shell input keyevent BACK; sleep 2
# A real workout, with the virtual watch's made-up heart rate
adb shell am start -n $APP/.ui.WorkoutActivity; shot 11-workout-menu
tap_text "Strength"; shot 11-workout-running 25
adb shell dumpsys activity services $APP | grep -A12 WorkoutService | grep -q isForeground=true || { echo "::error::The workout isn't recording"; FAILED=1; }
tap_text "Set done"; shot 11-workout-set
tap_text "Pick exercise ›"; shot 11-workout-exercise
tap_text "Bench press"; shot 11-workout-set-picked
tap_text "More weight"; sleep 1; tap_text "More weight"
tap_text "Save, rest 1:30"; shot 11-workout-rest
tap_text "Pause"; shot 11-workout-paused 4
tap_text "End workout"; shot 11-workout-summary 7
adb shell input swipe 220 330 220 80 1000; adb shell input swipe 220 330 220 80 1000; shot 11-workout-summary-sets 2
# The Today tile, through Wear OS's own debug hook. Nothing fails if this system image doesn't have it.
TILE=$(adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation add-tile --ecn component $APP/.tile.TodayTileService 2>&1 || true)
echo "$TILE"
INDEX=$(echo "$TILE" | grep -o 'Index=\[[0-9]*\]' | grep -o '[0-9]*' | head -1 || true)
if [ -n "$INDEX" ]; then
  # Tiles are a slow swipe to the left of the watch face; a quick one does nothing on this image, and a
  # second press of the home button would open the list of apps instead.
  adb shell input keyevent HOME; sleep 4
  adb shell input touchscreen swipe 440 227 20 227 500; shot 12-today-tile 6
  adb logcat -d | grep -E "Error getting tile contents" | grep wristlink && { echo "::error::A tile couldn't be drawn"; FAILED=1; } || true
fi
# Sample content, from the debug build
adb install -r "$DEMO"
for s in welcome home music call talking camera timer connecting paired workout-menu workout workout-rest workout-paused workout-target workout-set workout-set-body workout-exercise workout-summary workout-history workout-plan workout-plan-rest workout-plan-long workout-plan-done workout-plan-set workout-summary-plan workout-plan-preview workout-set-try workout-best workout-summary-best heart-alerts heart-rate-out; do
  adb shell am start -W -n $APP.debug/$APP.demo.DemoActivity -e screen $s >/dev/null
  shot "10-sample-$s"
done
# Further down the sample summary: the sets by exercise
adb shell am start -W -n $APP.debug/$APP.demo.DemoActivity -e screen workout-summary >/dev/null; sleep 2
for _ in 1 2 3; do adb shell input swipe 220 330 220 80 1000; done; shot 10-sample-workout-summary-sets 2
# The plans in the menu are below the rings
adb shell am start -W -n $APP.debug/$APP.demo.DemoActivity -e screen workout-menu-plans >/dev/null; sleep 2
adb shell input swipe 220 330 220 120 1000; shot 10-sample-workout-menu-plans 2
# A workout that follows a plan, for real: the plans are put where the iPhone app's would be, then the
# screens are the app's own. Each step has to say where the plan is.
for p in BODY_SENSORS ACTIVITY_RECOGNITION POST_NOTIFICATIONS BODY_SENSORS_BACKGROUND; do
  adb shell pm grant $APP.debug android.permission.$p || echo "not granted: $p"
done
adb shell am start -W -n $APP.debug/$APP.demo.DemoActivity -e screen plans-live >/dev/null; sleep 2
adb shell am start -W -n $APP.debug/$APP.ui.WorkoutActivity >/dev/null; sleep 5
# A plan shows what it asks for first, and starts from there
tap_text "Push day"; shot 13-plan-preview
on_screen "Incline press"
adb shell input swipe 220 170 220 350 200; adb shell input swipe 220 170 220 350 200; sleep 1
tap_text "Start"; shot 13-plan-running 25
on_screen "Bench press 1/4"
tap_text "Set done"; shot 13-plan-set
on_screen "Bench press"; on_screen "62.5"; on_screen "set 1/4"
tap_text "Save, rest 1:30"; shot 13-plan-rest
on_screen "Bench press 2/4"
for _ in 2 3 4; do tap_text "Set done"; sleep 1; tap_text "Save, rest 1:30"; sleep 2; done
on_screen "Incline press 1/3"
tap_text "Set done"; shot 13-plan-set-next
on_screen "Incline press"; on_screen "42.5"; on_screen "set 1/3"
tap_text "Cancel"; sleep 1
tap_text "Pause"; sleep 3
tap_text "End workout"; shot 13-plan-summary 7
adb shell input swipe 220 330 220 120 1000; shot 13-plan-summary-down 2
on_screen "4 of 13 planned sets done"
adb logcat -d | grep -A3 "Health recording couldn't be changed" && { echo "::error::Health recording failed"; FAILED=1; }
adb logcat -d | grep -A6 "Couldn't count the day's effort" && { echo "::error::The day's effort couldn't be counted"; FAILED=1; }
adb logcat -d | grep -A6 "Couldn't check the heart rate limits" && { echo "::error::The heart rate limits couldn't be checked"; FAILED=1; }
adb logcat -d | grep "HealthListener: Heart rate" || echo "No heart rate notice on the virtual watch this time (it needs ten minutes above the limit at rest)"
adb logcat -d | grep -A6 "Couldn't offer the heart rate to machines" && { echo "::error::Offering the heart rate to machines went wrong"; FAILED=1; }
echo "The heart rate for machines, on the virtual watch:"; adb logcat -d | grep -E "HeartRateBroadcast|how often the heart rate comes|Heart rate every few seconds|keeps its own pace" | sed 's/^.*\(HeartRateBroadcast\|WorkoutService\): /  /' | head -20 || true
SERVICES=$(adb shell dumpsys activity services $APP | grep -E 'ServiceRecord|isForeground' || true)
echo "$SERVICES"
[[ "$SERVICES" == *isForeground=true* ]] || { echo "::error::The link service isn't running"; FAILED=1; }
adb logcat -d > shots/log.txt
grep -E "WorkoutService|HealthRecorder|HealthListener|HealthLinkServer|WristLinkService|ConnStateMachine|BleAdvertiser|AndroidRuntime" shots/log.txt | tail -60 || true
echo "What this virtual watch says it can measure:"; grep WristLinkCan shots/log.txt | sed 's/^.*WristLinkCan: //' | cut -c1-400 | head -150 || true
if grep -q "FATAL EXCEPTION" shots/log.txt && grep -A3 "FATAL EXCEPTION" shots/log.txt | grep -q $APP; then
  echo "::error::The app crashed"; grep -A30 "FATAL EXCEPTION" shots/log.txt | head -60; exit 1
fi
adb shell pidof $APP
exit ${FAILED:-0}
