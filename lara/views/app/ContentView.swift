//
//  ContentView.swift
//  lara
//

import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var mgr: laramgr
    @State private var fetchingKernelcache = false

    var body: some View {
        NavigationStack {
            List {
                kernelReadWriteSection
                Section("3-App Limit") {
                    NavigationLink {
                        AppsView()
                    } label: {
                        Label("Bypass 3 App Limit", systemImage: "app.badge")
                    }
                }
                Section("OTA Updates") {
                    NavigationLink {
                        OTAExtrasView(mgr: mgr)
                    } label: {
                        Label("OTA Update Controls", systemImage: "icloud.slash")
                    }
                }
                Section("Sandbox Token") {
                    NavigationLink {
                        SandboxTokenView()
                    } label: {
                        Label("Issue Sandbox Token", systemImage: "key.horizontal")
                    }
                }
                Section {
                    Button("Respring", systemImage: "arrow.clockwise") {
                        mgr.respring()
                    }
                    .disabled(mgr.respringInProgress || mgr.showrespring)
                }
            }
            .navigationTitle("lara")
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
                if mgr.dsready {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if mgr.dsrunning {
                    HStack(spacing: 8) {
                        Text("\(Int(mgr.dsprogress * 100))%")
                        ProgressView()
                    }
                } else if mgr.dsattempted && mgr.dsfailed {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                }
            } label: {
                Button(mgr.dsattempted && mgr.dsfailed ? "Retry Exploit" : "Run Exploit") {
                    offsets_init()
                    mgr.run()
                }
                .disabled(!mgr.profileReady || mgr.dsready || mgr.dsrunning || isdebugged())
            }

            if mgr.dsrunning {
                Button("Cancel Exploit", role: .destructive) {
                    mgr.cancelRun()
                }
            }

            if !mgr.dsstatus.isEmpty && !mgr.dsready && !mgr.dsrunning {
                Text(mgr.dsstatus)
                    .font(.footnote)
                    .foregroundStyle(mgr.dsfailed ? .red : .secondary)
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

            if mgr.hasOffsets {
                LabeledContent {
                    if mgr.vfsready && mgr.sbxready {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else if mgr.vfsrunning || mgr.sbxrunning {
                        HStack(spacing: 8) {
                            Text(mgr.vfsrunning ? "Initializing VFS…" : "Escaping sandbox…")
                            ProgressView()
                        }
                    } else if (mgr.vfsattempted && mgr.vfsfailed) || (mgr.sbxattempted && mgr.sbxfailed) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                } label: {
                    Button("Initialize System") {
                        mgr.vfsinit { vfsReady in
                            guard vfsReady else { return }
                            mgr.sbxescape()
                        }
                    }
                    .disabled(!mgr.dsready || mgr.vfsrunning || mgr.sbxrunning || (mgr.vfsready && mgr.sbxready))
                }
            }
        } header: {
            Text("Kernel Read Write")
        } footer: {
            if isdebugged() {
                Text("Not available while a debugger is attached.")
            }
        }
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
