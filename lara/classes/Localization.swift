//
//  Localization.swift
//  lara
//
//  String-table lookups for English and Simplified Chinese UI text.
//

import Foundation

func L(_ key: String) -> String {
    guard !key.isEmpty else { return key }
    return NSLocalizedString(key, comment: "")
}

func LF(_ key: String, _ args: CVarArg...) -> String {
    String(format: L(key), arguments: args)
}

func localizedStatus(_ status: String) -> String {
    if status.isEmpty { return status }
    let direct = L(status)
    if direct != status { return direct }

    if status.hasPrefix("Grooming leak memory: "), status.hasSuffix(" MB held") {
        let mid = status.dropFirst("Grooming leak memory: ".count).dropLast(" MB held".count)
        if let mb = Int(mid) {
            return LF("Grooming leak memory: %d MB held", mb)
        }
    }

    if status.hasPrefix("Slide pinned 0x") {
        let hex = String(status.dropFirst("Slide pinned ".count))
        if let value = UInt64(hex, radix: 16) {
            return LF("Slide pinned 0x%llx", value)
        }
    }

    if status.hasPrefix("Slide pin: ") {
        let pattern = #"^Slide pin: ([0-9.]+)s / ([0-9.]+)s, ([0-9]+) chains, best hits ([0-9]+)$"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: status, range: NSRange(status.startIndex..., in: status)),
           match.numberOfRanges == 5,
           let elapsedRange = Range(match.range(at: 1), in: status),
           let budgetRange = Range(match.range(at: 2), in: status),
           let chainRange = Range(match.range(at: 3), in: status),
           let hitRange = Range(match.range(at: 4), in: status),
           let elapsed = Double(status[elapsedRange]),
           let budget = Double(status[budgetRange]),
           let chains = UInt64(status[chainRange]),
           let hits = Int(status[hitRange]) {
            return LF("Slide pin: %.0fs / %.0fs, %llu chains, best hits %d",
                      elapsed, budget, chains, hits)
        }
    }

    return status
}
