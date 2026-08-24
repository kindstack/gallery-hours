import Foundation
import SwiftUI
import FrameArtKit

/// The main entry point for the FrameArt tvOS application.
///
/// This is the thin app shell. All logic, views, and services live in
/// `FrameArtKit`. The app shell owns device lifecycle (idle timer),
/// entitlements, and launch argument processing.
@main
struct FrameArtApp: App {
    @State private var appState: FrameArtState
    @State private var catalogStore: ArtworkCatalogStore
    @State private var homeKitBridge: HomeKitBridge
    @State private var ambientController: AmbientController

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-resetUserDefaults"),
           let bundleIdentifier = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleIdentifier)
        }
        #endif

        _appState = State(initialValue: FrameArtState())
        _catalogStore = State(initialValue: ArtworkCatalogStore())
        _homeKitBridge = State(initialValue: HomeKitBridge())
        _ambientController = State(initialValue: AmbientController())
        _ = ImageCache.shared
    }

    var body: some Scene {
        WindowGroup {
            FrameArtContentView()
                .environment(appState)
                .environment(catalogStore)
                .environment(homeKitBridge)
                .environment(ambientController)
                .onAppear {
                    UIApplication.shared.isIdleTimerDisabled = true
                    applyLaunchArguments()
                    ambientController.configure(appState: appState, homeKitBridge: homeKitBridge)
                    Task {
                        await ambientController.start()
                    }
                }
                .task {
                    while !Task.isCancelled {
                        await catalogStore.refreshIfNeeded()
                        do {
                            try await Task.sleep(for: .seconds(86_400))
                        } catch {
                            break
                        }
                    }
                }
                .onChange(of: appState.isEcoMode) { _, eco in
                    // Releasing the idle timer lets tvOS suspend the app, and on
                    // most televisions the Apple TV going to sleep drops the HDMI
                    // signal and the set powers itself off. The presence sensor
                    // cannot wake a suspended app, so only the remote brings the
                    // frame back. `isEcoMode` is only ever true when the user has
                    // switched Eco Mode on, which is what makes that acceptable.
                    UIApplication.shared.isIdleTimerDisabled = !eco
                }
                .onOpenURL { url in
                    // Delivered when a Top Shelf panel is selected on the Home
                    // screen, on both cold launch and resume.
                    appState.handleDeepLink(url)
                }
        }
    }

    /// Applies debug-only launch arguments.
    ///
    /// These hooks exist so development and UI-test runs can jump straight to a
    /// particular state. They are compiled out of release builds — an archived
    /// build must not expose developer affordances, and shipping argument
    /// parsing that can only be reached with a debugger attached is dead weight.
    private func applyLaunchArguments() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-debugMode") {
            appState.isDebugMode = true
        }
        if args.contains("-sensorMode") {
            appState.ambientMode = .sensor
        }
        #endif
    }
}
