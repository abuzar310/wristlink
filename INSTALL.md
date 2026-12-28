# Install WristLink

You need the Galaxy Watch, the iPhone, and both on the same Wi-Fi. No reset of the watch.

Files are on the [latest release](../../releases/tag/latest). Open that page in Safari on the iPhone, signed in to
GitHub, and download:

- `WristLink-iphone.ipa`: the iPhone app
- `Watch-installer-iphone.ipa`: ADB Client, which puts the watch app on the watch from the iPhone
- `WristLink-watch.apk`: the watch app

## 1. iPhone

Install the two `.ipa` files the way you installed your last app (SideStore, Sideloadly or xtool).
A free Apple ID allows three sideloaded apps at a time. The installer can be deleted once the watch app is on.

## 2. Watch app

On the watch:

1. **Settings > About watch > Software information**, tap **Software version** until it says developer mode is on.
2. **Settings > Developer options**: turn on **ADB debugging**, then **Wireless debugging**.
3. In **Wireless debugging**, tap **Pair new device**. Leave that screen open.

On the iPhone, in **ADB Client**:

4. Under **Discovered on network**, tap the pairing entry (or type the address and port from the watch), enter the
   6-digit code and tap **Pair**.
5. Connect: tap the watch under **Discovered on network**, or type the address and port that the main
   Wireless debugging screen shows. This port is a different one from the pairing port.
6. **Apps**, the menu at the top, **Install APK…**, choose `WristLink-watch.apk`, **Install**.

With a computer instead:

```
adb pair <address:port from Pair new device> <code>
adb connect <address:port from Wireless debugging>
adb install -r WristLink-watch.apk
```

Turn **Wireless debugging** off again afterwards.

## 3. Connect them

1. If an Android phone is linked to the watch, turn that phone's Bluetooth off. The watch hides from the iPhone
   while it's connected there.
2. On the watch: open **WristLink**, allow what it asks, **Connect**, **Start Pairing**.
3. On the iPhone: open **WristLink**, **Connect watch**. Tap **Pair**, then **Allow** for notifications.
4. On the watch: **WristLink > Health sync**, allow the sensors, and choose **All the time** for heart rate.
5. For calls on the watch: iPhone **Settings > Bluetooth**, and tap the watch if it says Not Connected.

Send yourself a message to try it.

## Good to know

- Installing a newer watch app: uninstall the old one on the watch first, then repeat step 2, and allow its permissions
  again.
- With a free Apple ID the iPhone app stops opening after 7 days until you refresh it. Notifications, calls and music
  don't use the iPhone app, so those carry on.
- Apple Health: some sideloading tools leave Apple's health permission out. The app says so if that happens, and shows
  how to copy the readings with Shortcuts instead.
- Replying to messages from the watch isn't possible: iOS doesn't let other makers' watches do it.
