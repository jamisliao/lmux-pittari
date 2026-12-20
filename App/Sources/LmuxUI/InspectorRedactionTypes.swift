import Foundation

public enum InspectorRedactionMode: String, Sendable, Equatable {
    case hybrid
    case regexOnly = "regex-only"
    case raw
}

public enum InspectorRedactionFallbackReason: String, Sendable, Equatable {
    case unavailable
    case timeout
    case error
}

public struct InspectorRedactionMetadata: Sendable, Equatable {
    public let mode: InspectorRedactionMode
    public let fallbackReason: InspectorRedactionFallbackReason?
    public let layer1Hits: Int
    public let layer2Hits: Int

    public init(mode: InspectorRedactionMode,
                fallbackReason: InspectorRedactionFallbackReason? = nil,
                layer1Hits: Int,
                layer2Hits: Int) {
        self.mode = mode
        self.fallbackReason = fallbackReason
        self.layer1Hits = layer1Hits
        self.layer2Hits = layer2Hits
    }

    public var dictionary: [String: Any] {
        var dict: [String: Any] = [
            "mode": mode.rawValue,
            "layer1Hits": layer1Hits,
            "layer2Hits": layer2Hits,
        ]
        if let fallbackReason {
            dict["fallbackReason"] = fallbackReason.rawValue
        }
        return dict
    }
}

public struct InspectorRedactionResult: Sendable, Equatable {
    public let text: String
    public let metadata: InspectorRedactionMetadata

    public init(text: String, metadata: InspectorRedactionMetadata) {
        self.text = text
        self.metadata = metadata
    }
}

public struct SemanticRedactionSpan: Sendable, Equatable {
    public let exactText: String
    public let placeholder: String

    public init(exactText: String, placeholder: String) {
        self.exactText = exactText
        self.placeholder = placeholder
    }
}

public enum InspectorSemanticRedactionError: Error, Sendable, Equatable {
    case unavailable
    case timeout
    case failed(String)
}

public protocol InspectorSemanticRedactor: Sendable {
    var isAvailable: Bool { get }
    func detectSensitiveSpans(in sanitizedText: String) async throws -> [SemanticRedactionSpan]
    func detectSensitiveSpans(in sanitizedText: String,
                              maxCandidates: Int,
                              maxCandidateBytes: Int,
                              totalTimeout: Duration) async throws -> [SemanticRedactionSpan]
}

public extension InspectorSemanticRedactor {
    func detectSensitiveSpans(in sanitizedText: String,
                              maxCandidates: Int,
                              maxCandidateBytes: Int,
                              totalTimeout: Duration) async throws -> [SemanticRedactionSpan] {
        try await detectSensitiveSpans(in: sanitizedText)
    }
}

public struct LocalEnvironmentSnapshot: Sendable, Equatable {
    public let homePath: String?
    public let username: String?
    public let kubeContext: String?

    public init(homePath: String?, username: String?, kubeContext: String?) {
        self.homePath = homePath
        self.username = username
        self.kubeContext = kubeContext
    }

    private struct KubeCacheEntry {
        let path: String
        let mtime: Date?
        let size: UInt64?
        let context: String?
    }

    private static let cacheLock = NSLock()
    private static var kubeCache: KubeCacheEntry?

    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> LocalEnvironmentSnapshot {
        let home = nonEmpty(environment["HOME"])
        let user = nonEmpty(environment["USER"])
        let kubeContext = resolveKubeContext(environment: environment, home: home)
        return LocalEnvironmentSnapshot(homePath: home, username: user, kubeContext: kubeContext)
    }

    private static func nonEmpty(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func resolveKubeContext(environment: [String: String], home: String?) -> String? {
        let fm = FileManager.default
        let candidatePaths: [String]
        if let raw = nonEmpty(environment["KUBECONFIG"]) {
            candidatePaths = raw.split(separator: ":").map {
                NSString(string: String($0)).expandingTildeInPath
            }
        } else if let home {
            candidatePaths = [(home as NSString).appendingPathComponent(".kube/config")]
        } else {
            return nil
        }

        guard let configPath = candidatePaths.first(where: { fm.fileExists(atPath: $0) }) else {
            return nil
        }
        let attrs = try? fm.attributesOfItem(atPath: configPath)
        let mtime = attrs?[.modificationDate] as? Date
        let size = (attrs?[.size] as? NSNumber)?.uint64Value

        cacheLock.lock()
        if let cached = kubeCache,
           cached.path == configPath,
           cached.mtime == mtime,
           cached.size == size {
            let value = cached.context
            cacheLock.unlock()
            return value
        }
        cacheLock.unlock()

        guard let content = try? String(contentsOfFile: configPath, encoding: .utf8) else {
            return nil
        }
        let postAttrs = try? fm.attributesOfItem(atPath: configPath)
        let postMtime = postAttrs?[.modificationDate] as? Date
        let postSize = (postAttrs?[.size] as? NSNumber)?.uint64Value
        let parsed = parseKubeCurrentContext(from: content)
        if let mtime, let size, postMtime == mtime, postSize == size {
            cacheLock.lock()
            kubeCache = KubeCacheEntry(path: configPath, mtime: mtime, size: size, context: parsed)
            cacheLock.unlock()
        }
        return parsed
    }

    public static func parseKubeCurrentContext(from yaml: String) -> String? {
        for rawLine in yaml.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            guard trimmed.hasPrefix("current-context:") else { continue }
            var value = String(trimmed.dropFirst("current-context:".count)).trimmingCharacters(in: .whitespaces)
            if let quote = value.first, quote == "\"" || quote == "'" {
                if let end = value.dropFirst().firstIndex(of: quote) {
                    value = String(value[value.index(after: value.startIndex)..<end])
                } else {
                    value = String(value.dropFirst())
                }
            } else if let hash = value.firstIndex(of: "#") {
                value = String(value[..<hash]).trimmingCharacters(in: .whitespaces)
            }
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }
}
