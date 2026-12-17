# Charge Watch

A macOS menu bar app that tells you when your Mac is plugged in but not really charging.

A damaged USB-C cable can make the charger drop out every few seconds, or fall back to basic USB-C power (5 V, 15 W). macOS still shows the charger as connected, so the battery can stall or even drain while plugged in. Charge Watch catches that and notifies you.

<p>
  <a href="docs/menu-2.png"><img src="docs/menu-2.png" width="430" alt="Charge Watch menu while charging normally"></a>
  <a href="docs/menu.png"><img src="docs/menu.png" width="370" alt="Charge Watch menu on battery"></a>
</p>

## What it shows

The menu bar bolt:

- **Grey:** on battery
- **Green:** charging normally, full, or held at macOS's charge limit
- **Orange:** charging, but slowly or not at all
- **Red warning:** a charger problem, with a notification

Red states:

- **Charger fell back to basic power:** the full-power handshake failed and the charger gives only 15 W.
- **Charger keeps dropping out:** the connection changed 8 or more times in 45 seconds, over at least 30 seconds.
- **Plugged in but losing charge:** the battery has been draining for a minute with a charger under 45 W.

Orange states: plugged in but not charging below 79%, charging at under 15 W below 80%, or the laptop using more than a full-power charger gives. When the battery controller reports that macOS is holding the charge at your charge limit, the icon stays green at any percentage.

The menu lists the charger's name and power, the watts coming in, the laptop's own use, the battery level and current, and recent connection changes. It also has **Start at Login** and **Notifications** toggles, and an **Update available** line when a new version is out. Both are your choice: the app never adds itself to Login Items on its own.

## Requirements

- macOS 13 or later
- A Mac with a battery

Tested on a 14" MacBook Pro (M1 Pro). Builds include Intel code, but it hasn't been tested on an Intel Mac.

## Install

Download the `.dmg` from [Releases](https://github.com/maksimovic/charge-watch/releases), open it and drag **Charge Watch** to Applications.

Or with Homebrew. The tap has to be trusted once, because it is not one of Homebrew's own:

```sh
brew tap maksimovic/tap
brew trust maksimovic/tap
brew install --cask charge-watch
```

Either way, macOS blocks the first open; see below.

### Why macOS blocks it on first open

The app isn't signed with an Apple Developer ID, which costs $99 a year, more than this app is worth to its author. So macOS refuses to open it the first time. Either:

- open it once, then go to System Settings → Privacy & Security and click **Open Anyway**:

  <a href="docs/open.png"><img src="docs/open.png" width="480" alt="Privacy & Security settings saying Charge Watch was blocked, with the Open Anyway button"></a>

- or in Terminal: `xattr -d com.apple.quarantine "/Applications/Charge Watch.app"`

What you get instead of a signature:

- The app runs in the macOS App Sandbox. It cannot read your files. Its one extra entitlement lets it connect out, which it uses only for the update check below.
- Every release is built by [GitHub Actions](.github/workflows/release.yml) from the tagged source, with SHA-256 sums attached to the release.
- The whole app is under a thousand lines of Swift. Read it.

## Updates

Once a day the app asks GitHub for the latest release. When a newer one is out, the menu shows **Update available**, which opens the release page. Nothing is downloaded or installed by the app, and the request carries no data about you or your Mac beyond what any web request does.

With Homebrew, update with `brew upgrade charge-watch`. A new version is a new download, so macOS blocks its first open the same way as the first install.

## Build

The Xcode Command Line Tools are enough.

```sh
./build.sh               # build/Charge Watch.app, Apple silicon + Intel
./build.sh --install     # also copy it to ~/Applications and start it
./build.sh --package     # also create a .zip and a .dmg in dist/
swift test               # rules tests
```

With the Command Line Tools alone, `swift test` cannot find the Swift Testing macros; pass their location:

```sh
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

The script also takes `--sign` and `--notarize` for anyone with a Developer ID certificate; see `./build.sh --help`. The app icon is drawn by `Tools/make-icon.swift`; the committed `Resources/ChargeWatch.icns` is its output.

## How it works

- macOS notifies the app the moment the power source or the charger details change, so drop-outs are seen as they happen.
- While plugged in, it also reads the charger and battery figures every 10 seconds, about as often as the battery controller updates them.
- After sleep, or any gap of more than three minutes between readings, the timers behind the warnings start again, so a stale reading from before sleep can't trigger a warning on wake.
- It uses two undocumented macOS details: the `com.apple.system.powermanagement.poweradapter` notification and the `AppleSmartBattery` registry entry, including the battery controller's not-charging reason. A future macOS update may change them.

## License

MIT, see [LICENSE](LICENSE).
