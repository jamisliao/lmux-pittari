// @feature: inspector-terminal-cli.feature

import AppKit
import LmuxTerminal
@testable import LmuxUI

@MainActor
func runInspectorTerminalCLIControl() async -> Int32 {
    let report = Report()
    report.section = "inspector-terminal/cli-control"
    let controller = makeController()
    let window = controller.window!

    guard let ws1 = controller.model.selected,
          let pane1 = ws1.focusedPane,
          let central1 = pane1.surface,
          let token1 = controller.token(for: pane1) else {
        report.check("initial workspace, central pane, and token exist", false)
        return finish(report, controller)
    }
    let ready1 = await sinks.waitReady(pane1.id)
    report.check("central PTY is ready", ready1)
    controller.ensureFocus()

    // @scenario: 未授權的外部呼叫與未開啟狀態應回傳明確結果
    // 1. Unauthenticated external caller is denied when allowExternalSend is off.
    let prevExternalAtLaunch = controller.allowExternalSendAtLaunch
    controller.allowExternalSendAtLaunch = false
    let deniedExternal = controller.handleControl(["cmd": "inspector-status"])
    controller.allowExternalSendAtLaunch = prevExternalAtLaunch
    report.check("unauthenticated external inspector-status is denied",
                 deniedExternal["ok"] as? Bool == false
                 && (deniedExternal["error"] as? String ?? "").contains("allowExternalSend"))

    // 2. Closed state with valid workspace token.
    if controller.model.inspectorVisible { controller.toggleInspector() }
    controller.root.layoutSubtreeIfNeeded()
    let closedStatus = controller.handleControl(["cmd": "inspector-status", "token": token1])
    report.check("inspector-status reports closed before launch",
                 closedStatus["ok"] as? Bool == true
                 && closedStatus["open"] as? Bool == false
                 && closedStatus["visible"] as? Bool == false
                 && (closedStatus["running"] as? String ?? "") == "")
    let closedRead = controller.handleControl(["cmd": "inspector-read", "token": token1])
    report.check("inspector-read fails when Inspector terminal is not open",
                 closedRead["ok"] as? Bool == false
                 && (closedRead["error"] as? String ?? "").contains("not open"))
    let noOpenSend = controller.handleControl([
        "cmd": "inspector-send",
        "token": token1,
        "text": "echo nope\n",
        "open": false
    ])
    report.check("inspector-send with open=false fails when closed",
                 noOpenSend["ok"] as? Bool == false
                 && (noOpenSend["error"] as? String ?? "").contains("not open")
                 && ws1.inspectorTerminal == nil)
    let missingTextSend = controller.handleControl(["cmd": "inspector-send", "token": token1])
    report.check("inspector-send without text fails",
                 missingTextSend["ok"] as? Bool == false
                 && (missingTextSend["error"] as? String ?? "").contains("needs text"))

    // @scenario: 從中央終端機送出指令時自動開啟 Inspector 終端機、不搶焦點並可讀取輸出
    // 3. inspector-send auto-launches and reveals Inspector without stealing focus from central pane.
    let sendResp = controller.handleControl([
        "cmd": "inspector-send",
        "token": token1,
        "text": "printf 'inspector-cli-%s\\n' hello\n"
    ])
    let sentAndRevealed = await waitFor(4) {
        guard let right = ws1.inspectorTerminal else { return false }
        return sendResp["ok"] as? Bool == true
            && sendResp["visible"] as? Bool == true
            && controller.model.inspectorVisible
            && controller.model.inspectorTab == .terminal
            && !controller.root.rightInspectorHost.isHidden
            && controller.visibleInspectorTerminal === right
            && right.foregroundPID > 0
    }
    report.check("inspector-send auto-opens and reveals Inspector terminal", sentAndRevealed,
                 sentAndRevealed ? "" : "sendRespOk=\(sendResp["ok"] as? Bool == true)")
    report.check("inspector-send does not steal keyboard focus from central pane",
                 window.firstResponder === central1)

    guard let right1 = ws1.inspectorTerminal else {
        return finish(report, controller)
    }

    let sawOutput = await waitFor(4) {
        let r = controller.handleControl([
            "cmd": "inspector-read",
            "token": token1,
            "mode": "lines",
            "lines": 50
        ])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("inspector-cli-hello")
    }
    report.check("inspector-read returns command stdout from Inspector terminal", sawOutput)

    // 3b. viewport vs all scrollback distinction, tailLines truncation, trailing-blank stripping,
    //     and lines lower/upper bound clamping (0 -> 1, Int.max -> maxInspectorReadLines without overflow).
    _ = controller.handleControl([
        "cmd": "inspector-send",
        "token": token1,
        "text": "printf 'SCROLL-%s\\n' SENTINEL; i=1; while [ $i -le 120 ]; do printf 'TAIL-%s\\n' \"$i\"; i=$((i+1)); done\n"
    ])
    let scrollReady = await waitFor(6) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 20])
        return (r["text"] as? String ?? "").contains("TAIL-120")
    }
    let viewportResp = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "viewport"])
    let allResp = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "all"])
    let viewportText = viewportResp["text"] as? String ?? ""
    let allText = allResp["text"] as? String ?? ""
    report.check("inspector-read supports viewport and all modes and distinguishes scrollback",
                 scrollReady
                 && viewportResp["ok"] as? Bool == true
                 && viewportText.contains("TAIL-120")
                 && !viewportText.contains("SCROLL-SENTINEL")
                 && allResp["ok"] as? Bool == true
                 && allText.contains("SCROLL-SENTINEL")
                 && allText.contains("TAIL-120"),
                 scrollReady ? "" : "scrollReady=false")
    let tail3Resp = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 3])
    let tail3Text = tail3Resp["text"] as? String ?? ""
    let tail3Lines = tail3Text.split(separator: "\n", omittingEmptySubsequences: false)
    let tail0Resp = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 0])
    let tail0Text = tail0Resp["text"] as? String ?? ""
    let tail0Lines = tail0Text.split(separator: "\n", omittingEmptySubsequences: false)
    let tailMaxResp = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": Int.max])
    let tailOk = tail3Resp["ok"] as? Bool == true
        && tail3Lines.count == 3
        && !tail3Text.contains("TAIL-1\n")
        && !(tail3Lines.last?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
        && tail0Resp["ok"] as? Bool == true
        && tail0Lines.count == 1
        && !(tail0Lines.first?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
        && tailMaxResp["ok"] as? Bool == true
        && (tailMaxResp["text"] as? String ?? "").contains("TAIL-120")
    report.check("inspector-read truncates tailLines, strips trailing blanks, and clamps lines 0 and Int.max",
                 tailOk, tailOk ? "" : "tail3=\(tail3Lines.count) tail0=\(tail0Lines.count) tailMaxOk=\(tailMaxResp["ok"] as? Bool == true)")

    // 3c. Unit checks for tailUTF8 byte cap, newline alignment, trailing-newline fallback, and UTF-8 boundaries.
    let utf8Zero = LmuxController.tailUTF8("hello", maxBytes: 0)
    let utf8Exact = LmuxController.tailUTF8("hello", maxBytes: 5)
    let utf8Newline = LmuxController.tailUTF8("line1\nline2\nline3", maxBytes: 13)
    let utf8TrailingNL = LmuxController.tailUTF8("abcdefgh\n", maxBytes: 4)
    let utf8MidScalar = LmuxController.tailUTF8("a中b", maxBytes: 3)
    let utf8Ok = utf8Zero == ""
        && utf8Exact == "hello"
        && utf8Newline == "line2\nline3"
        && utf8TrailingNL == "fgh\n"
        && utf8MidScalar == "b"
        && !utf8MidScalar.contains("\u{FFFD}")
    report.check("tailUTF8 enforces maxBytes, aligns on newline/UTF-8 scalar boundaries, and avoids U+FFFD",
                 utf8Ok,
                 utf8Ok ? "" : "zero=\(utf8Zero.utf8.count) exact=\(utf8Exact.utf8.count) nl=\(utf8Newline.utf8.count) trail=\(utf8TrailingNL.utf8.count) mid=\(utf8MidScalar.utf8.count)")

    // @scenario: 透過控制鍵中斷 Inspector 終端機執行中的前景程式
    // 4. Control key (\u{03} Ctrl-C) interrupts a running foreground job.
    _ = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "sleep 30\n"])
    let sleepRunning = await waitFor(4) {
        let s = controller.handleControl(["cmd": "inspector-status", "token": token1])
        return s["ok"] as? Bool == true && (s["running"] as? String) == "sleep"
    }
    report.check("inspector-status detects running foreground job", sleepRunning)

    let ctrlC = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "\u{03}"])
    let sleepStopped = await waitFor(4) {
        let s = controller.handleControl(["cmd": "inspector-status", "token": token1])
        return ctrlC["ok"] as? Bool == true
            && s["ok"] as? Bool == true
            && (s["running"] as? String) != "sleep"
    }
    _ = await waitFor(2) {
        right1.readText(viewportOnly: true).contains("^C")
    }
    await sleepMs(100)
    _ = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "printf 'after-%s\\n' ctrl-c\n"])
    let resumedOutput = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("after-ctrl-c")
    }
    report.check("inspector-send with Ctrl-C interrupts running foreground job and returns to prompt",
                 sleepStopped && resumedOutput,
                 sleepStopped && resumedOutput ? "" : "sleepStopped=\(sleepStopped) resumedOutput=\(resumedOutput)")

    // 4b. Other control keys: Ctrl-D (\u{04}), Ctrl-Z (\u{1A}), and Esc (\u{1B}).
    // Use shell-expanded printf markers so PTY echo cannot satisfy the check before execution.
    _ = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "cat; printf 'eof-%s\\n' ctrl-d\n"])
    let catRunning = await waitFor(4) {
        let s = controller.handleControl(["cmd": "inspector-status", "token": token1])
        return s["ok"] as? Bool == true && (s["running"] as? String) == "cat"
    }
    _ = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "\u{04}"])
    let eofObserved = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 20])
        return (r["text"] as? String ?? "").contains("eof-ctrl-d")
    }
    _ = controller.handleControl([
        "cmd": "inspector-send",
        "token": token1,
        "text": "stty raw -echo; dd bs=1 count=1 2>/dev/null | od -An -tx1; stty sane; printf 'ctrl-byte-%s\\n' done\n"
    ])
    let ddRunning1 = await waitFor(4) {
        let s = controller.handleControl(["cmd": "inspector-status", "token": token1])
        let proc = s["running"] as? String ?? ""
        return s["ok"] as? Bool == true && (proc == "dd" || proc == "od")
    }
    _ = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "\u{1A}"])
    let ctrlZObserved = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 10])
        let text = r["text"] as? String ?? ""
        return text.contains("1a") && text.contains("ctrl-byte-done")
    }
    _ = controller.handleControl([
        "cmd": "inspector-send",
        "token": token1,
        "text": "stty raw -echo; dd bs=1 count=1 2>/dev/null | od -An -tx1; stty sane; printf 'esc-byte-%s\\n' done\n"
    ])
    let ddRunning2 = await waitFor(4) {
        let s = controller.handleControl(["cmd": "inspector-status", "token": token1])
        let proc = s["running"] as? String ?? ""
        return s["ok"] as? Bool == true && (proc == "dd" || proc == "od")
    }
    _ = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "\u{1B}"])
    let escObserved = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 10])
        let text = r["text"] as? String ?? ""
        return text.contains("1b") && text.contains("esc-byte-done")
    }
    let otherControlKeysOk = catRunning && eofObserved && ddRunning1 && ctrlZObserved && ddRunning2 && escObserved
    report.check("inspector-send dispatches Ctrl-D, Ctrl-Z, and Esc control keys",
                 otherControlKeysOk,
                 otherControlKeysOk ? "" : "cat=\(catRunning) eof=\(eofObserved) dd1=\(ddRunning1) ctrlZ=\(ctrlZObserved) dd2=\(ddRunning2) esc=\(escObserved)")

    // 4c. Direct control-socket embedded NUL (\u{00}) does not truncate subsequent text in SurfaceView.sendText.
    let rawNulSend = controller.handleControl([
        "cmd": "inspector-send",
        "token": token1,
        "text": "printf 'nul-raw-%s-after\\n' \"a\u{00}b\"\n"
    ])
    let rawNulObserved = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 10])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("nul-raw-ab-after")
    }
    report.check("direct control-socket inspector-send with embedded NUL does not truncate trailing text",
                 rawNulSend["ok"] as? Bool == true && rawNulObserved,
                 rawNulObserved ? "" : "respOk=\(rawNulSend["ok"] as? Bool == true)")

    // @scenario: 密碼輸入期間拒絕讀取與送出到 Inspector 終端機
    // 5. Secure password input blocks both read and send without revealing a collapsed Inspector.
    controller.setAutomaticSecureInput(true, for: right1)
    if controller.model.inspectorVisible { controller.toggleInspector() }
    controller.root.layoutSubtreeIfNeeded()
    let secStatus = controller.handleControl(["cmd": "inspector-status", "token": token1])
    let secRead = controller.handleControl(["cmd": "inspector-read", "token": token1])
    let secSend = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "echo secret\n"])
    report.check("password input blocks inspector-read and inspector-send without revealing",
                 secStatus["passwordInput"] as? Bool == true
                 && secRead["ok"] as? Bool == false
                 && (secRead["error"] as? String ?? "").contains("secure password input")
                 && secSend["ok"] as? Bool == false
                 && (secSend["error"] as? String ?? "").contains("secure password input")
                 && !controller.model.inspectorVisible)
    controller.setAutomaticSecureInput(false, for: right1)

    // 5b. inspector-open reveals without stealing focus (from collapsed AND from another visible tab),
    //     inputHeld rejects busy send without revealing, and self-caller peer is denied even with allowExternalSend.
    right1.inputHeld = true
    let busySend = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "echo busy\n"])
    right1.inputHeld = false
    report.check("inputHeld blocks inspector-send without revealing collapsed Inspector",
                 busySend["ok"] as? Bool == false
                 && (busySend["error"] as? String ?? "").contains("busy")
                 && !controller.model.inspectorVisible)

    let openResp = controller.handleControl(["cmd": "inspector-open", "token": token1])
    let openedAgain = await waitFor(2) {
        openResp["ok"] as? Bool == true
            && openResp["visible"] as? Bool == true
            && controller.model.inspectorVisible
            && controller.model.inspectorTab == .terminal
            && window.firstResponder === central1
    }
    report.check("inspector-open reveals Inspector terminal without stealing focus", openedAgain)

    controller.showInspectorTab(.documents)
    controller.root.layoutSubtreeIfNeeded()
    controller.ensureFocus()
    let switchTabOpen = controller.handleControl(["cmd": "inspector-open", "token": token1])
    let switchedTabOk = switchTabOpen["ok"] as? Bool == true
        && switchTabOpen["visible"] as? Bool == true
        && controller.model.inspectorVisible
        && controller.model.inspectorTab == .terminal
        && window.firstResponder === central1
    report.check("inspector-open switches from another visible Inspector tab to terminal without stealing focus",
                 switchedTabOk,
                 switchedTabOk ? "" : "respOk=\(switchTabOpen["ok"] as? Bool == true) terminal=\(controller.model.inspectorTab == .terminal)")

    final class InspectorFocusProbe: NSView {
        override var acceptsFirstResponder: Bool { true }
    }
    controller.showInspectorTab(.ask)
    controller.root.layoutSubtreeIfNeeded()
    let focusProbe = InspectorFocusProbe()
    controller.root.rightInspectorHost.addSubview(focusProbe)
    let probeFocused = window.makeFirstResponder(focusProbe)
    let switchFromAsk = controller.handleControl(["cmd": "inspector-open", "token": token1])
    let responderAfterSwitch = window.firstResponder
    focusProbe.removeFromSuperview()
    let wasInsideInspectorOk = probeFocused
        && switchFromAsk["ok"] as? Bool == true
        && controller.model.inspectorTab == .terminal
        && responderAfterSwitch === central1
        && responderAfterSwitch !== focusProbe
    report.check("inspector-open does not restore stale focus inside rightInspectorHost when switching from another tab",
                 wasInsideInspectorOk,
                 wasInsideInspectorOk ? "" : "probeFocused=\(probeFocused) respOk=\(switchFromAsk["ok"] as? Bool == true) terminal=\(controller.model.inspectorTab == .terminal)")
    let selfCaller = controller.handleControl(["cmd": "inspector-status", "_peerpid": Int(right1.foregroundPID)])
    report.check("Inspector terminal self-caller without token is denied",
                 selfCaller["ok"] as? Bool == false
                 && (selfCaller["error"] as? String ?? "").contains("cannot control itself"))

    // 5c. End-to-end lmux CLI binary over control socket (status, send with -- and malformed \x, read).
    if let binDir = paths.binDir {
        let cli = binDir.appendingPathComponent("lmux").path
        let cliEnv = [
            "LMUX_CONTROL_SOCKET": paths.controlSocket,
            "LMUX_PANE_ID": pane1.id,
            "LMUX_PANE_NONCE": token1,
            "LMUX_PANE_TOKEN": ""
        ]
        let cliStatus = await runProcess(cli, ["inspector", "status", "--json"], env: cliEnv)
        let cliStatusPlain = await runProcess(cli, ["inspector", "status"], env: cliEnv)
        let cliOpen = await runProcess(cli, ["inspector", "open"], env: cliEnv)
        let cliSendPrefix = await runProcess(cli, ["inspector", "send", "echo "], env: cliEnv)
        let cliSendFlag = await runProcess(cli, ["inspector", "send", "--", "--workspace", "literal-flag\\n"], env: cliEnv)
        let cliSendMultiPos = await runProcess(cli, ["inspector", "send", "echo", "--background", "pos-flag\\n"], env: cliEnv)
        let cliSendBadHex = await runProcess(cli, ["inspector", "send", "echo \\xzz\\n"], env: cliEnv)
        _ = await waitFor(4) {
            let text = right1.readText(viewportOnly: true)
            return text.contains("--workspace literal-flag") && text.contains("--background pos-flag") && text.contains("xzz")
        }
        let cliRead = await runProcess(cli, ["inspector", "read", "--lines", "30"], env: cliEnv)
        let cliStatusObj = (try? JSONSerialization.jsonObject(with: Data(cliStatus.out.utf8))) as? [String: Any]
        let cliOutputSeen = cliRead.status == 0
            && cliRead.out.contains("--workspace literal-flag")
            && !cliRead.out.contains("echo -- --workspace")
            && cliRead.out.contains("--background pos-flag")
            && cliRead.out.contains("xzz")
        report.check("lmux CLI binary executes inspector status/open/send/read over control socket",
                     cliStatus.status == 0 && cliStatusObj?["open"] as? Bool == true
                     && cliStatusPlain.status == 0 && cliStatusPlain.out.hasPrefix("open (visible, ")
                     && cliOpen.status == 0 && cliOpen.out.contains("inspector open \(ws1.id)")
                     && cliSendPrefix.status == 0 && cliSendFlag.status == 0 && cliSendMultiPos.status == 0 && cliSendBadHex.status == 0 && cliOutputSeen,
                     "status=\(cliStatus.status) plain=\(cliStatusPlain.status) open=\(cliOpen.status) sendFlag=\(cliSendFlag.status) multiPos=\(cliSendMultiPos.status) sendBadHex=\(cliSendBadHex.status)")

        // Verify valid \xHH hex-escape decoding in lmux CLI (sending \x03 interrupts sleep).
        let cliStartSleep = await runProcess(cli, ["inspector", "send", "sleep 30\\n"], env: cliEnv)
        let cliSleepRunning = await waitFor(4) {
            let s = controller.handleControl(["cmd": "inspector-status", "token": token1])
            return s["ok"] as? Bool == true && (s["running"] as? String) == "sleep"
        }
        let cliSendCtrlC = await runProcess(cli, ["inspector", "send", "\\x03"], env: cliEnv)
        let cliSleepStopped = await waitFor(4) {
            let s = controller.handleControl(["cmd": "inspector-status", "token": token1])
            return s["ok"] as? Bool == true && (s["running"] as? String) != "sleep"
        }
        let cliHexOk = cliStartSleep.status == 0 && cliSleepRunning && cliSendCtrlC.status == 0 && cliSleepStopped
        report.check("lmux CLI binary decodes valid \\x03 hex escape to interrupt foreground job",
                     cliHexOk,
                     cliHexOk ? "" : "start=\(cliStartSleep.status) running=\(cliSleepRunning) send=\(cliSendCtrlC.status) stopped=\(cliSleepStopped)")

        // Verify CLI boundary rejections for --lines 0, non-integer --lines, and mutually exclusive read modes.
        let cliBadLines0 = await runProcess(cli, ["inspector", "read", "--lines", "0"], env: cliEnv)
        let cliBadLinesText = await runProcess(cli, ["inspector", "read", "--lines", "abc"], env: cliEnv)
        let cliConflictModes = await runProcess(cli, ["inspector", "read", "--lines", "10", "--viewport"], env: cliEnv)
        let cliSendPlusHex = await runProcess(cli, ["inspector", "send", "echo \\x+3\\n"], env: cliEnv)
        let cliSendFlags = await runProcess(cli, ["inspector", "send", "--background", "--no-open", "--workspace", ws1.id, "echo cli-send-flags\\n"], env: cliEnv)
        let cliSendMissingWs = await runProcess(cli, ["inspector", "send", "--workspace"], env: cliEnv)
        let cliSendUnknownFlag = await runProcess(cli, ["inspector", "send", "--noopen", "echo nope\\n"], env: cliEnv)
        let cliSendNoText = await runProcess(cli, ["inspector", "send"], env: cliEnv)
        let cliSendTruncHex = await runProcess(cli, ["inspector", "send", "printf 'trunc-hex-%s\\n' '\\x0'\\n"], env: cliEnv)
        let cliSendNulHex = await runProcess(cli, ["inspector", "send", "printf 'nul-hex-%s-after\\n' '\\x00'\\n"], env: cliEnv)
        let cliServerErr = await runProcess(cli, ["inspector", "status", "--workspace", "nonexistent-ws"], env: cliEnv)
        let cliOpenBgJson = await runProcess(cli, ["inspector", "open", "--background", "--json"], env: cliEnv)
        let cliOpenBgObj = (try? JSONSerialization.jsonObject(with: Data(cliOpenBgJson.out.utf8))) as? [String: Any]
        let cliReadViewport = await runProcess(cli, ["inspector", "read", "--viewport"], env: cliEnv)
        let cliReadAll = await runProcess(cli, ["inspector", "read", "--all"], env: cliEnv)
        let cliReadJson = await runProcess(cli, ["inspector", "read", "--lines", "5", "--json"], env: cliEnv)
        let cliReadJsonObj = (try? JSONSerialization.jsonObject(with: Data(cliReadJson.out.utf8))) as? [String: Any]
        let cliSendFlagsSeen = await waitFor(4) {
            let text = right1.readText(viewportOnly: true)
            return text.contains("x+3") && text.contains("cli-send-flags") && text.contains("trunc-hex-\\x0") && text.contains("nul-hex-\\x00-after")
        }
        controller.setAutomaticSecureInput(true, for: right1)
        if controller.model.inspectorVisible { controller.toggleInspector() }
        controller.root.layoutSubtreeIfNeeded()
        let cliStatusHiddenSec = await runProcess(cli, ["inspector", "status"], env: cliEnv)
        controller.setAutomaticSecureInput(false, for: right1)
        let cliBoundaryOk = cliBadLines0.status != 0
            && cliBadLines0.err.contains("invalid --lines")
            && cliBadLinesText.status != 0
            && cliBadLinesText.err.contains("invalid --lines")
            && cliConflictModes.status != 0
            && cliConflictModes.err.contains("at most one of --lines, --viewport, or --all")
            && cliSendPlusHex.status == 0
            && cliSendFlags.status == 0
            && cliSendTruncHex.status == 0
            && cliSendNulHex.status == 0
            && cliSendFlagsSeen
            && cliSendMissingWs.status != 0
            && cliSendMissingWs.err.contains("--workspace needs a value")
            && cliSendUnknownFlag.status != 0
            && cliSendUnknownFlag.err.contains("unknown option: --noopen")
            && cliSendNoText.status != 0
            && cliServerErr.status != 0
            && cliServerErr.err.contains("cross-workspace")
            && cliOpenBgJson.status == 0
            && cliOpenBgObj?["open"] as? Bool == true
            && cliReadViewport.status == 0
            && !cliReadViewport.out.contains("SCROLL-SENTINEL")
            && cliReadAll.status == 0
            && cliReadAll.out.contains("SCROLL-SENTINEL")
            && cliReadJson.status == 0
            && cliReadJsonObj?["workspace"] as? String == ws1.id
            && cliStatusHiddenSec.status == 0
            && cliStatusHiddenSec.out.contains("hidden")
            && cliStatusHiddenSec.out.contains("password-input")
        report.check("lmux CLI binary validates flags, propagates server errors, formats status/read/open variants, and keeps non-hex escapes literal",
                     cliBoundaryOk,
                     cliBoundaryOk ? "" : "zero=\(cliBadLines0.status) text=\(cliBadLinesText.status) conflict=\(cliConflictModes.status) seen=\(cliSendFlagsSeen) missingWs=\(cliSendMissingWs.status) unknown=\(cliSendUnknownFlag.status) noText=\(cliSendNoText.status) srvErr=\(cliServerErr.status) openBg=\(cliOpenBgJson.status) vp=\(cliReadViewport.status) all=\(cliReadAll.status) json=\(cliReadJson.status) hiddenSec=\(cliStatusHiddenSec.status)")
    } else {
        report.check("lmux CLI binDir is configured", false, "paths.binDir is nil")
    }

    // @scenario: 不同 workspace 的終端機互相隔離，背景 workspace 仍可讀取自己的輸出
    // 6. Cross-workspace isolation.
    let ws2 = controller.newWorkspace(select: true)
    guard let pane2 = ws2.focusedPane, let token2 = controller.token(for: pane2) else {
        report.check("second workspace and token exist", false)
        return finish(report, controller)
    }
    let ready2 = await sinks.waitReady(pane2.id)
    report.check("second workspace PTY is ready", ready2)

    let ws2Status = controller.handleControl(["cmd": "inspector-status", "token": token2])
    let ws2Read = controller.handleControl(["cmd": "inspector-read", "token": token2])
    let crossWorkspace = controller.handleControl([
        "cmd": "inspector-read",
        "token": token2,
        "workspace": ws1.id
    ])
    let ws1BgRead = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "all"])
    report.check("workspace 2 cannot read workspace 1's Inspector terminal",
                 ws2Status["ok"] as? Bool == true && ws2Status["open"] as? Bool == false
                 && ws2Read["ok"] as? Bool == false
                 && (ws2Read["error"] as? String ?? "").contains("not open")
                 && crossWorkspace["ok"] as? Bool == false
                 && (crossWorkspace["error"] as? String ?? "").contains("cross-workspace"))
    report.check("workspace 1 can still read its own Inspector terminal while in background",
                 ws1BgRead["ok"] as? Bool == true
                 && (ws1BgRead["text"] as? String ?? "").contains("inspector-cli-hello"))

    if let binDir = paths.binDir {
        let cli = binDir.appendingPathComponent("lmux").path
        let cliEnv2 = [
            "LMUX_CONTROL_SOCKET": paths.controlSocket,
            "LMUX_PANE_ID": pane2.id,
            "LMUX_PANE_NONCE": token2,
            "LMUX_PANE_TOKEN": ""
        ]
        let cliClosedStatus = await runProcess(cli, ["inspector", "status"], env: cliEnv2)
        if controller.model.inspectorVisible { controller.toggleInspector() }
        controller.root.layoutSubtreeIfNeeded()
        let cliNoOpenSend = await runProcess(cli, ["inspector", "send", "--no-open", "printf 'noopen-%s\\n' fail\\n"], env: cliEnv2)
        let cliWs2OpenBg = await runProcess(cli, ["inspector", "open", "--background", "--json"], env: cliEnv2)
        let cliWs2OpenBgObj = (try? JSONSerialization.jsonObject(with: Data(cliWs2OpenBg.out.utf8))) as? [String: Any]
        let cliWs2SendBg = await runProcess(cli, ["inspector", "send", "--background", "printf 'cli-ws2-bg-%s\\n' ok\\n"], env: cliEnv2)
        let cliWs2BgOutput = await waitFor(4) {
            let r = controller.handleControl(["cmd": "inspector-read", "token": token2, "mode": "lines", "lines": 20])
            return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("cli-ws2-bg-ok")
        }
        let cliClosedOk = cliClosedStatus.status == 0
            && cliClosedStatus.out.trimmingCharacters(in: .whitespacesAndNewlines) == "closed"
            && cliNoOpenSend.status != 0
            && cliNoOpenSend.err.contains("not open")
            && cliWs2OpenBg.status == 0
            && cliWs2OpenBgObj?["visible"] as? Bool == false
            && cliWs2SendBg.status == 0
            && cliWs2BgOutput
            && !controller.model.inspectorVisible
        report.check("lmux CLI handles closed status, --no-open rejection, and --background open/send without revealing",
                     cliClosedOk,
                     cliClosedOk ? "" : "status=\(cliClosedStatus.status) noOpen=\(cliNoOpenSend.status) openBg=\(cliWs2OpenBg.status) sendBg=\(cliWs2SendBg.status) out=\(cliWs2BgOutput) visible=\(controller.model.inspectorVisible)")
        if let existingWs2 = ws2.inspectorTerminal {
            controller.closeInspectorTerminal(existingWs2, restoringFocus: false)
        }
    }

    // 7. Tokenless in-app pane caller identified via _peerpid: respects allowExternalSend and workspace scoping.
    var pane2PeerPID: Int?
    let pane2ReadyPID = await waitFor(4) {
        let group = pane2.foregroundPID
        guard group > 0, let rep = ClaudeProcess.representative(ofGroup: group) else { return false }
        pane2PeerPID = Int(rep)
        return true
    }
    let pane2PID = pane2PeerPID ?? 0
    let savedAllowExternal = controller.allowExternalSendAtLaunch
    controller.allowExternalSendAtLaunch = false
    let pidDeniedNoExt = controller.handleControl(["cmd": "inspector-read", "_peerpid": pane2PID])
    controller.allowExternalSendAtLaunch = true
    let pidCrossDenied = controller.handleControl([
        "cmd": "inspector-read",
        "_peerpid": pane2PID,
        "workspace": ws1.id
    ])
    let pidOwnAllowed = controller.handleControl(["cmd": "inspector-status", "_peerpid": pane2PID])
    controller.allowExternalSendAtLaunch = savedAllowExternal
    let pidScopingOk = pane2ReadyPID
        && pidDeniedNoExt["ok"] as? Bool == false
        && (pidDeniedNoExt["error"] as? String ?? "").contains("allowExternalSend")
        && pidCrossDenied["ok"] as? Bool == false
        && (pidCrossDenied["error"] as? String ?? "").contains("cross-workspace")
        && pidOwnAllowed["ok"] as? Bool == true
        && pidOwnAllowed["workspace"] as? String == ws2.id
    report.check("tokenless _peerpid pane caller enforces allowExternalSend and workspace isolation",
                 pidScopingOk,
                 pidScopingOk ? "" : "pidReady=\(pane2ReadyPID) noExtOk=\(pidDeniedNoExt["ok"] as? Bool == true) crossOk=\(pidCrossDenied["ok"] as? Bool == true) ownOk=\(pidOwnAllowed["ok"] as? Bool == true)")

    // 7b. External caller (no token, no _peerpid) with allowExternalSend: default selected, explicit workspace, unknown workspace.
    controller.allowExternalSendAtLaunch = true
    let extDefault = controller.handleControl(["cmd": "inspector-status"])
    let extExplicit = controller.handleControl(["cmd": "inspector-status", "workspace": ws1.id])
    let extUnknown = controller.handleControl(["cmd": "inspector-status", "workspace": "no-such-ws"])
    let badTokenResp = controller.handleControl(["cmd": "inspector-status", "token": "retired-or-invalid-token"])
    controller.allowExternalSendAtLaunch = savedAllowExternal
    let extRoutingOk = extDefault["ok"] as? Bool == true
        && extDefault["workspace"] as? String == ws2.id
        && extExplicit["ok"] as? Bool == true
        && extExplicit["workspace"] as? String == ws1.id
        && extExplicit["open"] as? Bool == true
        && extUnknown["ok"] as? Bool == false
        && (extUnknown["error"] as? String ?? "").contains("no such workspace")
        && badTokenResp["ok"] as? Bool == false
        && (badTokenResp["error"] as? String ?? "").contains("invalid pane token")
    report.check("external caller with allowExternalSend resolves default, explicit, and unknown workspaces and rejects invalid token",
                 extRoutingOk,
                 extRoutingOk ? "" : "defaultOk=\(extDefault["ok"] as? Bool == true) explicitOk=\(extExplicit["ok"] as? Bool == true) unknownOk=\(extUnknown["ok"] as? Bool == true) badTokenOk=\(badTokenResp["ok"] as? Bool == true)")

    // 7c. Manual Secure Keyboard Entry blocks inspector-read and inspector-send before auto-launching.
    controller.secureKeyboardEntry = true
    let manualSecRead = controller.handleControl(["cmd": "inspector-read", "token": token1])
    let manualSecSend = controller.handleControl([
        "cmd": "inspector-send",
        "token": token2,
        "text": "printf 'should-not-%s\\n' launch\n"
    ])
    controller.secureKeyboardEntry = false
    let manualSecOk = manualSecRead["ok"] as? Bool == false
        && (manualSecRead["error"] as? String ?? "").contains("secure password input")
        && manualSecSend["ok"] as? Bool == false
        && (manualSecSend["error"] as? String ?? "").contains("secure password input")
        && ws2.inspectorTerminal == nil
    report.check("manual secureKeyboardEntry blocks inspector-read and inspector-send without auto-launching Inspector",
                 manualSecOk,
                 manualSecOk ? "" : "readOk=\(manualSecRead["ok"] as? Bool == true) sendOk=\(manualSecSend["ok"] as? Bool == true) open=\(ws2.inspectorTerminal != nil)")

    // 8. Cold-launch inspector-send and inspector-open with background=true do not reveal a collapsed drawer.
    if controller.model.inspectorVisible { controller.toggleInspector() }
    controller.root.layoutSubtreeIfNeeded()
    let coldBgSendResp = controller.handleControl([
        "cmd": "inspector-send",
        "token": token2,
        "text": "printf 'cold-bg-send-%s\\n' ok\n",
        "background": true
    ])
    let coldBgSendOutput = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token2, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("cold-bg-send-ok")
    }
    let coldBgSendOk = coldBgSendResp["ok"] as? Bool == true
        && coldBgSendResp["open"] as? Bool == true
        && coldBgSendResp["visible"] as? Bool == false
        && !controller.model.inspectorVisible
        && coldBgSendOutput
    report.check("cold-launch inspector-send with background=true launches and delivers input without revealing",
                 coldBgSendOk,
                 coldBgSendOk ? "" : "respOk=\(coldBgSendResp["ok"] as? Bool == true) visible=\(controller.model.inspectorVisible) output=\(coldBgSendOutput)")

    if let existingWs2 = ws2.inspectorTerminal {
        controller.closeInspectorTerminal(existingWs2, restoringFocus: false)
    }
    let bgOpenResp = controller.handleControl([
        "cmd": "inspector-open",
        "token": token2,
        "background": true
    ])
    let bgOpenOk = bgOpenResp["ok"] as? Bool == true
        && bgOpenResp["open"] as? Bool == true
        && bgOpenResp["visible"] as? Bool == false
        && !controller.model.inspectorVisible
        && ws2.inspectorTerminal != nil
    report.check("inspector-open with background=true launches without revealing collapsed Inspector",
                 bgOpenOk,
                 bgOpenOk ? "" : "bgOpenRespOk=\(bgOpenResp["ok"] as? Bool == true) inspectorVisible=\(controller.model.inspectorVisible)")

    let bgSendResp = controller.handleControl([
        "cmd": "inspector-send",
        "token": token2,
        "text": "printf 'bg-send-%s\\n' ok\n",
        "background": true
    ])
    let bgSendOutput = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token2, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("bg-send-ok")
    }
    let bgSendOk = bgSendResp["ok"] as? Bool == true
        && bgSendResp["visible"] as? Bool == false
        && !controller.model.inspectorVisible
        && bgSendOutput
    report.check("inspector-send with background=true delivers input without revealing collapsed Inspector",
                 bgSendOk,
                 bgSendOk ? "" : "bgSendRespOk=\(bgSendResp["ok"] as? Bool == true) inspectorVisible=\(controller.model.inspectorVisible) output=\(bgSendOutput)")

    // 8b. Background workspace (ws1) default inspector-send while ws2 is selected and collapsed does not reveal ws2's drawer.
    let bgWsSendResp = controller.handleControl([
        "cmd": "inspector-send",
        "token": token1,
        "text": "printf 'bg-ws1-%s\\n' send\n"
    ])
    let bgWsOutput = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("bg-ws1-send")
    }
    let bgWsSendOk = bgWsSendResp["ok"] as? Bool == true
        && bgWsSendResp["visible"] as? Bool == false
        && !controller.model.inspectorVisible
        && bgWsOutput
    report.check("background workspace inspector-send delivers output without revealing selected workspace Inspector",
                 bgWsSendOk,
                 bgWsSendOk ? "" : "respOk=\(bgWsSendResp["ok"] as? Bool == true) inspectorVisible=\(controller.model.inspectorVisible) output=\(bgWsOutput)")

    // 8c. Non-background inspector-send against an already-open but collapsed Inspector reveals it without stealing focus.
    controller.ensureFocus()
    let revealOpenSendResp = controller.handleControl([
        "cmd": "inspector-send",
        "token": token2,
        "text": "printf 'reveal-existing-%s\\n' send\n"
    ])
    let revealOpenOutput = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token2, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("reveal-existing-send")
    }
    let revealOpenSendOk = revealOpenSendResp["ok"] as? Bool == true
        && revealOpenSendResp["visible"] as? Bool == true
        && controller.model.inspectorVisible
        && controller.model.inspectorTab == .terminal
        && window.firstResponder === pane2.surface
        && revealOpenOutput
    report.check("inspector-send against an already-open collapsed Inspector reveals it without stealing focus",
                 revealOpenSendOk,
                 revealOpenSendOk ? "" : "respOk=\(revealOpenSendResp["ok"] as? Bool == true) visible=\(controller.model.inspectorVisible) terminal=\(controller.model.inspectorTab == .terminal) output=\(revealOpenOutput)")

    // 8d. Cold-launching inspector-open when drawer is already visible on .terminal (!needsReveal && launchedNew).
    if let existingWs2 = ws2.inspectorTerminal {
        controller.closeInspectorTerminal(existingWs2, restoringFocus: false)
    }
    controller.showInspectorTab(.terminal)
    controller.root.layoutSubtreeIfNeeded()
    controller.ensureFocus()
    let coldVisibleOpenResp = controller.handleControl(["cmd": "inspector-open", "token": token2])
    let coldVisibleOpenOk = coldVisibleOpenResp["ok"] as? Bool == true
        && coldVisibleOpenResp["visible"] as? Bool == true
        && controller.model.inspectorVisible
        && controller.model.inspectorTab == .terminal
        && window.firstResponder === pane2.surface
        && ws2.inspectorTerminal != nil
    report.check("inspector-open cold-launches and reports visible=true when drawer is already open on terminal tab",
                 coldVisibleOpenOk,
                 coldVisibleOpenOk ? "" : "respOk=\(coldVisibleOpenResp["ok"] as? Bool == true) visible=\(controller.model.inspectorVisible) terminal=\(controller.model.inspectorTab == .terminal)")

    // 8e. Existing unattached Inspector terminal (background-launched while drawer is already visible on .terminal)
    //     is attached and reported visible=true on a subsequent non-background inspector-send without stealing focus.
    if let existingWs2 = ws2.inspectorTerminal {
        controller.closeInspectorTerminal(existingWs2, restoringFocus: false)
    }
    controller.showInspectorTab(.terminal)
    controller.root.layoutSubtreeIfNeeded()
    controller.ensureFocus()
    let bgWhileVisible = controller.handleControl([
        "cmd": "inspector-open",
        "token": token2,
        "background": true
    ])
    let wasUnattached = ws2.inspectorTerminal?.window == nil
    let attachSendResp = controller.handleControl([
        "cmd": "inspector-send",
        "token": token2,
        "text": "printf 'attach-%s\\n' ok\n"
    ])
    let attachSendOutput = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token2, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("attach-ok")
    }
    let attachSendOk = bgWhileVisible["ok"] as? Bool == true
        && wasUnattached
        && attachSendResp["ok"] as? Bool == true
        && attachSendResp["visible"] as? Bool == true
        && ws2.inspectorTerminal?.window === window
        && window.firstResponder === pane2.surface
        && attachSendOutput
    report.check("inspector-send attaches an existing unattached Inspector terminal and reports visible=true",
                 attachSendOk,
                 attachSendOk ? "" : "wasUnattached=\(wasUnattached) respOk=\(attachSendResp["ok"] as? Bool == true) attached=\(ws2.inspectorTerminal?.window === window) output=\(attachSendOutput)")

    // @feature: inspector-read-redaction.feature
    // 9. E2E redaction checks via real Inspector PTY + real lmux CLI binary over control.sock.
    if let binDir = paths.binDir {
        let cli = binDir.appendingPathComponent("lmux").path
        let cliEnv = [
            "LMUX_CONTROL_SOCKET": paths.controlSocket,
            "LMUX_PANE_ID": pane1.id,
            "LMUX_PANE_NONCE": token1,
            "LMUX_PANE_TOKEN": ""
        ]
        let savedRedactor = controller.inspectorRedactor
        let fakeHome = "/Users/e2ealice"
        let fakeEnv = LocalEnvironmentSnapshot(homePath: fakeHome, username: "e2ealice", kubeContext: "prod-k8s-ctx")

        final class E2EMockSemanticRedactor: InspectorSemanticRedactor, @unchecked Sendable {
            let isAvailable: Bool
            let spans: [SemanticRedactionSpan]
            init(isAvailable: Bool, spans: [SemanticRedactionSpan] = []) {
                self.isAvailable = isAvailable
                self.spans = spans
            }
            func detectSensitiveSpans(in sanitizedText: String) async throws -> [SemanticRedactionSpan] {
                guard isAvailable else { throw InspectorSemanticRedactionError.unavailable }
                return spans
            }
        }

        controller.inspectorRedactor = InspectorOutputRedactor(
            semanticRedactor: E2EMockSemanticRedactor(isAvailable: true, spans: [
                SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]"),
                SemanticRedactionSpan(exactText: "台北市信義區松仁路100號", placeholder: "[REDACTED_ADDRESS]"),
                SemanticRedactionSpan(exactText: "my-super-secret-pass", placeholder: "[REDACTED_CREDENTIAL]"),
            ]),
            envProvider: { fakeEnv }
        )

        let emitCmd = [
            "printf 'aws=%s\\n' 'AKIAIOSFODNN7EXAMPLE'",
            "printf 'home=%s/repo/App/Sources/LmuxUI/InspectorControl.swift\\n' '\(fakeHome)'",
            "printf 'pii=%s addr=%s pwd=%s\\n' '王大明' '台北市信義區松仁路100號' 'my-super-secret-pass'",
            "printf 'ctx=%s uuid=%s ver=%s err=%s\\n' '0123456789abcdef0123456789abcdef01234567' '550e8400-e29b-41d4-a716-446655440000' 'v2.14.3' 'connection refused'"
        ].joined(separator: "; ") + "\n"
        _ = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": emitCmd])
        let redactionReady = await waitFor(5) {
            let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "raw": true, "mode": "lines", "lines": 20])
            return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("connection refused")
        }

        // @scenario: 預設讀取時自動以雙層脫敏遮蔽固定格式憑證與語意型個資並保留開發脈絡
        let defaultJson = await runProcess(cli, ["inspector", "read", "--lines", "12", "--json"], env: cliEnv)
        let defaultObj = (try? JSONSerialization.jsonObject(with: Data(defaultJson.out.utf8))) as? [String: Any]
        let defaultText = defaultObj?["text"] as? String ?? ""
        let defaultMeta = defaultObj?["redaction"] as? [String: Any]
        let hybridE2EOk = redactionReady
            && defaultJson.status == 0
            && defaultMeta?["mode"] as? String == "hybrid"
            && defaultText.contains("[REDACTED_API_KEY]")
            && defaultText.contains("[REDACTED_HOME]/repo/App/Sources/LmuxUI/InspectorControl.swift")
            && defaultText.contains("[REDACTED_NAME]")
            && defaultText.contains("[REDACTED_ADDRESS]")
            && defaultText.contains("[REDACTED_CREDENTIAL]")
            && !defaultText.contains("AKIAIOSFODNN7EXAMPLE")
            && !defaultText.contains("王大明")
            && !defaultText.contains("台北市信義區松仁路100號")
            && !defaultText.contains("my-super-secret-pass")
            && defaultText.contains("0123456789abcdef0123456789abcdef01234567")
            && defaultText.contains("550e8400-e29b-41d4-a716-446655440000")
            && defaultText.contains("v2.14.3")
            && defaultText.contains("connection refused")
        report.check("e2e default inspector read applies hybrid redaction and preserves developer context",
                     hybridE2EOk,
                     hybridE2EOk ? "" : "ready=\(redactionReady) " + readFailureDetail(defaultJson, defaultMeta))

        // @scenario: 指定 --raw 旗標時回傳未脫敏原文
        let rawJson = await runProcess(cli, ["inspector", "read", "--raw", "--lines", "12", "--json"], env: cliEnv)
        let rawObj = (try? JSONSerialization.jsonObject(with: Data(rawJson.out.utf8))) as? [String: Any]
        let rawText = rawObj?["text"] as? String ?? ""
        let rawMeta = rawObj?["redaction"] as? [String: Any]
        let rawE2EOk = rawJson.status == 0
            && rawMeta?["mode"] as? String == "raw"
            && rawText.contains("AKIAIOSFODNN7EXAMPLE")
            && rawText.contains("王大明")
            && rawText.contains("my-super-secret-pass")
        report.check("e2e inspector read --raw returns unredacted output with mode raw",
                     rawE2EOk,
                     rawE2EOk ? "" : readFailureDetail(rawJson, rawMeta))

        // @feature: inspector-read-redaction.feature
        // @scenario: 預設讀取時自動以雙層脫敏遮蔽固定格式憑證與語意型個資並保留開發脈絡
        // @scenario: 指定 --raw 旗標時回傳未脫敏原文
        let markers = ["PTY_FIXTURE", "CLI_FIXTURE", "RESPONSE_FIXTURE"]
        let detail = readFailureDetail((1, markers[0], markers[1]), ["mode": markers[2]])
        report.check("inspector read failure details omit PTY, CLI and response content",
                     markers.allSatisfy { !detail.contains($0) } && detail.contains("status=1"))

        // Degraded mode via real CLI binary (stderr notice in plain-text, clean stderr in --json).
        controller.inspectorRedactor = InspectorOutputRedactor(
            semanticRedactor: E2EMockSemanticRedactor(isAvailable: false),
            envProvider: { fakeEnv }
        )
        let degPlain = await runProcess(cli, ["inspector", "read", "--lines", "12"], env: cliEnv)
        let degJson = await runProcess(cli, ["inspector", "read", "--lines", "12", "--json"], env: cliEnv)
        let degObj = (try? JSONSerialization.jsonObject(with: Data(degJson.out.utf8))) as? [String: Any]
        let degMeta = degObj?["redaction"] as? [String: Any]
        let degE2EOk = degPlain.status == 0
            && degPlain.out.contains("[REDACTED_API_KEY]")
            && !degPlain.out.contains("AKIAIOSFODNN7EXAMPLE")
            && degPlain.err.contains("regex-only")
            && degPlain.err.contains("unavailable")
            && degJson.status == 0
            && degJson.err.isEmpty
            && degMeta?["mode"] as? String == "regex-only"
            && degMeta?["fallbackReason"] as? String == "unavailable"
        report.check("e2e degraded inspector read notifies stderr in plain-text and stays clean in --json",
                     degE2EOk,
                     degE2EOk ? "" : "plain=\(degPlain.status) notice=\(degPlain.err.contains("regex-only")) json " + readFailureDetail(degJson, degMeta))

        // @scenario: 密碼輸入保護期間不論是否指定 --raw 皆拒絕讀取
        controller.setAutomaticSecureInput(true, for: right1)
        let secCliDefault = await runProcess(cli, ["inspector", "read", "--lines", "5"], env: cliEnv)
        let secCliRaw = await runProcess(cli, ["inspector", "read", "--raw", "--lines", "5"], env: cliEnv)
        let secAsyncDefault = await controller.handleInspectorReadAsync(["token": token1])
        let secAsyncRaw = await controller.handleInspectorReadAsync(["token": token1, "raw": true])
        controller.setAutomaticSecureInput(false, for: right1)
        let secE2EOk = secCliDefault.status != 0
            && secCliDefault.err.contains("secure password input")
            && secCliRaw.status != 0
            && secCliRaw.err.contains("secure password input")
            && secAsyncDefault["ok"] as? Bool == false
            && secAsyncDefault["text"] == nil
            && secAsyncRaw["ok"] as? Bool == false
            && secAsyncRaw["text"] == nil
        report.check("e2e password input mode rejects both default and --raw inspector read",
                     secE2EOk,
                     secE2EOk ? "" : "def=\(secCliDefault.status) raw=\(secCliRaw.status) defaultTextAbsent=\(secAsyncDefault["text"] == nil) rawTextAbsent=\(secAsyncRaw["text"] == nil)")

        // @scenario: 非布林的原文讀取要求不能取得原文
        controller.inspectorRedactor = InspectorOutputRedactor(
            semanticRedactor: E2EMockSemanticRedactor(isAvailable: true, spans: [
                SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]"),
            ]),
            envProvider: { fakeEnv }
        )
        let socketPath = paths.controlSocket
        let socketRawQuery: (String) async -> [String: Any] = { rawFragment in
            let payload = "{\"cmd\":\"inspector-read\",\"token\":\"\(token1)\",\"lines\":12\(rawFragment)}\n"
            return await sendControlSocketRawJSON(path: socketPath, line: payload)
        }
        let boolTrueResp = await socketRawQuery(",\"raw\":true")
        let boolTrueMeta = boolTrueResp["redaction"] as? [String: Any]
        let boolTrueOk = boolTrueResp["ok"] as? Bool == true
            && (boolTrueResp["text"] as? String ?? "").contains("AKIAIOSFODNN7EXAMPLE")
            && boolTrueMeta?["mode"] as? String == "raw"
            && boolTrueMeta?["layer1Hits"] as? Int == 0
            && boolTrueMeta?["layer2Hits"] as? Int == 0

        let nonRawCases = [
            ",\"raw\":false", ",\"raw\":1", ",\"raw\":0", ",\"raw\":\"true\"", ",\"raw\":null", ""
        ]
        var nonRawFailures = 0
        for fragment in nonRawCases {
            let resp = await socketRawQuery(fragment)
            let text = resp["text"] as? String ?? ""
            let meta = resp["redaction"] as? [String: Any]
            let mode = meta?["mode"] as? String
            if resp["ok"] as? Bool != true
                || mode == "raw"
                || mode != "hybrid"
                || text.contains("AKIAIOSFODNN7EXAMPLE")
                || !text.contains("[REDACTED_API_KEY]") {
                nonRawFailures += 1
            }
        }
        let badTokenObj = await sendControlSocketRawJSON(path: socketPath, line: "{\"cmd\":\"inspector-read\",\"token\":\"bad-tok\",\"raw\":true}\n")
        let crossWsObj = await sendControlSocketRawJSON(path: socketPath, line: "{\"cmd\":\"inspector-read\",\"token\":\"\(token1)\",\"workspace\":\"\(ws2.id)\",\"raw\":true}\n")
        let savedSecKeyboard = controller.secureKeyboardEntry
        controller.secureKeyboardEntry = true
        let secKbRawObj = await sendControlSocketRawJSON(path: socketPath, line: "{\"cmd\":\"inspector-read\",\"token\":\"\(token1)\",\"raw\":true}\n")
        let secKbDefObj = await sendControlSocketRawJSON(path: socketPath, line: "{\"cmd\":\"inspector-read\",\"token\":\"\(token1)\"}\n")
        controller.secureKeyboardEntry = savedSecKeyboard
        let authGuardsOk = badTokenObj["ok"] as? Bool == false && badTokenObj["text"] == nil
            && crossWsObj["ok"] as? Bool == false && crossWsObj["text"] == nil
            && secKbRawObj["ok"] as? Bool == false && secKbRawObj["text"] == nil
            && secKbDefObj["ok"] as? Bool == false && secKbDefObj["text"] == nil
        report.check("e2e control socket strictly requires JSON boolean true for raw and rejects unauthorized/secure reads without text",
                     boolTrueOk && nonRawFailures == 0 && authGuardsOk,
                     "boolTrueOk=\(boolTrueOk) nonRawFailures=\(nonRawFailures) authGuardsOk=\(authGuardsOk)")

        // @feature: inspector-read-redaction.feature
        // @scenario: 預設讀取時自動以雙層脫敏遮蔽固定格式憑證與語意型個資並保留開發脈絡
        // @scenario: 指定 --raw 旗標時回傳未脫敏原文
        // @scenario: 讀取範圍從可辨識的私鑰中間開始
        actor ViewportSpy: InspectorSemanticRedactor {
            let isAvailable = true
            private(set) var inputs: [String] = []
            func detectSensitiveSpans(in sanitizedText: String) async throws -> [SemanticRedactionSpan] {
                inputs.append(sanitizedText)
                return []
            }
        }

        // Workspace 1 is detached and does not receive scrollbar updates.
        guard let terminal = ws2.inspectorTerminal, terminal.window === window else {
            report.check("viewport slice requires an attached Inspector", false)
            return finish(report, controller)
        }
        var viewportEnv = cliEnv
        viewportEnv["LMUX_PANE_ID"] = pane2.id
        viewportEnv["LMUX_PANE_NONCE"] = token2
        let upperKey = "AKIAAAAAAAAAAAAAAAAA"
        let lowerKey = "AKIABBBBBBBBBBBBBBBB"
        let priorRedactor = controller.inspectorRedactor
        let oldTotal = terminal.scrollbar?.total ?? 0
        let height = max(3, terminal.viewportRows().rows.count)
        let repeated = String(repeating: "same row\r\n", count: height - 2)
        let wrote = terminal.printOutput("\r\nTOP\r\nkey=\(upperKey)\r\n" + repeated
                                       + repeated + "key=\(lowerKey)\r\nBOTTOM")
        func visibleLines() -> [String] { terminal.viewportRows().rows.map(\.text) }
        let loaded = await waitFor {
            (terminal.scrollbar?.total ?? 0) > oldTotal && terminal.isScrolledToBottom && visibleLines().last == "BOTTOM"
        }
        let bottom = Int(terminal.scrollbar?.offset ?? 0)
        for up in [true, false] {
            let target = up ? bottom - height : bottom
            let action = up ? "scroll_to_row:\(target)" : "scroll_to_bottom"
            let moved = target >= 0 && terminal.performBindingAction(action)
            var previous: [String] = []
            let key = up ? upperKey : lowerKey
            let stable = await waitFor {
                let rows = visibleLines()
                defer { previous = rows }
                return terminal.scrollbar?.offset == UInt64(exactly: target)
                    && rows == previous && rows.contains(up ? "TOP" : "BOTTOM")
                    && rows.contains("key=\(key)") && !rows.contains(up ? "BOTTOM" : "TOP")
                    && !rows.contains("key=\(up ? lowerKey : upperKey)")
            }
            if !stable {
                print("viewport slice height=\(height) target=\(target) actual=\(terminal.scrollbar?.offset ?? 0) top=\(previous.firstIndex(of: "TOP") ?? -1)")
            }
            let expected = previous.joined(separator: "\n")
            let spy = ViewportSpy()
            controller.inspectorRedactor = InspectorOutputRedactor(semanticRedactor: spy, envProvider: { fakeEnv })
            for raw in [true, false] {
                let args = ["inspector", "read", "--viewport"] + (raw ? ["--raw"] : []) + ["--json"]
                let result = await runProcess(cli, args, env: viewportEnv)
                let obj = (try? JSONSerialization.jsonObject(with: Data(result.out.utf8))) as? [String: Any]
                let meta = obj?["redaction"] as? [String: Any]
                let text = raw ? expected : expected.replacingOccurrences(of: key, with: "[REDACTED_API_KEY]")
                let inputs = await spy.inputs
                let inputOK = inputs == (raw ? [] : [expected.replacingOccurrences(of: key, with: "***")])
                let match = obj?["text"] as? String == text
                let ok = wrote && loaded && moved && stable && visibleLines() == previous
                    && result.status == 0 && match && inputOK
                    && meta?["mode"] as? String == (raw ? "raw" : "hybrid")
                    && meta?["layer1Hits"] as? Int == (raw ? 0 : 1)
                    && meta?["layer2Hits"] as? Int == 0
                report.check("e2e viewport slice up=\(up) raw=\(raw)", ok,
                             "loaded=\(loaded) moved=\(moved) stable=\(stable) match=\(match) inputOK=\(inputOK) "
                                + readFailureDetail(result, meta))
            }
        }
        controller.inspectorRedactor = priorRedactor

        // @feature: inspector-read-redaction.feature
        // @scenario: 指定 --raw 旗標時回傳未脫敏原文
        // @scenario: 讀取範圍從可辨識的私鑰中間開始
        // Task 12: Bounded snapshot with requestedRange (lines starting mid-truncated-PEM with NO END, viewport, all, duplicate lines, UTF-8).
        let midPemCmd = [
            "printf 'PRE_CONTEXT_SECRET=%s\\n' 'AKIAIOSFODNN7EXAMPLE'",
            "printf '%s\\n' '-----BEGIN RSA PRIVATE KEY-----'",
            "printf 'MidWindowKeyBodyAAA111\\n'",
            "printf 'MidWindowKeyBodyBBB222==\\n'",
            "printf 'MidWindowKeyBodyCCC333==\\n'",
            "printf 'MidWindowKeyBodyDDD444==\\n'",
            "printf 'TAIL_MARKER_漢\\n'",
            "printf 'DUPLICATE_ROW\\n'",
            "printf 'DUPLICATE_ROW\\n'"
        ].joined(separator: "; ") + "\n"
        _ = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": midPemCmd])
        let midPemReady = await waitFor(5) {
            let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "raw": true, "mode": "lines", "lines": 20])
            return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("DUPLICATE_ROW")
        }
        // lines: 5 captures only DDD444 (no BEGIN, no END!), TAIL_MARKER_漢, 2x DUPLICATE_ROW, and prompt.
        let midLinesDefault = await controller.handleInspectorReadAsync(["token": token1, "mode": "lines", "lines": 5])
        let midLinesRaw = await controller.handleInspectorReadAsync(["token": token1, "mode": "lines", "lines": 5, "raw": true])
        let midAllRaw = await controller.handleInspectorReadAsync(["token": token1, "mode": "all", "raw": true])
        let midViewportDefault = await controller.handleInspectorReadAsync(["token": token1, "mode": "viewport"])
        let midViewportRaw = await controller.handleInspectorReadAsync(["token": token1, "mode": "viewport", "raw": true])
        let midDefText = midLinesDefault["text"] as? String ?? ""
        let midRawText = midLinesRaw["text"] as? String ?? ""
        let multiByteCut = LmuxController.tailUTF8("abc漢漢漢", maxBytes: 7)
        let midViewportDefText = midViewportDefault["text"] as? String ?? ""
        let midViewportRawText = midViewportRaw["text"] as? String ?? ""
        let snapshotWindowOk = midPemReady
            && midLinesDefault["ok"] as? Bool == true
            && (midLinesDefault["redaction"] as? [String: Any])?["layer1Hits"] as? Int == 1
            && !midDefText.contains("PRE_CONTEXT_SECRET")
            && !midDefText.contains("MidWindowKeyBodyDDD444")
            && midDefText.contains("[REDACTED_PRIVATE_KEY]")
            && midDefText.contains("TAIL_MARKER_漢")
            && midDefText.contains("DUPLICATE_ROW")
            && !midRawText.contains("PRE_CONTEXT_SECRET")
            && midRawText.contains("MidWindowKeyBodyDDD444")
            && midRawText.contains("TAIL_MARKER_漢")
            && (midAllRaw["text"] as? String ?? "").contains("PRE_CONTEXT_SECRET")
            && midViewportDefault["ok"] as? Bool == true
            && !midViewportDefText.contains("AKIAIOSFODNN7EXAMPLE")
            && midViewportDefText.contains("[REDACTED_API_KEY]")
            && midViewportDefText.contains("[REDACTED_PRIVATE_KEY]")
            && midViewportDefText.contains("TAIL_MARKER_漢")
            && midViewportRaw["ok"] as? Bool == true
            && midViewportRawText.contains("AKIAIOSFODNN7EXAMPLE")
            && midViewportRawText.contains("TAIL_MARKER_漢")
            && !multiByteCut.contains("\u{FFFD}")
            && multiByteCut.utf8.count <= 7
        report.check("e2e Task 12 bounded snapshot passes pre-context to Layer 1 for lines without leaking it, handles viewport/all/UTF-8",
                     snapshotWindowOk,
                     snapshotWindowOk ? "" : "ready=\(midPemReady) masked=\(midDefText.contains("[REDACTED_PRIVATE_KEY]")) rawBytes=\(midRawText.utf8.count) allOk=\(midAllRaw["ok"] as? Bool == true) viewportMasked=\(midViewportDefText.contains("[REDACTED_PRIVATE_KEY]")) cutBytes=\(multiByteCut.utf8.count)")

        // Task 21: Control socket rejects incomplete Layer 1 results (no text, non-zero CLI exit),
        // while authorized --raw still returns the requested slice and secure password mode rejects both.
        controller.inspectorRedactor = InspectorOutputRedactor(
            semanticRedactor: E2EMockSemanticRedactor(isAvailable: true, spans: []),
            envProvider: { fakeEnv },
            budgets: InspectorRedactionBudgets(maxLayer1Intervals: 0, maxLayer1OutputBytes: 4096)
        )
        let l1FailPlain = await runProcess(cli, ["inspector", "read", "--lines", "12"], env: cliEnv)
        let l1FailJson = await runProcess(cli, ["inspector", "read", "--lines", "12", "--json"], env: cliEnv)
        let l1FailSync = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 12])
        let l1FailAsync = await controller.handleInspectorReadAsync(["token": token1, "mode": "lines", "lines": 12])
        let l1FailRawCli = await runProcess(cli, ["inspector", "read", "--raw", "--lines", "12", "--json"], env: cliEnv)
        let l1FailRawObj = (try? JSONSerialization.jsonObject(with: Data(l1FailRawCli.out.utf8))) as? [String: Any]
        let l1FailRawMeta = l1FailRawObj?["redaction"] as? [String: Any]
        controller.setAutomaticSecureInput(true, for: right1)
        let l1FailSecRaw = await controller.handleInspectorReadAsync(["token": token1, "raw": true])
        controller.setAutomaticSecureInput(false, for: right1)
        let l1FailOk = l1FailPlain.status != 0
            && l1FailPlain.out.isEmpty
            && !l1FailPlain.err.contains("degraded")
            && !l1FailPlain.err.contains("MidWindowKeyBodyDDD444")
            && l1FailPlain.err.contains("Layer 1 budget exceeded")
            && l1FailJson.status != 0
            && !l1FailJson.out.contains("MidWindowKeyBodyDDD444")
            && l1FailSync["ok"] as? Bool == false
            && l1FailSync["text"] == nil
            && l1FailAsync["ok"] as? Bool == false
            && l1FailAsync["text"] == nil
            && l1FailRawCli.status == 0
            && (l1FailRawObj?["text"] as? String ?? "").contains("TAIL_MARKER_漢")
            && l1FailRawMeta?["mode"] as? String == "raw"
            && l1FailRawMeta?["layer1Hits"] as? Int == 0
            && l1FailRawMeta?["layer2Hits"] as? Int == 0
            && l1FailSecRaw["ok"] as? Bool == false
            && l1FailSecRaw["text"] == nil
        report.check("e2e Task 21 control endpoint fails closed on Layer 1 budget overflow while authorized raw and secure guards hold",
                     l1FailOk,
                     l1FailOk ? "" : "plain \(readFailureDetail(l1FailPlain, nil)) json=\(l1FailJson.status) syncTextAbsent=\(l1FailSync["text"] == nil) asyncTextAbsent=\(l1FailAsync["text"] == nil) raw \(readFailureDetail(l1FailRawCli, l1FailRawMeta)) secureTextAbsent=\(l1FailSecRaw["text"] == nil)")

        // Task 23: CLI transport regression — app shutdown (gone:true) exits non-zero; legacy missing metadata warns on stderr.
        let goneSock = "/tmp/lmux-e2e-gone-\(getpid())-\(UUID().uuidString.prefix(8)).sock"
        let goneServer = ControlServer(path: goneSock) { _ in ["ok": true, "gone": true] }
        try? goneServer.start()
        var goneEnv = cliEnv
        goneEnv["LMUX_CONTROL_SOCKET"] = goneSock
        let goneCli = await runProcess(cli, ["inspector", "read", "--lines", "5"], env: goneEnv)
        goneServer.stop()
        unlink(goneSock)

        let legacySock = "/tmp/lmux-e2e-legacy-\(getpid())-\(UUID().uuidString.prefix(8)).sock"
        let legacyServer = ControlServer(path: legacySock) { _ in ["ok": true, "workspace": "w1", "text": "legacy output"] }
        try? legacyServer.start()
        var legacyEnv = cliEnv
        legacyEnv["LMUX_CONTROL_SOCKET"] = legacySock
        let legacyCli = await runProcess(cli, ["inspector", "read", "--lines", "5"], env: legacyEnv)
        legacyServer.stop()
        unlink(legacySock)

        let task23Ok = goneCli.status != 0
            && goneCli.err.contains("terminated")
            && legacyCli.status == 0
            && legacyCli.out == "legacy output\n"
            && legacyCli.err.contains("redaction metadata missing")
        report.check("e2e Task 23 CLI handles gone=true with non-zero exit and warns on missing legacy metadata",
                     task23Ok,
                     task23Ok ? "" : "gone=\(goneCli.status) terminated=\(goneCli.err.contains("terminated")) legacy=\(legacyCli.status) warned=\(legacyCli.err.contains("redaction metadata missing"))")

        // Task 42: hostFallbackCLI (S18, S01-05, S15)
        // @feature: inspector-read-redaction.feature
        // @scenario: 模型不可用時兩種讀取格式仍遮蔽內部主機
        let hostToken = "Dev-DB.corp.INTERNAL"
        let sharedUUID = "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d"
        let distinctUUID = "f0e1d2c3-b4a5-4678-9abc-def012345678"
        let sharedCopy = "ISO_COPY_42X"
        let hostMarker = "HOST_FALLBACK_DONE_42"
        controller.inspectorRedactor = InspectorOutputRedactor(
            semanticRedactor: UnavailableSemanticRedactor(),
            envProvider: { fakeEnv }
        )
        _ = controller.handleControl([
            "cmd": "inspector-send",
            "token": token1,
            "background": true,
            "text": "printf 'url=https://\(hostToken):8443/health\\nrequest_id=\(sharedUUID) api_token=\(sharedUUID)\\nmsg \(sharedUUID) request_id=\(distinctUUID)\\napi_token=\(sharedCopy)\\n\(hostMarker)\\n'\n"
        ])
        let hostReady = await waitFor(5) {
            let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "raw": true, "mode": "lines", "lines": 20])
            return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains(hostMarker)
        }
        let hostPlain = await runProcess(cli, ["inspector", "read", "--lines", "12"], env: cliEnv)
        let hostJson = await runProcess(cli, ["inspector", "read", "--lines", "12", "--json"], env: cliEnv)
        let hostJsonObj = (try? JSONSerialization.jsonObject(with: Data(hostJson.out.utf8))) as? [String: Any]
        let hostJsonText = hostJsonObj?["text"] as? String ?? ""
        let hostJsonMeta = hostJsonObj?["redaction"] as? [String: Any]
        let hostRawCli = await runProcess(cli, ["inspector", "read", "--raw", "--lines", "12", "--json"], env: cliEnv)
        let hostRawObj = (try? JSONSerialization.jsonObject(with: Data(hostRawCli.out.utf8))) as? [String: Any]
        let hostRawText = hostRawObj?["text"] as? String ?? ""
        let hostNumRaw = await sendControlSocketRawJSON(
            path: paths.controlSocket,
            line: "{\"cmd\":\"inspector-read\",\"token\":\"\(token1)\",\"mode\":\"lines\",\"lines\":12,\"raw\":1}\n"
        )
        let hostNumText = hostNumRaw["text"] as? String ?? ""
        let hostNumMeta = hostNumRaw["redaction"] as? [String: Any]

        // Secure password protection rejects both default and --raw.
        controller.setAutomaticSecureInput(true, for: right1)
        let hostSecDef = await runProcess(cli, ["inspector", "read", "--lines", "12"], env: cliEnv)
        let hostSecRaw = await runProcess(cli, ["inspector", "read", "--raw", "--lines", "12"], env: cliEnv)
        controller.setAutomaticSecureInput(false, for: right1)

        // Different workspace must NOT inherit ws1's credential copy.
        let wsIso = controller.newWorkspace(select: false)
        let wsIsoPane = wsIso.focusedPane ?? pane2
        let wsIsoToken = controller.token(for: wsIsoPane) ?? token2
        let cliEnvWsIso = [
            "LMUX_CONTROL_SOCKET": paths.controlSocket,
            "LMUX_PANE_ID": wsIsoPane.id,
            "LMUX_PANE_NONCE": wsIsoToken,
            "LMUX_PANE_TOKEN": ""
        ]
        _ = controller.handleControl(["cmd": "inspector-open", "token": wsIsoToken, "background": true])
        let ws2Marker = "WS2_ISO_DONE_42"
        _ = controller.handleControl([
            "cmd": "inspector-send",
            "token": wsIsoToken,
            "background": true,
            "text": "printf 'plain=\(sharedCopy) \(ws2Marker)\\n'\n"
        ])
        let ws2Ready = await waitFor(5) {
            let r = controller.handleControl(["cmd": "inspector-read", "token": wsIsoToken, "raw": true, "mode": "lines", "lines": 10])
            let t = r["text"] as? String ?? ""
            return r["ok"] as? Bool == true && t.contains(ws2Marker) && t.contains(sharedCopy)
        }
        let ws2ReadJson = await runProcess(cli, ["inspector", "read", "--lines", "10", "--json"], env: cliEnvWsIso)
        let ws2ReadObj = (try? JSONSerialization.jsonObject(with: Data(ws2ReadJson.out.utf8))) as? [String: Any]
        let ws2ReadText = ws2ReadObj?["text"] as? String ?? ""

        // Layer 1 budget overflow returns fixed error without leaking text.
        controller.inspectorRedactor = InspectorOutputRedactor(
            semanticRedactor: UnavailableSemanticRedactor(),
            envProvider: { fakeEnv },
            budgets: InspectorRedactionBudgets(maxLayer1Intervals: 0, maxLayer1OutputBytes: 4096)
        )
        let hostL1Overflow = await runProcess(cli, ["inspector", "read", "--lines", "12"], env: cliEnv)

        let hostPlainNoHost = !hostPlain.out.lowercased().contains(hostToken.lowercased())
        let hostPlainNoShared = !hostPlain.out.contains(sharedUUID) && !hostPlain.out.contains(sharedCopy)
        let hostPlainHasPort = hostPlain.out.contains(":8443/health")
        let hostPlainHasDistinct = hostPlain.out.contains(distinctUUID)
        let hostPlainHasMask = hostPlain.out.contains("[REDACTED_INTERNAL_HOST]")
        let hostPlainErrOk = !hostPlain.out.contains("semantic redaction degraded") && hostPlain.err.contains("semantic redaction degraded (regex-only: unavailable)")
        let hostJsonNoHost = !hostJsonText.lowercased().contains(hostToken.lowercased())
        let hostJsonNoShared = !hostJsonText.contains(sharedUUID) && !hostJsonText.contains(sharedCopy)
        let hostJsonMetaOk = hostJsonMeta?["mode"] as? String == "regex-only"
            && hostJsonMeta?["fallbackReason"] as? String == "unavailable"
            && hostJsonMeta?["layer2Hits"] as? Int == 0
        let hostRawOk = hostRawCli.status == 0 && hostRawText.contains(hostToken) && hostRawText.contains(sharedUUID)
        let hostNumOk = hostNumRaw["ok"] as? Bool == true
            && !hostNumText.lowercased().contains(hostToken.lowercased())
            && !hostNumText.contains(sharedUUID)
            && hostNumMeta?["mode"] as? String != "raw"
        let ws2HasShared = ws2ReadText.contains(sharedCopy)
        let overflowOk = hostL1Overflow.status != 0
            && hostL1Overflow.out.isEmpty
            && hostL1Overflow.err.contains("Layer 1 budget exceeded")
            && !hostL1Overflow.err.contains(hostToken)
            && !hostL1Overflow.err.contains(sharedUUID)

        let hostFallbackOk = hostReady
            && hostPlain.status == 0
            && hostPlainNoHost && hostPlainNoShared && hostPlainHasPort && hostPlainHasDistinct && hostPlainHasMask && hostPlainErrOk
            && hostJson.status == 0 && hostJson.err.isEmpty
            && hostJsonNoHost && hostJsonNoShared && hostJsonText.contains(":8443/health") && hostJsonText.contains(distinctUUID) && hostJsonMetaOk
            && hostRawOk && hostNumOk
            && hostSecDef.status != 0 && hostSecRaw.status != 0
            && ws2Ready && ws2ReadJson.status == 0 && ws2HasShared
            && overflowOk
        report.check("hostFallbackCLI redacts internal hosts and credential copies in both formats when model unavailable (S18)",
                     hostFallbackOk,
                     hostFallbackOk ? "" : "ready=\(hostReady) pNoH=\(hostPlainNoHost) pNoS=\(hostPlainNoShared) pPort=\(hostPlainHasPort) pDist=\(hostPlainHasDistinct) pMask=\(hostPlainHasMask) pErr=\(hostPlainErrOk) jNoH=\(hostJsonNoHost) jNoS=\(hostJsonNoShared) jMeta=\(hostJsonMetaOk) rawOk=\(hostRawOk) numOk=\(hostNumOk) sec=\(hostSecDef.status)/\(hostSecRaw.status) ws2Ready=\(ws2Ready) ws2Status=\(ws2ReadJson.status) ws2Has=\(ws2HasShared) ovOk=\(overflowOk)")

        // Task 43: sameReplyFormats — replay exact same App response dict for JSON vs plain text CLI requests.
        let replayCases: [(label: String, response: [String: Any], expectedErrSubstr: String)] = [
            ("hybrid-no-lf", [
                "ok": true, "workspace": "w1", "text": "alpha\nbeta",
                "redaction": ["mode": "hybrid", "layer1Hits": 2, "layer2Hits": 1]
            ], ""),
            ("hybrid-with-lf", [
                "ok": true, "workspace": "w1", "text": "alpha\nbeta\n",
                "redaction": ["mode": "hybrid", "layer1Hits": 2, "layer2Hits": 1]
            ], ""),
            ("regex-only-unavail-no-lf", [
                "ok": true, "workspace": "w1", "text": "alpha [REDACTED_INTERNAL_HOST]",
                "redaction": ["mode": "regex-only", "fallbackReason": "unavailable", "layer1Hits": 1, "layer2Hits": 0]
            ], "semantic redaction degraded (regex-only: unavailable)"),
            ("regex-only-timeout-with-lf", [
                "ok": true, "workspace": "w1", "text": "alpha [REDACTED_INTERNAL_HOST]\n",
                "redaction": ["mode": "regex-only", "fallbackReason": "timeout", "layer1Hits": 1, "layer2Hits": 0]
            ], "semantic redaction degraded (regex-only: timeout)"),
            ("regex-only-error-no-lf", [
                "ok": true, "workspace": "w1", "text": "alpha [REDACTED_INTERNAL_HOST]",
                "redaction": ["mode": "regex-only", "fallbackReason": "error", "layer1Hits": 1, "layer2Hits": 0]
            ], "semantic redaction degraded (regex-only: error)"),
        ]
        var sameReplyOk = true
        var sameReplyDetail = ""
        for item in replayCases {
            let replaySock = "/tmp/lmux-e2e-replay-\(getpid())-\(UUID().uuidString.prefix(8)).sock"
            let replayServer = ControlServer(path: replaySock) { _ in item.response }
            do {
                try replayServer.start()
            } catch {
                sameReplyOk = false
                sameReplyDetail += "[\(item.label): bindFailed=true] "
                continue
            }
            var replayEnv = cliEnv
            replayEnv["LMUX_CONTROL_SOCKET"] = replaySock
            let jCli = await runProcess(cli, ["inspector", "read", "--lines", "5", "--json"], env: replayEnv)
            let pCli = await runProcess(cli, ["inspector", "read", "--lines", "5"], env: replayEnv)
            replayServer.stop()
            unlink(replaySock)

            let jObj = (try? JSONSerialization.jsonObject(with: Data(jCli.out.utf8))) as? [String: Any]
            let jText = jObj?["text"] as? String ?? ""
            let jMeta = jObj?["redaction"] as? [String: Any]
            let expectedMeta = item.response["redaction"] as? [String: Any]
            let expectedPlain = jText.hasSuffix("\n") ? jText : (jText + "\n")
            let errOk = item.expectedErrSubstr.isEmpty
                ? pCli.err.isEmpty
                : pCli.err.contains(item.expectedErrSubstr)
            let metaOk = jMeta?["mode"] as? String == expectedMeta?["mode"] as? String
                && jMeta?["fallbackReason"] as? String == expectedMeta?["fallbackReason"] as? String
                && jMeta?["layer1Hits"] as? Int == expectedMeta?["layer1Hits"] as? Int
                && jMeta?["layer2Hits"] as? Int == expectedMeta?["layer2Hits"] as? Int
            let caseOk = jCli.status == 0 && pCli.status == 0
                && jCli.err.isEmpty
                && pCli.out == expectedPlain
                && errOk && metaOk
            if !caseOk {
                sameReplyOk = false
                sameReplyDetail += "[\(item.label): jStatus=\(jCli.status) pStatus=\(pCli.status) match=\(pCli.out == expectedPlain) errOk=\(errOk) metaOk=\(metaOk)] "
            }
        }
        report.check("sameReplyFormats matches plain text stdout and stderr to identical JSON App response across hybrid and fallback",
                     sameReplyOk,
                     sameReplyDetail)

        controller.inspectorRedactor = savedRedactor
    }

    return finish(report, controller)
}

private func readFailureDetail(_ cli: (status: Int32, out: String, err: String), _ metadata: [String: Any]?) -> String {
    "status=\(cli.status) outBytes=\(cli.out.utf8.count) errBytes=\(cli.err.utf8.count) metadataPresent=\(metadata != nil)"
}

private func sendControlSocketRawJSON(path: String, line: String) async -> [String: Any] {
    await Task.detached {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return [:] }
        withUnsafeMutableBytes(of: &addr.sun_path) {
            $0.copyBytes(from: pathBytes)
            $0[pathBytes.count] = 0
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return [:] }
        defer { close(fd) }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { return [:] }
        let payload = Array(line.utf8)
        _ = payload.withUnsafeBytes { buf in
            guard let base = buf.baseAddress else { return 0 }
            return Darwin.write(fd, base, buf.count)
        }
        var buf = [UInt8](repeating: 0, count: 8192)
        var resp = Data()
        while true {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&pfd, 1, 5000) <= 0 { break }
            let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n <= 0 { break }
            resp.append(buf, count: n)
            if resp.last == 0x0A { break }
        }
        return (try? JSONSerialization.jsonObject(with: resp)) as? [String: Any] ?? [:]
    }.value
}
