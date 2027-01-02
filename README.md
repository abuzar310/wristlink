# WristLink

Connects a Samsung Galaxy Watch (Wear OS) to an iPhone.

- **Watch app** (`watch/`): iPhone notifications, calls, music controls and a camera remote, over Bluetooth, using the
  services iOS has built in (ANCS and AMS). A workout mode with heart rate zones, an effort score, and sets noted
  with their exercise and weight, which can follow a plan from the iPhone app set by set. A set that beats every
  one before it is said so, a weight to try is suggested when the last time went well, and each exercise can have
  its own rest. The day's effort counts the workouts and what the heart does outside them. Heart alerts, off until
  a limit is picked, tell of a heart rate that stays high at rest or low. If turned on, a workout offers the heart
  rate to gym machines over the standard Bluetooth Heart Rate service. A Today tile with steps, calories, effort
  and recovery.
  Settings lists what the watch itself says an app can measure on it. Based on
  [WatchBridge](https://github.com/WasThatRudy/watchbridge).
- **iPhone app** (`ios/`): pairs the watch, collects its heart rate, steps, distance, floors, sleep, calories and
  workouts, works out a recovery estimate from the nights and how much effort suits the day, and keeps the best set
  of every exercise, with the weight to try next. Workout plans are written here (exercise, sets, reps, weight) and
  sent to the watch. A week report sets each week against the one before: workouts, effort, recovery, sleep, steps,
  the sets each group of muscles got, and new bests. While a workout runs on the watch, the Workouts tab shows it
  as it goes: heart rate, zone, time, calories and effort. It copies the readings and the workouts (not the
  calories) to Apple Health where the app's signature allows it.
- **Coach** (in the iPhone app, optional): answers questions about the readings with Claude, and writes workout
  plans when asked, on the user's own Claude API key. See [What leaves the iPhone](#what-leaves-the-iphone).

**To install, see [INSTALL.md](INSTALL.md).**

## Building

GitHub Actions does it. A push that changes `watch/` or `ios/` builds that app and replaces it on the
[latest release](../../releases/tag/latest). iPhone builds use a GitHub Mac, whose minutes count ten times against the
free allowance.

No signing key is kept in this repository. Each watch build is signed with a new throwaway key, so before installing a
newer watch app, uninstall the old one. To have updates install over the old app, make a key once and add it under
**Settings > Secrets and variables > Actions**:

```
keytool -genkeypair -keystore watch.keystore -storetype PKCS12 -alias wristlink -keyalg RSA -keysize 3072 -validity 12000 -dname "CN=WristLink"
base64 -w0 watch.keystore
```

`KEYSTORE_BASE64` is what the second line prints, `KEYSTORE_PASSWORD` the password you chose.

## What has been tested

The builds, the unit tests, and that both apps open and show their screens in emulators. The emulators have no
Bluetooth, so pairing, notifications, calls, music, health sync and the workout as it goes have to be tried on the real
watch and iPhone, and the heart rate for gym machines with a real machine. Heart alerts are tested as a rule against
made-up readings: how often a real watch measures at rest decides how soon one comes. The
builds have no Claude API key, so the Coach's requests and the reading of its answers are tested against sample
answers, not against Anthropic.
WatchBridge, the base of the watch app, was tested by its authors on a Galaxy Watch7.

## How the two talk

The watch is the Bluetooth server for health readings; `HealthLinkProtocol.kt` describes the messages and
`ios/WristLink/Protocol.swift` mirrors it. Both sides test against the same bytes. Readings leave the watch only after
the iPhone has confirmed it stored them. When it asks, the iPhone app says which record types it knows, and the watch
keeps the others: an app can confirm only what it can store. Workout plans go the other way, in pieces with a
checksum, and the watch answers with the checksum of the plans it keeps, so the iPhone app sends them only when they
differ and knows when a watch app is too old to take them. The workout as it goes is asked for by the iPhone app
for less than a minute at a time, and only while its Workouts tab is in front: the watch then measures the heart
rate every few seconds with its screen off too, which costs battery, and stops by itself when nobody asks any more.

## What leaves the iPhone

Nothing, unless the Coach is asked. WristLink has no account and no server: readings go from the watch to the iPhone
over Bluetooth and stay in the app, and in Apple Health if that is turned on. The week report is worked out on the
iPhone, and its reminder is a notification the iPhone makes by itself.

The Coach is off until the user pastes in their own Claude API key, which is kept in the iPhone's Keychain only. Each
question they then ask goes to Anthropic's API with a summary in words: today's recovery, the last seven days, the
workouts of two weeks, the best sets and the workout plans. Asking it for plans sends the same, with what the plans
are to be for and the list of exercises. The app shows that exact text under **See What's Sent**, and the plans it
gets back are saved only if the user keeps them. No model is named in
the code: the app asks Anthropic which models the key can use and takes the newest of the opus line, unless the user
picks another. Anthropic bills the key's account for each question. The recovery and effort numbers are WristLink's own
estimates, and the Coach's answers and plans are suggestions, not medical advice.

## What leaves the watch

The watch app sends nothing to the internet except to fetch the icons of iPhone apps from the App Store. Readings go
to the paired iPhone only, over a link that needs the pairing.

One thing is open to others, and is off until it is turned on under Workout, Heart rate to machines: during a workout
the watch then offers the heart rate over the standard Bluetooth Heart Rate service, as a chest strap does. That
service has no pairing, so any device in range can read the heart rate for as long as such a workout runs. The paired
iPhone can be one of them: iOS takes a paired device with this service for a heart rate monitor, as it does a chest
strap, and may then save what it reads in Apple Health. It has not been tried with a real machine yet.

## Licence

MIT parts and their notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
