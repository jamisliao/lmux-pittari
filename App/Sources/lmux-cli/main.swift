// lmux: tiny CLI for a running lmux app (bundled as lmux.app/Contents/Resources/bin/lmux,
// which is on PATH inside lmux panes).
//
//   lmux new-workspace [--cwd DIR] [--cmd CMD] [--background]   (--background: not selected, the view stays)
//   lmux new-tab [--pane ID] [--cwd DIR] [--title TITLE] [--cmd CMD] [--background] [--json]
//       (a tab in that pane; default: this one, else the focused one; opened from a tab, it is that tab's worker tab)
//   lmux read [--pane ID] [--lines N | --viewport | --all] [--json]
//   lmux close (ID | --pane ID) [--force] [--json]
//   lmux send [--pane ID] [--] TEXT ("\n" in TEXT presses Return; default pane: $LMUX_PANE_ID)
//   lmux notify [--title T] TEXT    (attributed to $LMUX_PANE_ID when run inside a pane)
//   lmux list [--json]              workspaces and panes: ids, titles, cwd, agent state
//   lmux wait ID [--until S] [--timeout SECS] [--json]
//                                   block until a pane's (or workspace's) agent gets there, print it
//   lmux inspector status [--json] [--workspace ID]
//                                   inspect this workspace's right Inspector terminal state
//   lmux inspector open [--background] [--json] [--workspace ID]
//                                   launch/reveal this workspace's Inspector terminal without stealing focus
//   lmux inspector read [--raw] [--lines N | --viewport | --all] [--json] [--workspace ID]
//                                   read output redacted locally by default (--raw returns unredacted; capped at trailing 10,000 rows / 1 MiB UTF-8)
//   lmux inspector send [--background] [--no-open] [--workspace ID] [--] TEXT
//                                   type text/keys ("\n", "\x03", ...) into this workspace's Inspector terminal
//                                   (--workspace is only for external callers when allowExternalSend is enabled)
//
// Talks to $LMUX_CONTROL_SOCKET, else the control socket of $LMUX_STATE_DIR (the app's own
// rule, see LmuxPaths.socketDir), else ~/Library/Application Support/lmux/control.sock.

import Foundation

