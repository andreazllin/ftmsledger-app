# ftmsLedger

A native SwiftUI app for iPhone and iPad that logs kilometres, time, speed, and incline from an under-desk walking pad over Bluetooth (Fitness Machine Service `0x1826`). Walks stay on the phone. No account.

Implementation plan: [PLAN.md](PLAN.md).

## Layout

| Path | What |
| --- | --- |
| `Packages/FTMSKit` | Parser, session engine, distance and incline math, control-point codec, simulator, Y5 replay. Swift standard library only, so `swift test` runs on Linux. |
| `App/project.yml` | XcodeGen spec. `App/ftmsLedger.xcodeproj` is generated from it and committed. Scheme `ftmsLedger`. |
| `App/ftmsLedger` | SwiftUI app: CoreBluetooth central (`PadCentral`), replay transport, SwiftData store, Walk / History / Settings, goals and streaks, CSV/JSON export and import, belt control, Apple Health, Strava, the Siri intent. |
| `App/ftmsLedgerWidgets` | WidgetKit extension: today's distance and the week (Home and Lock Screen), and the walk's Live Activity. |
| `App/Shared` | Code compiled into both the app and the widget extension. |
| `.github/workflows/build-unsigned-ios.yml` | Tests `FTMSKit` on Linux, builds the tests, and uploads an unsigned IPA (`gh.it.andrealin.ftmsledger`). |

## Develop

```sh
scripts/test-core.sh                 # swift test for FTMSKit
brew install xcodegen
cd App && xcodegen generate          # after adding a file under App/
open App/ftmsLedger.xcodeproj
```

Launch arguments: `-replay` swaps the Bluetooth central for the captured Y5 replay, `-replay-speed 8` runs it faster, and `-ui-testing` keeps the store in memory.

The unsigned Actions IPA has no signature and no entitlements. Re-sign it (AltStore, Sideloadly) to install it. A build signed in Xcode uses `it.andrealin.ftmsledger` and needs the HealthKit and App Groups (`group.it.andrealin.ftmsledger`) capabilities on your team; Apple Health, the widgets' data, and the Live Activity only work from that build.

Strava is optional and uses your own API application: create one at strava.com/settings/api with the callback domain `localhost`, then enter its Client ID and Secret in Settings → Strava.

Belt control is off by default and stays unavailable until Settings → Walking Pad → Control Bring-Up (PLAN.md section 13.5) has passed on your pad.

Settings → Walking Pad → Pad Check shows what the pad reports and records raw notifications into `Documents/Recordings` in the `FTMSKit` fixture format. Share a recording to add it under `Packages/FTMSKit/Tests/FTMSKitTests/Fixtures`, or replay it as a practice walk.
