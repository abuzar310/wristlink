# Install WristLink

You need the watch, the iPhone and a Windows computer, all on the same Wi-Fi. The watch does not have to be reset.

Get the files from the [latest release](https://github.com/abuzar310/wristlink/releases/tag/latest).

## 1. The watch

1. On the computer, download **Install-on-watch.bat** and double-click it. If Windows warns that it doesn't know the
   file, choose **More info**, then **Run anyway**.
2. Follow what it says. It tells you which three settings to open on the watch, then asks for the address and the
   6-digit code that the watch shows.

## 2. The iPhone

Install **WristLink-iphone.ipa** the way you installed your last app: Sideloadly, SideStore or xtool.

If the iPhone says the developer isn't trusted: **Settings > General > VPN & Device Management**, tap your Apple ID,
**Trust**.

## 3. Connect them

1. If an Android phone is linked to the watch, turn that phone's Bluetooth off first. The watch can stay hidden from
   the iPhone while it's connected there.
2. On the watch: open **WristLink**, allow what it asks, tap **Connect**, then **Start Pairing**.
3. On the iPhone: open **WristLink** and tap **Connect watch**. Tap **Pair**, then **Allow** for notifications.
4. On the watch: **WristLink > Health sync**. Allow the sensors, and choose **All the time** for heart rate.
5. To talk on the watch: iPhone **Settings > Bluetooth**, and tap the watch if it says Not Connected.

Send yourself a message to try it.

## Good to know

- **After 7 days**, with a free Apple ID, the iPhone app stops opening until you refresh or reinstall it.
  Notifications, calls and music don't go through that app, so they should carry on.
- **Apple Health** may not work with a free Apple ID, because some sideloading tools leave out the permission it needs.
  The app tells you if that happened, and shows how to copy the readings with Shortcuts instead.
- **A newer watch app**: run Install-on-watch.bat again. It asks before it removes the old one, and you allow the
  permissions again.
- **Replying to messages** from the watch isn't possible. iOS doesn't let other makers' watches do it.
- **The Coach** tab is optional. It needs your own Claude API key from platform.claude.com, and sends a summary of
  your readings to Anthropic only when you ask it something. Without a key nothing leaves the iPhone.

<details>
<summary>Without a computer, or on a Mac or Linux</summary>

Turn on Wireless debugging on the watch (Settings > Developer options), open **Pair new device**, then:

```
adb pair <address and port from Pair new device> <code>
adb connect <address and port from Wireless debugging>
adb install -r WristLink-watch.apk
```

ADB Client, an open-source iPhone app, can do the same. The "Watch installer for iPhone" workflow builds it from source.

</details>
