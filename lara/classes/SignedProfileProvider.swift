//
//  SignedProfileProvider.swift
//  lara
//
//  Loads a verified signed offsets profile from cache, then the bundled profile,
//  and finally the profile service as a fallback.
//

import Foundation
import CryptoKit

@_cdecl("lara_swift_ed25519_verify")
nonisolated public func lara_swift_ed25519_verify(_ pub: UnsafePointer<UInt8>,
                                      _ msg: UnsafePointer<UInt8>,
                                      _ msgLen: Int,
                                      _ sig: UnsafePointer<UInt8>,
                                      _ sigLen: Int) -> Bool {
    guard sigLen == 64 else { return false }
    let keyData = Data(bytes: pub, count: 32)
    guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else { return false }
    let signature = Data(bytes: sig, count: sigLen)
    let message = Data(bytes: msg, count: msgLen)
    return key.isValidSignature(signature, for: message)
}

final class SignedProfileProvider: Sendable {
    nonisolated static let shared = SignedProfileProvider()

    nonisolated private let profileServiceBase = "https://lara-f2.pages.dev/v1/profile"
    nonisolated private let requestTimeout: TimeInterval = 8

    nonisolated private init() {}

    nonisolated func ensureProfileForStartup() async -> Bool {
        let machine = String(cString: lara_profile_current_machine())
        let build = String(cString: lara_profile_current_build())
        guard !machine.isEmpty, !build.isEmpty else {
            print("[profile] device identity unavailable")
            return false
        }

        if verifyCached(machine: machine, build: build) {
            print("[profile] verified cache available machine=\(machine) build=\(build)")
            return true
        }

        if installBundledProfile(machine: machine, build: build) {
            return true
        }

        guard let data = await fetchProfile(machine: machine, build: build),
              verifySigned(data, machine: machine, build: build) else {
            print("[profile] no valid bundled, cached, or remote profile machine=\(machine) build=\(build)")
            return false
        }

        guard writeCache(data, machine: machine, build: build) else {
            print("[profile] remote profile cache write failed machine=\(machine) build=\(build)")
            return false
        }
        let valid = verifyCached(machine: machine, build: build)
        print("[profile] remote profile accepted bytes=\(data.count) cache_verify=\(valid ? 1 : 0)")
        return valid
    }

    nonisolated private func cacheURL(machine: String, build: String) -> URL {
        let path = machine.withCString { m in
            build.withCString { b in String(cString: lara_profile_cached_path(m, b)) }
        }
        return URL(fileURLWithPath: path)
    }

    nonisolated private func verifyCached(machine: String, build: String) -> Bool {
        var error = [CChar](repeating: 0, count: 256)
        return error.withUnsafeMutableBufferPointer { buffer in
            machine.withCString { m in
                build.withCString { b in
                    lara_profile_load_cached_signed(m, b, false, buffer.baseAddress, buffer.count)
                }
            }
        }
    }

    nonisolated private func verifySigned(_ data: Data, machine: String, build: String) -> Bool {
        guard !data.isEmpty else { return false }
        var error = [CChar](repeating: 0, count: 256)
        return data.withUnsafeBytes { raw in
            guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            return error.withUnsafeMutableBufferPointer { buffer in
                machine.withCString { m in
                    build.withCString { b in
                        lara_profile_verify_signed_bytes(bytes, raw.count, m, b, false,
                                                         buffer.baseAddress, buffer.count)
                    }
                }
            }
        }
    }

    nonisolated private func installBundledProfile(machine: String, build: String) -> Bool {
        guard machine == "iPhone18,4", build == "24B156",
              let url = Bundle.main.url(forResource: "iPhone18,4-24B156.signed.v4",
                                        withExtension: "json", subdirectory: "profiles"),
              let data = try? Data(contentsOf: url),
              verifySigned(data, machine: machine, build: build),
              writeCache(data, machine: machine, build: build) else {
            return false
        }
        let valid = verifyCached(machine: machine, build: build)
        print("[profile] bundled profile installed bytes=\(data.count) cache_verify=\(valid ? 1 : 0)")
        return valid
    }

    nonisolated private func writeCache(_ data: Data, machine: String, build: String) -> Bool {
        do {
            let url = cacheURL(machine: machine, build: build)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            print("[profile] cache write failed: \(error.localizedDescription)")
            return false
        }
    }

    nonisolated private func fetchProfile(machine: String, build: String) async -> Data? {
        func pathSegment(_ value: String) -> String {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "/")
            return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
        }
        let urlString = "\(profileServiceBase)/\(pathSegment(machine))/\(pathSegment(build)).json"
        guard let url = URL(string: urlString) else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = requestTimeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("lara/1.0.29.1", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 200, !data.isEmpty else { return nil }
            return data
        } catch {
            print("[profile] remote fetch failed: \(error.localizedDescription)")
            return nil
        }
    }

}
