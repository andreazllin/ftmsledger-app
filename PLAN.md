# ftmsLedger implementation plan

Status: the MVP, Next, Control, and Later phases are implemented, except the proprietary-protocol fallbacks (FitShow `FFF0`, WalkingPad `FE00`, KingSmith `0x1234`), which by this plan's own rule wait for a pad that needs them and a recorded GATT table. Everything that touches the real belt is unverified until the checklists in [13.3](#133-real-device-checklist-nrf-connect-then-the-app) and [13.5](#135-control-bring-up-checklist) are done; the Settings control toggle still ships off. HealthKit, the App Group widgets, Strava, and the Live Activity are exercised from a build signed in Xcode.

This revision replaces the Expo plan. **ftmsLedger** (that casing in every user-visible string, type name, and comment) is a native SwiftUI app for iPhone and iPad. It logs kilometres, time, speed, and incline from an under-desk walking pad over Bluetooth Low Energy, using the Bluetooth SIG Fitness Machine Service, so the owner can keep her km without a vendor app.

The device facts below were added on 3 December 2026, after the pad arrived. The stack is unchanged: SwiftUI, CoreBluetooth, a Swift-only `FTMSKit`, SwiftData. What changed is the protocol, the session rules, HealthKit, and the milestones, which are now tightened around a captured HomeFitnessCode Y5. Belt control is part of the product and stays gated: the capture subscribed to Treadmill Data only, and no control command has been sent.

