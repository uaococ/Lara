import SwiftUI
import Darwin

struct SandboxTokenView: View {
    @EnvironmentObject private var mgr: laramgr
    @AppStorage("lara.sbx.issuedToken") private var token: String = ""
    @AppStorage("lara.sbx.issuedTokenUptime") private var tokenIssuedUptime: Double = 0
    @AppStorage("lara.sbx.issuedBootMarker") private var tokenIssuedBootMarker: Double = 0
    @State private var status = ""
    @State private var issuing = false

    private let tokenClass = "com.apple.app-sandbox.read-write"
    private let tokenPath = "/"

    private var tokenIssuedThisBoot: Bool {
        guard !token.isEmpty else { return false }
        if tokenIssuedBootMarker > 0 {
            return abs(tokenIssuedBootMarker - currentBootMarker) < 1
        }
        return tokenIssuedUptime == 0 || tokenIssuedUptime <= ProcessInfo.processInfo.systemUptime
    }

    private var currentBootMarker: Double {
        var bootTime = timeval()
        var size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &bootTime, &size, nil, 0) == 0 {
            return Double(bootTime.tv_sec) + Double(bootTime.tv_usec) / 1_000_000
        }
        return Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
    }

    var body: some View {
        List {
            Section("Status") {
                if tokenIssuedThisBoot {
                    Label("Token issued for this boot.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if mgr.sbxready {
                    Label("Sandbox is ready.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Text("Initialize System before issuing a token.")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Token") {
                LabeledContent("Class", value: "read-write")
                LabeledContent("Path", value: "/")

                if token.isEmpty {
                    Text("No saved token.")
                        .foregroundStyle(.secondary)
                } else {
                    Text(token)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(3)
                        .contextMenu {
                            Button("Copy") { copyToken() }
                        }
                    Button("Copy Token", systemImage: "doc.on.doc") { copyToken() }
                }

                Button("Issue Token", systemImage: "key.horizontal") {
                    issueToken()
                }
                .foregroundStyle((!mgr.sbxready || issuing || tokenIssuedThisBoot) ? Color.secondary : Color.primary)
                .disabled(!mgr.sbxready || issuing || tokenIssuedThisBoot)
            }

            if !status.isEmpty {
                Section("Result") {
                    Text(status)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Sandbox Token")
        .onAppear(perform: reconcileTokenForCurrentBoot)
    }

    private func reconcileTokenForCurrentBoot() {
        guard !token.isEmpty else {
            tokenIssuedUptime = 0
            tokenIssuedBootMarker = 0
            return
        }

        let uptime = ProcessInfo.processInfo.systemUptime
        if tokenIssuedBootMarker > 0 && abs(tokenIssuedBootMarker - currentBootMarker) >= 1 {
            token = ""
            tokenIssuedUptime = 0
            tokenIssuedBootMarker = 0
            status = ""
        } else if tokenIssuedBootMarker == 0 && tokenIssuedUptime > uptime {
            token = ""
            tokenIssuedUptime = 0
            tokenIssuedBootMarker = 0
            status = ""
        } else {
            if tokenIssuedUptime == 0 { tokenIssuedUptime = uptime }
            if tokenIssuedBootMarker == 0 { tokenIssuedBootMarker = currentBootMarker }
            status = "Token issued for this boot."
        }
    }

    private func issueToken() {
        guard mgr.sbxready, !issuing, !tokenIssuedThisBoot else { return }
        issuing = true
        guard let issued = mgr.sbxissuetoken(extClass: tokenClass, path: tokenPath), !issued.isEmpty else {
            issuing = false
            status = "Token issuance failed. Check the log."
            return
        }
        token = issued
        tokenIssuedUptime = ProcessInfo.processInfo.systemUptime
        tokenIssuedBootMarker = currentBootMarker
        issuing = false
        status = "Token issued for this boot."
    }

    private func copyToken() {
        guard !token.isEmpty else { return }
        UIPasteboard.general.string = token
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        status = "Token copied."
    }
}
