import SwiftUI

struct SandboxTokenView: View {
    @EnvironmentObject private var mgr: laramgr
    @AppStorage("lara.sbx.issuedToken") private var token: String = ""
    @State private var status = ""

    private let tokenClass = "com.apple.app-sandbox.read-write"
    private let tokenPath = "/"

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
                    guard let issued = mgr.sbxissuetoken(extClass: tokenClass, path: tokenPath), !issued.isEmpty else {
                        status = "Token issuance failed. Check the log."
                        return
                    }
                    token = issued
                    status = "Token issued for this boot."
                }
                .disabled(!mgr.sbxready)
            }

            if !status.isEmpty {
                Section("Result") {
                    Text(status)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Sandbox Token")
    }

    private func copyToken() {
        guard !token.isEmpty else { return }
        UIPasteboard.general.string = token
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        status = "Token copied."
    }
}
