//
//  OTAExtrasView.swift
//  lara — OTA daemon status and update controls.
//

import SwiftUI
import notify

private struct OTACleanupWrite: Sendable {
    let path: String
    let data: Data
    let notifiesPreferences: Bool
}

private struct OTACleanupPlan: Sendable {
    let writes: [OTACleanupWrite]
    let ok: Bool
}

private struct OTADaemonState: Identifiable {
    let label: String
    let blocked: Bool

    var id: String { label }
}

struct OTAExtrasView: View {
    @ObservedObject var mgr: laramgr
    @State private var status = ""
    @State private var working = false
    @State private var refreshing = false
    @State private var refreshFailed = false
    @State private var daemonStates: [OTADaemonState] = []

    private let plistPath = "/private/var/db/com.apple.xpc.launchd/disabled.plist"
    private let daemonLabels = [
        "com.apple.mobile.softwareupdated",
        "com.apple.OTATaskingAgent",
        "com.apple.softwareupdateservicesd",
        "com.apple.mobile.NRDUpdated"
    ]

    private var allDaemonsBlocked: Bool {
        daemonStates.count == daemonLabels.count && daemonStates.allSatisfy { $0.blocked }
    }

    var body: some View {
        List {
            Section(header: HeaderLabel(text: L("Status"), icon: "icloud.slash")) {
                if !mgr.sbxready {
                    Text(L("Initialize System before reading OTA status."))
                        .foregroundStyle(.secondary)
                } else {
                    if daemonStates.isEmpty {
                        Text(L("Tap Refresh to read OTA daemon state.")).foregroundColor(.secondary)
                    } else {
                        ForEach(daemonStates) { item in
                            HStack {
                                Text(item.label).font(.caption)
                                Spacer()
                                Image(systemName: item.blocked ? "checkmark.circle.fill" : "xmark.circle")
                                    .foregroundColor(item.blocked ? .red : .secondary)
                            }
                        }
                    }
                    Button {
                        refresh()
                    } label: {
                        if refreshing {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(L("Refreshing OTA status…"))
                            }
                        } else {
                            Label(L("Refresh State"), systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(refreshing || working || !mgr.vfsready)
                    if !status.isEmpty {
                        Text(status).font(.caption).foregroundColor(refreshFailed ? .red : .secondary)
                    }
                }
            }

            Section(header: HeaderLabel(text: L("Actions"), icon: "wrench.and.screwdriver")) {
                Button {
                    setOTA(disabled: true)
                } label: {
                    Label(L("Disable OTA Updates"), systemImage: "nosign")
                        .foregroundStyle((!mgr.sbxready || allDaemonsBlocked) ? Color.secondary : Color.primary)
                }
                .disabled(!mgr.sbxready || working || refreshing || !mgr.vfsready || allDaemonsBlocked)
                Button {
                    setOTA(disabled: false)
                } label: {
                    Label(L("Enable OTA Updates + Cleanup"), systemImage: "checkmark.circle")
                        .foregroundStyle(mgr.sbxready ? Color.primary : Color.secondary)
                }
                .disabled(!mgr.sbxready || working || refreshing || !mgr.vfsready)
                if !mgr.sbxready {
                    Text(L("Initialize System before performing OTA operations."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section(footer: Text(L("Modifies launchd's disabled.plist through lara's VFS primitive. Enabling also resets the OTA catalog preference and the MobileGestalt internal flags. Reboot to apply."))) {
                EmptyView()
            }
        }
        .navigationTitle(L("OTA Updates"))
        .onAppear { refresh() }
        .onChange(of: mgr.sbxready) { ready in
            if ready {
                refresh()
            } else {
                daemonStates = []
                refreshFailed = false
                status = ""
            }
        }
    }

    private func refresh(completionStatus: String? = nil) {
        guard !refreshing else { return }
        guard mgr.sbxready else {
            daemonStates = []
            refreshFailed = false
            status = L("Initialize System before reading OTA status.")
            return
        }
        refreshing = true
        refreshFailed = false
        status = L("Refreshing OTA status…")
        let path = plistPath
        let labels = daemonLabels
        let vfsReady = mgr.vfsready

        Task { @MainActor in
            let snapshot = await Task.detached(priority: .userInitiated) {
                Self.readStatusSnapshot(path: path, labels: labels, vfsReady: vfsReady)
            }.value

            refreshing = false
            guard let snapshot else {
                daemonStates = []
                refreshFailed = true
                status = L("Could not read disabled.plist.")
                return
            }

            daemonStates = labels.map { OTADaemonState(label: $0, blocked: snapshot[$0] ?? false) }
            refreshFailed = false
            if let completionStatus {
                status = L(completionStatus)
            } else {
                let blocked = daemonStates.filter { $0.blocked }.count
                status = LF("%d of %d update daemons blocked.", blocked, labels.count)
            }
        }
    }

    nonisolated private static func readStatusSnapshot(path: String, labels: [String],
                                                       vfsReady: Bool) -> [String: Bool]? {
        let data = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? readVFSData(path: path, ready: vfsReady)
        guard let data,
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let plist = object as? [String: Any] else {
            return nil
        }
        return Dictionary(uniqueKeysWithValues: labels.map { ($0, (plist[$0] as? Bool) == true) })
    }

    nonisolated private static func readVFSData(path: String, ready: Bool) -> Data? {
        guard ready else { return nil }
        let size = vfs_filesize(path)
        guard size > 0 else { return nil }
        let count = min(Int(size), 2 * 1024 * 1024)
        var buffer = [UInt8](repeating: 0, count: count)
        let readCount = vfs_read(path, &buffer, count, 0)
        guard readCount > 0 else { return nil }
        return Data(buffer.prefix(Int(readCount)))
    }

    private func setOTA(disabled: Bool) {
        guard mgr.sbxready else {
            status = L("Initialize System before performing OTA operations.")
            return
        }
        working = true
        status = disabled ? L("Disabling OTA updates…") : L("Enabling OTA updates…")
        let sbxReady = mgr.sbxready
        let vfsReady = mgr.vfsready

        Task { @MainActor in
            let (disabledOK, cleanupPlan) = await Task.detached(priority: .userInitiated) { () -> (Bool, OTACleanupPlan?) in
                let ok = ota_set_disabled(disabled)
                guard !disabled, ok else { return (ok, nil) }
                return (true, Self.buildEnableCleanupPlan(sbxReady: sbxReady))
            }.value

            var ok = disabledOK
            var notifyPreferences = false
            if let cleanupPlan {
                ok = cleanupPlan.ok
                for write in cleanupPlan.writes {
                    let result = await mgr.lara_overwritefile(target: write.path, data: write.data,
                                                              sbxReady: sbxReady, vfsReady: vfsReady)
                    if !result.ok { ok = false }
                    if result.ok && write.notifiesPreferences { notifyPreferences = true }
                }
            }
            if notifyPreferences {
                notify_post("SUPreferencesChangedNotification")
            }

            working = false
            refresh(completionStatus: ok ? "Done. Reboot to apply." : "Operation failed. Check the log.")
            mgr.logmsg("[OTA] \(disabled ? "disable" : "enable") ok=\(ok)")
        }
    }

    nonisolated private static func buildEnableCleanupPlan(sbxReady: Bool) -> OTACleanupPlan {
        let catalogPrefs = [
            "/var/mobile/Library/Preferences/com.apple.softwareupdateservicesd.plist",
            "/var/mobile/Library/Preferences/com.apple.MobileSoftwareUpdate.plist"
        ]
        var writes: [OTACleanupWrite] = []
        var ok = true

        for path in catalogPrefs {
            var plist = NSMutableDictionary()
            if FileManager.default.fileExists(atPath: path) {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                      let object = try? PropertyListSerialization.propertyList(
                        from: data, options: [.mutableContainersAndLeaves], format: nil),
                      let parsed = object as? NSMutableDictionary else {
                    ok = false
                    continue
                }
                plist = parsed
            }
            if (plist["SUQueryCustomerBuilds"] as? Bool) == true { continue }
            plist["SUQueryCustomerBuilds"] = true
            if let output = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                writes.append(OTACleanupWrite(path: path, data: output, notifiesPreferences: true))
            } else {
                ok = false
            }
        }

        var changedGestalt = false
        if sbxReady {
            let gestaltPath = "/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist"
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: gestaltPath)),
                  let object = try? PropertyListSerialization.propertyList(
                    from: data, options: [.mutableContainersAndLeaves], format: nil),
                  let parsed = object as? NSMutableDictionary,
                  let cacheData = parsed["CacheData"] as? NSMutableData else {
                return OTACleanupPlan(writes: writes, ok: false)
            }
            let keys = ["EqrsVvjcYDdxHBiQmGhAWw", "Oji6HRoPi7rH7HPdWVakuw", "LBJfwOEzExRxzlAnSuI7eg"]
            for key in keys {
                let offset = key.withCString { findcachedataoff($0) }
                guard cacheData.length >= MemoryLayout<UInt64>.size,
                      offset >= 0, offset <= cacheData.length - MemoryLayout<UInt64>.size else {
                    ok = false
                    continue
                }
                var old: UInt64 = 0
                cacheData.getBytes(&old, range: NSRange(location: offset, length: 8))
                if old != 0 {
                    var zero: UInt64 = 0
                    cacheData.replaceBytes(in: NSRange(location: offset, length: 8), withBytes: &zero)
                    changedGestalt = true
                }
            }
            if changedGestalt {
                if let output = try? PropertyListSerialization.data(fromPropertyList: parsed, format: .binary, options: 0) {
                    writes.append(OTACleanupWrite(path: gestaltPath, data: output, notifiesPreferences: false))
                } else {
                    ok = false
                }
            }
        }

        return OTACleanupPlan(writes: writes, ok: ok)
    }
}
