import SwiftUI
import Combine
#if os(macOS)
import AppKit
#else
import UIKit
#endif
#if os(iOS)
import AppIntents

@MainActor
final class CaptureTrigger: ObservableObject {
    static let shared = CaptureTrigger()
    @Published var requested: Date?
}

struct StartSilentDictation: AppIntent {
    static var title: LocalizedStringResource = "Start silent dictation"
    static var description = IntentDescription("Open SilentKey and capture a phrase with the front camera.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        CaptureTrigger.shared.requested = Date()
        return .result()
    }
}

struct SilentShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartSilentDictation(), phrases: [
            "Start dictation in \(.applicationName)"
        ], shortTitle: "Start silent dictation", systemImageName: "viewfinder")
    }
}
#endif

@main
@MainActor
struct SilentKeyApp: App {
    @StateObject private var studio = Studio()

    var body: some Scene {
        #if os(macOS)
        Window("SilentKey", id: "studio") {
            StudioView(studio: studio)
                .frame(minWidth: 800, minHeight: 560)
                .onAppear { studio.prepare() }
        }
        .defaultSize(width: 920, height: 620)
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            MenuControls(studio: studio)
        } label: {
            Label("SilentKey", systemImage: studio.phase == .capturing
                  ? (studio.tracked ? "record.circle.fill" : "viewfinder")
                  : (studio.phase == .interpreting ? "ellipsis.circle" : "captions.bubble"))
        }
        #else
        WindowGroup { PhoneRoot(studio: studio) }
        #endif
    }
}

#if os(iOS)
private struct PhoneRoot: View {
    @ObservedObject var studio: Studio
    @ObservedObject private var trigger = CaptureTrigger.shared
    @Environment(\.scenePhase) private var activity

    var body: some View {
        StudioView(studio: studio)
            .onAppear { studio.prepare(); receive() }
            .onChange(of: trigger.requested) { _, _ in receive() }
            .onChange(of: activity) { _, state in
                if state == .background {
                    trigger.requested = nil
                    studio.background()
                }
                if state == .active { receive() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                studio.background()
            }
    }

    private func receive() {
        guard activity == .active, let date = trigger.requested else { return }
        trigger.requested = nil
        guard Date().timeIntervalSince(date) < 10, !studio.busy, studio.panel == nil,
              studio.teaching == nil else { return }
        studio.action()
    }
}
#else
private struct MenuControls: View {
    @ObservedObject var studio: Studio
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if studio.phase == .capturing {
            Text(studio.guidance)
            Button("Cancel take") { studio.cancel() }
        } else if studio.phase == .interpreting {
            Text("Reading lips…")
        } else if !studio.message.isEmpty { Text(studio.message) }
        Button("Open SilentKey") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "studio")
        }
        if !studio.text.isEmpty {
            Button("Copy draft") { studio.copy() }
        }
        if studio.registered { Text("Hold ⌥ Space to dictate") }
        Divider()
        Button("Quit SilentKey") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
#endif
