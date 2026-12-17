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
                 deniedExternal["ok"] as? Bool == false)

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
                 closedRead["ok"] as? Bool == false)
    let noOpenSend = controller.handleControl([
        "cmd": "inspector-send",
        "token": token1,
        "text": "echo nope\n",
        "open": false
    ])
    report.check("inspector-send with open=false fails when closed",
                 noOpenSend["ok"] as? Bool == false && ws1.inspectorTerminal == nil)

    // @scenario: 從中央終端機送出指令時自動開啟 Inspector 終端機、不搶焦點並可讀取輸出
    // 3. inspector-send auto-launches and reveals Inspector without stealing focus from central pane.
    let sendResp = controller.handleControl([
        "cmd": "inspector-send",
        "token": token1,
        "text": "echo inspector-cli-hello\n"
    ])
    let sentAndRevealed = await waitFor(4) {
        guard let right = ws1.inspectorTerminal else { return false }
        return sendResp["ok"] as? Bool == true
            && controller.model.inspectorVisible
            && controller.model.inspectorTab == .terminal
            && !controller.root.rightInspectorHost.isHidden
            && controller.visibleInspectorTerminal === right
            && right.foregroundPID > 0
    }
    report.check("inspector-send auto-opens and reveals Inspector terminal", sentAndRevealed)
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

    let viewportResp = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "viewport"])
    let allResp = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "all"])
    report.check("inspector-read supports viewport and all modes",
                 viewportResp["ok"] as? Bool == true
                 && (viewportResp["text"] as? String ?? "").contains("inspector-cli-hello")
                 && allResp["ok"] as? Bool == true
                 && (allResp["text"] as? String ?? "").contains("inspector-cli-hello"))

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
    _ = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "echo after-ctrl-c\n"])
    let resumedOutput = await waitFor(4) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token1, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("after-ctrl-c")
    }
    report.check("inspector-send with Ctrl-C interrupts running foreground job and returns to prompt",
                 sleepStopped && resumedOutput,
                 sleepStopped && resumedOutput ? "" : "sleepStopped=\(sleepStopped) resumedOutput=\(resumedOutput)")

    // @scenario: 密碼輸入期間拒絕讀取與送出到 Inspector 終端機
    // 5. Secure password input blocks both read and send.
    controller.setAutomaticSecureInput(true, for: right1)
    let secStatus = controller.handleControl(["cmd": "inspector-status", "token": token1])
    let secRead = controller.handleControl(["cmd": "inspector-read", "token": token1])
    let secSend = controller.handleControl(["cmd": "inspector-send", "token": token1, "text": "echo secret\n"])
    report.check("password input blocks inspector-read and inspector-send",
                 secStatus["passwordInput"] as? Bool == true
                 && secRead["ok"] as? Bool == false
                 && secSend["ok"] as? Bool == false)
    controller.setAutomaticSecureInput(false, for: right1)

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
    let ws1BgRead = controller.handleControl(["cmd": "inspector-read", "token": token1])
    report.check("workspace 2 cannot read workspace 1's Inspector terminal",
                 ws2Status["ok"] as? Bool == true && ws2Status["open"] as? Bool == false
                 && ws2Read["ok"] as? Bool == false
                 && crossWorkspace["ok"] as? Bool == false)
    report.check("workspace 1 can still read its own Inspector terminal while in background",
                 ws1BgRead["ok"] as? Bool == true
                 && (ws1BgRead["text"] as? String ?? "").contains("inspector-cli-hello"))

    return finish(report, controller)
}
