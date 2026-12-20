import Foundation

extension Layer1RegexRedactor {
    private struct ACNode {
        var children: [UInt16: Int] = [:]
        var fail: Int = 0
        var longestMatchLen: Int = 0
    }

    static let defaultMaxCredentialPatternUTF16Units = 64 * 1024
    static let defaultMaxCredentialTrieNodes = 65_536

    /// Finds every verbatim UTF-16 occurrence of the given credential field values in `text`
    /// using a bounded Aho-Corasick multi-pattern automaton. Deduplicates patterns by exact
    /// UTF-16 code units (case- and normalization-sensitive), enforces pattern-unit, trie-node,
    /// and match-count budgets before allocation, and honors `shouldStop`.
    static func findCredentialCopies(
        in text: String,
        credentials: [NSRange],
        remainingBudget: Int,
        maxPatternUTF16Units: Int = defaultMaxCredentialPatternUTF16Units,
        maxTrieNodes: Int = defaultMaxCredentialTrieNodes,
        shouldStop: () -> Bool = { Task.isCancelled }
    ) -> [MatchInterval]? {
        guard remainingBudget >= 0, maxPatternUTF16Units >= 0, maxTrieNodes >= 1 else { return nil }
        if shouldStop() { return nil }
        guard !credentials.isEmpty, !text.isEmpty else { return [] }

        let nsText = text as NSString
        let totalLength = nsText.length

        // 1. Extract and deduplicate unique credential patterns by exact UTF-16 code units.
        var seen = Set<[UInt16]>()
        var uniquePatterns: [[UInt16]] = []
        var totalPatternUnits = 0
        var iterations = 0

        for range in credentials {
            iterations &+= 1
            if (iterations & 0xFF) == 0 && shouldStop() { return nil }
            guard range.location >= 0, range.length > 0,
                  range.location <= totalLength - range.length else {
                continue
            }
            guard range.length <= maxPatternUTF16Units else { return nil }
            var units = [UInt16](repeating: 0, count: range.length)
            units.withUnsafeMutableBufferPointer { buf in
                if let base = buf.baseAddress {
                    nsText.getCharacters(base, range: range)
                }
            }
            if seen.insert(units).inserted {
                guard totalPatternUnits <= maxPatternUTF16Units - units.count else { return nil }
                totalPatternUnits += units.count
                uniquePatterns.append(units)
            }
        }
        guard !uniquePatterns.isEmpty else { return [] }

        // 2. Build bounded trie over unique UTF-16 patterns.
        var nodes: [ACNode] = [ACNode()]
        for pattern in uniquePatterns {
            var current = 0
            for unit in pattern {
                iterations &+= 1
                if (iterations & 0xFF) == 0 && shouldStop() { return nil }
                if let existing = nodes[current].children[unit] {
                    current = existing
                } else {
                    guard nodes.count < maxTrieNodes else { return nil }
                    let next = nodes.count
                    nodes.append(ACNode())
                    nodes[current].children[unit] = next
                    current = next
                }
            }
            if pattern.count > nodes[current].longestMatchLen {
                nodes[current].longestMatchLen = pattern.count
            }
        }

        // 3. Build failure links in BFS order and propagate longest matching suffix length.
        var queue: [Int] = []
        queue.reserveCapacity(nodes.count)
        for (_, child) in nodes[0].children {
            nodes[child].fail = 0
            queue.append(child)
        }
        var head = 0
        while head < queue.count {
            let u = queue[head]
            head &+= 1
            let uFail = nodes[u].fail
            let children = nodes[u].children
            for (unit, child) in children {
                iterations &+= 1
                if (iterations & 0xFF) == 0 && shouldStop() { return nil }
                var f = uFail
                while f != 0 && nodes[f].children[unit] == nil {
                    f = nodes[f].fail
                }
                let failTarget = nodes[f].children[unit] ?? 0
                nodes[child].fail = failTarget
                if nodes[failTarget].longestMatchLen > nodes[child].longestMatchLen {
                    nodes[child].longestMatchLen = nodes[failTarget].longestMatchLen
                }
                queue.append(child)
            }
        }

        // 4. Single linear pass over `nsText` using a fixed 4 Ki-unit scratch buffer.
        let chunkSize = 4096
        var buffer = [UInt16](repeating: 0, count: chunkSize)
        var results: [MatchInterval] = []
        var state = 0
        var offset = 0

        while offset < totalLength {
            let count = min(chunkSize, totalLength - offset)
            buffer.withUnsafeMutableBufferPointer { buf in
                if let base = buf.baseAddress {
                    nsText.getCharacters(base, range: NSRange(location: offset, length: count))
                }
            }
            for i in 0..<count {
                if ((offset + i) & 0xFF) == 0 && shouldStop() { return nil }
                let unit = buffer[i]
                if let next = nodes[state].children[unit] {
                    state = next
                } else {
                    while state != 0 {
                        state = nodes[state].fail
                        if let next = nodes[state].children[unit] {
                            state = next
                            break
                        }
                    }
                }
                let matchLen = nodes[state].longestMatchLen
                if matchLen > 0 {
                    if shouldStop() || results.count >= remainingBudget { return nil }
                    let endPos = offset + i + 1
                    results.append(MatchInterval(
                        start: endPos - matchLen,
                        end: endPos,
                        placeholder: "[REDACTED_CREDENTIAL]"
                    ))
                }
            }
            offset += count
        }
        return results
    }
}
