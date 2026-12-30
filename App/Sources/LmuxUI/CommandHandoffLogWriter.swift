import Darwin
import Foundation
import LmuxTranscript
import os

private let handoffParseLog = Logger(subsystem: "dev.lmux.app", category: "command-handoff")

/// Structured JSONL entry written for each Claude Code turn reply parsed for command handoffs.
public struct CommandHandoffLogRecord: Codable, Equatable, Sendable {
    public let timestamp: String
    public let paneID: String
    public let sessionID: String
    public let turnUUID: String
    public let turnIndex: Int
    public let replyVersion: String
    public let replyLength: Int
    public let extractedCount: Int
    public let events: [CommandHandoffTraceEvent]

    public init(
        timestamp: String,
        paneID: String,
        sessionID: String,
        turnUUID: String,
        turnIndex: Int,
        replyVersion: String,
        replyLength: Int,
        extractedCount: Int,
        events: [CommandHandoffTraceEvent]
    ) {
        self.timestamp = timestamp
        self.paneID = paneID
        self.sessionID = sessionID
        self.turnUUID = turnUUID
        self.turnIndex = turnIndex
        self.replyVersion = replyVersion
        self.replyLength = replyLength
        self.extractedCount = extractedCount
        self.events = events
    }
}

/// Appends structured JSONL command-handoff parse logs on a serial background queue with
/// size-bounded `.1` rotation, restrictive POSIX permissions (`0700` dir / `0600` file),
/// and silent degradation on I/O failure.
public final class CommandHandoffLogWriter: Sendable {
    public static let defaultMaxBytes: UInt64 = 1_048_576

    public let fileURL: URL
    public let maxBytes: UInt64
    private let queue = DispatchQueue(label: "dev.lmux.command-handoff-log", qos: .utility)

    public init(fileURL: URL, maxBytes: UInt64 = CommandHandoffLogWriter.defaultMaxBytes) {
        self.fileURL = fileURL
        self.maxBytes = maxBytes
    }

    public func write(_ record: CommandHandoffLogRecord) {
        let acceptedCount = record.events.filter { $0.outcome == .accepted }.count
        let skippedCount = record.events.filter { $0.outcome == .skipped }.count
        let dedupCount = record.events.filter { $0.outcome == .deduplicated }.count
        handoffParseLog.info(
            "turn=\(record.turnIndex) extracted=\(record.extractedCount) accepted=\(acceptedCount) skipped=\(skippedCount) dedup=\(dedupCount) replyLen=\(record.replyLength)"
        )

        let url = fileURL
        let limit = maxBytes
        queue.async {
            Self.appendRecord(record, to: url, maxBytes: limit)
        }
    }

    /// Waits for all previously enqueued log writes to finish (intended for deterministic tests).
    public func flush() {
        queue.sync {}
    }

    private static func appendRecord(_ record: CommandHandoffLogRecord, to url: URL, maxBytes: UInt64) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard var data = try? encoder.encode(record) else { return }
        data.append(0x0A) // newline

        let fm = FileManager.default
        let dirURL = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dirURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = chmod(dirURL.path, 0o700)
        } catch {
            return
        }

        // Atomically rotate regular non-empty active log to `.1` when appending would exceed `maxBytes`.
        var st = stat()
        if lstat(url.path, &st) == 0,
           (st.st_mode & S_IFMT) == S_IFREG,
           st.st_size > 0 {
            let currentSize = UInt64(st.st_size)
            let incomingSize = UInt64(data.count)
            if currentSize > maxBytes || incomingSize > maxBytes - currentSize {
                let backupPath = url.path + ".1"
                if Darwin.rename(url.path, backupPath) == 0 {
                    _ = chmod(backupPath, 0o600)
                }
            }
        }

        let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = fchmod(fd, 0o600)

        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var remaining = rawBuffer.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    break
                } else if written == 0 {
                    break
                }
                offset += written
                remaining -= written
            }
        }
    }
}
