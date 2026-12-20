import Foundation

extension Layer1RegexRedactor {
    private enum FieldKind {
        case credential
        case identifierSHA
        case identifierUUID
    }

    private struct FieldSpec {
        let nameLowerUTF8: [UInt8]
        let kind: FieldKind
    }

    private static let fieldSpecs: [FieldSpec] = [
        FieldSpec(nameLowerUTF8: Array("git commit sha".utf8), kind: .identifierSHA),
        FieldSpec(nameLowerUTF8: Array("access_token".utf8), kind: .credential),
        FieldSpec(nameLowerUTF8: Array("request_id".utf8), kind: .identifierUUID),
        FieldSpec(nameLowerUTF8: Array("api_token".utf8), kind: .credential),
        FieldSpec(nameLowerUTF8: Array("password".utf8), kind: .credential),
        FieldSpec(nameLowerUTF8: Array("commit".utf8), kind: .identifierSHA),
        FieldSpec(nameLowerUTF8: Array("uuid".utf8), kind: .identifierUUID),
    ]

    /// Scans inline field/value pairs (KD-13 / KD-14) in original UTF-16 coordinates.
    /// Evaluates every valid field-start boundary so overlapping credential fields
    /// (e.g. `password api_token=V`) are both captured. Returns `nil` if `limit` is exceeded
    /// or `shouldStop()` returns true.
    static func scanFields(
        in text: String,
        limit: Int,
        shouldStop: () -> Bool = { Task.isCancelled }
    ) -> (credentials: [NSRange], identifiers: [NSRange])? {
        guard limit >= 0 else { return nil }
        if shouldStop() { return nil }

        var credentials: [NSRange] = []
        var identifiers: [NSRange] = []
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

                let atFieldStart = (i == 0) || isFieldStartDelimiter(bytes[i - 1])
                if atFieldStart, let spec = matchFieldSpec(bytes, at: i) {
                    let afterName = i + spec.nameLowerUTF8.count
                    var p = afterName
                    var sawHorizontalWS = false
                    while p < len && isHorizontalWS(bytes[p]) {
                        sawHorizontalWS = true
                        p &+= 1
                    }

                    var hasSeparator = sawHorizontalWS
                    if p < len && (bytes[p] == 0x3A || bytes[p] == 0x3D) { // ':' or '='
                        hasSeparator = true
                        p &+= 1
                        while p < len && isHorizontalWS(bytes[p]) {
                            p &+= 1
                        }
                    }

                    if hasSeparator && p < len {
                        let valueStartByte = p
                        // Field names and separators are strictly ASCII, so byte delta == UTF-16 delta.
                        let valueStartUTF16 = utf16 + (valueStartByte - i)
                        var valueEndUTF16 = valueStartUTF16
                        while p < len && !isValueTerminator(bytes[p]) {
                            iterations &+= 1
                            if (iterations & 0xFF) == 0 && shouldStop() {
                                stopped = true
                                return
                            }
                            let vb = bytes[p]
                            valueEndUTF16 &+= utf16UnitsForLeadByte(vb)
                            p &+= 1
                        }

                        if p > valueStartByte && isValidFieldValue(bytes, start: valueStartByte, end: p, kind: spec.kind) {
                            if shouldStop() || (credentials.count + identifiers.count) >= limit {
                                stopped = true
                                return
                            }
                            let range = NSRange(location: valueStartUTF16, length: valueEndUTF16 - valueStartUTF16)
                            if spec.kind == .credential {
                                credentials.append(range)
                            } else {
                                identifiers.append(range)
                            }
                        }
                    }
                }

                utf16 &+= utf16UnitsForLeadByte(bytes[i])
                i &+= 1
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
        return stopped ? nil : (credentials, identifiers)
    }

    private static func matchFieldSpec(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> FieldSpec? {
        var first = bytes[start]
        if first >= 0x41 && first <= 0x5A { first &+= 32 }
        switch first {
        case 0x61, 0x63, 0x67, 0x70, 0x72, 0x75: break // a, c, g, p, r, u
        default: return nil
        }
        let len = bytes.count
        for spec in fieldSpecs {
            let name = spec.nameLowerUTF8
            guard start + name.count <= len else { continue }
            var matched = true
            for offset in 0..<name.count {
                var b = bytes[start + offset]
                if b >= 0x41 && b <= 0x5A { b &+= 32 }
                if b != name[offset] {
                    matched = false
                    break
                }
            }
            if matched { return spec }
        }
        return nil
    }

    private static func isValidFieldValue(_ bytes: UnsafeBufferPointer<UInt8>,
                                          start: Int,
                                          end: Int,
                                          kind: FieldKind) -> Bool {
        let length = end - start
        switch kind {
        case .credential:
            return length > 0
        case .identifierSHA:
            guard length == 40 || length == 64 else { return false }
            for i in start..<end where !isASCIIHex(bytes[i]) {
                return false
            }
            return true
        case .identifierUUID:
            guard length == 36 else { return false }
            for offset in 0..<36 {
                let b = bytes[start + offset]
                if offset == 8 || offset == 13 || offset == 18 || offset == 23 {
                    if b != 0x2D { return false }
                } else if !isASCIIHex(b) {
                    return false
                }
            }
            return true
        }
    }

    private static func isFieldStartDelimiter(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D
    }

    private static func isHorizontalWS(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09
    }

    private static func isValueTerminator(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x2C || b == 0x0A || b == 0x0D
    }

    private static func isASCIIHex(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39)
            || (b >= 0x41 && b <= 0x46)
            || (b >= 0x61 && b <= 0x66)
    }

    private static func utf16UnitsForLeadByte(_ b: UInt8) -> Int {
        if b < 0x80 { return 1 }
        if b >= 0xF0 { return 2 }
        if b >= 0xC0 { return 1 }
        return 0
    }
}
