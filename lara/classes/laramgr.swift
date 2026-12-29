//
//  laramgr.swift
//  lara
//

import Combine
import Foundation
import Darwin
import UIKit

final class laramgr: ObservableObject {
    @Published var log = ""
    @Published var profileReady = false
    @Published var hasOffsets = false
    @Published var dsrunning = false
    @Published var dsready = false
    @Published var dsattempted = false
    @Published var dsfailed = false
    @Published var dsprogress = 0.0
    @Published var dsstatus = ""
    @Published var kernbase: UInt64 = 0
    @Published var kernslide: UInt64 = 0

    @Published var vfsready = false
    @Published var vfsinitlog = ""
    @Published var vfsattempted = false
    @Published var vfsfailed = false
    @Published var vfsrunning = false
    @Published var vfsprogress = 0.0

    @Published var sbxready = false
    @Published var sbxattempted = false
    @Published var sbxfailed = false
    @Published var sbxrunning = false
    @Published var showrespring = false

    private let cleanupQueue = DispatchQueue(label: "com.roooot.lara.cleanup")
    private var lifecycleGeneration: UInt64 = 0
    var lifecycleTeardownInFlight = false
    var sceneIsActive = false
    private var wasDsReadyBeforeLifecycle = false
    private var pendingTeardownReason: String?
    private var pendingTeardownCompletion: (() -> Void)?
    private var pendingTeardownReinitAfter = true
    var respringInProgress = false

    static let shared = laramgr()
    init() {}

    func run(completion: ((Bool) -> Void)? = nil) {
        guard !dsrunning, !lifecycleTeardownInFlight else {
            let why = dsrunning ? "exploit already running" : "lifecycle teardown in progress"
            print("[run] blocked: \(why)")
            fflush(stdout)
            dsstatus = dsrunning ? L("Exploit already running") : L("Lifecycle teardown in progress — tap Run again")
            completion?(false)
            return
        }
        guard lara_profile_ready() else {
            dsattempted = true
            dsfailed = true
            dsstatus = L("Unsupported device or iOS build: no signed profile available")
            print("[run] blocked: no signed profile for this device/build")
            fflush(stdout)
            logmsg("(offs) no signed profile for this device/build; exploit disabled gracefully")
            completion?(false)
            return
        }

        dsrunning = true
        dsready = false
        dsfailed = false
        dsattempted = true
        dsprogress = 0
        dsstatus = L("Starting exploit")
        log = ""
        print("[run] starting exploit")
        fflush(stdout)

        ds_set_log_callback { messageCStr in
            guard let messageCStr else { return }
            let message = String(cString: messageCStr)
            DispatchQueue.main.async { laramgr.shared.logmsg("(ds) \(message)") }
        }
        ds_set_progress_callback { progress in
            DispatchQueue.main.async { laramgr.shared.dsprogress = progress }
        }
        ds_set_status_callback { statusCStr in
            guard let statusCStr else { return }
            let status = String(cString: statusCStr)
            DispatchQueue.main.async { laramgr.shared.dsstatus = localizedStatus(status) }
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = ds_run()
            DispatchQueue.main.async {
                guard let self else { return }
                self.dsrunning = false
                let success = result == 0 && ds_is_ready()
                if success {
                    self.dsready = true
                    self.dsfailed = false
                    self.hasOffsets = true
                    self.kernbase = ds_get_kernel_base()
                    self.kernslide = ds_get_kernel_slide()
                    self.logmsg("\n(ds) exploit success!")
                    self.logmsg(String(format: "(ds) kernel_base:  0x%llx", self.kernbase))
                    self.logmsg(String(format: "(ds) kernel_slide: 0x%llx\n", self.kernslide))
                    globallogger.log("(ds) exploit success!")
                    globallogger.log(String(format: "(ds) kernel_base:  0x%llx", self.kernbase))
                    globallogger.log(String(format: "(ds) kernel_slide: 0x%llx", self.kernslide))
                    globallogger.divider()
                } else {
                    self.dsfailed = true
                    if self.dsstatus.isEmpty { self.dsstatus = LF("Exploit failed (code %d)", result) }
                    print("[run] exploit failed result=\(result) status=\(self.dsstatus)")
                    fflush(stdout)
                    self.logmsg("\nexploit failed.\n")
                    globallogger.log("exploit failed.")
                    globallogger.divider()
                }
                self.dsprogress = 1
                completion?(success)

                if let reason = self.pendingTeardownReason {
                    let pendingCompletion = self.pendingTeardownCompletion
                    let reinitAfter = self.pendingTeardownReinitAfter
                    self.pendingTeardownReason = nil
                    self.pendingTeardownCompletion = nil
                    self.pendingTeardownReinitAfter = true
                    self.performLifecycleTeardown(reason: reason, completion: pendingCompletion,
                                                  reinitAfter: reinitAfter)
                }
            }
        }
    }

