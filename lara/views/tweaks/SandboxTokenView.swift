import SwiftUI

struct SandboxTokenView: View {
    @EnvironmentObject private var mgr: laramgr
    @AppStorage("lara.sbx.issuedToken") private var token: String = ""
    @AppStorage("lara.sbx.issuedTokenUptime") private var tokenIssuedUptime: Double = 0
    @State private var status = ""
    @State private var issuing = false

    private let tokenClass = "com.apple.app-sandbox.read-write"
    private let tokenPath = "/"

    private var tokenIssuedThisBoot: Bool {
        !token.isEmpty && (tokenIssuedUptime == 0 || tokenIssuedUptime <= ProcessInfo.processInfo.systemUptime)
    }

    var body: some View {
        List {
            Section("Status") {
                if mgr.sbxready {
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
            return
        }

        let uptime = ProcessInfo.processInfo.systemUptime
        if tokenIssuedUptime > uptime {
            token = ""
            tokenIssuedUptime = 0
            status = ""
        } else {
            if tokenIssuedUptime == 0 { tokenIssuedUptime = uptime }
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
