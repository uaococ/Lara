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

    private let cleanupQueue = DispatchQueue(label: "com.roooot.lara.cleanup")
    private var lifecycleGeneration: UInt64 = 0
    var lifecycleTeardownInFlight = false
    private var pendingTeardownReason: String?
    private var pendingTeardownCompletion: (() -> Void)?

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
                    self.pendingTeardownReason = nil
                    self.pendingTeardownCompletion = nil
                    self.performLifecycleTeardown(reason: reason, completion: pendingCompletion)
                }
            }
        }
    }

    func logmsg(_ message: String) {
        DispatchQueue.main.async {
            self.log += message + "\n"
            globallogger.log(message)
        }
    }

    func teardownForLifecycle(reason: String, completion: (() -> Void)? = nil) {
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
            ds_request_cancel()
            logmsg("lifecycle teardown deferred until exploit init exits (\(reason))")
            return
        }
        performLifecycleTeardown(reason: reason, completion: completion)
    }

    private func performLifecycleTeardown(reason: String, completion: (() -> Void)? = nil) {
        guard !lifecycleTeardownInFlight else { completion?(); return }
        lifecycleTeardownInFlight = true
        lifecycleGeneration &+= 1
        let generation = lifecycleGeneration

        dsready = false
        dsrunning = false
        dsattempted = false
        dsfailed = false
        vfsready = false
        vfsrunning = false
        sbxready = false
        sbxrunning = false
        logmsg("lifecycle teardown (\(reason))")
        print("[lifecycle] async ds_fini begin reason=\(reason)")
        fflush(stdout)

        cleanupQueue.async { [weak self] in
            ds_fini()
            DispatchQueue.main.async {
                guard let self, self.lifecycleGeneration == generation else { return }
                self.lifecycleTeardownInFlight = false
                self.logmsg("lifecycle teardown done (\(reason))")
                completion?()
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
}
