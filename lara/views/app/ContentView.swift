//
//  ContentView.swift
//  lara
//

import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var mgr: laramgr
    @Environment(\.scenePhase) private var scenePhase
    @State private var fetchingKernelcache = false
    @State private var initializingSystem = false
    @State private var systemSetupStatus = ""
    @State private var systemSetupFailed = false
    @State private var setupGeneration = 0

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
            .navigationTitle("lara")
            .onChange(of: scenePhase, perform: handleSetupScenePhase)
        }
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

            LabeledContent {
                if mgr.dsready && mgr.vfsready && mgr.sbxready {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if initializingSystem || mgr.dsrunning || mgr.vfsrunning || mgr.sbxrunning {
                    ProgressView()
                } else if systemSetupFailed || (mgr.dsattempted && mgr.dsfailed) || (mgr.vfsattempted && mgr.vfsfailed) || (mgr.sbxattempted && mgr.sbxfailed) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                }
            } label: {
                Button {
                    startSystemInitialization()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.fill")
                        Text("Run & Initialize System")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .disabled(!mgr.profileReady || initializingSystem || mgr.dsrunning || mgr.vfsrunning || mgr.sbxrunning || mgr.lifecycleTeardownInFlight || (mgr.dsready && mgr.vfsready && mgr.sbxready) || isdebugged())
            }

            if !systemSetupStatus.isEmpty {
                Text(systemSetupStatus)
                    .font(.footnote)
                    .foregroundStyle(systemSetupFailed ? .red : .secondary)
            }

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
        } header: {
            Text("Kernel Read Write")
        } footer: {
            if isdebugged() {
                Text("Not available while a debugger is attached.")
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
        guard !mgr.vfsready else {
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
