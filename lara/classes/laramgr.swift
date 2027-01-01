//
//  laramgr.swift
//  lara
//

import Combine
import Foundation
import Darwin
import UIKit

final class laramgr: ObservableObject {
    @Published var profileReady = false
    @Published var hasOffsets = false
    @Published var dsrunning = false
    @Published var dsready = false
    @Published var dsprogress = 0.0
    @Published var dsstatus = ""

    @Published var vfsready = false
    @Published var vfsrunning = false
    @Published var vfsprogress = 0.0

    @Published var sbxready = false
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
            dsstatus = L("Unsupported device or iOS build: no signed profile available")
            print("[run] blocked: no signed profile for this device/build")
            fflush(stdout)
            completion?(false)
            return
        }

        dsrunning = true
        dsready = false
        dsprogress = 0
        dsstatus = L("Starting exploit")
        print("[run] starting exploit")
        fflush(stdout)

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
                    self.hasOffsets = true
                } else {
                    if self.dsstatus.isEmpty { self.dsstatus = LF("Exploit failed (code %d)", result) }
                    print("[run] exploit failed result=\(result) status=\(self.dsstatus)")
                    fflush(stdout)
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

    func teardownForLifecycle(reason: String, completion: (() -> Void)? = nil) {
        print("[lifecycle] teardownForLifecycle reason=\(reason) inFlight=\(lifecycleTeardownInFlight) dsrunning=\(dsrunning) dsready=\(dsready)")
        fflush(stdout)
        if lifecycleTeardownInFlight {
            completion?()
            return
        }
        if dsrunning {
            pendingTeardownReason = reason
            pendingTeardownCompletion = completion
            ds_request_cancel()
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
        vfsready = false
        vfsrunning = false
        sbxready = false
        sbxrunning = false
        print("[lifecycle] async ds_fini begin reason=\(reason)")
        fflush(stdout)

        cleanupQueue.async { [weak self] in
            ds_fini()
            DispatchQueue.main.async {
                guard let self, self.lifecycleGeneration == generation else { return }
                self.lifecycleTeardownInFlight = false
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
        vfs_setprogresscallback { progress in
            DispatchQueue.main.async { laramgr.shared.vfsprogress = progress }
        }
        vfsrunning = true
        vfsprogress = 0

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = vfs_init()
            DispatchQueue.main.async {
                guard let self else { return }
                self.vfsready = result == 0 && vfs_isready()
                self.vfsrunning = false
                self.vfsprogress = 1
                completion?(self.vfsready)
            }
        }
    }

    func sbxescape(completion: ((Bool) -> Void)? = nil) {
        guard dsready, hasOffsets, !sbxrunning else { return }
        sbxrunning = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = sbx_escape(ds_get_our_proc())
            DispatchQueue.main.async {
                guard let self else { return }
                self.sbxready = result == 0
                self.sbxrunning = false
                completion?(self.sbxready)
            }
        }
    }

}
