import SwiftData
import SwiftUI

struct RootView: View {
    @Bindable var model: WalkModel
    @Environment(\.modelContext) private var context
    @Query private var settings: [AppSettings]
    @State private var showLaunchProblem = AppLaunch.launchProblem != nil
    @State private var selection: RootTab = .walk

    private var onboarded: Bool { settings.first?.didFinishOnboarding == true }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Walk", systemImage: "figure.walk", value: RootTab.walk) {
                WalkView(model: model)
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: RootTab.history) {
                HistoryView()
            }
            Tab("Settings", systemImage: "gearshape", value: RootTab.settings) {
                SettingsView(model: model)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .environment(model)
        .onOpenURL { url in
            if url.scheme == "ftmsledger", url.host == "walk" { selection = .walk }
        }
        .alert("Strava", isPresented: Binding(get: { model.stravaError != nil }, set: { if !$0 { model.stravaError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.stravaError ?? "")
        }
        .fullScreenCover(isPresented: Binding(get: { !onboarded }, set: { _ in })) {
            OnboardingView(model: model)
        }
        .onAppear {
            model.bind(context)
            if onboarded { model.start() }
        }
        .alert("History unavailable", isPresented: $showLaunchProblem) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(AppLaunch.launchProblem ?? "")
        }
        .alert(
            "Resume the last walk?",
            isPresented: Binding(get: { model.resumable != nil && onboarded }, set: { _ in })
        ) {
            Button("Resume") { model.resumeUnfinished() }
            Button("Close the Walk", role: .cancel) { model.closeUnfinished() }
        } message: {
            if let walk = model.resumable {
                Text("ftmsLedger closed during a walk that started at \(walk.startedAt.formatted(date: .omitted, time: .shortened)). Resume adds the next metres from the pad to that walk.")
            }
        }
    }
}

enum RootTab: Hashable {
    case walk, history, settings
}

#Preview("Light") {
    RootView(model: .preview).modelContainer(PreviewSamples.container)
}

#Preview("Dark") {
    RootView(model: .preview).modelContainer(PreviewSamples.container).preferredColorScheme(.dark)
}

#Preview("AX5") {
    RootView(model: .preview)
        .modelContainer(PreviewSamples.container)
        .environment(\.dynamicTypeSize, .accessibility5)
}
