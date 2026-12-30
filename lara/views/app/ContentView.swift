//
//  ContentView.swift
//  lara
//

import SwiftUI

struct ContentView: View {
    private enum SetupStage { case idle, exploit, vfs, sandbox, complete }

    @EnvironmentObject private var mgr: laramgr
    @Environment(\.scenePhase) private var scenePhase
    @State private var fetchingKernelcache = false
    @State private var initializingSystem = false
    @State private var systemSetupStatus = ""
    @State private var systemSetupFailed = false
    @State private var setupGeneration = 0
    @State private var setupStage: SetupStage = .idle

    var body: some View {
        NavigationStack {
            List {
                kernelReadWriteSection
                Section {
                    NavigationLink {
                        AppsView()
                    } label: {
                        Label("Bypass 3 App Limit", systemImage: "app.badge")
                            .foregroundStyle(.primary)
                    }
                }
                Section {
                    NavigationLink {
                        OTAExtrasView(mgr: mgr)
                    } label: {
                        Label("OTA Update Controls", systemImage: "icloud.slash")
                            .foregroundStyle(.primary)
                    }
                }
                Section {
                    NavigationLink {
                        SandboxTokenView()
                    } label: {
                        Label("Issue Sandbox Token", systemImage: "key.horizontal")
                            .foregroundStyle(.primary)
                    }
                }
                Section {
                    Button {
                        mgr.respring()
                    } label: {
                        Label("Respring", systemImage: "arrow.clockwise")
                            .foregroundStyle(.primary)
                    }
                    .disabled(mgr.respringInProgress || mgr.showrespring)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Text("\(appDisplayName) · \(appVersion)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
            }
            .navigationTitle("lara")
            .onChange(of: scenePhase, perform: handleSetupScenePhase)
        }
    }

    private var appDisplayName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "lara"
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private var kernelReadWriteSection: some View {
        Section {
            if !mgr.profileReady {
                HStack {
                    Text("Loading signed device profile…")
                    Spacer()
                    ProgressView()
                }
            } else if !mgr.hasOffsets {
                Label("Kernelcache offsets are missing.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            Button {
                startSystemInitialization()
            } label: {
                systemSetupButtonLabel
            }
            .disabled(!mgr.profileReady || initializingSystem || mgr.dsrunning || mgr.vfsrunning || mgr.sbxrunning || mgr.lifecycleTeardownInFlight || (mgr.dsready && mgr.vfsready && mgr.sbxready) || isdebugged())

            if mgr.dsrunning {
                Button("Cancel Exploit", role: .destructive) {
                    mgr.cancelRun()
                }
            }

            if mgr.profileReady && !mgr.hasOffsets {
                Button {
                    fetchKernelcache()
                } label: {
                    if fetchingKernelcache {
                        HStack {
                            Text("Fetching Kernelcache…")
                            Spacer()
                            ProgressView()
                        }
                    } else {
                        Text("Fetch Kernelcache")
                    }
                }
                .disabled(fetchingKernelcache || !mgr.dsready)
            }
        } footer: {
            if isdebugged() {
                Text("Not available while a debugger is attached.")
            }
        }
    }

    private var isSystemSetupRunning: Bool {
        initializingSystem || mgr.dsrunning || mgr.vfsrunning || mgr.sbxrunning
    }

    private var isSystemSetupComplete: Bool {
        setupStage == .complete || (mgr.dsready && mgr.vfsready && mgr.sbxready)
    }

    private var systemSetupButtonTitle: String {
        if !systemSetupStatus.isEmpty { return systemSetupStatus }
        if mgr.sbxrunning { return L("Escaping sandbox…") }
        if mgr.vfsrunning { return L("Initializing VFS…") }
        if mgr.dsrunning { return L("Starting exploit") }
        return isSystemSetupComplete ? L("System initialization completed.") : L("Run & Initialize System")
    }

    private var overallSystemSetupProgress: Double {
        if isSystemSetupComplete { return 1 }
        if mgr.sbxrunning || setupStage == .sandbox { return 2.0 / 3.0 }
        if mgr.vfsrunning || setupStage == .vfs {
            return (1.0 + normalizedProgress(mgr.vfsprogress)) / 3.0
        }
        if mgr.dsrunning || setupStage == .exploit {
            return normalizedProgress(mgr.dsprogress) / 3.0
        }
        return 0
    }

    private func normalizedProgress(_ progress: Double) -> Double {
        guard progress.isFinite else { return 0 }
        return min(max(progress, 0), 1)
    }

    private var systemSetupButtonLabel: some View {
        HStack(spacing: 8) {
            if isSystemSetupRunning {
                ProgressView()
                    .controlSize(.small)
                    .tint(.blue)
            } else if systemSetupFailed {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
            } else if isSystemSetupComplete {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(.blue)
            }

            Text(systemSetupButtonTitle)
                .foregroundStyle(systemSetupFailed ? Color.red : (isSystemSetupRunning || isSystemSetupComplete ? Color.primary : Color.blue))
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            Spacer(minLength: 8)

            if isSystemSetupRunning || systemSetupFailed || isSystemSetupComplete {
                Text("\(Int((overallSystemSetupProgress * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
    }

    private func startSystemInitialization() {
        guard !initializingSystem else { return }
        setupGeneration &+= 1
        let generation = setupGeneration
        initializingSystem = true
        systemSetupFailed = false
        systemSetupStatus = ""
        setupStage = mgr.dsready ? .vfs : .exploit

        guard mgr.dsready else {
            systemSetupStatus = L("Starting exploit")
            offsets_init()
            mgr.run { success in
                guard generation == setupGeneration else { return }
                guard success else {
                    failSystemInitialization("Exploit initialization failed — see log")
                    return
                }
                initializeVFS(generation: generation)
            }
            return
        }

        initializeVFS(generation: generation)
    }

    private func initializeVFS(generation: Int) {
        guard generation == setupGeneration else { return }
        setupStage = .vfs
        guard !mgr.vfsready else {
            setupStage = .sandbox
            escapeSandbox(generation: generation)
            return
        }
        guard mgr.dsready && mgr.hasOffsets else {
            failSystemInitialization("Kernelcache offsets are missing.")
            return
        }

        systemSetupStatus = L("Initializing VFS…")
        mgr.vfsinit { ready in
            guard generation == setupGeneration else { return }
            guard ready else {
                failSystemInitialization("VFS initialization failed. Check the log.")
                return
            }
            escapeSandbox(generation: generation)
        }
    }

    private func escapeSandbox(generation: Int) {
        guard generation == setupGeneration else { return }
        setupStage = .sandbox
        guard !mgr.sbxready else {
            finishSystemInitialization()
            return
        }
        guard mgr.dsready && mgr.hasOffsets && mgr.vfsready else {
            failSystemInitialization("VFS initialization failed. Check the log.")
            return
        }

        systemSetupStatus = L("Escaping sandbox…")
        mgr.sbxescape { ready in
            guard generation == setupGeneration else { return }
            guard ready else {
                failSystemInitialization("Sandbox escape failed. Check the log.")
                return
            }
            finishSystemInitialization()
        }
    }

    private func finishSystemInitialization() {
        initializingSystem = false
        systemSetupFailed = false
        setupStage = .complete
        systemSetupStatus = L("System initialization completed.")
    }

    private func failSystemInitialization(_ message: String) {
        initializingSystem = false
        systemSetupFailed = true
        systemSetupStatus = L(message)
    }

    private func handleSetupScenePhase(_ phase: ScenePhase) {
        guard phase == .background else { return }
        setupGeneration &+= 1
        initializingSystem = false
        systemSetupFailed = false
        setupStage = .idle
        systemSetupStatus = ""
    }

    private func fetchKernelcache() {
        guard !fetchingKernelcache else { return }
        fetchingKernelcache = true
        DispatchQueue.global(qos: .userInitiated).async {
            let fetched = fetchkcache()
            let ready = fetched && dlkcache()
            DispatchQueue.main.async {
                mgr.hasOffsets = ready
                fetchingKernelcache = false
            }
        }
    }
}
