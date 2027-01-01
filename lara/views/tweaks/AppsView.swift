//
//  AppsView.swift
//  lara
//

import SwiftUI
import Darwin

struct scannedapp: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let bundleid: String
    let bundlepath: String
    let bypassed: Bool
}

private struct AppBypassSummary: Sendable {
    let processed: Int
    let failed: Int
}

struct AppsView: View {
    @EnvironmentObject private var mgr: laramgr

    @State private var scannedapps: [scannedapp] = []
    @State private var iconcache: [String: UIImage] = [:]
    @State private var scanning = false
    @State private var bypassing = false
    @State private var status = ""
    @State private var progressText = ""

    nonisolated private static let roots = [
        "/private/var/containers/Bundle/Application",
        "/var/containers/Bundle/Application"
    ]
    nonisolated private static let validationKey = "com.apple.installd.validatedByFreeProfile"

    nonisolated private static func candidateBundles() -> [String] {
        let fm = FileManager.default
        var seen = Set<String>()
        var paths: [String] = []

        for root in roots {
            guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for uuid in entries {
                let directory = root + "/" + uuid
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue,
                      let apps = try? fm.contentsOfDirectory(atPath: directory) else { continue }
                for app in apps where app.hasSuffix(".app") {
                    let path = directory + "/" + app
                    let normalized = path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path
                    guard !seen.contains(normalized), access(path + "/embedded.mobileprovision", F_OK) == 0 else { continue }
                    seen.insert(normalized)
                    paths.append(path)
                }
            }
        }
        return paths
    }

    nonisolated private static func isBypassed(_ path: String) -> Bool {
        errno = 0
        let size = path.withCString { getxattr($0, validationKey, nil, 0, 0, 0) }
        guard size < 0 && errno == ENOATTR else { return false }

        var metadata = stat()
        guard path.withCString({ stat($0, &metadata) }) == 0 else { return false }
        return metadata.st_uid == uid_t(501) && metadata.st_gid == gid_t(501)
    }

    nonisolated private static func scanEligibleApps() -> [scannedapp] {
        var records: [scannedapp] = []
        for path in candidateBundles() {
            let app = URL(fileURLWithPath: path).lastPathComponent
            let info = NSDictionary(contentsOfFile: path + "/Info.plist") as? [String: Any]
            let name = (info?["CFBundleDisplayName"] as? String)
                ?? (info?["CFBundleName"] as? String)
                ?? app
            let bundleID = (info?["CFBundleIdentifier"] as? String) ?? "unknown"
            records.append(scannedapp(id: path, name: name, bundleid: bundleID,
                                      bundlepath: path, bypassed: isBypassed(path)))
        }
        return records.sorted {
            if $0.bypassed != $1.bypassed {
                return !$0.bypassed
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    nonisolated private static func applyBypass(
        apps: [scannedapp],
        progress: @escaping (Int, Int) -> Void
    ) -> AppBypassSummary {
        let pendingApps = apps.filter { !$0.bypassed }
        var processed = 0
        var failed = 0

        for (index, app) in pendingApps.enumerated() {
            let path = app.bundlepath
            progress(index + 1, pendingApps.count)
            guard !isBypassed(path) else { continue }
            processed += 1

            var appFailed = false
            let ownerOK = path.withCString { apfs_own($0, uid_t(501), gid_t(501)) == 0 }
            if !ownerOK {
                appFailed = true
            }

            errno = 0
            let removal = path.withCString { removexattr($0, validationKey, 0) }
            if removal != 0 && errno != ENOATTR {
                appFailed = true
            }

            if !isBypassed(path) { appFailed = true }
            if appFailed { failed += 1 }
        }

        return AppBypassSummary(processed: processed, failed: failed)
    }

    private func loadAppIcon(bundlepath: String) -> UIImage? {
        guard let bundle = Bundle(path: bundlepath) else { return nil }
        if let icons = bundle.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String] {
            for name in files.reversed() {
                if let image = UIImage(named: name, in: bundle, compatibleWith: nil) { return image }
            }
        }
        if let name = bundle.infoDictionary?["CFBundleIconFile"] as? String,
           let image = UIImage(named: name, in: bundle, compatibleWith: nil) { return image }
        return nil
    }

    var body: some View {
        List {
            Section {
                Button {
                    startBypass()
                } label: {
                    if bypassing {
                        HStack {
                            ProgressView()
                            Text(progressText.isEmpty ? "Processing sideloaded apps…" : progressText)
                            Spacer(minLength: 0)
                        }
                    } else {
                        Text("Bypass 3 App Limit")
                    }
                }
                .disabled(!mgr.sbxready || bypassing || scanning)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Needs to be reapplied every time you sideload a new app.")
                    if !status.isEmpty { Text(status) }
                }
            }

            Section("Sideloaded Apps") {
                if !mgr.sbxready {
                    Text("Initialize System before scanning installed apps.")
                        .foregroundStyle(.secondary)
                } else if scanning {
                    HStack {
                        Text("Scanning installed apps…")
                        Spacer()
                        ProgressView()
                    }
                } else if scannedapps.isEmpty {
                    Text("No apps found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(scannedapps) { app in
                        HStack(spacing: 12) {
                            if let icon = iconcache[app.bundlepath] {
                                Image(uiImage: icon)
                                    .resizable()
                                    .frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                            } else {
                                Image("unknown")
                                    .resizable()
                                    .frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                            }
                            VStack(alignment: .leading) {
                                Text(app.name).font(.headline)
                                Text(app.bundleid)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.45)
                                    .allowsTightening(true)
                            }
                            .layoutPriority(1)
                            Spacer()
                            if app.bypassed {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("3 App Bypass")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    startScan()
                } label: {
                    if scanning {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(!mgr.sbxready || scanning || bypassing)
            }
        }
        .onAppear { startScan() }
        .onChange(of: mgr.sbxready) { ready in
            if ready { startScan() }
        }
    }

    private func startScan() {
        guard mgr.sbxready, !scanning, !bypassing else { return }
        scanning = true
        status = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.scanEligibleApps()
            DispatchQueue.main.async {
                scannedapps = result
                iconcache = Dictionary(uniqueKeysWithValues: result.compactMap { app in
                    loadAppIcon(bundlepath: app.bundlepath).map { (app.bundlepath, $0) }
                })
                scanning = false
                status = LF("Found %d eligible app(s).", result.count)
            }
        }
    }

    private func startBypass() {
        guard mgr.sbxready, !bypassing, !scanning else { return }
        let appsToProcess = scannedapps
        bypassing = true
        progressText = "Preparing…"
        status = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let summary = Self.applyBypass(apps: appsToProcess) { current, total in
                DispatchQueue.main.async {
                    progressText = LF("Processing %d of %d…", current, total)
                }
            }
            let result = Self.scanEligibleApps()
            DispatchQueue.main.async {
                scannedapps = result
                iconcache = Dictionary(uniqueKeysWithValues: result.compactMap { app in
                    loadAppIcon(bundlepath: app.bundlepath).map { (app.bundlepath, $0) }
                })
                bypassing = false
                progressText = ""
                let verified = result.filter { $0.bypassed }.count
                status = LF("Verified %d of %d app(s); %d operation error(s).",
                            verified, result.count, summary.failed)
                mgr.logmsg("(sbx) processed \(summary.processed) app(s); verified \(verified)/\(result.count); errors=\(summary.failed)")
            }
        }
    }
}
