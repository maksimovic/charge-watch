# Charge Watch

A macOS menu bar app that tells you when your Mac is plugged in but not really charging.

A damaged USB-C cable can make the charger drop out every few seconds, or fall back to basic USB-C power (5 V, 15 W). macOS still shows the charger as connected, so the battery can stall or even drain while plugged in. Charge Watch catches that and notifies you.

## What it shows

The menu bar icon:

- **Plug (grey):** on battery
- **Green bolt:** charging normally, full, or held at macOS's charge limit
- **Orange bolt:** charging, but slowly or not at all
- **Red warning:** a charger problem, with a notification

Red states:

- **Charger fell back to basic power:** the full-power handshake failed and the charger gives only 15 W.
- **Charger keeps dropping out:** the connection changed 8 or more times in 45 seconds, over at least 30 seconds.
- **Plugged in but losing charge:** the battery has been draining for a minute with a charger under 45 W.

Orange states: plugged in but not charging below 79%, charging at under 15 W below 80%, or the laptop using more than a full-power charger gives. When the battery controller reports that macOS is holding the charge at your charge limit, the icon stays green at any percentage.

The menu lists the charger's name and power, the watts coming in, the laptop's own use, the battery level and current, and recent connection changes. It also has **Start at Login** and **Notifications** toggles.

## Requirements

- macOS 13 or later
- A Mac with a battery

Tested on a 14" MacBook Pro (M1 Pro). Builds include Intel code, but it hasn't been tested on an Intel Mac.

## Install

Download the `.dmg` from Releases, open it and drag **Charge Watch** to Applications.

Current builds aren't notarized. On first open macOS blocks the app: go to System Settings → Privacy & Security and click **Open Anyway**.

## Build

The Xcode Command Line Tools are enough.

```sh
./build.sh              # build/Charge Watch.app, Apple silicon + Intel
./build.sh --install    # also copy it to ~/Applications and start it
./build.sh --package    # also create a .zip and a .dmg in dist/
```

Signed and notarized release, with an Apple Developer ID certificate:

```sh
xcrun notarytool store-credentials charge-watch    # once
./build.sh --sign "Developer ID Application: Your Name (TEAMID)" --notarize charge-watch
```

## How it works

- macOS notifies the app the moment the power source or the charger details change, so drop-outs are seen as they happen.
- While plugged in, it also reads the charger and battery figures every 10 seconds, about as often as the battery controller updates them.
- It uses two undocumented macOS details: the `com.apple.system.powermanagement.poweradapter` notification and the `AppleSmartBattery` registry entry, including the battery controller's not-charging reason. A future macOS update may change them.

## License

MIT, see [LICENSE](LICENSE).
