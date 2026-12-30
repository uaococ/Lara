//
//  lara.swift
//  lara
//

import SwiftUI

@main
struct lara: App {
    @StateObject private var mgr = laramgr.shared
    @Environment(\.scenePhase) private var scenephase
    @State private var startupStarted = false

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(mgr)
                .overlay {
                    if mgr.showrespring {
                        respringview()
                            .brightness(-1.0)
                            .ignoresSafeArea()
                    }
                }
                .onAppear(perform: startProfileSetup)
                .onChange(of: scenephase, perform: handleScenePhase)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    mgr.terminateForLifecycle()
                }
        }
    }

    private func startProfileSetup() {
        guard !startupStarted else { return }
        startupStarted = true
        mgr.sceneIsActive = true
        mgr.dsstatus = L("Loading signed device profile…")

        Task { @MainActor in
            let hasOffsets = await Task.detached(priority: .userInitiated) {
                let profileAvailable = await SignedProfileProvider.shared.ensureProfileForStartup()
                if profileAvailable {
                    offsets_init()
                    init_offsets()
                }
                if profileAvailable {
                    _ = installBundledKernelcacheIfNeeded()
                }
                return profileAvailable && resolve_cached_kernelcache_offsets()
            }.value

            mgr.hasOffsets = hasOffsets
            mgr.profileReady = true
            mgr.dsstatus = hasOffsets ? "" : L("No signed offsets found for this device and build.")
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            break
        case .background:
            handleBackground()
        case .active:
            mgr.handleSceneBecameActive()
        @unknown default:
            break
        }
    }

    private func handleBackground() {
        mgr.sceneIsActive = false
        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "lara-lifecycle-teardown",
            expirationHandler: {
                if backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                    backgroundTask = .invalid
                }
            })

        mgr.teardownForLifecycle(reason: "background", completion: {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }, reinitAfter: true)
    }
}