    func cancelRun() {
        guard dsrunning else { return }
        ds_request_cancel()
        dsstatus = L("Cancelling...")
        print("[run] cancel requested")
        fflush(stdout)
        logmsg("(ds) cancel requested")
    }

    func logmsg(_ message: String) {
        DispatchQueue.main.async {
            self.log += message + "\n"
            globallogger.log(message)
        }
    }

    func respring() {
        guard !showrespring, !respringInProgress else { return }
        if lifecycleTeardownInFlight {
            logmsg("(respring) waiting for lifecycle teardown to finish...")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.respring() }
            return
        }
        respringInProgress = true
        logmsg("(respring) preparing: tearing down kernel state")
        teardownForLifecycle(reason: "respring", completion: { [weak self] in
            guard let self else { return }
            self.respringInProgress = false
            guard !self.lifecycleTeardownInFlight else { return }
            self.logmsg("(respring) teardown complete; triggering respring overlay")
            self.showrespring = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.showrespring else { return }
                self.showrespring = false
                self.logmsg("(respring) overlay cleared")
            }
        }, reinitAfter: false)
    }

    func teardownForLifecycle(reason: String, completion: (() -> Void)? = nil, reinitAfter: Bool = true) {
        print("[lifecycle] teardownForLifecycle reason=\(reason) inFlight=\(lifecycleTeardownInFlight) dsrunning=\(dsrunning) dsready=\(dsready)")
        fflush(stdout)
        if lifecycleTeardownInFlight {
            logmsg("lifecycle teardown already in flight (\(reason))")
            completion?()
            return
        }
        if dsrunning {
            pendingTeardownReason = reason
            pendingTeardownCompletion = completion
            pendingTeardownReinitAfter = reinitAfter
            ds_request_cancel()
            logmsg("lifecycle teardown deferred until exploit init exits (\(reason))")
            return
        }
        performLifecycleTeardown(reason: reason, completion: completion, reinitAfter: reinitAfter)
    }

    private func performLifecycleTeardown(reason: String, completion: (() -> Void)? = nil, reinitAfter: Bool = true) {
        guard !lifecycleTeardownInFlight else { completion?(); return }
        lifecycleTeardownInFlight = true
        lifecycleGeneration &+= 1
        let generation = lifecycleGeneration
        let hadDs = dsready || ds_is_ready()
        if reinitAfter {
            if hadDs { wasDsReadyBeforeLifecycle = true }
        } else {
            wasDsReadyBeforeLifecycle = false
        }

        dsready = false
        dsrunning = false
        dsattempted = false
        dsfailed = false
        vfsready = false
        vfsrunning = false
        sbxready = false
        sbxrunning = false
        logmsg("lifecycle teardown (\(reason)): hadDs=\(hadDs)")
        print("[lifecycle] async ds_fini begin reason=\(reason) hadDs=\(hadDs)")
        fflush(stdout)

        cleanupQueue.async { [weak self] in
            ds_fini()
            DispatchQueue.main.async {
                guard let self, self.lifecycleGeneration == generation else { return }
                self.lifecycleTeardownInFlight = false
                self.logmsg("lifecycle teardown done (\(reason))")
                completion?()
                if reinitAfter && self.sceneIsActive { self.maybeReinitAfterLifecycle() }
            }
        }
    }

    func terminateForLifecycle() {
        lifecycleGeneration &+= 1
        ds_request_cancel()
        dsready = false
        dsrunning = false
        vfsready = false
        vfsrunning = false
        sbxready = false
        sbxrunning = false
        cleanupQueue.async {
            ds_fini()
        }
        lifecycleTeardownInFlight = false
    }

    func handleSceneBecameActive() {
        sceneIsActive = true
        if showrespring {
            showrespring = false
            logmsg("(respring) overlay cleared on foreground")
        }
        maybeReinitAfterLifecycle()
    }

    func handleSceneResignedActive(reason: String) {
        sceneIsActive = false
        teardownForLifecycle(reason: reason)
    }

    private func maybeReinitAfterLifecycle() {
        guard sceneIsActive, !lifecycleTeardownInFlight, !dsrunning, !dsready,
              wasDsReadyBeforeLifecycle else { return }
        wasDsReadyBeforeLifecycle = false
        logmsg("lifecycle foreground reinit (exploit only)")
        run()
    }

    func vfsinit(completion: ((Bool) -> Void)? = nil) {
        guard dsready, hasOffsets, !vfsrunning else { return }
        vfs_setlogcallback(Self.vfslogcallback)
        vfs_setprogresscallback { progress in
            DispatchQueue.main.async { laramgr.shared.vfsprogress = progress }
        }
        vfsattempted = true
        vfsfailed = false
        vfsrunning = true
        vfsprogress = 0

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = vfs_init()
            DispatchQueue.main.async {
                guard let self else { return }
                self.vfsready = result == 0 && vfs_isready()
                self.vfsfailed = !self.vfsready
                self.vfsrunning = false
                self.vfsprogress = 1
                self.logmsg(self.vfsready ? "\nvfs ready!\n" : "\nvfs init failed.\n")
                completion?(self.vfsready)
            }
        }
    }

    func sbxescape(completion: ((Bool) -> Void)? = nil) {
        guard dsready, hasOffsets, !sbxrunning else { return }
        sbxattempted = true
        sbxfailed = false
        sbxrunning = true
        sbx_setlogcallback(Self.sbxlogcallback)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = sbx_escape(ds_get_our_proc())
            DispatchQueue.main.async {
                guard let self else { return }
                self.sbxready = result == 0
                self.sbxfailed = !self.sbxready
                self.sbxrunning = false
                self.logmsg(self.sbxready ? "\nsandbox escape ready!\n" : "\nsandbox escape failed.\n")
                completion?(self.sbxready)
            }
        }
    }

    private static let sbxlogcallback: @convention(c) (UnsafePointer<CChar>?) -> Void = { message in
        guard let message else { return }
        DispatchQueue.main.async { laramgr.shared.logmsg("(sbx) " + String(cString: message)) }
    }

    private static let vfslogcallback: @convention(c) (UnsafePointer<CChar>?) -> Void = { message in
        guard let message else { return }
        let text = String(cString: message)
        DispatchQueue.main.async {
            laramgr.shared.vfsinitlog += "(vfs) " + text + "\n"
            laramgr.shared.logmsg("(vfs) " + text)
        }
    }

    func vfsread(path: String, maxSize: Int = 512 * 1024) -> Data? {
        guard vfsready else { return nil }
        let size = vfs_filesize(path)
        guard size > 0 else { return nil }
        let count = min(Int(size), maxSize)
        var buffer = [UInt8](repeating: 0, count: count)
        let readCount = vfs_read(path, &buffer, count, 0)
        guard readCount > 0 else { return nil }
        return Data(buffer.prefix(Int(readCount)))
    }

    nonisolated private static func clearImmutableForOverwriteIfNeeded(path: String) -> String? {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 16,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        var updates: [FileAttributeKey: Any] = [:]
        if (attributes[.immutable] as? NSNumber)?.boolValue == true { updates[.immutable] = false }
        if (attributes[.appendOnly] as? NSNumber)?.boolValue == true { updates[.appendOnly] = false }
        guard !updates.isEmpty else { return nil }
        do {
            try FileManager.default.setAttributes(updates, ofItemAtPath: path)
            return nil
        } catch {
            return "clear immutable failed: \(error.localizedDescription)"
        }
    }

    nonisolated private static func vfsOverwrite(data: Data, target: String, ready: Bool) -> Bool {
        guard ready else { return false }
        let temp = NSTemporaryDirectory() + "vfs_src_\(arc4random()).bin"
        do { try data.write(to: URL(fileURLWithPath: temp)) } catch { return false }
        let result = vfs_overwritefile(target, temp)
        try? FileManager.default.removeItem(atPath: temp)
        return result == 0
    }

    nonisolated private static func sbxOverwrite(path: String, data: Data) -> (Bool, String) {
        let immutableMessage = clearImmutableForOverwriteIfNeeded(path: path)
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else {
            let prefix = immutableMessage.map { "\($0), " } ?? ""
            return (false, "\(prefix)sbx open failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }
        var written = 0
        let writeOK = data.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return bytes.count == 0 }
            while written < bytes.count {
                let amount = write(fd, base.advanced(by: written), bytes.count - written)
                if amount <= 0 { return false }
                written += amount
            }
            return true
        }
        guard writeOK, ftruncate(fd, off_t(written)) == 0 else {
            return (false, "sbx write failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }
        return (true, "ok (\(written) bytes)")
    }

    nonisolated private static func performOverwrite(target: String, data: Data,
                                                     sbxReady: Bool, vfsReady: Bool,
                                                     fallbackVFS: Bool) -> (ok: Bool, message: String) {
        let result = sbxReady ? sbxOverwrite(path: target, data: data) : (false, "sbx not ready")
        if result.0 { return (true, result.1) }
        guard fallbackVFS else { return (false, result.1) }
        let ok = vfsOverwrite(data: data, target: target, ready: vfsReady)
        return ok ? (true, "vfs overwrite ok") : (false, result.1 + (vfsReady ? ", vfs overwrite failed" : ", vfs not ready"))
    }

    @discardableResult
    func lara_overwritefile(target: String, data: Data, sbxReady: Bool, vfsReady: Bool,
                            fallback_vfs: Bool = true) async -> (ok: Bool, message: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: Self.performOverwrite(target: target, data: data,
                                                                     sbxReady: sbxReady,
                                                                     vfsReady: vfsReady,
                                                                     fallbackVFS: fallback_vfs))
            }
        }
    }

    func sbxissuetoken(extClass: String, path: String) -> String? {
        guard sbxready, let token = sbx_issue_token(extClass, path) else { return nil }
        defer { sbx_freestr(token) }
        return String(cString: token)
    }
}
