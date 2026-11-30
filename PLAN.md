# ftmsLedger implementation plan

Status: planning only. No application code is scaffolded yet.

This revision replaces the Expo plan. **ftmsLedger** (that casing in every user-visible string, type name, and comment) is a native SwiftUI app for iPhone and iPad. It logs kilometres, time, and speed from an under-desk walking pad over Bluetooth Low Energy, using the Bluetooth SIG Fitness Machine Service, so the owner can keep her km without a vendor app.

Pinned for this revision (30 November 2026), following [LocalScale](https://github.com/andreazllin/localscale-app):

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

- [ ] Show walked distance in kilometres, taken from the pad, without FitShow, Kinomap, or any other vendor app.
- [ ] Record each walk as a session: distance, moving time, elapsed time, speed, and incline when the pad reports it.
- [ ] Start and stop a session from the belt itself, with a manual override.
- [ ] Survive a counter reset, a brief disconnect, and pads that only publish distance while the belt is moving.
- [ ] Show running totals for today, this week, this month, and all time.
- [ ] Keep every workout on the phone. No account.
- [ ] Feel like a system app: stock SwiftUI, Dynamic Type, light and dark mode, VoiceOver, and the iPad sidebar.
- [ ] Be developable before a pad arrives, through a simulator that emits real FTMS bytes and runs in `swift test` on Linux.

The shopping context matters. The owner is comparing budget walking pads. Many are advertised as FitShow or Kinomap compatible. At least one HomeFitnessCode pad's own app speaks FTMS. Kinomap compatibility is a hint, not proof: Kinomap also speaks vendor protocols. A pad is in scope for the first release only when it exposes Fitness Machine Service `0x1826`.

## 2. Non-goals

- Android, a web client, watchOS, and a Mac app. The package still compiles on macOS and Linux so the parser can be tested there.
- Outdoor GPS runs, route maps, or step counting from the phone.
- A separate heart-rate strap. If the pad includes heart rate inside Treadmill Data, store it. Pairing a second sensor is out of scope.
- Invented calories. Show expended energy only when the pad sends it.
- Accounts, cloud backup, social features, analytics, or Health Connect.
- Remote control of belt speed or incline in the first release. It is a later, opt-in, safety-gated feature.
- FitShow `FFF0`, KingSmith, or other proprietary protocols in the first release.
- A promise that iOS will keep logging with the screen locked. See [Background behaviour](#13-background-behaviour).

## 3. User stories

- As the owner, I want today's kilometres on the Walk tab when I open ftmsLedger, so I do not open a vendor app to know what I walked.
- As the owner, I want the session to begin when the belt starts and to end when the belt has stayed stopped, so a walk is logged even if I forget to tap start.
- As the owner, I want a short pause (tying a shoe, picking up a glass) to pause the moving clock without splitting the walk into two sessions.
- As the owner, I want a Bluetooth blip to reconnect into the same session, without double-counting the metres already walked and without losing them.
- As the owner, I want a correct distance even when the pad reports distance only while the belt is moving, or resets its counter every time the belt stops.
- As the owner, I want incline recorded and shown when the pad has it, and I want the screen to omit incline when the pad has none.
- As the owner, I want week, month, and all-time kilometres, plus a simple goal and streak, so the daily number has a context.
- As the owner, I want to export one walk or the whole history as CSV or JSON, and to import a file I exported earlier.
- As the owner, I eventually want the same walk in Apple Health, written once, as a walk.
- As the owner, I do not want an account, and I do not want the app to upload anything unless I later opt in to Strava.
- As the owner, before the pad arrives, I want a simulated pad so the live screen and the totals behave.
- As the owner, I want to ask Siri how far I walked today, and I want today's kilometres on the Home Screen and the Lock Screen.
- As the owner, if a future pad allows it and I explicitly turn it on, I want the phone to set speed or incline, clamped to the range the pad advertises.

## 4. Feature phases

Each item is one of: **MVP**, **Next**, or **Later**. MVP is the logging loop on a real FTMS pad, plus the simulator needed to build it. Next is the rest of the personal logbook and the system surfaces that read the log. Later needs HealthKit, the network, belt control, or a pad that is not FTMS.

### 4.1 MVP

- [ ] XcodeGen project, committed `App/ftmsLedger.xcodeproj`, scheme `ftmsLedger`, Swift 6 strict concurrency.
- [ ] `Packages/FTMSKit`: parser, control-point codec, session engine, and a simulator that emits Treadmill Data bytes. `swift test` passes on Linux.
- [ ] CoreBluetooth central in the app target: scan, connect, remember, and reconnect to a peripheral that exposes service `0x1826`.
- [ ] Read Fitness Machine Feature (`0x2ACC`) and, when present, Supported Speed Range (`0x2AD4`) and Supported Inclination Range (`0x2AD5`).
- [ ] Subscribe to Treadmill Data (`0x2ACD`). Also subscribe to Fitness Machine Status (`0x2ADA`) and Training Status (`0x2AD3`) when they exist.
- [ ] Onboarding, then tabs: Walk, History, Settings. On iPad, `.sidebarAdaptable`.
- [ ] Live session on the Walk tab: distance, speed, moving time, elapsed time, incline when known, connection state.
- [ ] Auto start and auto stop from belt speed, with status opcodes used when the pad sends them.
- [ ] Manual start, pause, and stop.
- [ ] Session history, a chart, and a session detail screen.
- [ ] Totals for today, this week, this month, and all time, updated while a walk is in progress.
- [ ] Distance accumulator that handles counter resets, reconnects, and speed integration when device distance is missing or frozen.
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

### 4.3 Later

- [ ] Apple Health write of a completed walk. Write-only. Retry-safe. The Settings toggle and the onboarding step ship with this phase.
- [ ] Optional Strava upload. The only networked feature. Off until the owner connects an account. Token in the Keychain.
- [ ] Optional speed and incline control through the Fitness Machine Control Point (`0x2AD9`), off by default, with a safety interlock.
- [ ] Best-effort CoreBluetooth state restoration so a walk can continue if iOS suspends the app. Documented as best-effort.
- [ ] FitShow service `FFF0` read path, only after a purchased pad lacks `0x1826` and nRF Connect shows `FFF0`.
- [ ] Other proprietary families (WalkingPad `FE00`, KingSmith `0x1234`) only under the same rule: a pad on the desk needs it, and the GATT table has been recorded.

### 4.4 Out of every phase unless a new plan says otherwise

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
| Save a walk to Apple Health | HealthKit `HKWorkout` of type `.walking`, plus distance and duration quantities | Later |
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
    PadCentral.swift             CoreBluetooth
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
      Detect.swift
      Simulator.swift            emits Data payloads
    Tests/FTMSKitTests/
scripts/
  test-core.sh                   swift test --package-path Packages/FTMSKit
```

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
| Onboarding | `NavigationStack`, paged `TabView`, `ProgressView`, `Picker`, `Toggle` (Health, when that phase exists), `Button` `.borderedProminent` | Pages, in order: what Bluetooth is for (read distance, speed, and time from the pad; nothing leaves the phone); units, kilometres or miles, default kilometres; find the pad. The find page shows `ProgressView("Looking for a walking pad")` until a peripheral with `0x1826` is chosen, then a checkmark `Label` and the pad's name. The Bluetooth system prompt is triggered by creating `CBCentralManager` on this page, not at first launch. Continue is disabled on the find page until a pad is remembered. The optional Apple Health page is inserted before the find page only when the Health phase ships. |
| Live session (Walk tab) | `Text` with `.contentTransition(.numericText())` and `.monospacedDigit()`, `Gauge`, `Label`, `ContentUnavailableView`, `Button` | With no remembered pad, `ContentUnavailableView("No walking pad", systemImage: "figure.walk", description:)` and a button back to the find step. With a pad and no active walk, the hero is today's kilometres, then `Label` rows for this week, this month, and all time. An active or paused walk replaces the hero with the session distance. Speed is a `Gauge` from 0 to the pad's maximum, or to 6 km/h when the range was not read, with the numeric speed as `currentValueLabel` and the word "Speed". Moving time, elapsed time, and connection state are `Label`s (`clock`, `timer`, `bluetooth`). Incline is a `Label` with `mountain.2.fill` only when a real value has arrived. `0.0%` is shown when the pad reported zero. Connection copy is "Connected", "Reconnecting", or "Pad out of range", each a `Label`, never a color by itself. Pause and Stop, or Resume and Stop, are bordered buttons in the safe area. `.sensoryFeedback(.success, trigger:)` fires when the session is saved. While this session is on screen, the idle timer is disabled. |
| History | `List` `.listStyle(.insetGrouped)`, `Section` per month, `Chart` with `BarMark` and `LineMark`, `Picker` `.segmented`, `.swipeActions`, `.contextMenu`, `.searchable`, `ContentUnavailableView` | Navigation title "History". The first section is the chart: `BarMark` of kilometres per day in the selected range, and `LineMark` of the cumulative kilometres over that range. The segmented `Picker` is Week, Month, Year, All, stored the way LocalScale stores `ChartRange` (trailing week, trailing month, trailing year, or everything). Sections below are one per calendar month, newest first, each row a `NavigationLink` to session detail showing distance (`.monospacedDigit()`), moving time, and the pad name. Swipe to delete, with a destructive role, confirming first. The context menu offers Export (when export exists), Edit distance, and Add note. `.searchable` filters notes. Empty history is `ContentUnavailableView("No walks yet", systemImage: "figure.walk", description:)`. The chart has `.accessibilityChartDescriptor`. |
| Session detail | `List`, `LabeledContent`, `DisclosureGroup`, `ShareLink` | Inline title is the start date and time. `LabeledContent` rows: distance, moving time, elapsed time, average speed, maximum speed. Incline average and maximum when known. Heart rate average when the pad sent it. A `DisclosureGroup` titled "How distance was counted" holds the source (`device`, `integrated`, or `mixed`), whether the value was edited, and the pad name. Notes sit in that list once they exist. Share, once export exists, uses `ShareLink` for this session's CSV and JSON. There is no map. |
| Settings | `Form`, `Section`, `Toggle`, `Stepper`, `NavigationLink`, `confirmationDialog` | Sections: Pad (`NavigationLink` to forget and to find a pad again, showing the remembered name); Units (`Picker`, kilometres or miles); Walk detection (`Toggle` for auto start, `Stepper` for the stop debounce in seconds); Goals (`NavigationLink`, Next); Apple Health (`Toggle`, Later, off until the phase exists); Data (`NavigationLink`s for export and import, and a destructive "Delete all walks" behind a `confirmationDialog`); Practice (`Toggle` "Include practice walks in totals", default off, and a button that runs the simulator); About (version, and "Walks stay on this device."). |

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

Preview data is an in-memory `ModelContainer` plus a `FTMSKit` snapshot, so the canvas does not need a pad. Include an empty state, an active walk, and a walk with incline unknown.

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

## 8. FTMS protocol

Normative sources:

- Bluetooth SIG Fitness Machine Service specification, revision FTMS.TS.p6 (2024-10-08). Field behaviour, control point, and status opcodes below follow that text.
- Bluetooth SIG GATT Specification Supplement entry `org.bluetooth.characteristic.treadmill_data`, as published in the SIG assigned-numbers repository (read 25 November 2026, commit `805932b`). Field widths and units follow that YAML, with one deliberate exception for pace width noted in [Pace width](#84-pace-width).

All multi-byte integers are little-endian. The parser walks a cursor. Fixed offsets are wrong as soon as any optional field is absent.

### 8.1 Services and characteristics

| Name | UUID | Use in ftmsLedger |
| --- | --- | --- |
| Fitness Machine Service | `0x1826` | Required. A pad without it is not an MVP pad. |
| Fitness Machine Feature | `0x2ACC` | Read once after connect. Two little-endian `UInt32` masks. |
| Treadmill Data | `0x2ACD` | Notify. The live sample stream. Also readable; a read at disconnect is a summary, not the log. |
| Training Status | `0x2AD3` | Read and notify when present. |
| Supported Speed Range | `0x2AD4` | Read when present. Mandatory in the spec if speed target setting is supported. |
| Supported Inclination Range | `0x2AD5` | Read when present. Mandatory in the spec if inclination target setting is supported. |
| Fitness Machine Control Point | `0x2AD9` | Write and indicate. Later, and only for control. Enable indications before any write. |
| Fitness Machine Status | `0x2ADA` | Notify when present. The spec requires it if the Control Point exists. |
| Device Information | `0x180A` | Optional read of manufacturer and model, to label generic names such as "FTMS". |

16-bit UUIDs expand to the Bluetooth base `0000XXXX-0000-1000-8000-00805F9B34FB`. `FTMSKit` stores them as `CBUUID` strings so the package can build without CoreBluetooth; the app passes them to `CBUUID(string:)`.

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

Both raw masks are stored on the pad. The parser trusts the Treadmill Data flags for each notification. The feature bits decide which controls to offer later.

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
| 10 | Total Energy | `UInt16` | kilocalorie. `0xFFFF` means not available. |
| 11 | Energy per Hour | `UInt16` | kilocalorie. `0xFFFF` means not available. |
| 12 | Energy per Minute | `UInt8` | kilocalorie. `0xFF` means not available. |
| 13 | Heart Rate | `UInt8` | beats per minute |
| 14 | Metabolic Equivalent | `UInt8` | 0.1 MET |
| 15 | Elapsed Time | `UInt16` | seconds since the pad's training session started. Wraps at 65535. |
| 16 | Remaining Time | `UInt16` | seconds |
| 17 | Force on Belt | `Int16` | newton. `0x7FFF` means not available. |
| 18 | Power Output | `Int16` | watt. `0x7FFF` means not available. |

24-bit distance is three bytes, low byte first. The maximum is 16,777,215 m. A backwards jump is a reset, not an overflow.

The spec recommends notifications about once per second. The interval is not configurable. The engine must not assume a 1.000 s period.

After connect, request a larger ATT MTU (185, or what iOS negotiates). A default payload of 20 bytes cannot hold every field at once. Many budget pads send a short subset (flags, speed, distance, maybe incline, elapsed time) that fits in 20 bytes. Both shapes must parse.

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
- [ ] If both widths fit, prefer the width already locked for this connection. Until one locks, prefer `UInt8` on the first session of an unknown pad, because that is the layout seen on the class of pad being shopped for, and record the choice on the pad once a later notification disambiguates it.
- [ ] Session duration does not depend on this guess. The phone's monotonic clock (`ContinuousClock`) is the source of truth for moving time and elapsed time. Device elapsed time is a cross-check.

### 8.6 Ranges

Supported Speed Range (`0x2AD4`), three `UInt16` values, each 0.01 km/h: minimum, maximum, minimum increment.

Supported Inclination Range (`0x2AD5`), three `Int16` values, each 0.1 percent: minimum, maximum, minimum increment.

Read them for the device profile and, later, to clamp control commands. If the read fails, the gauge uses 6 km/h as a display ceiling and control commands are refused.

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

Other opcodes (`0x01` reset, `0x05` target speed changed, `0x06` target incline changed, and the rest of table 4.26) are available on the sample for debugging and do not change session state. A target-incline change can update a displayed target. It is not a measured incline.

Many pads never notify this characteristic. Speed is the signal that must work alone.

### 8.9 Control Point (`0x2AD9`), Later only

Write with response, and enable indications before the first write. The spec returns an error if indications are not enabled. One procedure at a time; a second write while the first is open gets "Procedure Already In Progress".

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

`ControlPoint.swift` encodes the request and decodes the indication. `PadCentral` performs the write. Safety rules:

- [ ] The feature is off unless the owner turns it on in Settings and confirms a warning that the belt can move.
- [ ] A logging connection does not write the Control Point.
- [ ] Request Control immediately before a command, and again after `0xFF` Control Permission Lost. Permission also ends when the connection drops or when the client sends Reset.
- [ ] Clamp speed and incline to the supported range and to the minimum increment. If the range read failed, refuse the command.
- [ ] Wait for the indication. A write response is not success.
- [ ] Timeout the wait at 3 seconds and show the failure. A speed command is not retried automatically.
- [ ] The on-screen control is a `Slider` or `Stepper` that sends on release, not on every tick.
- [ ] Stop (`0x08 0x01`) stays available while control mode is on, including if a set-speed command fails.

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
- `device` greater than the baseline by a plausible step: add the delta. Plausible means the step is at most `max(50 m, 1.5 × speed × dt)` using the maximum of the reported speed and the last speed. A larger jump is ignored and the source switches to integration for that interval.
- `device` equal to the baseline while speed says the belt is moving, for more than 3 seconds: the counter is frozen, or the pad only emits distance while it considers itself running. Integrate speed until `device` advances again.
- When a frozen counter later jumps, compare the jump with the metres just integrated. If they agree within 20 percent, replace the integrated stretch with the pad's delta so the pad stays authoritative. If the pad jumps by a much smaller or larger amount, keep the integrated metres and mark the session source as mixed.
- `device` less than the baseline: the counter reset (belt stop, new training session, or a reconnect). Add `device` if it is a small fresh counter (under the plausibility ceiling above). Do not subtract. Set the baseline to `device`.
- `device` absent: integrate speed for this `dt`.

Speed integration, in integers:

```
deltaMillimetres = speedCentiKmh * dtMs / 36
```

because `0.01 km/h × dtMs / 1000 × 1000 m/km / 3600 s/h`, scaled to millimetres, simplifies to `speedCentiKmh * dtMs / 36`. Carry the division remainder into the next sample. Add to the session metres when the millimetre accumulator crosses 1000.

`distanceSource` on the session is `device`, `integrated`, or `mixed`.

Worked cases the tests must cover:

| Case | Expected |
| --- | --- |
| Steady counter, 1.00 km/h, one notification per second, for 60 s | 16 or 17 m (1 km/h is 0.278 m/s). Source `device` if the counter moved, else `integrated`. |
| Counter present only on moving samples, frozen while stopped | No extra metres during the stop. Source stays `device` if the counter resumes from the same value. |
| Counter resets to 0 every time the belt stops, two walking bouts | Session metres are the sum of both bouts. |
| Counter resets to 0 on reconnect, session still open | Metres before the drop are kept. New deltas add on top. |
| Counter frozen at 400 m while speed is 3 km/h | Integration takes over within 3 s. A later catch-up jump near the integrated amount replaces that stretch. |
| Single sample jumps by 2 km | Jump ignored. No 2 km credited. |
| Connect mid-walk, first distance already 800 m | Those 800 m are the baseline. They are not added. |
| Incline flag never set | `inclineAvailable` is false. The UI hides incline. |
| Incline `0x7FFF` | Treated as unknown for that sample. |
| Incline `0` | Shown as 0.0%. |

Average incline is the time-weighted mean of samples where incline is known. Average speed is session metres divided by moving time. When the pad sends Average Speed, the detail disclosure can show it beside the phone's average.

### 9.4 Scan and connect

Budget pads often omit `0x1826` from the advertising packet and only reveal it after connection. A scan filtered solely on the service UUID misses those pads.

- [ ] First pass: `scanForPeripherals` with the service UUID `0x1826`.
- [ ] "Show other devices" adds a second scan with no service filter, so a pad that advertises only a name can be chosen. The list is sorted by RSSI and refreshed in batches, not on every advertisement.
- [ ] On connect, discover services. If `0x1826` is missing, disconnect, tell the owner this pad did not expose the standard walking service, and store the service UUIDs that were seen (for example `FFF0`) on a local note. Do not speak a vendor protocol.
- [ ] Read `0x2ACC`, then the range characteristics that exist, then enable notifications on `0x2ACD` and the optional status characteristics.
- [ ] One central connection. The find-page copy says to disconnect the vendor app first. Most of these pads accept a single client.
- [ ] Remember the last pad by `CBPeripheral.identifier`, which iOS keeps stable for this app install, and by the advertised name. Reconnect tries `retrievePeripherals(withIdentifiers:)` first, then a short scan for the saved name.

If the app is killed mid-walk, the session stays `active`. On next launch, if the same pad is back within 15 minutes, offer Resume. Otherwise close the session with the metres already saved and the end time set to the last sample. Tomorrow morning's walk stays a new session.

### 9.5 Samples

Persist a sample at most once per second, and also whenever incline changes or the belt transitions between moving and stopped. A one-hour walk is about 3600 rows, which is enough for the history chart. Duplicate notifications are not stored.

### 9.6 Simulator

`Simulator` in `FTMSKit` builds `Data` values the parser reads, including a flags field. It does not hand the engine a pre-parsed sample. Scenarios:

- [ ] Steady 3.0 km/h, distance counting, no incline.
- [ ] The same, with incline rising from 0% to 5%.
- [ ] Distance omitted; speed present. Forces integration.
- [ ] Distance frozen while speed stays high, then a catch-up jump.
- [ ] Counter reset to 0 mid-walk.
- [ ] A gap, then a new counter, as a reconnect.
- [ ] Split record: More Data 0, then More Data 1.
- [ ] Both pace widths, with elapsed time after pace.
- [ ] Safety-key status opcode.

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
    var inclineAvailable: Bool
    var avgInclineDeci: Int?
    var maxInclineDeci: Int?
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
    var inclineDeci: Int?
    var heartRate: Int?
    var deviceDistanceM: Int?
    var deviceElapsedS: Int?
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
    var dailyGoalM: Int?
    var weeklyGoalM: Int?
}
```

`FTMSLedgerSchemaV1.models` lists these four types. A later change adds `FTMSLedgerSchemaV2` and a `MigrationStage`, and does not edit v1. A migration failure leaves the store file in place and shows a short message on launch.

### 10.1 Export and import

CSV, one row per session, header included:

`id,started_at_iso,ended_at_iso,distance_km,moving_time_s,elapsed_time_s,avg_speed_kmh,max_speed_kmh,avg_incline_percent,max_incline_percent,distance_source,source,notes`

JSON is an array of the same objects, plus a `samples` array when exporting a single session. Dates are ISO 8601 in the local offset. Distance in the file is decimal kilometres with three places, produced from integer metres, so a round trip does not gain a metre. Import matches on `id` and refuses to replace a session that already exists unless the owner confirms. Practice walks are omitted from the default export.

## 11. Permissions and entitlements

Copy is specific. Bluetooth is how the phone reads the pad. The app does not use location, and `Info.plist` has no location usage string.

`Info.plist` (MVP):

- [ ] `NSBluetoothAlwaysUsageDescription`: "ftmsLedger uses Bluetooth to read distance, speed, and time from your walking pad."
- [ ] `CFBundleDisplayName`: `ftmsLedger`.
- [ ] Bluetooth background mode stays out of `UIBackgroundModes` until the restoration milestone.

The system prompt appears when `CBCentralManager` is created on the onboarding find page.

When Health ships:

- [ ] `NSHealthUpdateUsageDescription`: "Saves your walks to Apple Health."
- [ ] A share-usage string is added only if a future feature reads Health. The planned write does not need one.
- [ ] `ftmsLedger.entitlements` gains `com.apple.developer.healthkit`.

When widgets ship, the extension and the app share an App Group. That entitlement is absent from the unsigned archive.

`PrivacyInfo.xcprivacy` declares no tracking and no collected data. Settings live on `AppSettings` in SwiftData. A required-reason API entry is added only if the code actually calls that API.

## 12. Background behaviour

The MVP assumption is that the phone is awake and the Walk tab is on screen. `isIdleTimerDisabled` holds the display. That matches an under-desk pad sitting in front of the phone. The session detail disclosure says "Keep ftmsLedger open during the walk."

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
- [ ] Incline sign: positive, negative, zero, and `0x7FFF`.
- [ ] Speed `0x0064` is 1.00 km/h. Speed `0x03E8` is 10.00 km/h.
- [ ] A short buffer whose flags ask for more bytes returns a parse error and does not trap.
- [ ] Split notifications reassemble. A stray continuation is dropped.
- [ ] Both pace widths, with elapsed time after the pace field, decode to the same elapsed time.
- [ ] Every row of the distance table in [Distance](#93-distance).
- [ ] Start requires two moving samples. One spike does not open a session.
- [ ] Twenty seconds stopped pauses. Speed resumes the same session. Two minutes paused finishes it.
- [ ] Safety key finishes immediately.
- [ ] Remainder carry: 1.00 km/h for 3600 steps of 1 s lands on 1000 m ± 1 m.

Golden fixtures from a real pad, once one is on the desk, are checked in beside the synthetic ones.

### 13.2 App tests

`ftmsLedgerTests` covers the SwiftData store: insert a session, query today's total, exclude a simulator session, cascade-delete samples. These run under `xcodebuild build-for-testing` on the iOS Simulator destination. They are not part of the Linux job.

`ftmsLedgerUITests` launches the app, finishes onboarding against the practice-walk path, and checks that the Walk tab shows a distance and that History gains a row when practice walks are included. Accessibility identifiers on the primary buttons make the queries stable.

### 13.3 Real-device checklist (nRF Connect, then the app)

Do this once per pad model, before trusting it. Use nRF Connect on the iPhone. Disconnect the vendor app first.

- [ ] Pad powered, phone Bluetooth on. Note the advertised name and whether `0x1826` appears in the advertisement.
- [ ] Connect. Confirm primary service `0x1826`.
- [ ] Read `0x2ACC`. Write down both 32-bit masks.
- [ ] Enable notify on `0x2ACD`. Start the belt. Save five to ten notifications as hex.
- [ ] Stop the belt. Save the next notifications. Record whether distance keeps counting, freezes, disappears, or resets to zero.
- [ ] Read `0x2AD4` and `0x2AD5` if present.
- [ ] Read `0x2AD3`. Note idle versus manual.
- [ ] Enable notify on `0x2ADA` if present. Start and stop from the pad's own button. Record opcodes.
- [ ] Do not write `0x2AD9` on this first pass.
- [ ] If `0x1826` is absent, write down every service UUID, especially `FFF0` / `FFF1` / `FFF2`, `FE00`, and `1234`. Stop. That pad is outside the MVP. The UUIDs decide whether a later fallback is worth it.
- [ ] Paste the hex into `FTMSKit` fixtures. Confirm the app's live distance stays within one percent of the pad console over a 10-minute walk, or that the difference is explained by the baseline rule.
- [ ] Walk away with the phone until the link drops, come back, and confirm the session resumes without a doubled total.
- [ ] Force-quit the vendor app and confirm the pad accepts the new connection.

### 13.4 Checks before a phase is done

- [ ] iPhone: Dynamic Type at the largest accessibility size, dark mode, VoiceOver on Walk and History, Reduce Motion on, Increase Contrast on.
- [ ] iPad: the sidebar shows Walk, History, and Settings, and the Walk column still updates.
- [ ] Kill the app mid-session and relaunch. Resume or close behaves as specified.
- [ ] A practice walk leaves the all-time total unchanged while "include practice walks" is off.
- [ ] The three previews render for every screen.

## 14. Privacy

- [ ] No account. No sign-in screen. No server in the MVP.
- [ ] The SwiftData store stays in the app sandbox. Uninstalling the app removes it. Settings → About says so.
- [ ] No analytics, no crash reporter, and no advertising SDK. If a crash reporter is added later, it is opt-in and it does not receive workout rows, Bluetooth identifiers, or health data.
- [ ] Bluetooth traffic is between the phone and the pad.
- [ ] Export happens when the owner taps Share. The share sheet is the system's.
- [ ] Apple Health writes happen only after an explicit toggle, and only for walks completed after the toggle. Existing walks are written in bulk only if the owner asks.
- [ ] Strava is the exception to "no account", and it is off. The token lives in the Keychain. Disconnect deletes the token. Failed uploads stay on the phone.
- [ ] Logs that contain raw GATT bytes exist only in debug builds.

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

The workflow file is `.github/workflows/build-unsigned-ios.yml`, named **Build unsigned iOS**. It is added when the Xcode project exists. This plan describes it and does not add the YAML yet.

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
   - `PRODUCT_BUNDLE_IDENTIFIER=gh.it.andrealin.ftmsledger`
7. **Package the IPA.** Expect exactly one `.app` under `Products/Applications`. `codesign -d` on that app must fail, which means the app is unsigned; if the command succeeds, fail the job. Read `CFBundleIdentifier` with `PlistBuddy` and require `gh.it.andrealin.ftmsledger`. Name the file `ftmsLedger-<shortsha>-unsigned.ipa`, where the short sha is `git rev-parse --short HEAD`. Copy the app into `Payload/` with `ditto`, then zip that directory with `ditto -c -k --sequesterRsrc --keepParent`.
8. **Upload** with `actions/upload-artifact@v4`. The artifact name is the IPA filename. `if-no-files-found` is `error`.

Once the Widget extension exists, the package step also checks `PlugIns`: exactly one `.appex`, bundle id `gh.it.andrealin.ftmsledger.widgets`, extension point `com.apple.widgetkit-extension`. That check is the one widgets-atelier uses so a widget-less archive cannot pass quietly. It is added in the same commit as the extension target. Until then the archive contains the app only.

### 16.4 What the unsigned IPA can and cannot do

`CODE_SIGNING_ALLOWED=NO` produces an app with no signature and no entitlements. The IPA will not install until it is re-signed (AltStore or Sideloadly, the same route LocalScale documents).

HealthKit, an App Group, and a Live Activity extension depend on entitlements or on an embedded signed extension. Those features work from a build Andrea signs herself in Xcode, with her team selected on the `ftmsLedger` scheme. They are not acceptance criteria for the Actions artifact. Foreground Bluetooth, the log, and the simulator are what a re-signed unsigned build can demonstrate. The artifact's job in CI is to prove the project compiles, the tests build, the bundle id override stuck, and the app was not accidentally signed.

## 17. Milestones

Each milestone is done when its acceptance list is true. There is no calendar on these.

### M0 — Plan

- [x] This document is on `main`.
- [ ] The defaults in [Open questions](#181-open-questions) still stand, or they have been edited.

### M1 — FTMSKit

No screens.

- [ ] `swift test --package-path Packages/FTMSKit` passes on Linux with Swift 6.4.3 and on a Mac.
- [ ] The simulator scenarios produce bytes that travel through the parser into `SessionEngine`.
- [ ] A one-hour steady walk at 3 km/h yields 3000 m ± 1 m.

### M2 — App, store, practice walk

- [ ] `App/ftmsLedger.xcodeproj` opens in Xcode. The scheme is `ftmsLedger`. Swift 6 strict concurrency is on.
- [ ] Onboarding can be finished with a practice walk. The Walk, History, and Settings tabs behave as the screen table says, including the iPad sidebar.
- [ ] SwiftData schema v1 is created on first launch.
- [ ] A practice walk updates the live distance. With the setting off, the all-time total is unchanged. With it on, History shows the row.
- [ ] Light, dark, and AX5 previews exist for every screen.
- [ ] `.sensoryFeedback(.success, trigger:)` fires when the practice session is saved.

### M3 — One real FTMS pad

- [ ] The nRF Connect checklist is filled in for that pad, and the hex is a fixture.
- [ ] Scan, connect, reconnect, auto start, auto stop, and history all work against that pad on an iPhone.
- [ ] A 10-minute comparison against the pad console is within the rule in the checklist.
- [ ] Forgetting the pad and denying Bluetooth both land on `ContentUnavailableView` with a way forward.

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

- [ ] A completed walk writes one `.walking` workout with distance and duration to Apple Health.
- [ ] Repeating the sync does not duplicate the workout. The workout UUID stored on the session is the identity.
- [ ] Turning the toggle off writes nothing further. Workouts already written are left alone.
- [ ] Simulator sessions are never written.
- [ ] The write is verified from a build signed in Xcode. The unsigned artifact is not the test vehicle.

### M7 — Only if a pad or a request requires it

- [ ] Control: the safety checklist in [section 8.9](#89-control-point-0x2ad9-later-only) is true, and a command outside the supported range is refused.
- [ ] Background: state restoration either folds samples through `SessionEngine`, or the in-app copy still says to leave the app open.
- [ ] FitShow `FFF0`, or another vendor protocol, has its own short plan addendum and its own fixtures. It is not folded into the FTMS parser.

## 18. Open questions and risks

### 18.1 Open questions

Defaults are in effect until the owner changes them.

| Question | Default |
| --- | --- |
| Which pad will actually be purchased? | Unknown. The app supports a pad that exposes `0x1826`. A HomeFitnessCode model whose vendor app uses FTMS is a good candidate and still gets the nRF Connect checklist. "Kinomap compatible" or "FitShow compatible" is not sufficient. |
| Week starts on which day? | Monday. The Walk tab uses that. The History chart's "Week" is a trailing seven days. |
| What counts as a streak day? | Any local day with a kept session. A discarded nudge does not count. |
| Daily goal? | Unset until the owner types one. |
| Units? | Kilometres by default, miles available. Storage stays in metres. |
| Should the phone move the belt? | No, until a later phase is explicitly requested. |
| Is screen-on logging acceptable for the first version? | Yes. |
| Resume window after the app is killed? | 15 minutes, then the session is closed with the metres already stored. |
| Minimum kept walk? | Prompt to discard under 20 m and under 45 s of moving time. |
| Accent color? | One color in `AccentColor`, light and dark variants. Chosen when the asset catalog is created. |

### 18.2 Risks

- **Proprietary pads.** A cheap pad may speak only FitShow `FFF0` (service `FFF0`, notify `FFF1`, write `FFF2`, framed as `02 CMD … FCS 03`), or a KingSmith / WalkingPad private service. Those pads will not work in the MVP. The connect flow records the GATT table and stops, which is the input for a later fallback. FitShow's own material also says the module can speak FTMS for apps such as Kinomap. Some units expose both. ftmsLedger uses `0x1826` and ignores `FFF0` when both are present.
- **Advertisement without the service UUID.** Handled by the two-step scan. A noisy room makes "Show other devices" a long list. The list is sorted by signal and does not auto-connect.
- **Distance semantics.** The spec says total distance since the training session started. Firmware often resets on every belt stop, omits the field while idle, or reports a lifetime odometer. The accumulator treats the counter as a delta source with a baseline. A lifetime odometer connected mid-life must not dump years of metres into today. The baseline rule is what prevents that.
- **Pace width.** A wrong guess shifts elapsed time. It must not shift stored distance. The phone clock is authoritative for duration. See [Pace width](#85-pace-width).
- **Single connection.** The vendor app holding the link looks like "ftmsLedger cannot see the pad". The empty state says to close the other app.
- **Background.** Easy to over-promise. The plan does not. The disclosure and the Live Activity stale date are part of the feature.
- **Unsigned archive.** HealthKit and the Live Activity will be missing from the Actions IPA. Treating that artifact as the device test will make those features look broken. Device acceptance for them is a signed Xcode run.
- **SwiftData migrations.** The first schema is small. A later incompatible change needs an explicit `MigrationStage` and a test that opens a v1 store. Editing `FTMSLedgerSchemaV1` after it has shipped will strand the owner's walks.
- **Strict concurrency and CoreBluetooth.** `CBCentralManagerDelegate` is not `Sendable`. Keeping the central on the main actor, and passing only `Data` and engine values off that actor, is the constraint. A private BLE queue would need a dedicated isolation domain and is not part of the MVP.
- **Control safety.** A bad write can start a belt. The control phase is gated, clamped, and absent from the logging connection. Reset (`0x01`) is not in the UI.

## 19. References

- Bluetooth Fitness Machine Service, FTMS.TS.p6 (2024-10-08).
- Bluetooth GATT Specification Supplement, `org.bluetooth.characteristic.treadmill_data` (assigned numbers as of 25 November 2026).
- LocalScale: repository layout, `App/project.yml`, SwiftData schema, tabs with `.sidebarAdaptable`, previews, and [`.github/workflows/build-unsigned-ios.yml`](https://github.com/andreazllin/localscale-app/blob/main/.github/workflows/build-unsigned-ios.yml).
- widgets-atelier unsigned iOS workflow, the ancestor of that file: [build-unsigned-ios.yml](https://github.com/open-atelier/widgets-atelier-app/blob/main/.github/workflows/build-unsigned-ios.yml).
- Apple Human Interface Guidelines: tab bars and sidebars, typography and Dynamic Type, color, accessibility, haptics, widgets, and Live Activities.