Pinned for this revision (30 November 2026; device facts 3 December 2026), following [LocalScale](https://github.com/andreazllin/localscale-app):

| Choice | Pin |
| --- | --- |
| Language | Swift 6, strict concurrency (`SWIFT_STRICT_CONCURRENCY = complete`) |
| UI | SwiftUI, stock components and semantic styles |
| Deployment | iOS 18 and iPadOS 18 |
| Bluetooth | CoreBluetooth |
| Store | SwiftData (`VersionedSchema` + `SchemaMigrationPlan`) |
| Charts | Swift Charts |
| Lock Screen and Home Screen | WidgetKit and ActivityKit |
| Siri and Shortcuts | App Intents |
| Health | HealthKit, write-only, later |
| Project | XcodeGen `App/project.yml`, committed `App/ftmsLedger.xcodeproj`, scheme `ftmsLedger` |
| Testable core | Local package `Packages/FTMSKit` |
| CI toolchain | Swift 6.4.3 on Ubuntu 24.04; Xcode 26.5 on `macos-26` |
| Bundle id, signed in Xcode | `it.andrealin.ftmsledger` |
| Bundle id, unsigned Actions archive | `gh.it.andrealin.ftmsledger` |

The unsigned id is the one to treat as the public suggestion. It matches LocalScale, where a build signed in Xcode uses `it.andrealin.localscale` and the Actions archive overrides the id to `gh.it.andrealin.localscale` so the two installs can sit side by side. The display name is `ftmsLedger` in both.

## 1. Goals

- [ ] Show walked distance in kilometres, taken from the pad, without the HomeFitnessCode app, FitShow, Kinomap, or any other vendor app.
- [ ] Record each walk as a session: distance, moving time, elapsed time, time-weighted speed, expended energy when the pad sends it, and incline as a first-class metric.
- [ ] Start and stop a session from the belt itself, with a manual override. Counters may already be non-zero when the app connects mid-session; the session stores deltas.
- [ ] Survive a counter reset, a brief disconnect, a distance counter that steps in 10 m increments, and pads that only publish distance while the belt is moving.
- [ ] Show running totals for today, this week, this month, and all time.
- [ ] Keep every workout on the phone. No account.
- [ ] Write a finished walk to Apple Health: an indoor walking or running workout, with distance, active energy, duration, and elevation when incline is actually known.
- [ ] Start, stop, and pause the belt, and set speed and incline, through the Fitness Machine Control Point, after a careful bring-up. The logging connection does not write that characteristic.
- [ ] Feel like a system app: stock SwiftUI, Dynamic Type, light and dark mode, VoiceOver, and the iPad sidebar.
- [ ] Be developable without the belt powered, by replaying the captured Y5 bytes and by a simulator that emits FTMS payloads. Both run in `swift test` on Linux.

The pad on the desk is a HomeFitnessCode Y5 flat walking pad, sold by Bricobravo in Italy. The vendor company is Yeehan Tech. The EU listing is 1–10 km/h, 0–15% motorised incline from a remote, 150 kg, and an LED for time, speed, kcal, distance, and incline. The step size of that incline is not confirmed (a continuous range, or about 15 levels). The official app is a uni-app / DCloud client. It reads the FTMS treadmill characteristic and its history keeps the last instantaneous speed, with no incline worth trusting and with no Apple Health, Strava, or CSV export. That gap is why ftmsLedger exists. Another pad is in scope for the first release only when it exposes Fitness Machine Service `0x1826`. Kinomap or FitShow compatibility stays a hint, not proof.

## 2. Non-goals

- Android, a web client, watchOS, and a Mac app. The package still compiles on macOS and Linux so the parser can be tested there.
- Outdoor GPS runs, route maps, or step counting from the phone.
- A separate heart-rate strap. If the pad includes heart rate inside Treadmill Data, store it. Pairing a second sensor is out of scope.
- Invented calories. Show expended energy only when the pad sends it.
- Accounts, cloud backup, social features, analytics, or Health Connect.
- Writing the Control Point during the logging MVP. Start, stop, speed, and incline wait for the bring-up in [Control Point](#89-control-point-0x2ad9). Until that checklist passes, the connection only reads.
- FitShow `FFF0`, KingSmith, or other proprietary protocols in the first release. The Y5 also exposes vendor services; ftmsLedger does not subscribe to them.
- A promise that iOS will keep logging with the screen locked. See [Background behaviour](#12-background-behaviour).
- Treating a model-number string that starts with `y` as a request for miles. The official app does that. ftmsLedger does not.
- Hiding incline, or writing elevation to Health, just because one capture read 0%. See [Incline](#811-incline).

## 3. User stories

- As the owner, I want today's kilometres on the Walk tab when I open ftmsLedger, so I do not open a vendor app to know what I walked.
- As the owner, I want the session to begin when the belt starts and to end when the belt has stayed stopped, so a walk is logged even if I forget to tap start.
- As the owner, I want a short pause (tying a shoe, picking up a glass) to pause the moving clock without splitting the walk into two sessions.
- As the owner, I want a Bluetooth blip to reconnect into the same session, without double-counting the metres already walked and without losing them.
- As the owner, I want a correct distance even when the pad reports distance only while the belt is moving, or resets its counter every time the belt stops.
- As the owner, I want incline recorded whenever Treadmill Data carries it, including a reported 0%, and I want the screen to say when that 0% has not yet been checked against the remote.
- As the owner, I want the screen to omit incline only when the pad never sends the field.
- As the owner, I want the kcal and the minutes of this visit, not the totals the pad had already accumulated before ftmsLedger connected.
- As the owner, I want speed in kilometres per hour or miles per hour from Settings. The pad's own speed field is always km/h.
- As the owner, I want week, month, and all-time kilometres, plus a simple goal and streak, so the daily number has a context.
- As the owner, I want to export one walk or the whole history as CSV or JSON, and to import a file I exported earlier.
- As the owner, I want a finished walk in Apple Health, written once, as an indoor walk or run, with distance, energy, duration, and elevation when incline is known.
- As the owner, I do not want an account, and I do not want the app to upload anything unless I later opt in to Strava.
- As the owner, I want a replay of the captured walk, and a simulated pad, so the live screen and the totals work with the belt off.
- As the owner, I want to ask Siri how far I walked today, and I want today's kilometres on the Home Screen and the Lock Screen.
- As the owner, once control has been tried on this pad and I turn it on, I want the phone to start, stop, pause, and set speed or incline, clamped to the range the pad advertises, with a stop control that still works if a speed command fails.

## 4. Feature phases

Each item is one of: **MVP**, **Next**, **Control**, or **Later**. MVP is the logging loop on the Y5, plus the replay and the simulator needed to build it. Next is the rest of the personal logbook and the system surfaces that read the log. Control is the Fitness Machine Control Point bring-up, which starts only after logging matches the belt. Later is HealthKit, the network, background restoration, or a pad that is not FTMS. HealthKit's mapping is specified now so that phase can be implemented without another research pass.

### 4.1 MVP

- [ ] XcodeGen project, committed `App/ftmsLedger.xcodeproj`, scheme `ftmsLedger`, Swift 6 strict concurrency.
- [ ] `Packages/FTMSKit`: parser, control-point codec, session engine, incline and elevation math, a replay of the captured Y5 payloads, and a simulator that emits Treadmill Data bytes. `swift test` passes on Linux.
- [ ] CoreBluetooth central in the app target: scan, connect, remember, and reconnect to a peripheral that exposes service `0x1826`. Prefer an advertisement that also contains the `SPAXV2WL` marker.
- [ ] Read Fitness Machine Feature (`0x2ACC`), Supported Speed Range (`0x2AD4`), and Supported Inclination Range (`0x2AD5`). On this pad those characteristics exist; the 3 December capture discovered them and did not read the values.
- [ ] Read Device Information (`0x180A`): manufacturer, model, serial, firmware, hardware, software. The model string is a label. It does not select miles.
- [ ] Subscribe to Treadmill Data (`0x2ACD`). Also subscribe to Fitness Machine Status (`0x2ADA`) and Training Status (`0x2AD3`). Both exist on this pad and were not subscribed in the capture.
- [ ] Onboarding, then tabs: Walk, History, Settings. On iPad, `.sidebarAdaptable`.
- [ ] Live session on the Walk tab: distance, speed in the owner's unit, moving time, elapsed time, session energy when the pad sends it, incline when the field is present (including a reported 0%), connection state.
- [ ] Time-weighted average speed, average speed from distance over moving time, time-weighted average incline, and session elevation, computed in `FTMSKit` and shown on session detail.
- [ ] Per-second sample storage, plus an extra sample when speed or incline changes inside that second.
- [ ] Auto start and auto stop from belt speed, with status opcodes used when the pad sends them.
- [ ] Manual start, pause, and stop.
- [ ] Session history, a chart, and a session detail screen.
- [ ] Totals for today, this week, this month, and all time, updated while a walk is in progress.
- [ ] Distance accumulator that handles a non-zero baseline at connect, counter resets, reconnects, 10 m distance steps, and speed integration when device distance is missing or frozen.
- [ ] SwiftData store, version 1, opened on launch.
- [ ] Permission prompt and a clear denied / Bluetooth-off empty state.
- [ ] Idle timer disabled during a session. `.sensoryFeedback(.success, trigger:)` when a session is saved.
- [ ] `#Preview` for light, dark, and the largest accessibility text size on every screen.

### 4.2 Next

- [ ] One daily kilometre goal and one weekly kilometre goal, edited from Settings.
- [ ] Streak: consecutive local days that contain a kept walk. Computed from sessions, and cached only as a display value.
- [ ] CSV and JSON export of one session or of all kept sessions, through `ShareLink` / `fileExporter`, and import through `fileImporter`.
- [ ] Discard prompt for an accidental nudge (default: under 20 m and under 45 s of moving time).
- [ ] Edit a saved distance when a pad counter was wrong. Mark the session as edited.
- [ ] Session notes.
- [ ] Home Screen and Lock Screen widgets: today's kilometres, and the week trend.
- [ ] Live Activity during a walk: Lock Screen banner and Dynamic Island, with a stale date so a frozen number does not look live.
- [ ] App Intent "How far did I walk today?" for Siri and Shortcuts.
- [ ] Milestone VoiceOver announcements (each whole kilometre, and a goal when one is set).

### 4.3 Control

Off until the logging MVP matches the belt, and off in Settings until the bring-up checklist passes. No control opcode has been sent to this pad. The official app does send start, stop, speed, and incline through `0x2AD9`.

- [ ] Enable indications on `0x2AD9` and notifications on `0x2ADA` before the first write.
- [ ] Bring-up, in order, with the owner off the belt for the first start: Request Control (`0x00`), Start or Resume (`0x07`), Stop (`0x08` / `0x01`), Pause (`0x08` / `0x02`), Set Target Speed (`0x02`), Set Target Inclination (`0x03`). One procedure at a time. Success is the indication, not the write response.
- [ ] Clamp every target to `0x2AD4` and `0x2AD5`, including the minimum increment. The published Y5 limits (1.0–10.0 km/h, 0–15%) are only a labeled fallback if a present characteristic cannot be read after a retry.
- [ ] Settings toggle, default off, behind a warning that the belt can move. Confirmation on the first Start of a connection. A Stop button that stays armed while the link is up, including while a set-speed procedure is open.
- [ ] On disconnect, drop local control permission, do not send Start on reconnect, and say that the belt may still be moving.
- [ ] The incline verification captures in [Incline](#811-incline): one with the remote, one with the app, once Set Target Inclination works.

### 4.4 Later

- [ ] Apple Health write of a completed walk, as specified in [HealthKit](#102-healthkit). Write-only. Retry-safe. The Settings toggle and the onboarding step ship with this phase.
- [ ] Optional Strava upload. The only networked feature. Off until the owner connects an account. Token in the Keychain.
- [ ] Best-effort CoreBluetooth state restoration so a walk can continue if iOS suspends the app. Documented as best-effort. `bluetooth-central` is useful once the phone is locked or pocketed, and it is still not part of the MVP Info.plist.
- [ ] FitShow service `FFF0` read path, only after a purchased pad lacks `0x1826` and nRF Connect shows `FFF0`.
- [ ] Other proprietary families (WalkingPad `FE00`, KingSmith `0x1234`) only under the same rule: a pad on the desk needs it, and the GATT table has been recorded.

### 4.5 Out of every phase unless a new plan says otherwise

- [ ] Reading the owner's existing Health data.
- [ ] Estimating calories from weight.
- [ ] Social features, leaderboards, or ads.
- [ ] Controlling the belt without an on-screen confirmation and a supported-range clamp.

## 5. Stack

### 5.1 SwiftUI on iOS 18

The app is a SwiftUI application with a deployment target of iOS 18 and iPadOS 18, the same floor as LocalScale. That floor covers SwiftData migrations, `Tab` plus `.tabViewStyle(.sidebarAdaptable)`, `.contentTransition(.numericText())`, `.sensoryFeedback`, Swift Charts accessibility descriptors, and `AccessibilityNotification.Announcement`.

Swift 6 with complete strict concurrency is set on the app target and on `FTMSKit`. Shared types in the package are `Sendable` values. The CoreBluetooth owner is `@MainActor`, because the central is created with a `nil` queue and its delegate callbacks arrive on the main thread. Parsed samples cross into `FTMSKit` as values. The session engine is a struct reducer with no actor of its own.

### 5.2 CoreBluetooth

CoreBluetooth is the central. There is no third-party BLE dependency.

`CBCentralManager` scans and connects. `CBPeripheral` discovers `0x1826`, reads feature and range characteristics, and subscribes to notifications. A larger ATT MTU is requested with `maximumWriteValueLength` awareness and the peripheral's negotiated MTU after `didConnect`. Control-point writes, when that phase exists, use write-with-response, and the control-point characteristic is subscribed for indications first.

The central lives in the app target (`PadCentral`), not in `FTMSKit`. LocalScale keeps its scanner inside `ScaleKit` behind `canImport(CoreBluetooth)`. ftmsLedger keeps the package free of Apple frameworks so `swift test` on Linux exercises every source file, with no `#if` around the parser. The app maps `Data` notifications into `FTMSKit` and maps engine output back onto SwiftData.

The Walk tab talks to a `PadTransport` in the app target. `CoreBluetoothPadTransport` is the real central. `ReplayPadTransport` feeds the captured Y5 payloads, or a synthetic scenario, on a timer. UI tests and the practice walk use the replay. There is no `CBPeripheralManager` mock: Linux cannot host one, and the byte fixtures already are the peripheral from `FTMSKit`'s point of view.

### 5.3 SwiftData

SwiftData is the store, for the same reason LocalScale uses it: `@Query` drives the lists, `VersionedSchema` plus `SchemaMigrationPlan` is the migration path, and the views stay on the framework the rest of Andrea's iOS apps already use.

The parser, the distance accumulator, and the simulator do not import SwiftData. They exchange value types. A walk of an hour is on the order of a few thousand sample rows. Years of that fit this store.

GRDB (SQLite) is the alternative if a shipped change cannot be expressed as a `MigrationStage`. The value types are the boundary, so a later swap replaces the app's store code and leaves `FTMSKit` alone. Writing `NSManagedObject` types by hand would duplicate the model SwiftData already persists. Start with SwiftData.

Schema version 1 is `FTMSLedgerSchemaV1`. The migration plan lists that schema and has an empty `stages` array until the first real migration, matching `LocalScaleSchemaV1`.

### 5.4 Swift Charts, WidgetKit, ActivityKit, App Intents, HealthKit

| Need | API | Phase |
| --- | --- | --- |
| History chart | Swift Charts `BarMark` and `LineMark`, plus `accessibilityChartDescriptor` | MVP |
| Home and Lock Screen widgets | WidgetKit, a Widget Extension target, SwiftUI views | Next |
| Walk on the Lock Screen and Dynamic Island | ActivityKit `Activity` and `ActivityContent`, stale date | Next |
| "How far did I walk today?" | App Intents | Next |
| Save a walk to Apple Health | HealthKit `HKWorkoutBuilder`, indoor `.walking` or `.running`, distance, active energy, duration, elevation metadata. See [HealthKit](#102-healthkit). | Later |
| Share and import | `ShareLink`, `fileExporter`, `fileImporter` | Next |
| Strava token | Keychain | Later |
| Session saved | `.sensoryFeedback(.success, trigger:)` | MVP |
| Screen stays awake | `UIApplication.shared.isIdleTimerDisabled` while the Walk tab is showing an active session | MVP |

HealthKit is linked only when that phase starts. The entitlements file gains `com.apple.developer.healthkit` in the same change. The unsigned Actions archive does not carry entitlements, so that feature is exercised from a build signed in Xcode. See [Continuous integration](#16-continuous-integration).

## 6. Repository layout

The shape matches LocalScale: an XcodeGen spec, a committed Xcode project, and pure Swift in local packages.

```
App/
  project.yml
  ftmsLedger.xcodeproj/          committed, scheme ftmsLedger
  ftmsLedger/
    ftmsLedgerApp.swift
    RootView.swift
    OnboardingView.swift
    WalkView.swift               live session
    HistoryView.swift
    SessionDetailView.swift
    SettingsView.swift
    PadCentral.swift             CoreBluetooth implementation of PadTransport
    PadTransport.swift           live peripheral or captured replay
    WalkStore.swift              SwiftData reads and writes
    Models.swift
    Schema.swift
    HealthWriter.swift           Later
    TodayDistanceIntent.swift    Next
    Assets.xcassets/             AppIcon, AccentColor (light + dark)
    Info.plist
    ftmsLedger.entitlements      empty until HealthKit or an App Group
    PrivacyInfo.xcprivacy
  ftmsLedgerTests/
  ftmsLedgerUITests/
  ftmsLedgerWidgets/             Next, WidgetKit extension
Packages/
  FTMSKit/
    Package.swift                swift-tools-version: 6.0
    Sources/FTMSKit/
      UUIDs.swift
      TreadmillData.swift        cursor parser
      Feature.swift
      Status.swift
      Ranges.swift
      ControlPoint.swift         encode and decode only
      SessionEngine.swift
      Distance.swift
      Incline.swift              time-weighted incline and elevation
      Detect.swift
      Simulator.swift            emits Data payloads, including captured traces
    Tests/FTMSKitTests/
      Fixtures/y5-2026-12-03.txt one captured 2ACD payload per line, with the phone timestamp
scripts/
  test-core.sh                   swift test --package-path Packages/FTMSKit
```

`PadTransport.swift` sits next to `PadCentral.swift`. `PadCentral` is the CoreBluetooth implementation of that transport. The replay implementation is in the app target as well, and it only feeds `Data` into `FTMSKit`.

`App/project.yml` is the source of the project, on the same pattern as LocalScale:

- `deploymentTarget.iOS` is `"18.0"`.
- `SWIFT_VERSION` is `"6.0"` and `SWIFT_STRICT_CONCURRENCY` is `complete`.
- The local package path is `../Packages/FTMSKit`, product `FTMSKit`.
- The application target is `ftmsLedger`, `PRODUCT_NAME` `ftmsLedger`, `PRODUCT_BUNDLE_IDENTIFIER` `it.andrealin.ftmsledger`, `TARGETED_DEVICE_FAMILY` `"1,2"`.
- `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` is `AccentColor`.
- `CODE_SIGN_STYLE` is Automatic. A device run Andrea starts in Xcode is signed. Actions overrides signing off and overrides the bundle id.
- Unit-test target `ftmsLedgerTests` (`bundle.unit-test`) and UI-test target `ftmsLedgerUITests` (`bundle.ui-testing`).
- The shared scheme `ftmsLedger` builds the app and both test targets, so one `xcodebuild build-for-testing -scheme ftmsLedger` compiles all three.

Open `App/ftmsLedger.xcodeproj`. After adding a Swift file under `App/ftmsLedger/`, regenerate and commit the project:

```sh
brew install xcodegen
cd App && xcodegen generate
```

`Packages/FTMSKit/Package.swift` declares the iOS 18 and macOS 15 platforms so the Mac runner can `swift test` it, and it imports nothing but the Swift standard library. Linux runs the same tests.

`scripts/test-core.sh` is the local equivalent of the Linux job: `swift test --package-path Packages/FTMSKit`.

## 7. Design

Adapted from the way LocalScale is built. Every screen uses stock SwiftUI components and semantic styles, so light mode, dark mode, Dynamic Type, Increase Contrast, and system materials come from the system. The asset catalog holds one accent color, `AccentColor`, with a universal light color and a luminosity-dark variant. Views refer to it as `.tint`. No other custom color exists.

### 7.1 Navigation

`RootView` is a `TabView` of `Tab` items, with `.tabViewStyle(.sidebarAdaptable)`, as LocalScale does. On iPhone the tabs sit on the bottom. On iPad they become a sidebar.

| Tab | Title | SF Symbol |
| --- | --- | --- |
| Walk | Walk | `figure.walk` |
| History | History | `clock.arrow.circlepath` |
| Settings | Settings | `gearshape` |

Onboarding is a `.fullScreenCover` while `AppSettings.didFinishOnboarding` is false, the same presentation LocalScale uses. Each tab root is its own `NavigationStack` with a large title. Session detail is a `NavigationLink` pushed on the History stack. Goals are a `NavigationLink` pushed on the Settings stack.

### 7.2 Screens

| Screen | Native components | Behavior |
| --- | --- | --- |
| Onboarding | `NavigationStack`, paged `TabView`, `ProgressView`, `Picker`, `Toggle` (Health, when that phase exists), `Button` `.borderedProminent` | Pages, in order: what Bluetooth is for (read distance, speed, incline, and time from the pad; nothing leaves the phone); units, kilometres or miles, default kilometres, with the note that the pad's speed field is always km/h; find the pad. The find page says to close the official app first, because the Y5 usually accepts one central. The find page shows `ProgressView("Looking for a walking pad")` until a peripheral with `0x1826` is chosen, then a checkmark `Label` and the pad's name. The Bluetooth system prompt is triggered by creating `CBCentralManager` on this page, not at first launch. Continue is disabled on the find page until a pad is remembered. The optional Apple Health page is inserted before the find page only when the Health phase ships. |
| Live session (Walk tab) | `Text` with `.contentTransition(.numericText())` and `.monospacedDigit()`, `Gauge`, `Label`, `ContentUnavailableView`, `Button` | With no remembered pad, `ContentUnavailableView("No walking pad", systemImage: "figure.walk", description:)` and a button back to the find step. With a pad and no active walk, the hero is today's kilometres, then `Label` rows for this week, this month, and all time. An active or paused walk replaces the hero with the session distance. Speed is a `Gauge` from 0 to the pad's `0x2AD4` maximum, or to 10 km/h on this Y5 until that read succeeds, with the numeric speed as `currentValueLabel` and the word "Speed". The number is km/h or mph from Settings; the gauge domain is converted the same way. Moving time, elapsed time, and connection state are `Label`s (`clock`, `timer`, `bluetooth`). The pad's own elapsed counter is not this clock: the capture already showed 38:46 at the first notification. Incline is a `Label` with `mountain.2.fill` whenever the inclination flag has been seen, including `0.0%`. A second line, "Not checked against the remote", shows while the source is unverified. The row is absent only when the flag never arrives. Session kcal is a `Label` when total energy is present, and it is the delta since connect, not the pad's absolute counter (143 kcal at the start of the capture). Energy-per-hour and energy-per-minute stay hidden when they remain 0. Remaining time is omitted when the flag is clear. Connection copy is "Connected", "Reconnecting", or "Pad out of range", each a `Label`, never a color by itself. Pause and Stop, or Resume and Stop, are bordered buttons in the safe area. These pause and stop the session. They do not write `0x2AD9` until control is enabled. `.sensoryFeedback(.success, trigger:)` fires when the session is saved. While this session is on screen, the idle timer is disabled. |
| History | `List` `.listStyle(.insetGrouped)`, `Section` per month, `Chart` with `BarMark` and `LineMark`, `Picker` `.segmented`, `.swipeActions`, `.contextMenu`, `.searchable`, `ContentUnavailableView` | Navigation title "History". The first section is the chart: `BarMark` of kilometres per day in the selected range, and `LineMark` of the cumulative kilometres over that range. The segmented `Picker` is Week, Month, Year, All, stored the way LocalScale stores `ChartRange` (trailing week, trailing month, trailing year, or everything). Sections below are one per calendar month, newest first, each row a `NavigationLink` to session detail showing distance (`.monospacedDigit()`), moving time, and the pad name. Swipe to delete, with a destructive role, confirming first. The context menu offers Export (when export exists), Edit distance, and Add note. `.searchable` filters notes. Empty history is `ContentUnavailableView("No walks yet", systemImage: "figure.walk", description:)`. The chart has `.accessibilityChartDescriptor`. |
| Session detail | `List`, `LabeledContent`, `DisclosureGroup`, `ShareLink` | Inline title is the start date and time. `LabeledContent` rows: distance, moving time, elapsed time, time-weighted average speed, average speed from distance, maximum speed. Time-weighted average incline, maximum incline, incline source (`reported`, `commanded`, `unverified`), and elevation gain when the source is trusted. Heart rate average when the pad sent it. Session kcal when the pad sent total energy. A `DisclosureGroup` titled "How distance was counted" holds the source (`device`, `integrated`, or `mixed`), whether the value was edited, the pad name, and the device counters at connect (so a mid-session join is visible). Notes sit in that list once they exist. Share, once export exists, uses `ShareLink` for this session's CSV and JSON. There is no map. |
| Settings | `Form`, `Section`, `Toggle`, `Stepper`, `NavigationLink`, `confirmationDialog` | Sections: Pad (`NavigationLink` to forget and to find a pad again, showing the remembered name, the model string, and the firmware revision); Units (`Picker`, kilometres or miles, default kilometres; the copy says the pad measures km/h either way); Walk detection (`Toggle` for auto start, `Stepper` for the stop debounce in seconds); Belt control (`Toggle`, Control phase, default off, with the warning and the supported range once read); Goals (`NavigationLink`, Next); Apple Health (`Toggle`, Later, off until the phase exists); Data (`NavigationLink`s for export and import, and a destructive "Delete all walks" behind a `confirmationDialog`); Practice (`Toggle` "Include practice walks in totals", default off, and a button that replays the Y5 capture or runs the simulator); About (version, and "Walks stay on this device."). |

The Walk tab's today / week / month / all-time figures are calendar totals: local day, ISO week starting Monday, local calendar month, and every kept session. The History picker's Week / Month / Year ranges are trailing windows, matching LocalScale's chart ranges. The two are labeled in the interface ("This week" on Walk, "Week" on the chart) so a Monday and a trailing seven days are not presented as the same number.

### 7.3 Color

Views use `.primary`, `.secondary`, `.tint`, and `Color(.systemGroupedBackground)`. Status and range use the system colors `.green`, `.yellow`, `.orange`, and `.red`.

A status color always has a text label next to it. "Reconnecting" is a yellow-tinted `Label` whose text says Reconnecting. A fast speed on the gauge includes the words, not only an orange arc. Increase Contrast and dark mode then change the system's colors, and the sentence still stands without them.

The accent color is defined only in `AccentColor.colorset`, with a light appearance and a dark appearance. LocalScale does this for its own accent. ftmsLedger picks a single walking-appropriate accent at implementation time and does not add a second named color.

### 7.4 Previews

Every view ships three previews, as LocalScale does:

```swift
#Preview("Light") { WalkView(model: .preview).modelContainer(PreviewSamples.container) }
#Preview("Dark") { WalkView(model: .preview).modelContainer(PreviewSamples.container).preferredColorScheme(.dark) }
#Preview("AX5") {
    WalkView(model: .preview)
        .modelContainer(PreviewSamples.container)
        .environment(\.dynamicTypeSize, .accessibility5)
}
```

Preview data is an in-memory `ModelContainer` plus a `FTMSKit` snapshot, so the canvas does not need a pad. Include an empty state, an active walk, a walk with incline unverified at 0%, and a walk with incline unavailable.

### 7.5 Accessibility

- [ ] Text uses system styles (`.largeTitle`, `.title`, `.body`, `.subheadline`). Dynamic Type, including `.accessibility5`, reflows every screen. The distance may wrap. It is not truncated with a tail.
- [ ] Distances, speeds, and times use `.monospacedDigit()`.
- [ ] When `accessibilityReduceMotion` is set, the distance `Text` skips `.contentTransition(.numericText())` and updates in place. Chart and gauge animations are off in that mode.
- [ ] VoiceOver order on Walk: today's or session distance, speed, times, incline if present, connection, primary actions.
- [ ] Announce with `AccessibilityNotification.Announcement` when a session is saved ("Walk saved, 1.25 kilometres") and, in the Next phase, at each whole kilometre and when a goal is met. Do not announce every speed tick.
- [ ] The history chart implements `AXChartDescriptorRepresentable` and is attached with `.accessibilityChartDescriptor`. The summary names the range and the total kilometres.
- [ ] Icon-only controls have an `accessibilityLabel`. The gauge has an accessibility value of the speed in kilometres per hour.
- [ ] `.sensoryFeedback(.success, trigger:)` runs when a session is saved, so the system haptic and sound settings apply. Detection itself does not fire a haptic on every notification.

### 7.6 Widgets, Live Activity, and the App Intent

These are Next, and they are designed now so the extension target is a native SwiftUI surface rather than a later retrofit.

**Widgets.** A WidgetKit extension, bundle id `it.andrealin.ftmsledger.widgets` (and `gh.it.andrealin.ftmsledger.widgets` on the unsigned archive). Families: `.systemSmall` and `.accessoryRectangular` for today's kilometres, `.systemMedium` for today plus a week of daily bars. The widget timeline is written when a session sample is saved and when a session ends. The extension reads the same totals through an App Group once that entitlement exists. Views in the widget use the same semantic styles and SF Symbols. Tap opens the Walk tab.

**Live Activity.** Started when a session becomes active, updated from the foreground with the latest distance, speed, moving time, and incline when known. `ActivityContent` sets `staleDate` about 15 seconds after the last sample.

| Presentation | Content |
| --- | --- |
| Minimal | `figure.walk` |
| Compact leading | `figure.walk` |
| Compact trailing | distance in km, `.monospacedDigit()` |
| Expanded and Lock Screen | distance, speed, moving time, incline if known |

Tapping the activity opens the Walk tab. `NSSupportsLiveActivities` is set in `Info.plist` in that phase. The activity does not run CoreBluetooth. If the app is suspended, the Island goes stale, which is the honest state.

**App Intent.** `TodayDistanceIntent` conforms to `AppIntent`. The title is "How far did I walk today?". The result is a dialog with the local-day total in the owner's unit, for example "1.25 kilometres today". Shortcuts can run it without leaving the phone. The intent reads SwiftData on the device. It does not need an entitlement beyond what the app already has. Practice walks stay out of the answer unless the Settings toggle says to include them.

The unsigned Actions IPA has no entitlements. HealthKit, the App Group the widget uses, and a Live Activity that has to be installed as an extension only work from a build Andrea signs herself in Xcode. See [Continuous integration](#16-continuous-integration).

### 7.7 Belt control

This surface ships with the Control phase, inside the Walk tab, and only when the Settings toggle is on. It is a `Group` of bordered buttons and steppers, not a second tab.

| Control | Behavior |
| --- | --- |
| Start | Sends `0x07` after Request Control. The first Start of a connection presents a `confirmationDialog`: the belt can move. Later resumes in that connection do not ask again. |
| Pause | Sends `0x08` / `0x02`. Also pauses the session clock, as the manual pause button does. |
| Stop | Sends `0x08` / `0x01`. Always enabled while the link is up and control is on. No confirmation. If a set-speed or set-incline procedure is open, Stop is the next write after that indication, and any queued target change is dropped. |
| Speed | `Stepper` in the owner's unit, stepping by the `0x2AD4` increment (converted for display). Sends `0x02` on release, not on every tick. A step of more than 1.0 km/h asks once. |
| Incline | `Stepper` in percent, stepping by the `0x2AD5` increment. Sends `0x03` on release. A step of more than 3.0 percentage points asks once. Until the verification captures exist, the live incline row still prefers the measured field and labels a commanded value as commanded. |

The session Pause and Stop buttons stay the logging controls. When the toggle is on they also perform the matching control-point write, so one Stop both ends the session and asks the belt to stop. If Request Control fails, the banner says to use the remote, and the logging Stop still ends the session.

## 8. FTMS protocol

Normative sources:

- Bluetooth SIG Fitness Machine Service specification, revision FTMS.TS.p6 (2024-10-08). Field behaviour, control point, and status opcodes below follow that text.
- Bluetooth SIG GATT Specification Supplement entry `org.bluetooth.characteristic.treadmill_data`, as published in the SIG assigned-numbers repository (read 25 November 2026, commit `805932b`). Field widths and units follow that YAML, with one deliberate exception for pace width noted in [Pace width](#85-pace-width).

All multi-byte integers are little-endian. The parser walks a cursor. Fixed offsets are wrong as soon as any optional field is absent.

### 8.1 Services and characteristics

| Name | UUID | Use in ftmsLedger |
| --- | --- | --- |
| Fitness Machine Service | `0x1826` | Required. A pad without it is not an MVP pad. The Y5 advertises it. |
| Fitness Machine Feature | `0x2ACC` | Read once after connect. Two little-endian `UInt32` masks. Present on the Y5. Not read in the capture. |
| Treadmill Data | `0x2ACD` | Notify. The live sample stream. This is the only characteristic the capture subscribed to. |
| Training Status | `0x2AD3` | Read and notify. Present on the Y5, with a client configuration descriptor. |
| Supported Speed Range | `0x2AD4` | Read. Present on the Y5. Value not read yet. |
| Supported Inclination Range | `0x2AD5` | Read. Present on the Y5. This is the advertised incline range. Value not read yet. The minimum increment is how the stepper learns the remote's step. |
| Supported Resistance Level Range | `0x2AD6` | Not discovered on this Y5. Do not require it. |
| Supported Heart Rate Range | `0x2AD7` | Present on the Y5. Unused. The capture's treadmill data had no heart-rate field. |
| Supported Power Range | `0x2AD8` | Present on the Y5. Unused. |
| Fitness Machine Control Point | `0x2AD9` | Write and indicate. Present on the Y5. Enable indications before any write. No write has been sent. |
| Fitness Machine Status | `0x2ADA` | Notify. Present on the Y5. The spec requires it if the Control Point exists. |
| Device Information | `0x180A` | Read manufacturer (`0x2A29`), model (`0x2A24`), serial (`0x2A25`), firmware (`0x2A26`), hardware (`0x2A27`), software (`0x2A28`). All seven were discovered. None were read. |

16-bit UUIDs expand to the Bluetooth base `0000XXXX-0000-1000-8000-00805F9B34FB`. `FTMSKit` stores them as `CBUUID` strings so the package can build without CoreBluetooth; the app passes them to `CBUUID(string:)`.

The Y5 GATT table also contains vendor services. They are recorded and not subscribed: `0000FF10-0000-1000-8000-00805F9B34FA` (`FF11`, `FF12`), `FFC0` (`FFC1`, `FFC2`), and a 128-bit characteristic `D18D2C10-C44C-11E8-A355-529269FB1459` on the Fitness Machine service itself. A debug GATT dump may list them. The parser does not.

### 8.2 Fitness Machine Feature (`0x2ACC`)

Eight bytes. The first `UInt32` is machine features. The second is target-setting features. Bits the app stores:

| Mask | Bit | Meaning |
| --- | --- | --- |
| Features | 0 | Average speed |
| Features | 2 | Total distance |
| Features | 3 | Inclination |
| Features | 4 | Elevation gain |
| Features | 9 | Expended energy |
| Features | 10 | Heart rate |
| Features | 12 | Elapsed time |
| Features | 13 | Remaining time |
| Target | 0 | Speed target setting. Required before any speed control. |
| Target | 1 | Inclination target setting. Required before any incline control. |

Both raw masks are stored on the pad. The parser trusts the Treadmill Data flags for each notification, including inclination when bit 3 of the flag word is set even if feature bit 3 was clear. The feature bits and the target bits decide which controls to offer. They are not a reason to skip a field the notification actually contains. The 3 December capture did not read `0x2ACC`, so both masks are still unknown for this pad.

### 8.3 Treadmill Data flags (`0x2ACD`)

The first two bytes are a `UInt16` flag field. Bit 0 is inverted relative to every other bit: `0` means instantaneous speed is present.

| Bit | Name | When 1, unless noted |
| --- | --- | --- |
| 0 | More Data | When **0**, Instantaneous Speed is present. When **1**, it is omitted (this notification continues a split record). |
| 1 | Average Speed present | Average Speed |
| 2 | Total Distance present | Total Distance |
| 3 | Inclination and Ramp Angle Setting present | Inclination and Ramp Angle Setting |
| 4 | Elevation Gain present | Positive Elevation Gain and Negative Elevation Gain |
| 5 | Instantaneous Pace present | Instantaneous Pace |
| 6 | Average Pace present | Average Pace |
| 7 | Expended Energy present | Total Energy, Energy per Hour, and Energy per Minute |
| 8 | Heart Rate present | Heart Rate |
| 9 | Metabolic Equivalent present | Metabolic Equivalent |
| 10 | Elapsed Time present | Elapsed Time |
| 11 | Remaining Time present | Remaining Time |
| 12 | Force on Belt and Power Output present | Force on Belt and Power Output |
| 13–15 | Reserved | A reserved bit combined with a cursor that would run off the buffer yields a parse error. The raw bytes are kept for the fixture, and the sample is dropped. |

Fields are consumed in the order below, and only when their bit says they are present. "Not available" sentinels are skipped, not stored as zero.

| Order | Field | Type | Unit |
| --- | --- | --- | --- |
| 1 | Instantaneous Speed | `UInt16` | 0.01 km/h |
| 2 | Average Speed | `UInt16` | 0.01 km/h |
| 3 | Total Distance | 24-bit unsigned | 1 metre, since the pad's training session started |
| 4 | Inclination | `Int16` | 0.1 percent. Positive is uphill. `0x7FFF` means not available. |
| 5 | Ramp Angle Setting | `Int16` | 0.1 degree. `0x7FFF` means not available. |
| 6 | Positive Elevation Gain | `UInt16` | 0.1 metre |
| 7 | Negative Elevation Gain | `UInt16` | 0.1 metre |
| 8 | Instantaneous Pace | see below | see below |
| 9 | Average Pace | see below | see below |
| 10 | Total Energy | `UInt16` | kilocalorie. `0xFFFF` means not available. A present `0` is zero, not "missing". |
| 11 | Energy per Hour | `UInt16` | kilocalorie. `0xFFFF` means not available. A present `0` is zero. |
| 12 | Energy per Minute | `UInt8` | kilocalorie. `0xFF` means not available. A present `0` is zero. |
| 13 | Heart Rate | `UInt8` | beats per minute |
| 14 | Metabolic Equivalent | `UInt8` | 0.1 MET |
| 15 | Elapsed Time | `UInt16` | seconds since the pad's training session started. Wraps at 65535. |
| 16 | Remaining Time | `UInt16` | seconds |
| 17 | Force on Belt | `Int16` | newton. `0x7FFF` means not available. |
| 18 | Power Output | `Int16` | watt. `0x7FFF` means not available. |

24-bit distance is three bytes, low byte first. The maximum is 16,777,215 m. A backwards jump is a reset, not an overflow.

The spec recommends notifications about once per second. The interval is not configurable. The engine must not assume a 1.000 s period.

After connect, request a larger ATT MTU (185, or what iOS negotiates). A default payload of 20 bytes cannot hold every field at once. The Y5's captured record is 18 bytes and fits in a default MTU. Both the short shape and a full record must parse.

Signed "not available" is `0x7FFF` (32767), matching this plan and the SIG text for these `Int16` fields. The research decoder `ftms_decode.py` treats signed `0x8000` (−32768) as the sentinel instead. That choice did not affect the capture, where inclination, ramp angle, and the unused force and power fields were zero. The Swift parser uses `0x7FFF`. Unsigned sentinels stay `0xFFFF`, `0xFF`, and `0xFFFFFF`.

On the Y5 capture, energy per hour and energy per minute were present and `0` while total energy climbed. The UI hides a rate that stays 0 for the whole session and shows the total. Remaining time was absent (flag bit 11 clear). The UI does not invent a countdown.

### 8.4 Split notifications

Section 4.19 of the service spec allows one logical record to arrive as several notifications when it does not fit the MTU. The More Data bit marks the split: the first notification of a record has More Data = 0 and includes instantaneous speed; a continuation has More Data = 1 and omits instantaneous speed. When a record is split, elapsed time is required on each piece so the client can tell which record a continuation belongs to.

Reassembly, inside `FTMSKit`:

- [ ] A notification with More Data = 0 starts a new record and carries speed.
- [ ] A notification with More Data = 1 appends fields to the open record.
- [ ] If no record is open, drop the continuation.
- [ ] Match on elapsed time when both pieces have it. If elapsed time disagrees, discard the open partial and keep the notification that contains speed.
- [ ] A partial record older than 2 seconds is discarded.
- [ ] The accumulator sees only complete records.

### 8.5 Pace width

Speed, distance, incline, elevation, and the flags are the same in the FTMS service spec and in the current SIG YAML. Pace is not.

The YAML read on 25 November 2026 types Instantaneous Pace and Average Pace as `uint16`, described as time per 500 metres, in seconds. Older FTMS implementations, and the field layouts budget firmware is likely to have copied, use a `uint8` pace in 0.1 km/min. Elapsed time sits after pace. If the pace bit is set and the width is wrong, elapsed time, heart rate, and everything after pace shift by a byte. Distance and incline sit before pace, so they stay valid either way.

Parser rule:

- [ ] Parse speed, distance, incline, and elevation before pace. Those fields do not depend on the pace guess.
- [ ] Try `UInt16` pace first, then `UInt8`, and keep the width for which the remaining flagged fields consume the buffer exactly.
- [ ] If both widths fit, prefer the width already locked for this connection. Until one locks, prefer `UInt8` on the first session of an unknown pad, because that is the layout the research decoder uses and the one budget firmware tends to copy, and record the choice on the pad once a later notification disambiguates it. The Y5 capture does not lock this, because its pace bits were clear.
- [ ] Session duration does not depend on this guess. The phone's monotonic clock (`ContinuousClock`) is the source of truth for moving time and elapsed time. Device elapsed time is a cross-check.

The Y5 capture never set the pace bits, so it does not lock a pace width. `ftms_decode.py` hard-codes the `UInt8` pace layout (0.1 km/min, seconds per kilometre = `600 / raw`). Swift keeps the disambiguation above. The golden fixture is the evidence for the fields that were present, not for pace.

### 8.6 Ranges

Supported Speed Range (`0x2AD4`), three `UInt16` values, each 0.01 km/h: minimum, maximum, minimum increment.

Supported Inclination Range (`0x2AD5`), three `Int16` values, each 0.1 percent: minimum, maximum, minimum increment.

Read them for the device profile and to clamp control commands. On this Y5 the gauge uses the speed maximum from `0x2AD4` once the read succeeds, and 10 km/h until then, which is the published EU maximum. A failed read of a characteristic that is present is retried once. Control commands are refused until a range exists. Only after that retry fails may the app clamp to the published Y5 limits (1.0–10.0 km/h, 0.0–15.0%), and the control UI labels those limits as "from the Y5 listing, not from the pad". An unknown pad with a failed range read still refuses commands. The incline stepper uses the `0x2AD5` minimum increment. That increment is also what gets compared with the remote's LED steps. The listing does not say whether incline is continuous or about 15 levels.

### 8.7 Training Status (`0x2AD3`)

Flags `UInt8`, then status `UInt8`, then an optional UTF-8 string when flag bit 0 is set.

| Value | Meaning |
| --- | --- |
| `0x00` | Other |
| `0x01` | Idle |
| `0x02` | Warming Up |
| `0x03` | Low intensity interval |
| `0x04` | High intensity interval |
| `0x05` | Recovery interval |
| `0x0B` | Cool Down |
| `0x0D` | Manual mode (quick start) |
| `0x0E` | Pre-workout |
| `0x0F` | Post-workout |

Other defined values (isometric, heart-rate control, fitness test, watt control, speed outside control region) are stored and otherwise ignored. Idle, pre-workout, and post-workout mean "not walking". Manual mode and the interval values mean "walking" when speed agrees. Training Status alone never starts a session: a pad can sit in Manual mode with the belt stopped.

### 8.8 Fitness Machine Status (`0x2ADA`)

One opcode byte plus a parameter. Notifications the session engine acts on:

| Opcode | Meaning | App action |
| --- | --- | --- |
| `0x02` | Stopped or paused by the user. Parameter `UInt8`: `0x01` stop, `0x02` pause. | Pause or stop the session. |
| `0x03` | Stopped by the safety key. | Stop immediately. The debounce does not apply. |
| `0x04` | Started or resumed by the user. | Start or resume, if speed follows within a few seconds. |
| `0xFF` | Control permission lost. | Relevant only in the control phase. |

Other opcodes (`0x01` reset, `0x05` target speed changed, `0x06` target incline changed, and the rest of table 4.26) are stored on the sample. `0x05` and `0x06` update the displayed target. They are not a measured speed or a measured incline. Until the verification in [Incline](#811-incline) shows that the Treadmill Data field moves, a `0x06` notification is still useful: it is the pad reporting a target change that may have come from the remote, and the incline source can fall back to it. The capture never subscribed to `0x2ADA`, so this pad's status opcodes are unknown.

Many pads never notify this characteristic. Speed is the signal that must work alone for session start and stop. The Y5 has the characteristic; the MVP subscribes anyway.

### 8.9 Control Point (`0x2AD9`)

The characteristic is present on the Y5. The official app writes start, stop, speed, and incline here. ftmsLedger has not. The logging MVP does not write it. The Control phase does, behind the Settings toggle, and only after indications are enabled. The spec returns an error if indications are not enabled. One procedure at a time. A second write while the first is open is rejected with the spec's Procedure Already in Progress error. Surface that failure, and do not send another write until the open indication arrives or the 3 second timeout fires. Any result code other than `0x01` is a failure shown to the owner.

Bring-up order on the real belt. The owner stands off the belt for the first Start. Each step is written down, including the indication bytes and what the LED did.

1. Read `0x2ACC`, `0x2AD4`, and `0x2AD5`. Record the raw bytes.
2. Enable indications on `0x2AD9` and notifications on `0x2ADA`.
3. Request Control (`0x00`). Expect indication `80 00 01`.
4. Start (`0x07`). Confirm the belt starts. Then Stop (`0x08 0x01`) immediately. This pair is the first success criterion.
5. Start again. Set Target Speed (`0x02`) to a low in-range value: the range minimum, or 2.0 km/h when the minimum is 1.0. Confirm `0x2ACD` speed moves toward it. Stop.
6. Set Target Inclination (`0x03`) to one `0x2AD5` increment above zero, or to 1.0% if the increment is still unknown and 1.0% is inside 0–15. Watch the `0x2ACD` inclination field and the LED. Record whether the field moves, and by how much. Return to 0%. Stop.
7. A separate walk, logging only, changes incline from the remote. Compare the LED steps with the field. This step does not require a successful write, and it belongs to the logging milestone as well.

Write with response. The indication is what decides success.

| Opcode | Payload | Use |
| --- | --- | --- |
| `0x00` | none | Request Control. Must succeed before any other command. |
| `0x01` | none | Reset. The UI does not send this. It zeros the pad's elapsed time. |
| `0x02` | `UInt16` speed, 0.01 km/h | Set target speed. |
| `0x03` | `Int16` incline, 0.1 percent | Set target inclination. |
| `0x07` | none | Start or resume. |
| `0x08` | `UInt8`: `0x01` stop, `0x02` pause | Stop or pause. |

The indication is `0x80`, then the request opcode, then a result code:

| Code | Meaning |
| --- | --- |
| `0x01` | Success |
| `0x02` | Opcode not supported |
| `0x03` | Invalid parameter |
| `0x04` | Operation failed |
| `0x05` | Control not permitted |

`ControlPoint.swift` encodes the request and decodes the indication. `PadCentral` performs the write. The codec is tested on Linux with no peripheral. Safety rules:

- [ ] The feature is off unless the owner turns it on in Settings and confirms a warning that the belt can move.
- [ ] A logging connection does not write the Control Point. Practice replays do not write it either.
- [ ] Request Control immediately before a command, and again after `0xFF` Control Permission Lost. Permission also ends when the connection drops or when the client sends Reset. The UI does not send Reset (`0x01`). It zeros the pad's elapsed time.
- [ ] Clamp speed and incline to the supported range and to the minimum increment, per [Ranges](#86-ranges).
- [ ] Wait for the indication. A write response is not success.
- [ ] Timeout the wait at 3 seconds and show the failure. A speed or incline command is not retried automatically.
- [ ] The on-screen control is the stepper in [Belt control](#77-belt-control). It sends on release, not on every tick.
- [ ] Stop (`0x08 0x01`) stays armed while control mode is on and the link is up, including if a set-speed command fails. A queued target change is dropped in favour of Stop. Stop does not stack a second write on top of an open procedure; it is the next procedure.
- [ ] The first Start of a connection requires confirmation. Pause and a later Resume in that connection do not. Stop never asks.
- [ ] On an unexpected disconnect, clear control permission locally. Do not send Start when the link returns. The banner says the belt may still be moving and names the remote as the way to stop it. Logging follows the reconnect rules in [Scan and connect](#94-scan-and-connect) and does not assume the belt stopped.
- [ ] Every successful Set Target Inclination, and every `0x2ADA` opcode `0x06`, is stored as a commanded incline sample. That series is the fallback in [Incline](#811-incline). It is labeled commanded, not measured.

### 8.10 The owner's pad, captured 3 December 2026

HomeFitnessCode Y5, Yeehan Tech, sold by Bricobravo. EU listing: 1–10 km/h, 0–15% motorised incline, 150 kg. The LED shows time, speed, kcal, distance, and incline. The official app filters advertisements on the ASCII marker `SPAXV2WL` and speaks FTMS. It reads speed, average speed, distance, incline, kcal, elapsed time, steps, and heart rate from `0x2ACD`. Standard Treadmill Data has no step-count field. This capture's payload is fully consumed, with no trailing bytes, so ftmsLedger does not invent steps. If a later capture shows trailing bytes, they stay a parse error and the raw payload is kept.

The nRF Connect log (decoded by the research script `ftms_decode.py` into `ftms_session.csv`) is about 78 seconds in the middle of a walk. Notifications were enabled at 12:43:07 and stopped at 12:44:25. The machine was already deep into its own counters.

| | At first notification | At last |
| --- | --- | --- |
| Device elapsed | 2326 s (38:46) | 2404 s |
| Total distance | 1790 m | 1850 m |
| Total energy | 143 kcal | 148 kcal |
| Instantaneous speed | 2.00 km/h | 3.00 km/h |
| Inclination and ramp angle | 0.0% and 0.0° | 0.0% and 0.0° |

81 notifications, every one flags `0x048C`, zero parse errors. Speed values were 2.0, 2.1, 2.2, 2.7, 3.0, and 3.1 km/h. Distance advanced in 10 m steps. Energy rose by 1 kcal at a time, five times. Device elapsed usually advanced by 1 s per notification; two elapsed seconds were logged twice, during the speed change. The distinct machine state is about 1 Hz. Do not assume a period of 1.000 s. Debug lines in the nRF log are denser than the printed values; the fixture is the 81 printed payloads.

The first payload, which `decode_2acd` walks and which `TreadmillData.swift` must reproduce:

```
8C 04 | C8 00 | FE 06 00 | 00 00 | 00 00 | 8F 00 | 00 00 | 00 | 16 09
flags   speed   1790 m     0.0%    0.0°    143 kcal  0/h  0/min  2326 s
```

`0x048C` has More Data clear, so instantaneous speed is present, then Total Distance (bit 2), Inclination and Ramp Angle (bit 3), Expended Energy (bit 7), and Elapsed Time (bit 10). Average speed, elevation gain, both paces, heart rate, MET, remaining time, and force/power are absent. Speed `0x00C8` is 2.00 km/h. Distance is the 24-bit value `0x0006FE`. Inclination and ramp angle are signed 16-bit values scaled by 0.1. The record is 18 bytes with nothing left over.

What the capture did not do, and what the next session on the belt must do: read `0x2ACC`, `0x2AD4`, `0x2AD5`, and Device Information; subscribe to `0x2ADA` and `0x2AD3`; change incline with the remote. No byte was written to `0x2AD9`.

Advertisement, from the same log:

- Connectable. Service UUID `0x1826`. No local name was in the log.
- Service data for `0x1826` is `01 01 00`, which matches the FTMS advertising layout: available flag set, treadmill type bit set. The scanner treats that as a hint and still requires the service UUID.
- Manufacturer data `4B1300CB38E6535041585632574C`. The company identifier is `0x134B` (little-endian `4B 13`). The ASCII marker `SPAXV2WL` sits in that blob. The scanner prefers a `0x1826` peripheral whose manufacturer data contains that marker when several fitness machines are nearby. It does not require the marker, so a different FTMS pad still connects.
- Appearance changed to Fitness after the scan started. That is not a filter.

One BLE central at a time is the usual case on this class of pad, and the find-page copy says to disconnect the official app first. The capture itself only shows that nRF Connect could connect; it does not prove a second central is always rejected.

The official app selects miles when the model number (`0x2A24`) starts with `y`, and kilometres otherwise. FTMS instantaneous speed is km/h at 0.01 resolution regardless. ftmsLedger displays the Settings unit and converts from km/h. The model string is shown in Settings and never chooses the unit. The capture did not read `0x2A24`, so it is unknown whether this unit's string starts with `y`.

### 8.11 Incline

Incline is a first-class metric on this pad. The EU listing is 0–15% from the remote. The GATT table contains Supported Inclination Range (`0x2AD5`). Every captured notification set the inclination flag and reported 0.0% and 0.0°. The owner does not remember whether the incline was changed during that window. A stuck zero is not evidence that incline is unsupported, and it is not evidence that the belt was flat.

`Incline.swift` decodes the field whenever flag bit 3 is set: two little-endian `Int16` values, inclination in 0.1% and ramp angle in 0.1°, with `0x7FFF` meaning not available for either one. Positive inclination is uphill. The decoder in `ftms_decode.py` is the reference for this walk (`FLAG_INCLINATION`, then `_s16` twice, times 0.1). Swift uses the same widths and scales.

Verification, required before elevation is written to Health and before a commanded value is allowed to stand in for the measured one:

- [ ] Read `0x2ACC` and record whether feature bit 3 (inclination) and target bit 1 (inclination target) are set. Decode the field from the flag either way.
- [ ] Read `0x2AD5`: minimum, maximum, minimum increment, in 0.1%.
- [ ] Log a session while the remote changes incline across several LED steps, including back toward 0%. Save the hex. Confirm whether the `0x2ACD` field changes, and whether each LED step matches the characteristic increment.
- [ ] After control works, repeat with Set Target Inclination from the app, at one increment and at a clearly different step. Compare the LED, the measured field, and the commanded value.
- [ ] Write the result on the pad: measured field tracks the belt, or it does not.

Source, chosen per session:

| Observed | `inclineSource` | What is stored and shown |
| --- | --- | --- |
| Flag set, and the value changes by at least the `0x2AD5` increment (or by ≥ 0.5% if the increment is unknown) | `reported` | The measured series. Commanded samples stay in the disclosure and do not replace the average. |
| Flag set, value constant (including constant 0), and at least one commanded or `0x06` target change in the session | `commanded` | Time-weighted average and elevation use the commanded series. The disclosure shows both: "Pad reported 0% the whole time; commands were …". |
| Flag set, value constant, no commands | `unverified` | Show the reported value, including 0.0%. Do not hide the row. Elevation is omitted. The caption says it was not checked against the remote. The December capture is this row. |
| Flag clear for the whole session | `unavailable` | Hide the incline row. This is a different pad shape from the Y5 capture. |

A session that starts unverified and later sees the field move becomes `reported` from the samples, not a mix of the two averages.

Time-weighted average incline uses the phone clock, over moving time only:

```
average = Σ(inclinePercent × dt) / Σ(dt)
```

`dt` is the same clamped interval the distance engine uses. Samples with `0x7FFF` are left out of both sums. Ramp angle is stored on the sample and is not the average. The average the owner sees is inclination in percent.

Elevation uses belt distance along the deck, so the vertical rise of a step is `Δdistance_m × sin(atan(inclinePercent / 100))`. At 0% that is 0. At 15% the factor is about 0.148, which is the vertical component rather than the rise/run approximation of 0.15. Positive rise accumulates as elevation gain. Negative rise accumulates as elevation loss. Gain and loss are integers in millimetres, carried the way distance millimetres are carried. Only moving distance contributes; changing incline while stopped adds nothing. When the machine sets the elevation-gain flag (bit 4), the engine also keeps the device's positive and negative counters as deltas, with the same baseline rules as distance. If those counters behave, they replace the computed gain for the Health value, and the disclosure says so. The December capture did not set bit 4, so this pad's elevation has to be computed until a capture shows otherwise.

The December capture stays `unverified`. Replaying it must not produce an elevation, and must not mark incline unavailable.

## 9. Session engine

`SessionEngine` is a struct in `FTMSKit`. It takes a parsed sample and a monotonic timestamp and returns the next state. CoreBluetooth and SwiftData sit outside it. That is what `swift test` on Linux runs.

### 9.1 What a walk is

A session opens when the belt is considered moving, and closes when it is stopped. The phone clock defines time:

- Moving time accumulates only while the state is moving.
- Elapsed time runs from the first start through the final stop, and keeps running through pauses, so a 30-minute visit that included a break still shows the visit.
- Device elapsed time is stored on samples as a cross-check. It is not the session clock. It resets when the pad thinks a new training session started, and it wraps at 65535 seconds.

### 9.2 Auto start and stop

Precedence, highest first:

1. Safety key (`0x2ADA` opcode `0x03`): stop now.
2. Status stop (`0x02` / `0x01`) or pause (`0x02` / `0x02`): stop or pause now.
3. Status start (`0x04`): arm a start. The session opens when the next samples show motion, so a status blip with a stopped belt does not log an empty walk.
4. Speed, which works even if the status characteristic never arrives.

Speed defaults, all configurable in Settings:

| Threshold | Default |
| --- | --- |
| Moving at or above | 0.4 km/h |
| Stopped at or below | 0.1 km/h |
| Samples required to start | 2 consecutive moving samples |
| Pause debounce | 20 seconds continuously stopped |
| Auto-finish after pause | 2 minutes still paused, or the owner taps Stop |

A pause keeps the same session. Speed rising above the moving threshold resumes it and clears the pause timer. Finishing writes the session, fires the success sensory feedback and the VoiceOver announcement, and the Walk tab returns to today's total.

The owner can tap Start early (moving time stays at zero until the belt moves) and can tap Stop at any time.

### 9.3 Distance

Internal distance is an integer number of metres plus a millimetre remainder, so slow speeds do not quantise to zero. Display kilometres with two decimal places (0.01 km = 10 m), or miles converted from the same metres. The remainder is still stored.

On each complete sample the engine takes `dt` from `ContinuousClock` since the previous accepted sample, clamped to 0–3000 ms. A notification gap longer than 3 seconds does not invent a straight-line distance for the hole. Those metres are recovered only if the pad's own counter advanced across the hole by a plausible amount.

Prefer the pad's Total Distance when it is behaving. Integrate speed only to fill gaps.

Let `device` be the 24-bit metres, when the flag is set.

- First sample of a connection that contains `device`: set the baseline to that value and add 0. The spec's counter is "since the pad's training session started", which may already be non-zero if ftmsLedger connected late. Metres walked before connect are not guessed.
- `device` greater than the baseline by a plausible step: add the delta. Plausible means the step is at most `max(50 m, 1.5 × speed × dt)` using the maximum of the reported speed and the last speed. The 50 m floor is what keeps a 10 m Y5 step plausible when `dt` is a single notification interval of about a second, rather than the whole time the counter sat still. A larger jump is ignored and the source switches to integration for that interval.
- `device` equal to the baseline while speed says the belt is moving: the counter may be quantized rather than broken. On the Y5 it steps by 10 m, so at 2.0 km/h the same value is held for about 18 s and at 3.0 km/h for about 12 s. Integrate speed for the live display during the plateau. A plateau longer than 3 s is not, by itself, a reason to abandon the pad.
- When the counter later jumps, compare the jump with the metres just integrated. If they agree within 20 percent, or the jump is exactly one observed quantum (10 m on this pad) and the integrated stretch is within 20 percent of that quantum, replace the integrated stretch with the pad's delta so the pad stays authoritative. If the pad jumps by a much smaller or larger amount, keep the integrated metres and mark the session source as mixed. A 10 m step after a plausible interval is the normal Y5 shape, source `device`.
- `device` less than the baseline: the counter reset (belt stop, new training session, or a reconnect). Add `device` if it is a small fresh counter (under the plausibility ceiling above). Do not subtract. Set the baseline to `device`.
- `device` absent: integrate speed for this `dt`.

Speed integration, in integers:

```
deltaMillimetres = speedCentiKmh * dtMs / 360
```

because `0.01 km/h × dtMs / 1000 × 1000 m/km / 3600 s/h`, scaled to millimetres (× 1000), simplifies to `speedCentiKmh * dtMs / 360`. (An earlier revision printed `/ 36`, which is tenths of a millimetre.) Carry the division remainder into the next sample. A gap longer than the 3000 ms clamp integrates nothing; only the pad's counter can recover those metres. Add to the session metres when the millimetre accumulator crosses 1000.

`distanceSource` on the session is `device`, `integrated`, or `mixed`.

Worked cases the tests must cover:

| Case | Expected |
| --- | --- |
| Steady counter, 1.00 km/h, one notification per second, for 60 s | 16 or 17 m (1 km/h is 0.278 m/s). Source `device` if the counter moved, else `integrated`. |
| Counter present only on moving samples, frozen while stopped | No extra metres during the stop. Source stays `device` if the counter resumes from the same value. |
| Counter resets to 0 every time the belt stops, two walking bouts | Session metres are the sum of both bouts. |
| Counter resets to 0 on reconnect, session still open | Metres before the drop are kept. New deltas add on top. |
| Counter frozen at 400 m while speed is 3 km/h, then a catch-up that is not a 10 m step | Integration fills the live metres. A later jump near the integrated amount replaces that stretch. A repeating 10 m step is the normal Y5 shape, not this row. |
| Single sample jumps by 2 km | Jump ignored. No 2 km credited. |
| Connect mid-walk, first distance already 800 m | Those 800 m are the baseline. They are not added. |
| Incline flag never set | `inclineSource` is `unavailable`. The UI hides incline. |
| Incline `0x7FFF` | Treated as unknown for that sample. Left out of the average. |
| Incline `0` on every sample, flag set, no commands | Shown as 0.0%, source `unverified`. No elevation. This is the Y5 capture. |
| Incline `0` on every sample, flag set, commanded targets of 4% then 8% | Source `commanded`. Average and elevation use 4% and 8% over the intervals they were held. Disclosure also shows the reported 0%. |
| Incline moves from 0% to 5% by at least one range increment | Source `reported`. Elevation follows the measured series. |
| Y5 capture, 81 payloads, connect mid-session | Session distance 60 m, not 1850 m. Energy delta 5 kcal, not 148. Session clock about 78 s, not 2404 s. Speed time-weighted about 2.45 km/h. Distance over moving time about 2.77 km/h. Both are kept. |

Two averages of speed are stored. They answer different questions, and on a short quantized window they disagree, as they do in the capture (about 2.45 km/h time-weighted against about 2.77 km/h from 60 m in 78 s).

- Time-weighted average speed is `Σ(speed × dt) / Σ(dt)` over moving samples, from instantaneous speed. This is "how fast the belt was".
- Average speed from distance is session metres divided by moving time. This is the speed that reconciles with the distance hero. Over a long walk the 10 m quantum bounds the disagreement; the two numbers converge.

The live gauge shows instantaneous speed. Session detail shows both averages. When the pad sends Average Speed (flag bit 1), the disclosure shows that third number beside them. The Y5 capture never set bit 1, so the phone's two averages are the only ones.

Average incline and elevation are defined in [Incline](#811-incline). Expended energy uses the same delta rule as distance: the first total is a baseline, a forward step adds the difference, a reset adds the new small counter and does not subtract. The capture's session energy is 5 kcal. Energy per hour and energy per minute are stored on the sample when present and are not the session total. A rate that is 0 for the whole session is hidden. Heart rate, remaining time, and steps are omitted when the flag or the field is absent. The capture has none of the three. Remaining time in particular must not appear as a zero countdown.

### 9.4 Scan and connect

Budget pads often omit `0x1826` from the advertising packet and only reveal it after connection. A scan filtered solely on the service UUID misses those pads.

- [ ] First pass: `scanForPeripherals` with the service UUID `0x1826`. The Y5 is found by this pass. Among several `0x1826` peripherals, prefer manufacturer data that contains `SPAXV2WL`. Do not hide a peripheral that lacks the marker.
- [ ] "Show other devices" adds a second scan with no service filter, so a pad that advertises only a name can be chosen. The list is sorted by RSSI and refreshed in batches, not on every advertisement.
- [ ] On connect, discover services. If `0x1826` is missing, disconnect, tell the owner this pad did not expose the standard walking service, and store the service UUIDs that were seen (for example `FFF0`) on a local note. Do not speak a vendor protocol. Vendor services that sit beside `0x1826`, as on the Y5, are ignored.
- [ ] Read `0x2ACC`, then the range characteristics that exist, then enable notifications on `0x2ACD` and the optional status characteristics.
- [ ] One central connection. The find-page copy says to disconnect the vendor app first. Most of these pads accept a single client.
- [ ] Remember the last pad by `CBPeripheral.identifier`, which iOS keeps stable for this app install, and by the advertised name. Reconnect tries `retrievePeripherals(withIdentifiers:)` first, then a short scan for the saved name.

If the app is killed mid-walk, the session stays `active`. On next launch, if the same pad is back within 15 minutes, offer Resume. Otherwise close the session with the metres already saved and the end time set to the last sample. Tomorrow morning's walk stays a new session.

### 9.5 Samples

Persist one sample per second of phone time, keeping the last notification in that second, and also whenever instantaneous speed changes by 0.1 km/h or more, whenever incline or the commanded target changes, and whenever the belt transitions between moving and stopped. The Y5 speed ramp (2.0 km/h to 3.1 km/h inside a few seconds) must not collapse to a single point. A one-hour walk is a few thousand rows, which is enough for the history chart and for the Health samples. Duplicate notifications that change nothing are not stored.

Each stored sample keeps the phone monotonic time, the parsed instantaneous speed, the session distance so far, the device distance and device elapsed time, the flags, inclination and ramp angle when the flag is set, commanded incline when one has been sent or notified, device total energy when present, and heart rate when present. Fields the flag omitted stay nil. Nil is not zero: the capture's missing remaining time stays nil, while its reported incline stays 0.

### 9.6 Simulator

`Simulator` in `FTMSKit` builds `Data` values the parser reads, including a flags field. It does not hand the engine a pre-parsed sample. Scenarios:

- [ ] Replay of `Fixtures/y5-2026-12-03.txt`: the 81 captured payloads, through the parser into `SessionEngine`, with the outcomes in the distance table.
- [ ] Steady 3.0 km/h, distance counting in 10 m steps, incline flag set and held at 0%. Source `unverified`, elevation absent.
- [ ] Incline flag set, value rising from 0% to 5%. Source `reported`, elevation follows the measured series.
- [ ] Incline flag set and stuck at 0%, with commanded targets of 4% then 8%. Source `commanded`.
- [ ] Distance omitted; speed present. Forces integration.
- [ ] Distance frozen while speed stays high, then a catch-up jump that is not a 10 m quantum.
- [ ] Counter reset to 0 mid-walk.
- [ ] A gap, then a new counter, as a reconnect.
- [ ] Split record: More Data 0, then More Data 1.
- [ ] Both pace widths, with elapsed time after pace.
- [ ] Safety-key status opcode.
- [ ] Control-point codec: request, start, stop, pause, set speed, set incline, and each result code, including a procedure already in progress.

The Walk tab can run a scenario as a practice walk. Those sessions use `source = simulator`. They stay out of totals, streaks, widgets, the App Intent, Health, and export unless Settings includes practice walks.

## 10. Data model

SwiftData models in the app target. Distances are `Int` metres. Speeds are `Int` centi-km/h (1.00 km/h is `100`). Incline is `Int` deci-percent (1.5% is `15`). Timestamps are `Date`. The display unit (kilometres or miles) is a preference. Stored values stay in metres.

Day, week, month, and all-time totals are computed from sessions. The active session is included so the Walk hero moves during a walk. Simulator sessions are excluded unless Settings says otherwise. Discarded sessions stay in the store so a swipe can be undone from a recent-delete affordance for a while, and they are absent from totals. A later cleanup can purge discarded rows older than 30 days.

```swift
@Model final class Pad {
    var platformIdentifier: UUID      // CBPeripheral.identifier
    var name: String
    var lastSeenAt: Date
    var featureMask: Int
    var targetMask: Int
    var paceWidth: Int?               // 1 or 2 once disambiguated
    var speedMinCenti: Int?
    var speedMaxCenti: Int?
    var speedStepCenti: Int?
    var inclineMinDeci: Int?
    var inclineMaxDeci: Int?
    var inclineStepDeci: Int?
    var rejectedServiceUUIDs: String? // comma-separated, when 0x1826 was absent
    var manufacturer: String?
    var modelNumber: String?
    var serialNumber: String?
    var firmwareRevision: String?
    var hardwareRevision: String?
    var softwareRevision: String?
    var inclineFieldObserved: Bool   // 2ACD flag bit 3 seen at least once
    var controlVerified: Bool        // bring-up checklist passed on this pad
}

@Model final class WalkSession {
    var statusRaw: String             // active, paused, completed, discarded
    var sourceRaw: String             // ble, simulator
    var startedAt: Date
    var endedAt: Date?
    var distanceM: Int
    var movingTimeMs: Int
    var elapsedTimeMs: Int
    var maxSpeedCenti: Int
    var avgSpeedTimeWeightedCenti: Int
    var avgSpeedFromDistanceCenti: Int
    var inclineSourceRaw: String      // reported, commanded, unverified, unavailable
    var avgInclineDeci: Int?
    var maxInclineDeci: Int?
    var elevationGainMm: Int?         // nil when unverified or unavailable
    var elevationLossMm: Int?
    var elevationFromDevice: Bool     // true when 2ACD elevation counters were used
    var energyKcal: Int?              // session delta; nil if total energy never arrived
    var distanceSourceRaw: String     // device, integrated, mixed
    var edited: Bool
    var notes: String
    var healthSyncRaw: String         // off, pending, synced, failed
    var healthWorkoutUUID: UUID?
    var stravaSyncRaw: String
    var stravaActivityID: String?
    var pad: Pad?
    @Relationship(deleteRule: .cascade, inverse: \WalkSample.session)
    var samples: [WalkSample]
}

@Model final class WalkSample {
    var monoMs: Int
    var speedCenti: Int?
    var distanceM: Int
    var inclineDeci: Int?             // nil when the flag was clear or the value was 0x7FFF; 0 is a real 0%
    var rampAngleDeci: Int?
    var commandedInclineDeci: Int?    // last successful target, or a 2ADA 0x06 value
    var heartRate: Int?
    var deviceDistanceM: Int?
    var deviceElapsedS: Int?
    var deviceEnergyKcal: Int?        // absolute pad counter, for the delta; not the session total
    var flags: Int
    var session: WalkSession?
}

@Model final class AppSettings {
    var didFinishOnboarding: Bool
    var unitRaw: String               // km, mi
    var autoStart: Bool
    var stopDebounceSeconds: Int
    var includePracticeWalks: Bool
    var healthEnabled: Bool
    var controlEnabled: Bool          // default false until the bring-up passes
    var runningSpeedCenti: Int        // default 800; at or above this, Health uses .running
    var dailyGoalM: Int?
    var weeklyGoalM: Int?
}
```

`FTMSLedgerSchemaV1.models` lists these four types. A later change adds `FTMSLedgerSchemaV2` and a `MigrationStage`, and does not edit v1. A migration failure leaves the store file in place and shows a short message on launch.

### 10.1 Export and import

CSV, one row per session, header included:

`id,started_at_iso,ended_at_iso,distance_km,moving_time_s,elapsed_time_s,avg_speed_time_weighted_kmh,avg_speed_from_distance_kmh,max_speed_kmh,avg_incline_percent,max_incline_percent,incline_source,elevation_gain_m,energy_kcal,distance_source,source,notes`

JSON is an array of the same objects, plus a `samples` array when exporting a single session. Dates are ISO 8601 in the local offset. Distance in the file is decimal kilometres with three places, produced from integer metres, so a round trip does not gain a metre. Import matches on `id` and refuses to replace a session that already exists unless the owner confirms. Practice walks are omitted from the default export. Empty incline, elevation, and energy cells stay empty. They are not written as zero.

### 10.2 HealthKit

`HealthWriter` runs when a session becomes `completed`, `healthEnabled` is true, and `sourceRaw` is `ble`. Practice replays are never written. The write is the session delta, not the pad's absolute counters: the December capture would contribute 60 m, about 78 s, and 5 kcal, not 1.85 km and 143 kcal.

The API is `HKWorkoutBuilder`, finished at the end of the session. `HKLiveWorkoutBuilder` was considered and is not the first implementation. A live builder needs an `HKWorkoutSession` that must be ended on pause, disconnect, and crash, and its advantage is a workout that appears in Health while the belt is still moving, plus heart rate from an Apple Watch. This app has no watchOS target and no second heart-rate sensor. The same sample series can move to `HKLiveWorkoutBuilder` later without a schema change. The first write is one finished workout, which matches the retry rule.

Configuration:

- Activity type `.walking`, or `.running` when the time-weighted average speed is at or above `runningSpeedCenti` (default 8.00 km/h, inside this pad's 10 km/h range, editable in Settings). The capture is a walk.
- `HKWorkoutSessionLocationType.indoor`.

Sequence: `beginCollection(at: startedAt)`, add the samples below, add pause and resume `HKWorkoutEvent`s from the session engine so Fitness can tell moving time from elapsed time, `endCollection(at: endedAt)`, `finishWorkout`. Store the returned workout's UUID on the session. Duration is `endedAt − startedAt`. The phone clock is the workout clock.

Samples, all from the session rather than the pad's lifetime counters:

| Quantity | Source | When omitted |
| --- | --- | --- |
| `.distanceWalkingRunning` | Session metres | Never, for a kept walk. A zero-distance discarded nudge is not written. |
| `.activeEnergyBurned` | `energyKcal` | When the pad never sent total energy. No second estimate is added from body mass. |
| `.walkingSpeed` or `.runningSpeed`, matching the activity type | Per-second instantaneous samples, converted to m/s | When a sample has no speed. |
| `.heartRate` | Pad heart-rate samples | On this capture, always. The flag was clear. |

There is no `HKWorkoutRoute` and no `HKWorkoutRouteBuilder`. An indoor belt has no locations. Inventing a route, or stuffing incline into altitude samples, would put a false path on the map. Elevation goes in metadata.

Metadata:

| Key | Value |
| --- | --- |
| `HKMetadataKeyIndoorWorkout` | true |
| `HKMetadataKeyElevationAscended` | Elevation gain in metres, only when `inclineSource` is `reported` or `commanded`. Omitted when `unverified` or `unavailable`, so the December capture does not claim a flat walk that was never checked. |
| `HKMetadataKeyElevationDescended` | Elevation loss, on the same condition, and only when it is non-zero. |
| `ftmsLedgerAverageInclinePercent` | The time-weighted average, as a quantity in the metadata dictionary, when incline is `reported` or `commanded`. Health has no standard incline key. |
| `ftmsLedgerInclineSource` | `reported` or `commanded` |
| `ftmsLedgerSessionID` | The session id, used by the retry lookup |

Authorization asks to share workout, distance, active energy, and the matching speed type. Heart rate is added to the share set only if a session actually has heart-rate samples to write. The app does not request read access. A share-usage string is still omitted; the update-usage string is the one in [Permissions](#11-permissions-and-entitlements).

Retry: if `healthWorkoutUUID` is already set, do nothing. If a previous attempt failed after Health accepted the workout, look up a workout with metadata `ftmsLedgerSessionID` equal to this session before creating another. A second `finishWorkout` is not the identity. Turning the toggle off writes nothing further and deletes nothing already in Health. Bulk backfill of older walks happens only when the owner asks.

## 11. Permissions and entitlements

Copy is specific. Bluetooth is how the phone reads the pad. The app does not use location, and `Info.plist` has no location usage string.

`Info.plist` (MVP):

- [ ] `NSBluetoothAlwaysUsageDescription`: "ftmsLedger uses Bluetooth to read distance, speed, incline, and time from your walking pad."
- [ ] When the Control phase ships, that string becomes "ftmsLedger uses Bluetooth to read your walking pad and, if you turn control on, to start, stop, and set its speed and incline."
- [ ] `CFBundleDisplayName`: `ftmsLedger`.
- [x] `UIBackgroundModes` includes `bluetooth-central`, added in the same change as best-effort state restoration (the Later phase). Before that change it was absent: The mode is useful once the phone is locked or in a pocket, and it waits for the restoration milestone. The Y5 usually accepts one central, so a suspended app and the official app holding the link look the same to the owner; the empty state already says to close the other app.

The system prompt appears when `CBCentralManager` is created on the onboarding find page.

When Health ships:

- [ ] `NSHealthUpdateUsageDescription`: "Saves your walks to Apple Health."
- [ ] A share-usage string is added only if a future feature reads Health. The planned write does not need one.
- [ ] `ftmsLedger.entitlements` gains `com.apple.developer.healthkit`.

When widgets ship, the extension and the app share an App Group. That entitlement is absent from the unsigned archive.

`PrivacyInfo.xcprivacy` declares no tracking and no collected data. Settings live on `AppSettings` in SwiftData. A required-reason API entry is added only if the code actually calls that API.

## 12. Background behaviour

The MVP assumption is that the phone is awake and the Walk tab is on screen. `isIdleTimerDisabled` holds the display. That matches an under-desk pad sitting in front of the phone. The session detail disclosure says "Keep ftmsLedger open during the walk." Background delivery is worth adding once that foreground loop matches the Y5, because a locked phone drops the only central the pad will usually accept. It is not part of the first Info.plist.

iOS can deliver CoreBluetooth events in the background when `UIBackgroundModes` contains `bluetooth-central` and the central opts into state restoration. The Live Activity does not keep the radio running. `staleDate` is how the Island admits the number has stopped refreshing.

Later, if the foreground flow is solid:

- [ ] Create `CBCentralManager` with a restoration identifier.
- [ ] On `willRestoreState`, reattach the peripheral and fold any retained samples through `SessionEngine`.
- [ ] If iOS still suspends delivery on this class of pad, keep the "leave the app open" guidance. A custom buffer is a response to a measured loss, not a guess.

There is no Android foreground service in this plan. The product is the iPhone and the iPad.

## 13. Testing

### 13.1 FTMSKit unit tests

`swift test` in `Packages/FTMSKit`, on Linux and on the Mac. Fixtures are hex byte strings. No simulator and no device.

- [ ] Each flag bit adds the right width, and a missing bit does not consume a byte.
- [ ] Little-endian 24-bit distance, including values above 65535.
- [ ] Incline sign: positive, negative, zero, and `0x7FFF` as not available. `0x8000` is a large negative value, not the sentinel.
- [ ] The first Y5 payload `8C04 C800 FE06 0000 0000 008F 0000 0000 1609` decodes to flags `0x048C`, 2.00 km/h, 1790 m, 0.0%, 0.0°, 143 kcal, energy rates 0, elapsed 2326 s, and no trailing byte.
- [ ] Speed `0x0064` is 1.00 km/h. Speed `0x03E8` is 10.00 km/h. Speed `0x00C8` is 2.00 km/h.
- [ ] A short buffer whose flags ask for more bytes returns a parse error and does not trap.
- [ ] Split notifications reassemble. A stray continuation is dropped.
- [ ] Both pace widths, with elapsed time after the pace field, decode to the same elapsed time.
- [ ] Every row of the distance table in [Distance](#93-distance).
- [ ] Start requires two moving samples. One spike does not open a session.
- [ ] Twenty seconds stopped pauses. Speed resumes the same session. Two minutes paused finishes it.
- [ ] Safety key finishes immediately.
- [ ] Remainder carry: 1.00 km/h for 3600 steps of 1 s lands on 1000 m ± 1 m.
- [ ] Replaying `Fixtures/y5-2026-12-03.txt` yields 60 m, 5 kcal, about 78 s, time-weighted speed about 2.45 km/h, distance-based speed about 2.77 km/h, incline source `unverified`, and no elevation.
- [ ] A synthetic incline ramp over a known distance yields the vertical-rise elevation within 1 mm of `Σ Δd × sin(atan(grade))`.
- [ ] Control-point encode and decode for opcodes `0x00`, `0x02`, `0x03`, `0x07`, and `0x08`, and result codes `0x01` through `0x05`.
- [ ] A target outside the supplied range is refused. The published Y5 fallback (1.00–10.00 km/h, 0.0–15.0%) is applied only when the caller passes it explicitly.

`Fixtures/y5-2026-12-03.txt` is those 81 payloads, one per line, taken from the nRF Connect log dated 3 December 2026. The raw log was not in the repository when `FTMSKit` was scaffolded, so the committed file is a reconstructed stand-in: line 1 is the payload quoted in [The owner's pad](#810-the-owners-pad-captured-3-december-2026), and the other 80 lines were rebuilt from the facts recorded there. Its header says so. Replace it with the printed payloads and regenerate `Y5Capture.swift`; `Y5CaptureTests` fails while the two differ. The research decoder `ftms_decode.py` (`decode_2acd`) is the flag walk the fixture was checked with. It is not a source file of the app. Swift `TreadmillData` implements that walk, with the `0x7FFF` sentinel rather than the script's −32768.

### 13.2 App tests

`ftmsLedgerTests` covers the SwiftData store: insert a session, query today's total, exclude a simulator session, cascade-delete samples. These run under `xcodebuild build-for-testing` on the iOS Simulator destination. They are not part of the Linux job.

`ftmsLedgerUITests` launches the app against `ReplayPadTransport`, finishes onboarding on the Y5 replay, and checks that the Walk tab shows a session distance of 0.06 km rather than 1.85 km, that incline reads 0% with the unverified caption, and that History gains a row when practice walks are included. A second test uses the synthetic incline-ramp scenario and checks that the incline row changes. Accessibility identifiers on the primary buttons make the queries stable. The tests do not need a `CBPeripheralManager`.

### 13.3 Real-device checklist (nRF Connect, then the app)

Do this once per pad model, before trusting it. The Y5's 3 December capture already covers the advertising packet, the GATT map, and 81 mid-walk `0x2ACD` payloads. It does not replace the rows below that are still open. Use nRF Connect on the iPhone. Disconnect the official app first. One central at a time.

Already recorded for the Y5, and not to be rediscovered from scratch:

- [x] Advertises `0x1826`, connectable, manufacturer data contains `SPAXV2WL`, service data `01 01 00`. No local name in that log.
- [x] Primary service `0x1826`, plus Device Information and the vendor services named in [The owner's pad](#810-the-owners-pad-captured-3-december-2026).
- [x] Characteristics present: `0x2ACC`, `0x2ACD`, `0x2AD3`, `0x2AD4`, `0x2AD5`, `0x2AD7`, `0x2AD8`, `0x2AD9`, `0x2ADA`, and the custom 128-bit characteristic. `0x2AD6` was not discovered.
- [x] `0x2ACD` flags `0x048C` throughout the capture. Distance steps by 10 m. Speed was 2.0–3.1 km/h. Incline flag set, value 0. Energy rates present and 0. Remaining time absent.

Still to do on this pad, before the logging MVP is trusted:

- [ ] Read `0x2ACC`. Write down both 32-bit masks, including inclination and the speed and inclination target bits.
- [ ] Read `0x2AD4` and `0x2AD5`. Write down minimum, maximum, and minimum increment. Compare the incline increment with the remote's LED steps.
- [ ] Read Device Information, including `0x2A24`. Record the model string. Do not switch the app to miles if it starts with `y`.
- [ ] Read `0x2AD3`. Note idle versus manual.
- [ ] Enable notify on `0x2ADA`. Start and stop from the pad's own button and from the remote. Record opcodes.
- [ ] With notifications on `0x2ACD`, change incline from the remote across several LED steps and back to 0%. Save the hex. This is the verification in [Incline](#811-incline). Do not write `0x2AD9` on this pass.
- [ ] Stop the belt. Record whether distance keeps counting, freezes, disappears, or resets to zero.
- [ ] Paste any new hex into `FTMSKit` fixtures beside the December capture. Confirm the app's live distance stays within one percent of the pad console over a 10-minute walk, or that the difference is explained by the baseline and the 10 m quantum.
- [ ] Walk away with the phone until the link drops, come back, and confirm the session resumes without a doubled total.
- [ ] Force-quit the official app and confirm the pad accepts the new connection.

For a different pad the full list starts from the top, including "does `0x1826` appear at all". If it is absent, write down every service UUID, especially `FFF0` / `FFF1` / `FFF2`, `FE00`, and `1234`. Stop. That pad is outside the MVP.

### 13.4 Checks before a phase is done

- [ ] iPhone: Dynamic Type at the largest accessibility size, dark mode, VoiceOver on Walk and History, Reduce Motion on, Increase Contrast on.
- [ ] iPad: the sidebar shows Walk, History, and Settings, and the Walk column still updates.
- [ ] Kill the app mid-session and relaunch. Resume or close behaves as specified.
- [ ] A practice walk leaves the all-time total unchanged while "include practice walks" is off.
- [ ] The Y5 replay shows 0.06 km and an unverified 0% incline, not the pad's absolute counters.
- [ ] The three previews render for every screen.

In the app, Settings → Walking Pad → Pad Check shows each read above as it arrives (feature masks decoded, both ranges, Device Information, Training Status, every `0x2ADA` notification, the incline field's range this connection), keeps the by-eye items on the pad, and records everything to a file in the fixture format (`HH:MM:SS.mmm UUID HEX`, `>` for a write the phone sent). `CaptureFile` in `FTMSKit` reads that format and the December two-column one, and any recording can be replayed as a practice walk.

### 13.5 Control bring-up checklist

This is the Control phase, after 13.3. The owner is off the belt for the first Start. The order and the safety rules are [Control Point](#89-control-point-0x2ad9).

The app walks this list in Settings → Walking Pad → Control Bring-Up. Control is live only while that screen is open, each step sends one procedure, and the screen logs every write and indication. Marking it passed sets `controlVerified` on the pad, which is what makes the Belt Control toggle available in Settings.

- [ ] Indications enabled on `0x2AD9`, notifications on `0x2ADA`, ranges already read.
- [ ] Request Control returns success.
- [ ] Start then immediate Stop. The belt moves, then stops. Both indications are success.
- [ ] Set Target Speed to a low in-range value. `0x2ACD` speed moves toward it. Stop still works if a later set-speed fails.
- [ ] Set Target Inclination by one increment. Record the LED, the measured field, and the commanded value. Return to 0%.
- [ ] Pull the phone out of range mid-command. On return, the app does not send Start, and the banner names the remote.
- [ ] A second phone, or the official app, cannot hold the link at the same time. The empty state says so.

## 14. Privacy

- [ ] No account. No sign-in screen. No server in the MVP.
- [ ] The SwiftData store stays in the app sandbox. Uninstalling the app removes it. Settings → About says so.
- [ ] No analytics, no crash reporter, and no advertising SDK. If a crash reporter is added later, it is opt-in and it does not receive workout rows, Bluetooth identifiers, or health data.
- [ ] Bluetooth traffic is between the phone and the pad.
- [ ] Export happens when the owner taps Share. The share sheet is the system's.
- [ ] Apple Health writes happen only after an explicit toggle, and only for walks completed after the toggle. Existing walks are written in bulk only if the owner asks.
- [ ] Strava is the exception to "no account", and it is off. The token lives in the Keychain. Disconnect deletes the token. Failed uploads stay on the phone.
- [ ] Logs that contain raw GATT bytes exist only in debug builds. The one exception is a pad recording the owner starts by hand in Settings → Walking Pad → Pad Check: it is written to the app's Documents in the fixture format and leaves the phone only through the share sheet.

## 15. Commit conventions

[Conventional Commits](https://www.conventionalcommits.org/). One concern per commit.

```
<type>(<scope>): <imperative summary>
```

Types: `feat`, `fix`, `docs`, `test`, `refactor`, `perf`, `chore`, `build`, `ci`.

Scopes: `ftms`, `ble`, `session`, `ui`, `store`, `export`, `health`, `strava`, `sim`, `widgets`, `ci`.

Examples:

```
feat(ftms): parse treadmill data flags and 24-bit distance
fix(session): keep metres when the pad counter resets
test(ftms): cover frozen distance and speed integration
ci: build an unsigned iOS archive
docs: correct the pace-width note
```

The summary names ftmsLedger only when the subject would otherwise be ambiguous. User-visible copy inside the diff still says `ftmsLedger`.

A SwiftData schema change is its own `feat(store)` commit, and it only adds a new schema version. Regenerating `ftmsLedger.xcodeproj` belongs in the commit that added the files.

## 16. Continuous integration

The workflow file is `.github/workflows/build-unsigned-ios.yml`, named **Build unsigned iOS**. It was added with the Xcode project.

It is the LocalScale workflow ([`.github/workflows/build-unsigned-ios.yml`](https://github.com/andreazllin/localscale-app/blob/main/.github/workflows/build-unsigned-ios.yml)), which itself follows the unsigned archive in [widgets-atelier-app](https://github.com/open-atelier/widgets-atelier-app/blob/main/.github/workflows/build-unsigned-ios.yml), retargeted at ftmsLedger. It requests `contents: read`. It uses no secrets, no signing certificate, no provisioning profile, and no TestFlight upload. It does not create a GitHub Release. The artifact is the point.

### 16.1 Triggers and permissions

```yaml
name: Build unsigned iOS

on:
  push:
    branches: [main]
  workflow_dispatch:

permissions:
  contents: read
```

### 16.2 Job `test-linux`

Name: Test core packages on Linux. Runner: `ubuntu-24.04`. Timeout: 30 minutes.

1. Checkout with `actions/checkout@v7.0.1`.
2. Install Swift 6.4.3. `apt-get` installs `libncurses6`, `libcurl4`, `libxml2`, `libpython3.12`, and `zlib1g`. Download `https://download.swift.org/swift-6.4.3-release/ubuntu2404/swift-6.4.3-RELEASE/swift-6.4.3-RELEASE-ubuntu24.04.tar.gz` and unpack it to `/opt/swift`. Append `/opt/swift/usr/bin` to `GITHUB_PATH`.
3. Run `swift --version`, then `swift test --package-path Packages/FTMSKit`.

This job is the gate that the parser and the session engine stay free of Apple frameworks. A `import CoreBluetooth` in the package fails here.

### 16.3 Job `build`

Name: Build unsigned IPA. Runner: `macos-26`. Timeout: 60 minutes. `DEVELOPER_DIR` is `/Applications/Xcode_26.5.app/Contents/Developer`. The shell is bash.

1. **Checkout** with `actions/checkout@v7.0.1`.
2. **Verify the toolchain.** If `DEVELOPER_DIR` is missing, print the Xcode apps under `/Applications` and fail. Then `xcodebuild -version` and `swift --version`.
3. **Test the package again** with `swift test --package-path Packages/FTMSKit`, so a Mac-only Swift regression is caught before the archive.
4. **Build unit and UI tests** with `xcodebuild build-for-testing`:
   - `-project App/ftmsLedger.xcodeproj`
   - `-scheme ftmsLedger`
   - `-destination "generic/platform=iOS Simulator"`
   - `-derivedDataPath "$RUNNER_TEMP/DerivedDataTests"`
   - `CODE_SIGNING_ALLOWED=NO`
   - `CODE_SIGNING_REQUIRED=NO`
   - `CODE_SIGN_IDENTITY=""`
   - `DEVELOPMENT_TEAM=""`
   The scheme includes `ftmsLedgerTests` and `ftmsLedgerUITests`, so this step compiles both.
5. **Resolve packages** with `xcodebuild -resolvePackageDependencies` on the same project and scheme.
6. **Archive** a Release build:
   - `-configuration Release`
   - `-destination "generic/platform=iOS"`
   - `-archivePath "$RUNNER_TEMP/ftmsLedger.xcarchive"`
   - the same four signing overrides
   - `APP_BUNDLE_ID=gh.it.andrealin.ftmsledger`. Every bundle id in `project.yml` derives from `APP_BUNDLE_ID` (the widget is `$(APP_BUNDLE_ID).widgets`, the App Group `group.$(APP_BUNDLE_ID)`). A command-line `PRODUCT_BUNDLE_IDENTIFIER` override would give the extension the app's own id and break the archive.
7. **Package the IPA.** Expect exactly one `.app` under `Products/Applications`. `codesign -d` on that app must fail, which means the app is unsigned; if the command succeeds, fail the job. Read `CFBundleIdentifier` with `PlistBuddy` and require `gh.it.andrealin.ftmsledger`. Name the file `ftmsLedger-<shortsha>-unsigned.ipa`, where the short sha is `git rev-parse --short HEAD`. Copy the app into `Payload/` with `ditto`, then zip that directory with `ditto -c -k --sequesterRsrc --keepParent`.
8. **Upload** with `actions/upload-artifact@v4`. The artifact name is the IPA filename. `if-no-files-found` is `error`.

The package step also checks `PlugIns`: exactly one `.appex`, bundle id `gh.it.andrealin.ftmsledger.widgets`, extension point `com.apple.widgetkit-extension`. That check is the one widgets-atelier uses so a widget-less archive cannot pass quietly.

### 16.4 What the unsigned IPA can and cannot do

`CODE_SIGNING_ALLOWED=NO` produces an app with no signature and no entitlements. The IPA will not install until it is re-signed (AltStore or Sideloadly, the same route LocalScale documents).

HealthKit, an App Group, and a Live Activity extension depend on entitlements or on an embedded signed extension. Those features work from a build Andrea signs herself in Xcode, with her team selected on the `ftmsLedger` scheme. They are not acceptance criteria for the Actions artifact. Foreground Bluetooth, the log, and the simulator are what a re-signed unsigned build can demonstrate. The artifact's job in CI is to prove the project compiles, the tests build, the bundle id override stuck, and the app was not accidentally signed.

## 17. Milestones

Each milestone is done when its acceptance list is true. There is no calendar on these.

### M0 — Plan

- [x] This document is on `main`.
- [x] The defaults in [Open questions](#181-open-questions) were revised with the Y5 capture on 3 December 2026.

### M1 — FTMSKit

No screens.

- [ ] `swift test --package-path Packages/FTMSKit` passes on Linux with Swift 6.4.3 and on a Mac.
- [ ] The simulator scenarios, and `Fixtures/y5-2026-12-03.txt`, produce bytes that travel through the parser into `SessionEngine`.
- [ ] The Y5 replay yields 60 m, 5 kcal, an unverified 0% incline, and no elevation.
- [ ] A one-hour steady walk at 3 km/h yields 3000 m ± 1 m.

### M2 — App, store, practice walk

- [ ] `App/ftmsLedger.xcodeproj` opens in Xcode. The scheme is `ftmsLedger`. Swift 6 strict concurrency is on.
- [ ] Onboarding can be finished with a practice walk. The Walk, History, and Settings tabs behave as the screen table says, including the iPad sidebar.
- [ ] SwiftData schema v1 is created on first launch.
- [ ] The Y5 replay updates the live distance to 0.06 km, not 1.85 km, and shows incline 0% as unverified. With practice walks excluded, the all-time total is unchanged. With them included, History shows the row.
- [ ] Light, dark, and AX5 previews exist for every screen.
- [ ] `.sensoryFeedback(.success, trigger:)` fires when the practice session is saved.

### M3 — The Y5, read path

- [ ] The open rows of the [real-device checklist](#133-real-device-checklist-nrf-connect-then-the-app) are filled in, including `0x2ACC`, both ranges, Device Information, and a capture while the remote changes incline.
- [ ] The December payloads are a fixture, and any new hex sits beside them.
- [ ] Scan, connect, reconnect, auto start, auto stop, and history all work against the Y5 on an iPhone. The session uses deltas when the pad's counters are already non-zero.
- [ ] A 10-minute comparison against the pad console is within the rule in the checklist. The 10 m distance quantum is an explanation, not a failure.
- [ ] Incline source is `reported` if the field moved with the remote, and stays `unverified` if it did not. Elevation is shown only for `reported` or `commanded`.
- [ ] Forgetting the pad and denying Bluetooth both land on `ContentUnavailableView` with a way forward.
- [ ] No byte was written to `0x2AD9` in this milestone.

### M4 — Unsigned iOS workflow

- [ ] `.github/workflows/build-unsigned-ios.yml` matches [section 16](#16-continuous-integration).
- [ ] A push to `main` runs `test-linux` and `build`. The Linux job tests `FTMSKit`. The Mac job archives `ftmsLedger-<sha>-unsigned.ipa` with bundle id `gh.it.andrealin.ftmsledger` and uploads it.
- [ ] The archive step fails if `codesign -d` reports a signature.

### M5 — Logbook and system surfaces

- [ ] Goals, streaks, CSV/JSON export and import, discard prompt, distance edit, and notes match [section 4.2](#42-next).
- [ ] An edited distance is what the total and the export use.
- [ ] The widget shows today's kilometres and the week trend.
- [ ] The Live Activity goes stale after a dropped connection.
- [ ] "How far did I walk today?" answers from the local-day total.
- [ ] These three are verified from a build signed in Xcode.

### M6 — Health

- [ ] A completed walk writes one indoor workout through `HKWorkoutBuilder`, `.walking` or `.running` by the speed threshold, with session distance, session active energy when the pad sent it, duration, and pause events.
- [ ] Elevation ascended is written only when incline source is `reported` or `commanded`. The December-style unverified 0% writes no elevation metadata.
- [ ] No workout route is created.
- [ ] Repeating the sync does not duplicate the workout. The workout UUID, backed by `ftmsLedgerSessionID`, is the identity.
- [ ] Turning the toggle off writes nothing further. Workouts already written are left alone.
- [ ] Simulator and replay sessions are never written.
- [ ] The write is verified from a build signed in Xcode. The unsigned artifact is not the test vehicle.

### M7 — Control bring-up

- [ ] The [control checklist](#135-control-bring-up-checklist) is true on the Y5, including Request Control, Start, Stop, Pause, Set Target Speed, and Set Target Inclination.
- [ ] A command outside the supported range is refused. Stop still works when a set-speed indication fails.
- [ ] Disconnect mid-command does not send Start on reconnect, and the banner names the remote.
- [ ] The app incline capture is compared with the remote capture. The pad's incline source is updated from that evidence.
- [ ] The Settings toggle ships off until this checklist is done.

### M8 — Only if a pad or a measurement requires it

- [ ] Background: state restoration either folds samples through `SessionEngine`, or the in-app copy still says to leave the app open. `bluetooth-central` is added in the same change, not before.
- [ ] FitShow `FFF0`, or another vendor protocol, has its own short plan addendum and its own fixtures. It is not folded into the FTMS parser. The Y5 does not need it.

## 18. Open questions and risks

### 18.1 Open questions

Defaults are in effect until the owner changes them.

| Question | Default |
| --- | --- |
| Which pad? | The owner's HomeFitnessCode Y5 (Yeehan Tech, Bricobravo). The app still supports any pad that exposes `0x1826`. "Kinomap compatible" or "FitShow compatible" is not sufficient. |
| Does the inclination field track the belt? | Unknown. The December capture reported 0% with the flag set, and the owner does not remember changing incline then. Treated as `unverified` until the remote capture and, later, the app capture. Not treated as "unsupported". |
| Incline step size? | Unknown. Listing says 0–15%. `0x2AD5` was discovered and not read. Stepper uses that increment once read. Continuous versus about 15 levels stays open until the LED is compared with the field. |
| Feature masks and numeric ranges? | Unknown. Next connect reads `0x2ACC`, `0x2AD4`, and `0x2AD5` before trusting control. |
| Will the control opcodes work? | Untested. The official app sends them. Bring-up is M7, with the owner off the belt for the first Start. |
| Are the pad's kcal trustworthy? | Total energy rose by 5 kcal in 78 s, which is a plausible walking burn, and is what Health will store. Per-hour and per-minute were present and stuck at 0, so they are hidden. |
| Walk versus run in Health? | `.walking` below 8.00 km/h time-weighted, `.running` at or above. The threshold is `runningSpeedCenti`, default 800. The December capture is a walk. |
| Units? | Kilometres by default, miles available. Storage and the wire speed stay in metres and km/h. The official app's "model string starts with `y` → miles" rule is not used, even after `0x2A24` is read. |
| Week starts on which day? | Monday. The Walk tab uses that. The History chart's "Week" is a trailing seven days. |
| What counts as a streak day? | Any local day with a kept session. A discarded nudge does not count. |
| Daily goal? | Unset until the owner types one. |
| Should the phone move the belt? | Yes, after M7. The Settings toggle ships off, and the logging connection never writes `0x2AD9`. |
| Is screen-on logging acceptable for the first version? | Yes. `bluetooth-central` waits until the foreground loop matches the pad. |
| Resume window after the app is killed? | 15 minutes, then the session is closed with the metres already stored. |
| Minimum kept walk? | Prompt to discard under 20 m and under 45 s of moving time. |
| Accent color? | One color in `AccentColor`, light and dark variants. Chosen when the asset catalog is created. |
| Vendor services `FF10`, `FFC0`, and `D18D2C10-…`? | Ignored. A debug dump may list them. |

### 18.2 Risks

- **Proprietary pads.** A cheap pad may speak only FitShow `FFF0` (service `FFF0`, notify `FFF1`, write `FFF2`, framed as `02 CMD … FCS 03`), or a KingSmith / WalkingPad private service. Those pads will not work in the MVP. The connect flow records the GATT table and stops, which is the input for a later fallback. FitShow's own material also says the module can speak FTMS for apps such as Kinomap. Some units expose both. ftmsLedger uses `0x1826` and ignores `FFF0` when both are present.
- **Advertisement without the service UUID.** Handled by the two-step scan. A noisy room makes "Show other devices" a long list. The list is sorted by signal and does not auto-connect.
- **Distance semantics.** The spec says total distance since the training session started. The Y5 capture connected at 1790 m and 38:46, and the counter then stepped by 10 m. The accumulator uses deltas and a baseline, so those 1790 m never become today's walk. A 10 m plateau of many seconds is quantization, not a frozen counter. A lifetime odometer connected mid-life must not dump years of metres into today. The same baseline applies to energy (143 kcal already on the machine) and to device elapsed time.
- **Stuck incline.** Hiding incline, or writing 0 m of elevation, because one capture read 0% would drop the metric the listing advertises. The flag was set. The UI shows 0% and says it is unverified until a session moves the field or a commanded series is allowed to stand in. See [Incline](#811-incline).
- **Two speed averages.** On the capture, time-weighted instantaneous speed is about 2.45 km/h and distance over time is about 2.77 km/h. That gap is the 10 m quantum on a 78 s window. Both numbers are stored. Neither is "fixed" to match the other.
- **Pace width.** A wrong guess shifts elapsed time. It must not shift stored distance. The phone clock is authoritative for duration. The Y5 fixture never set the pace bits, so it does not resolve the guess. See [Pace width](#85-pace-width).
- **Sentinel mix-up.** `ftms_decode.py` treats signed `0x8000` as not available. The SIG value for these `Int16` fields is `0x7FFF`. Swift follows the SIG. Copying the script's sentinel would disagree with the spec and would not have changed this capture.
- **Vendor unit heuristic.** A model string that starts with `y` makes the official app show miles. The wire speed is still km/h. Following that heuristic would mis-label an EU pad. Settings is the only unit switch.
- **Single connection.** The official app holding the link looks like "ftmsLedger cannot see the pad". The empty state says to close the other app. This is the usual case; the capture only proves that one central could connect.
- **Background.** Easy to over-promise. The plan does not. The disclosure and the Live Activity stale date are part of the feature. Background mode is useful on this pad and still waits until logging is solid.
- **Unsigned archive.** HealthKit and the Live Activity will be missing from the Actions IPA. Treating that artifact as the device test will make those features look broken. Device acceptance for them is a signed Xcode run.
- **SwiftData migrations.** The first schema is small. A later incompatible change needs an explicit `MigrationStage` and a test that opens a v1 store. Editing `FTMSLedgerSchemaV1` after it has shipped will strand the owner's walks.
- **Strict concurrency and CoreBluetooth.** `CBCentralManagerDelegate` is not `Sendable`. Keeping the central on the main actor, and passing only `Data` and engine values off that actor, is the constraint. A private BLE queue would need a dedicated isolation domain and is not part of the MVP.
- **Control safety.** No control command has been sent to this pad. A bad write can start the belt. The control phase is gated, clamped, and absent from the logging connection. Stop has to remain the next procedure when a set-speed fails. On disconnect the app must not assume the belt stopped, and must not send Start when the link returns. Reset (`0x01`) is not in the UI.
- **Steps.** The official app claims to read steps from `0x2ACD`. The captured records have no trailing bytes and the standard characteristic has no step field. Inventing one would shift nothing today and would mis-parse a future longer record. Steps stay out until a capture shows a real field.

## 19. References

- Bluetooth Fitness Machine Service, FTMS.TS.p6 (2024-10-08). Field order, control-point opcodes, status opcodes, and the advertising service-data layout follow that text.
- Bluetooth GATT Specification Supplement, `org.bluetooth.characteristic.treadmill_data` (assigned numbers as of 25 November 2026).
- Research decoder `ftms_decode.py`, function `decode_2acd`. Flag bits, field order, widths, and scales for the 3 December 2026 nRF Connect capture of the Y5. The script is not part of the app. Swift `TreadmillData` follows that walk and uses the SIG `0x7FFF` sentinel where the script uses −32768. The decoded table is `ftms_session.csv` (81 data rows).
- HomeFitnessCode Y5, EU listing via Bricobravo: 1–10 km/h, 0–15% incline, 150 kg. Vendor company Yeehan Tech. Official app: uni-app / DCloud, advertisement filter `SPAXV2WL`, control writes on `0x2AD9`, history limited to the last instantaneous speed.
- LocalScale: repository layout, `App/project.yml`, SwiftData schema, tabs with `.sidebarAdaptable`, previews, and [`.github/workflows/build-unsigned-ios.yml`](https://github.com/andreazllin/localscale-app/blob/main/.github/workflows/build-unsigned-ios.yml).
- widgets-atelier unsigned iOS workflow, the ancestor of that file: [build-unsigned-ios.yml](https://github.com/open-atelier/widgets-atelier-app/blob/main/.github/workflows/build-unsigned-ios.yml).
- Apple Human Interface Guidelines: tab bars and sidebars, typography and Dynamic Type, color, accessibility, haptics, widgets, and Live Activities.