let env = ProcessInfo.processInfo.environment

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: lmux new-workspace [--cwd DIR] [--cmd CMD] [--background]
           lmux new-tab [--pane ID] [--cwd DIR] [--title TITLE] [--cmd CMD] [--background] [--json]
           lmux send [--pane ID] [--] TEXT
           lmux read [--pane ID] [--lines N | --viewport | --all] [--json]
           lmux close (ID | --pane ID) [--force] [--json]
           lmux notify [--title TITLE] TEXT
           lmux list [--json]
           lmux wait PANE|WORKSPACE [--until idle|done|needs-you|any] [--timeout SECS] [--json]
           lmux ask (--spec PATH|- | --wait ID) [--timeout SECS] [--pane ID] [--lenient]
           lmux inspector status [--json] [--workspace ID]
           lmux inspector open [--background] [--json] [--workspace ID]
           lmux inspector read [--raw] [--lines N | --viewport | --all] [--json] [--workspace ID]
           lmux inspector send [--background] [--no-open] [--workspace ID] [--] TEXT
             (inspector read redacts sensitive output by default; --raw returns unredacted output)
             (--workspace is for external callers when allowExternalSend is enabled; read caps at trailing 10,000 rows / 1 MiB)

    """.utf8))
    exit(2)
}

/// `fail`'s exit status (`lmux wait` keeps 1 and 2 for timeout and target gone).
var failStatus: Int32 = 1

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data("lmux: \(msg)\n".utf8))
    exit(failStatus)
}

/// Parses `--name value` options; returns them plus the remaining positional args.
func parse(_ args: ArraySlice<String>, options: Set<String>) -> ([String: String], [String]) {
    var opts: [String: String] = [:], rest: [String] = []
    var i = args.startIndex
    while i < args.endIndex {
        let a = args[i]
        if options.contains(a) {
            guard i + 1 < args.endIndex else { fail("\(a) needs a value") }
            opts[a] = args[i + 1]
            i += 2
        } else {
            rest.append(a)
            i += 1
        }
    }
    return (opts, rest)
}

/// An option's value. An empty one (`--pane "$unset"`) is an error, never "as if it weren't there".
func nonEmpty(_ opts: [String: String], _ name: String) -> String? {
    guard let v = opts[name] else { return nil }
    guard !v.isEmpty else { fail("\(name) needs a value") }
    return v
}

/// `~` expanded, relative to where the CLI runs (the app has its own working directory).
func absolutePath(_ path: String) -> String {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath,
        relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).standardizedFileURL.path
}

/// `\n`, `\r`, `\t`, `\\`, `\xHH` escapes so `lmux send "ls\n"` and `lmux inspector send "\x03"` work from any shell.
func unescape(_ s: String) -> String {
    var out = "", it = s.makeIterator()
    while let c = it.next() {
        guard c == "\\" else { out.append(c); continue }
        switch it.next() {
        case "n": out.append("\n")
        case "r": out.append("\r")
        case "t": out.append("\t")
        case "\\": out.append("\\")
        case "x":
            var peek = it
            if let h1 = peek.next(), let h2 = peek.next(),
               h1.isHexDigit, h2.isHexDigit,
               let byte = UInt8(String([h1, h2]), radix: 16), byte != 0 {
                it = peek
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out.append("\\x")
            }
        case let other?: out.append("\\"); out.append(other)
        case nil: out.append("\\")
        }
    }
    return out
}

func socketPath() -> String {
    if let p = env["LMUX_CONTROL_SOCKET"], !p.isEmpty { return p }
    let home = env["HOME"] ?? NSHomeDirectory()
    let state = env["LMUX_STATE_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/Library/Application Support/lmux"
    let direct = URL(fileURLWithPath: state).appendingPathComponent("control.sock").path
    if direct.utf8.count < 100 { return direct }
    // Same as LmuxPaths.socketDir: a long state dir keeps its sockets in /tmp/lmux-<uid>/<hash>.
    var h: UInt64 = 1469598103934665603
    for b in URL(fileURLWithPath: state).standardizedFileURL.path.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    let base = "/tmp/lmux-\(getuid())", dir = base + "/" + String(h, radix: 36)
    // Like the app: only dirs that are ours (not someone else's, not a symlink) are trusted.
    for d in [base, dir] {
        var st = stat()
        guard lstat(d, &st) == 0 else { break }  // missing: connect fails with "not running"
        guard st.st_uid == getuid(), (st.st_mode & S_IFMT) == S_IFDIR, st.st_mode & 0o077 == 0 else {
            fail("refusing \(d): not a private directory of this user")
        }
    }
    return dir + "/control.sock"
}

/// A connection to the app's control socket with `obj` sent on it.
func connectAndSend(_ obj: [String: Any]) -> Int32 {
    switch tryConnectAndSendResult(obj) {
    case .ok(let fd): return fd
    case .socketPathTooLong(let path): fail("socket path too long: \(path)")
    case .socketFailed: fail("socket failed")
    case .notRunning(let path): fail("lmux is not running (\(path))")
    }
}

private enum ConnectResult {
    case ok(Int32)
    case socketPathTooLong(String)
    case socketFailed
    case notRunning(String)
}

private func tryConnectAndSendResult(_ obj: [String: Any]) -> ConnectResult {
    let path = socketPath()
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return .socketPathTooLong(path) }
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return .socketFailed }
    let rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard rc == 0 else { close(fd); return .notRunning(path) }
    // A connection lmux refused (too many clients) is closed before the request is written: an
    // EPIPE then, never a SIGPIPE that kills the CLI with no message.
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    var line = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    line.append(0x0A)
    var sent = 0
    line.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
        guard let base = buf.baseAddress else { return }
        while sent < line.count {
            let n = write(fd, base + sent, line.count - sent)
            if n > 0 { sent += n; continue }
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN {
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                if poll(&pfd, 1, 2000) <= 0 { break }
                continue
            }
            // Peer closed early (e.g. server refused connection at client cap): let readResponse report EOF / no response.
            break
        }
    }
    return .ok(fd)
}

/// One response line, waiting up to `timeout` seconds for it (nil: as long as it takes).
/// nil when it didn't come in time, an empty dictionary when the app hung up without one (or
/// refused the connection: too many clients) or answered something that isn't JSON.
func readResponse(_ fd: Int32, timeout: Double?) -> [String: Any]? {
    let deadline = timeout.map { Date().addingTimeInterval($0) }
    var resp = Data()
    var buf = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
        // Blocked in poll(2) until the app answers: nothing runs meanwhile, here or in the app.
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ms = deadline.map { Int32(max(0, min(Double(Int32.max), $0.timeIntervalSinceNow * 1000))) } ?? -1
        let ready = poll(&p, 1, ms)
        if ready < 0 {
            if errno == EINTR { continue }
            break
        }
        if ready == 0 { return nil }
        let n = buf.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        if n < 0, errno == EINTR { continue }
        if n <= 0 { break }
        resp.append(buf, count: n)
        if resp.last == 0x0A { break }
    }
    return (try? JSONSerialization.jsonObject(with: resp) as? [String: Any]) ?? [:]
}

func request(_ obj: [String: Any], timeout: Double = 5) -> [String: Any] {
    let fd = connectAndSend(obj)
    defer { close(fd) }
    guard let r = readResponse(fd, timeout: timeout), !r.isEmpty else { fail("no response from lmux") }
    return r
}

/// `lmux wait`: exit 0 once the target got there (its state printed, then the reply of a done
/// turn or what the row says: the question asked, the error), 1 on --timeout, 2 when lmux says
/// the target is gone (or never was; lmux quit), 3 for any other error (no answer at all included).
func wait(_ args: ArraySlice<String>) -> Never {
    failStatus = 3
    let (o, rest) = parse(args, options: ["--until", "--timeout", "--pane"])
    let json = rest.contains("--json")
    let ids = rest.filter { $0 != "--json" } + (o["--pane"].map { [$0] } ?? [])
    guard ids.count == 1, let target = ids.first else { fail("wait needs one pane or workspace id (lmux list shows them)") }
    let until = o["--until"] ?? "settled"
    guard ["idle", "done", "needs-you", "any", "settled"].contains(until) else { fail("--until is idle, done, needs-you or any") }
    var timeout: Double?
    if let t = o["--timeout"] {
        guard let v = Double(t), v >= 0 else { fail("--timeout needs seconds") }
        timeout = max(v, 0.05)  // (time for lmux to answer at all: a state it's already in still counts)
    }
    let fd = connectAndSend(["cmd": "wait", "target": target, "until": until])
    guard let r = readResponse(fd, timeout: timeout) else {
        close(fd)  // (the app sees the hang-up and forgets the wait)
        FileHandle.standardError.write(Data("lmux: timed out waiting for \(target)\n".utf8))
        exit(1)
    }
    close(fd)
    guard !r.isEmpty else { fail("no response from lmux") }
    if r["gone"] as? Bool == true {
        FileHandle.standardError.write(Data("lmux: \(target) is gone\n".utf8))
        exit(2)
    }
    guard r["ok"] as? Bool == true else { fail(r["error"] as? String ?? "failed") }
    if json {
        var out = r
        out["ok"] = nil
        printJSON(out, pretty: true)
    } else {
        // Then the reply of a done turn, else what the row says (the question asked, the error).
        print(clean(r["state"]))
        let reply = r["state"] as? String == "done" ? r["reply"] as? String ?? "" : ""
        let more = reply.isEmpty ? r["detail"] as? String ?? "" : reply
        if !more.isEmpty { print(clean(more, keepNewlines: true)) }
    }
    exit(0)
}

func currentPaneToken() -> String? {
    [env["LMUX_PANE_NONCE"], env["LMUX_PANE_TOKEN"]].compactMap { $0 }.first(where: { !$0.isEmpty })
}

/// `v` with its strings fit to print. JSON escapes C0 but not DEL and C1, which a terminal obeys too.
func printable(_ v: Any) -> Any {
    if let s = v as? String {
        return String(String.UnicodeScalarView(s.unicodeScalars.map { (0x7F...0x9F).contains($0.value) ? "?" : $0 }))
    }
    if let a = v as? [Any] { return a.map(printable) }
    if let d = v as? [String: Any] { return d.mapValues(printable) }
    return v
}

func printJSON(_ obj: Any, pretty: Bool = false) {
    var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
    if pretty { options.insert(.prettyPrinted) }
    let data = (try? JSONSerialization.data(withJSONObject: printable(obj), options: options)) ?? Data("{}".utf8)
    print(String(decoding: data, as: UTF8.self))
}

func tryAcknowledgeAsk(sessionID: String, token: String?) {
    var req: [String: Any] = ["cmd": "ask-ack", "sessionId": sessionID]
    if let token { req["token"] = token }
    guard case .ok(let fd) = tryConnectAndSendResult(req) else { return }
    _ = readResponse(fd, timeout: 0.5)
    close(fd)
}

func readBoundedSpecData(_ path: String, maxBytes: Int = 1 << 20) -> Data {
    if path == "-" {
        var data = Data()
        while true {
            let chunk = FileHandle.standardInput.availableData
            if chunk.isEmpty { break }
            data.append(chunk)
            if data.count > maxBytes { fail("spec input exceeds \(maxBytes) bytes") }
        }
        return data
    }
    let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK)
    guard fd >= 0 else { fail("cannot open spec file: \(path)") }
    defer { Darwin.close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
        fail("spec path is not a regular file: \(path)")
    }
    guard st.st_size <= off_t(maxBytes) else {
        fail("spec file exceeds \(maxBytes) bytes")
    }
    let fh = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
    guard let data = try? fh.read(upToCount: maxBytes + 1), data.count <= maxBytes else {
        fail("spec file exceeds \(maxBytes) bytes")
    }
    return data
}

func ask(_ args: ArraySlice<String>) -> Never {
    failStatus = 2
    let (o, rest) = parse(args, options: ["--spec", "--wait", "--timeout", "--pane"])
    guard rest.allSatisfy({ $0 == "--lenient" }) else { usage() }
    let lenient = rest.contains("--lenient")

    var timeout: Double = 540
    if let rawTimeout = o["--timeout"] {
        guard let v = Double(rawTimeout), v.isFinite, v > 0, v <= 3600 else {
            fail("--timeout must be finite and between 0 and 3600 seconds")
        }
        timeout = v
    }

    let specPath = o["--spec"]
    let waitSID = o["--wait"]
    guard (specPath == nil) != (waitSID == nil) else { usage() }

    failStatus = 1
    let token = currentPaneToken()
    let sessionID: String

    if let specPath {
        guard !specPath.isEmpty else { fail("--spec path cannot be empty") }
        let rawData = readBoundedSpecData(specPath)
        guard let specObj = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any] else {
            fail("spec is not a valid JSON object")
        }
        var createReq: [String: Any] = ["cmd": "ask-create", "spec": specObj]
        if lenient { createReq["lenient"] = true }
        if let pane = o["--pane"], !pane.isEmpty { createReq["pane"] = pane }
        if let token { createReq["token"] = token }

        let created = request(createReq)
        guard created["ok"] as? Bool == true, let sid = created["sessionId"] as? String, !sid.isEmpty else {
            fail(created["error"] as? String ?? "ask-create failed")
        }
        sessionID = sid
    } else if let waitSID, !waitSID.isEmpty {
        sessionID = waitSID
    } else {
        failStatus = 2
        usage()
    }

    var waitReq: [String: Any] = ["cmd": "ask-wait", "sessionId": sessionID, "ack": true]
    if let token { waitReq["token"] = token }

    let fd = connectAndSend(waitReq)
    guard let r = readResponse(fd, timeout: timeout) else {
        close(fd)
        printJSON([
            "status": "pending",
            "sessionId": sessionID,
            "resume": "lmux ask --wait \(sessionID)"
        ])
        exit(0)
    }
    close(fd)
    guard !r.isEmpty else { fail("no response from lmux") }
    if r["gone"] as? Bool == true {
        printJSON([
            "status": "lost",
            "sessionId": sessionID,
            "note": "lmux terminated before the ask session finished"
        ])
        exit(0)
    }
    guard r["ok"] as? Bool == true else { fail(r["error"] as? String ?? "ask-wait failed") }

    let status = r["status"] as? String ?? "unknown"
    if ["submitted", "cancelled", "lost"].contains(status) {
        tryAcknowledgeAsk(sessionID: sessionID, token: token)
    }

    var out: [String: Any] = [
        "status": status,
        "sessionId": sessionID
    ]
    if let answers = r["answers"] { out["answers"] = answers }
    if let note = r["note"] { out["note"] = note }
    printJSON(out)
    exit(0)
}

/// `--lines N`, `--viewport` or `--all` as request fields.
func readMode(_ opts: [String: String], _ flags: [String], _ name: String) -> [String: Any] {
    let viewport = flags.contains("--viewport"), all = flags.contains("--all")
    if [viewport, all, opts["--lines"] != nil].filter({ $0 }).count > 1 {
        fail("\(name) accepts at most one of --lines, --viewport, or --all")
    }
    if viewport { return ["mode": "viewport"] }
    if all { return ["mode": "all"] }
    guard let raw = opts["--lines"] else { return ["mode": "lines"] }
    guard let n = Int(raw), n > 0 else { fail("invalid --lines: \(raw)") }
    return ["mode": "lines", "lines": n]
}

/// Terminal text, ending in exactly the newline it has or one of ours.
func printText(_ value: Any?) {
    let text = clean(value, keepNewlines: true)
    if !text.isEmpty { print(text, terminator: text.hasSuffix("\n") ? "" : "\n") }
}

func inspector(_ args: ArraySlice<String>) -> Never {
    guard let sub = args.first else { usage() }
    let tail = args.dropFirst()
    var req: [String: Any]
    var jsonOutput = false
    switch sub {
    case "status":
        let (o, rest) = parse(tail, options: ["--workspace"])
        guard rest.allSatisfy({ $0 == "--json" }) else { usage() }
        jsonOutput = rest.contains("--json")
        req = ["cmd": "inspector-status"]
        if let ws = o["--workspace"], !ws.isEmpty { req["workspace"] = ws }
    case "open":
        let (o, rest) = parse(tail, options: ["--workspace"])
        guard rest.allSatisfy({ $0 == "--background" || $0 == "--json" }) else { usage() }
        jsonOutput = rest.contains("--json")
        req = ["cmd": "inspector-open", "background": rest.contains("--background")]
        if let ws = o["--workspace"], !ws.isEmpty { req["workspace"] = ws }
    case "read":
        let (o, rest) = parse(tail, options: ["--lines", "--workspace"])
        guard rest.allSatisfy({ $0 == "--viewport" || $0 == "--all" || $0 == "--json" || $0 == "--raw" }) else { usage() }
        jsonOutput = rest.contains("--json")
        req = readMode(o, rest, "inspector read")
        req["cmd"] = "inspector-read"
        if rest.contains("--raw") { req["raw"] = true }
        if let ws = o["--workspace"], !ws.isEmpty { req["workspace"] = ws }
    case "send":
        var background = false
        var open = true
        var workspace: String? = nil
        var textParts: [String] = []
        var parsingFlags = true
        var i = tail.startIndex
        while i < tail.endIndex {
            let arg = tail[i]
            if parsingFlags {
                if arg == "--" {
                    parsingFlags = false
                    i = tail.index(after: i)
                    continue
                }
                if arg == "--background" {
                    background = true
                    i = tail.index(after: i)
                    continue
                }
                if arg == "--no-open" {
                    open = false
                    i = tail.index(after: i)
                    continue
                }
                if arg == "--workspace" {
                    let next = tail.index(after: i)
                    guard next < tail.endIndex else { fail("--workspace needs a value") }
                    workspace = tail[next]
                    i = tail.index(after: next)
                    continue
                }
                if arg.hasPrefix("-") {
                    fail("unknown option: \(arg) (use -- before text starting with -)")
                }
                parsingFlags = false
            }
            textParts.append(arg)
            i = tail.index(after: i)
        }
        guard !textParts.isEmpty else { usage() }
        req = [
            "cmd": "inspector-send",
            "text": unescape(textParts.joined(separator: " ")),
            "background": background,
            "open": open
        ]
        if let ws = workspace, !ws.isEmpty { req["workspace"] = ws }
    default:
        usage()
    }
    if let token = currentPaneToken() { req["token"] = token }
    let requestTimeout: Double = (sub == "read" && (req["raw"] as? Bool) != true) ? 30 : 5
    let r = request(req, timeout: requestTimeout)
    if r["gone"] as? Bool == true { fail("lmux terminated before inspector \(sub) completed") }
    guard r["ok"] as? Bool == true else { fail(r["error"] as? String ?? "inspector \(sub) failed") }
    if jsonOutput {
        var out = r
        out.removeValue(forKey: "ok")
        printJSON(out)
        exit(0)
    }
    switch sub {
    case "status":
        let open = r["open"] as? Bool == true
        if !open {
            print("closed")
        } else {
            let vis = (r["visible"] as? Bool == true) ? "visible" : "hidden"
            let running = clean(r["running"])
            let proc = running.isEmpty ? "idle" : "running: \(running)"
            let sec = (r["passwordInput"] as? Bool == true) ? ", password-input" : ""
            print("open (\(vis), \(proc)\(sec))")
        }
    case "open":
        print("inspector open \(clean(r["workspace"]))")
    case "read":
        let rawRequested = (req["raw"] as? Bool) == true
        if let redaction = r["redaction"] as? [String: Any],
           let mode = redaction["mode"] as? String {
            if mode == "regex-only" {
                let reason = (redaction["fallbackReason"] as? String).flatMap { $0.isEmpty ? nil : clean($0) }
                let detail = reason.map { "regex-only: \($0)" } ?? "regex-only"
                FileHandle.standardError.write(Data("lmux: semantic redaction degraded (\(detail))\n".utf8))
            } else if !rawRequested && mode != "hybrid" {
                FileHandle.standardError.write(Data("lmux: warning: unexpected redaction mode (\(clean(mode)))\n".utf8))
            }
        } else if !rawRequested {
            FileHandle.standardError.write(Data("lmux: warning: redaction metadata missing from inspector read response\n".utf8))
        }
        printText(r["text"])
    case "send":
        break
    default:
        break
    }
    exit(0)
}

// Titles, cwds and replies come from programs in the panes: no control characters reach this terminal.
// Fast check (a pane's cwd can be megabytes): strcspn for C0, DEL and 0xC2 (C1 is 0xC2 0x80-0x9F).
let rejectAll: [CChar] = ((1...0x1F).map { $0 } + [0x7F, 0xC2]).map { CChar(bitPattern: UInt8($0)) } + [0]
let rejectButNewline = rejectAll.filter { $0 != 0x0A }
func clean(_ v: Any?, keepNewlines: Bool = false) -> String {
    let s = v as? String ?? ""
    guard s.withCString({ strcspn($0, keepNewlines ? rejectButNewline : rejectAll) }) != s.utf8.count else { return s }
    return String(String.UnicodeScalarView(s.unicodeScalars.map {
        ($0.value < 0x20 && !(keepNewlines && $0.value == 0x0A)) || (0x7F...0x9F).contains($0.value) ? "?" : $0
    }))
}

let args = CommandLine.arguments.dropFirst()
guard let cmd = args.first else { usage() }
var req: [String: Any]
switch cmd {
case "new-workspace":
    let (o, rest) = parse(args.dropFirst(), options: ["--cwd", "--cmd"])
    guard rest.allSatisfy({ $0 == "--background" }) else { usage() }
    req = ["cmd": "new-workspace"]
    if !rest.isEmpty { req["background"] = true }
    if let cwd = o["--cwd"] {
        req["cwd"] = URL(fileURLWithPath: cwd, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).standardizedFileURL.path
    }
    if let c = o["--cmd"] { req["command"] = c }
case "new-tab":
    let (o, rest) = parse(args.dropFirst(), options: ["--pane", "--cmd", "--cwd", "--title"])
    guard rest.allSatisfy({ $0 == "--background" || $0 == "--json" }) else { usage() }
    req = ["cmd": "new-tab", "background": rest.contains("--background")]
    if let p = nonEmpty(o, "--pane") ?? env["LMUX_PANE_ID"].flatMap({ $0.isEmpty ? nil : $0 }) { req["pane"] = p }
    if let c = o["--cmd"] { req["command"] = c }
    if let d = nonEmpty(o, "--cwd") { req["cwd"] = absolutePath(d) }
    if let t = nonEmpty(o, "--title") { req["title"] = t }
case "send":
    // `--` before the text ends the options: what follows is text, even if it looks like one.
    // After the first word it is text itself (`send npm test -- --watch`).
    let tail = args.dropFirst()
    var stop = tail.startIndex
    while stop < tail.endIndex, tail[stop] == "--pane" { stop += 2 }
    let literal = stop < tail.endIndex && tail[stop] == "--"
    let (o, words) = parse(literal ? tail[..<stop] : tail, options: ["--pane"])
    let text = literal ? Array(tail[(stop + 1)...]) : words
    guard !text.isEmpty else { usage() }
    guard let pane = nonEmpty(o, "--pane") ?? env["LMUX_PANE_ID"].flatMap({ $0.isEmpty ? nil : $0 }) else {
        fail("send needs --pane ID (or run it inside a lmux pane)")
    }
    req = ["cmd": "send", "pane": pane, "text": unescape(text.joined(separator: " "))]
case "read":
    let (o, rest) = parse(args.dropFirst(), options: ["--pane", "--lines"])
    guard rest.allSatisfy({ ["--viewport", "--all", "--json"].contains($0) }) else { usage() }
    req = readMode(o, rest, "read")
    req["cmd"] = "read"
    if let p = nonEmpty(o, "--pane") ?? env["LMUX_PANE_ID"].flatMap({ $0.isEmpty ? nil : $0 }) { req["pane"] = p }
case "close":
    let (o, rest) = parse(args.dropFirst(), options: ["--pane"])
    let flags = rest.filter { $0.hasPrefix("-") }
    if let bad = flags.first(where: { $0 != "--force" && $0 != "--json" }) { fail("unknown option: \(bad)") }
    let ids = rest.filter { !$0.hasPrefix("-") } + (nonEmpty(o, "--pane").map { [$0] } ?? [])
    guard ids.count == 1, let id = ids.first, !id.isEmpty else {
        fail("close needs one pane id (lmux list shows them); it never closes the tab it runs in")
    }
    req = ["cmd": "close", "pane": id, "force": flags.contains("--force")]
case "notify":
    let (o, rest) = parse(args.dropFirst(), options: ["--title"])
    guard !rest.isEmpty else { usage() }
    req = ["cmd": "notify", "text": rest.joined(separator: " ")]
    if let t = o["--title"] { req["title"] = t }
    if let p = env["LMUX_PANE_ID"], !p.isEmpty { req["pane"] = p }
case "list":
    req = ["cmd": "list"]
case "wait":
    wait(args.dropFirst())
case "ask":
    ask(args.dropFirst())
case "inspector":
    inspector(args.dropFirst())
case "-h", "--help", "help":
    usage()
default:
    usage()
}

// Which pane this runs in (absent outside lmux): lmux lets a pane reach only itself and the Worker tabs it opened.
// LMUX_PANE_NONCE (Codex can strip *TOKEN* names from what it runs); LMUX_PANE_TOKEN for one more release.
if let t = [env["LMUX_PANE_NONCE"], env["LMUX_PANE_TOKEN"]].compactMap({ $0 }).first(where: { !$0.isEmpty }) { req["token"] = t }
let r = request(req)
guard r["ok"] as? Bool == true else { fail(clean(r["error"] ?? "failed", keepNewlines: true)) }
if cmd == "list" {
    let wss = r["workspaces"] as? [[String: Any]] ?? []
    if args.contains("--json") {
        printJSON(wss, pretty: true)
    } else {
        for ws in wss {
            print("\((ws["selected"] as? Bool) == true ? "*" : " ") workspace \(clean(ws["id"]))  \(clean(ws["title"]))")
            for p in ws["panes"] as? [[String: Any]] ?? [] {
                // A tab of a pane: "tab 2/3" (* the one shown).
                let tab = (p["tab"] as? Int).map { "tab \($0)/\(p["tabs"] as? Int ?? 0)\((p["tabShown"] as? Bool) == true ? "*" : "")  " } ?? ""
                let agent = clean(p["agent"])
                print("    pane \(clean(p["id"]))  \(tab)\(clean(p["title"]))  [\(clean(p["state"]))]  \(clean(p["cwd"]))"
                      + (agent.isEmpty ? "" : "  (\(agent))"))
            }
        }
    }
}
if cmd == "new-tab", args.contains("--json") {
    var out = r
    out["ok"] = nil
    printJSON(out)
} else if cmd == "new-workspace" || cmd == "new-tab" {
    print("workspace \(clean(r["workspace"])) pane \(clean(r["pane"]))")
}
if cmd == "read" || cmd == "close" {
    var out = r
    out["ok"] = nil
    if args.contains("--json") {
        printJSON(out)
    } else if cmd == "read" {
        printText(r["text"])
    } else {
        let session = clean(r["session"])
        print("closed \(clean(r["pane"]))  \(clean(r["title"]))" + (session.isEmpty ? "" : "  (\(clean(r["agent"])) \(session))"))
    }
}
