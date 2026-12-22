import Foundation

extension Layer1RegexRedactor {
    private static let internalSuffixUTF8: [UInt8] = Array("internal".utf8)
    private static let maxHostLengthBytes = 253
    private static let maxHostLabelLengthBytes = 63

    /// Scans maximal ASCII hostname candidates ending in `.internal` (case-insensitive)
    /// and returns original UTF-16 match intervals, or `nil` on budget overflow or stop signal.
    static func findInternalHosts(in text: String,
                                  remainingBudget: Int,
                                  shouldStop: () -> Bool = { Task.isCancelled }) -> [MatchInterval]? {
        guard remainingBudget >= 0 else { return nil }
        if shouldStop() { return nil }

        var results: [MatchInterval] = []
        var stopped = false

        func scan(_ bytes: UnsafeBufferPointer<UInt8>) {
            let len = bytes.count
            var i = 0
            var utf16 = 0
            var iterations = 0
            while i < len {
                iterations &+= 1
                if (iterations & 0xFF) == 0 && shouldStop() {
                    stopped = true
                    return
                }
                let b = bytes[i]
                if !isHostCandidateByte(b) {
                    if b < 0x80 { utf16 &+= 1 }
                    else if b >= 0xF0 { utf16 &+= 2 }
                    else if b >= 0xC0 { utf16 &+= 1 }
                    i &+= 1
                    continue
                }
                let startByte = i
                let startUTF16 = utf16
                while i < len {
                    iterations &+= 1
                    if (iterations & 0xFF) == 0 && shouldStop() {
                        stopped = true
                        return
                    }
                    let c = bytes[i]
                    if !isHostCandidateByte(c) { break }
                    i &+= 1
                    utf16 &+= 1
                }
                let endByte = i
                let endUTF16 = utf16
                // Strip at most one trailing dot so double trailing dots stay invalid.
                let effectiveEnd = (endByte > startByte && bytes[endByte - 1] == 0x2E) ? (endByte - 1) : endByte
                let effectiveEndUTF16 = (effectiveEnd < endByte) ? (endUTF16 - 1) : endUTF16
                let hostLen = effectiveEnd - startByte
                guard hostLen > 0, hostLen <= maxHostLengthBytes else { continue }
                guard isValidInternalHost(bytes, start: startByte, end: effectiveEnd) else { continue }
                if shouldStop() || results.count >= remainingBudget {
                    stopped = true
                    return
                }
                results.append(MatchInterval(start: startUTF16, end: effectiveEndUTF16, placeholder: "[REDACTED_INTERNAL_HOST]"))
            }
        }

        let ran = text.utf8.withContiguousStorageIfAvailable { bytes -> Bool in
            scan(bytes)
            return true
        } ?? false
        if !ran {
            let fallback = Array(text.utf8)
            fallback.withUnsafeBufferPointer(scan)
        }
        return stopped ? nil : results
    }

    private static func isHostCandidateByte(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39)      // 0-9
            || (b >= 0x41 && b <= 0x5A) // A-Z
            || (b >= 0x61 && b <= 0x7A) // a-z
            || b == 0x2D                // -
            || b == 0x5F                // _
            || b == 0x2E                // .
    }

    private static func isASCIIAlnum(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39)
            || (b >= 0x41 && b <= 0x5A)
            || (b >= 0x61 && b <= 0x7A)
    }

    private static func isValidInternalHost(_ bytes: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> Bool {
        var labelStart = start
        var labelCount = 0
        var lastLabelStart = start
        var lastLabelEnd = start
        var p = start

        while p <= end {
            if p == end || bytes[p] == 0x2E {
                let labelLen = p - labelStart
                guard labelLen >= 1, labelLen <= maxHostLabelLengthBytes else { return false }
                guard isASCIIAlnum(bytes[labelStart]), isASCIIAlnum(bytes[p - 1]) else { return false }
                if labelLen > 2 {
                    var k = labelStart + 1
                    while k < p - 1 {
                        let c = bytes[k]
                        guard isASCIIAlnum(c) || c == 0x2D else { return false }
                        k &+= 1
                    }
                }
                labelCount &+= 1
                lastLabelStart = labelStart
                lastLabelEnd = p
                labelStart = p &+ 1
            }
            p &+= 1
        }

        guard labelCount >= 2, (lastLabelEnd - lastLabelStart) == internalSuffixUTF8.count else {
            return false
        }
        for offset in 0..<internalSuffixUTF8.count {
            var b = bytes[lastLabelStart + offset]
            if b >= 0x41 && b <= 0x5A { b &+= 32 } // ASCII lowercase
            if b != internalSuffixUTF8[offset] { return false }
        }
        return true
    }
}
