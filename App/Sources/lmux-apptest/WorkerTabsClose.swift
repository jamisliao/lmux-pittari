import AppKit
import LmuxHooks
import LmuxTerminal
@testable import LmuxUI

/// 在 p 的前景跑一個假 agent（sleep），再用真的 hook 讓 lmux 認得它。
@MainActor
func startFakeAgent(_ b: WorkerBench, _ p: Pane, session: String) async -> HookClient.Origin {
    p.surface!.sendText("/bin/sleep 600\n")
    _ = await waitFor(10) { b.c.runningProcess(p) == "sleep" }
    let origin = HookClient.Origin(pid: p.foregroundPID, pgid: p.foregroundPID)
    _ = sendHook(pane: p.id, hook("SessionStart", session: session), from: origin)
    _ = await waitFor { p.claudeSessionID == session }
    return origin
}

/// 在 p 的前景跑一個自己用 OSC 7501 回報狀態的程式（app 是 codex 時走 Codex 的路徑），等它回報完成。
@MainActor
func startReportingAgent(_ b: WorkerBench, _ p: Pane, app: String) async {
    let bin = URL(fileURLWithPath: workerDir("bin-" + app)).appendingPathComponent(app)
    let body = """
    #!/bin/sh
    printf '\\033]7501;state=working:app=\(app)\\033\\\\'
    sleep 0.5
    printf '\\033]7501;state=done:app=\(app)\\033\\\\'
    while :; do sleep 1; done

    """
    try? body.write(to: bin, atomically: true, encoding: .utf8)
    chmod(bin.path, 0o755)
    p.surface!.sendText("'\(bin.path)'\n")
    _ = await waitFor(10) { p.display.stateName == "done" }
}

@MainActor
func checkWorkerClose(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    func close(_ from: WorkerBench.From, _ p: String?, force: Bool = false) -> [String: Any] {
        b.ask(from, "close", (p.map { ["pane": $0] } ?? [:]).merging(["force": force]) { $1 })
    }
    func why(_ a: [String: Any]) -> String { a["ok"] as? Bool == true ? "(closed)" : a["error"] as? String ?? "" }
    func isOpen(_ p: Pane) -> Bool { c.pane(id: p.id) != nil }

    // @feature: worker-tab.feature
    // @scenario: 已完成的互動式 Agent Worker tab 與已回到閒置 shell 的 Worker tab 可免強制安全關閉並回傳 session 資訊
    r.section = "worker tabs: close"
    let agent = await b.adopt()
    agent.titleState.setManualTitle("review-auth")
    let origin = await startFakeAgent(b, agent, session: "s-done")
    r.check("剛啟動（閒置但前景程式在跑）：拒絕並提示 --force", why(close(.tab(b.parent), agent.id)).contains("Claude Code is still running in it (--force") && isOpen(agent),
            "\(agent.display) \(why(close(.tab(b.parent), agent.id)))")
    _ = sendHook(pane: agent.id, hook("UserPromptSubmit", session: "s-done", #""prompt":"go""#), from: origin)
    _ = await waitFor { agent.display.stateName == "running" }
    r.check("進行中：拒絕並提示 --force", why(close(.tab(b.parent), agent.id)).contains("its agent is still working (--force") && isOpen(agent),
            why(close(.tab(b.parent), agent.id)))
    _ = sendHook(pane: agent.id, hook("Stop", session: "s-done", #""last_assistant_message":"ok""#), from: origin)
    _ = await waitFor { agent.display.stateName == "done" }
    let editor = openFindBar(b)
    let done = close(.tab(b.parent), agent.id)
    r.check("完成而且前景仍是那個 agent：不用 --force，回傳最終 metadata",
            done["closed"] as? Bool == true && done["pane"] as? String == agent.id && done["workspace"] as? String == b.ws.id
            && done["title"] as? String == "review-auth" && done["agent"] as? String == "claude"
            && done["session"] as? String == "s-done" && done["state"] as? String == "done", "\(done)")
    r.check("…真的關了，畫面與焦點沒動", !isOpen(agent) && isShown(b.parent) && editor != nil && c.window.firstResponder === editor)
    c.searchEnded(b.parent)
    for app in ["codex", "my-agent"] {
        let w = await b.adopt()
        await startReportingAgent(b, w, app: app)
        let answer = close(.tab(b.parent), w.id)
        r.check("\(app) 回報完成而且仍在前景：不用 --force", answer["closed"] as? Bool == true && answer["agent"] as? String == app
                && answer["state"] as? String == "done" && !isOpen(w), "\(w.display) \(answer)")
    }
    let shell = await b.adopt()
    let idle = close(.tab(b.parent), shell.id)
    r.check("閒置 shell：不用 --force，agent 與 session 是空字串",
            idle["closed"] as? Bool == true && idle["agent"] as? String == "" && idle["session"] as? String == "" && !isOpen(shell), "\(idle)")

    // @scenario: close 的軟守衛預設保護前景檢視中、未完成、失敗或執行中前景程式的 Worker tab
    r.section = "worker tabs: close soft guards"
    func guarded(_ name: String, _ reason: String, _ prepare: (Pane) async -> Void) async {
        let w = await b.adopt()
        await prepare(w)
        let refusal = why(close(.tab(b.parent), w.id))
        r.check(name + "：拒絕，說明原因並提示 --force", refusal.contains(reason + " (--force") && isOpen(w), refusal)
        let state = w.display.stateName
        let forced = close(.tab(b.parent), w.id, force: true)
        r.check(name + "：--force 可關，回傳最終狀態", forced["closed"] as? Bool == true && forced["state"] as? String == state && !isOpen(w), "\(forced)")
    }
    await guarded("顯示在分割格前景", "it is the tab on screen in its pane") { c.selectTab($0) }
    await guarded("顯示在前景，但使用者已切到別的 workspace", "it is the tab on screen in its pane") { w in
        c.selectTab(w)
        c.newWorkspace(cwd: "/tmp")
    }
    c.closeWorkspace(c.model.selected!)
    c.select(b.ws)
    c.selectTab(b.parent)
    await guarded("剛進入閒置，前景程式仍在跑", "Claude Code is still running in it") { _ = await startFakeAgent(b, $0, session: "s-idle") }
    await guarded("進行中", "its agent is still working") { w in
        let o = await startFakeAgent(b, w, session: "s-run")
        _ = sendHook(pane: w.id, hook("UserPromptSubmit", session: "s-run", #""prompt":"go""#), from: o)
        _ = await waitFor { w.display.stateName == "running" }
    }
    await guarded("等待回應", "it is waiting for an answer") { w in
        let o = await startFakeAgent(b, w, session: "s-ask")
        _ = sendHook(pane: w.id, hook("UserPromptSubmit", session: "s-ask", #""prompt":"go""#), from: o)
        _ = sendHook(pane: w.id, hook("PermissionRequest", session: "s-ask", #""tool_name":"Edit""#), from: o)
        _ = await waitFor { w.needsInput }
    }
    await guarded("待確認問答", "it is waiting for an answer") { $0.hasPendingAsk = true }
    await guarded("失敗", "its last turn failed, and its output says why") { w in
        let o = await startFakeAgent(b, w, session: "s-fail")
        _ = sendHook(pane: w.id, hook("UserPromptSubmit", session: "s-fail", #""prompt":"go""#), from: o)
        _ = sendHook(pane: w.id, hook("StopFailure", session: "s-fail", #""error":"overloaded""#), from: o)
        _ = await waitFor { w.display.stateName == "failed" }
    }
    await guarded("前景是非 agent 程式", "sleep is still running in it") { w in
        w.surface!.sendText("/bin/sleep 600\n")
        _ = await waitFor(10) { c.runningProcess(w) == "sleep" }
    }
    await guarded("shell 自己在執行，沒有子行程", "a command is still running in it") { w in
        w.surface!.sendText("read answer\n")
        _ = await waitFor(10) { w.surface!.needsConfirmQuit && c.runningProcess(w) == nil }
    }
    await guarded("agent 完成後被 Ctrl-Z，前景換成別的程式", "Claude Code is still running in it") { w in
        let o = await startFakeAgent(b, w, session: "s-stopped")
        _ = sendHook(pane: w.id, hook("UserPromptSubmit", session: "s-stopped", #""prompt":"go""#), from: o)
        _ = sendHook(pane: w.id, hook("Stop", session: "s-stopped"), from: o)
        _ = await waitFor { w.display.stateName == "done" }
        w.surface!.sendText("\u{1A}")
        _ = await waitFor(10) { b.atPrompt(w) }
        w.surface!.sendText("/bin/sleep 601\n")
        _ = await waitFor(10) { w.foregroundPID != o.pgid && c.runningProcess(w) != nil }
        kill(o.pid, SIGKILL)
    }
    for app in ["codex", "my-agent"] {
        await guarded("\(app) 完成後被 Ctrl-Z，前景換成別的程式", "sleep is still running in it") { w in
            await startReportingAgent(b, w, app: app)
            let stopped = w.foregroundPID
            w.surface!.sendText("\u{1A}")
            _ = await waitFor(10) { b.atPrompt(w) }
            w.surface!.sendText("/bin/sleep 601\n")
            _ = await waitFor(10) { w.foregroundPID != stopped && c.runningProcess(w) != nil }
            kill(-stopped, SIGKILL)
        }
    }

    // @scenario: close 的硬不變量即使指定 --force 亦不可繞過
    r.section = "worker tabs: close hard invariants"
    func refused(_ name: String, _ from: WorkerBench.From, _ p: Pane?, _ word: String) {
        for force in [false, true] {
            let text = why(close(from, p?.id, force: force))
            r.check("\(name)\(force ? "（加 --force）" : "")：拒絕，不提 --force", text.contains(word) && !text.contains("--force") && p.map(isOpen) != false, text)
        }
    }
    refused("自己", .tab(b.parent), b.parent, "itself")
    refused("省略目標", .tab(b.parent), nil, "pane id")
    let w = await b.adopt()
    w.pinned = true
    refused("釘選的 tab", .tab(b.parent), w, "pinned")
    w.pinned = false
    w.busy = true
    refused("倒帶準備中", .tab(b.parent), w, "rewinding")
    w.busy = false
    w.surface!.inputHeld = true
    refused("倒帶中", .tab(b.parent), w, "rewinding")
    w.surface!.inputHeld = false
    c.allowExternalSendAtLaunch = true
    let page = URL(fileURLWithPath: workerDir("close")).appendingPathComponent("a.md")
    try? "# hi\n".write(to: page, atomically: true, encoding: .utf8)
    let preview = c.newPreviewTab(page, after: b.parent)!
    c.selectTab(b.parent)
    refused("預覽 tab", .outside, preview, "not a terminal")
    let solo = c.newWorkspace(cwd: "/tmp", select: false)
    refused("workspace 的最後一個 tab", .outside, solo.panes[0], "last tab")
    c.closeWorkspace(solo)

    // @scenario: 無效驗證憑證與無憑證分頁內行程不可取得或行使 Worker tab 歸屬權限
    // @scenario: Worker tab 受單層隔離限制，不可反控父 tab、存取共享 Inspector 或逃逸建立新分頁與 workspace
    r.section = "worker tabs: close access"
    refused("無效 token", .forged, w, "invalid pane token")
    refused("父 tab 內沒有 token 的行程", .stripped(b.parent), w, "token")
    refused("Worker tab 關父 tab", .tab(w), b.parent, "only")
    refused("Worker tab 拿掉 token 關父 tab", .stripped(w), b.parent, "token")
    let sibling = await b.adopt()
    refused("Worker tab 關兄弟", .tab(w), sibling, "only")
    if let inspector = await b.openInspector() {
        refused("Inspector 終端機", .inspector(inspector), w, "token")
        c.closeInspectorTerminal(inspector, restoringFocus: false)
    }
    c.defaults.set(true, forKey: "allowCrossPaneSend")
    refused("allowCrossPaneSend 打開：父 tab 關不是自己開的 tab", .tab(b.parent), preview, "only")
    refused("allowCrossPaneSend 打開：Worker tab 關父 tab", .tab(w), b.parent, "only")
    refused("allowCrossPaneSend 打開：沒有 token 的行程", .stripped(b.parent), w, "token")
    c.defaults.removeObject(forKey: "allowCrossPaneSend")
    let plain = c.newTab(b.parent, after: b.parent, select: false)!
    _ = await waitFor(15) { b.atPrompt(plain) }
    r.check("外部送字打開時，外部可關閒置的一般 tab", close(.outside, plain.id)["closed"] as? Bool == true && !isOpen(plain))
    let unknown = b.error(.tab(b.parent), "close", ["pane": "nope"])
    r.check("未授權：不存在的 ID 與別人的 tab 回應相同", unknown == b.error(.tab(b.parent), "close", ["pane": preview.id]), unknown)
    c.allowExternalSendAtLaunch = false
    refused("外部送字關閉時的外部呼叫", .outside, w, "closing tabs of lmux")
    for p in [preview, sibling, w] { c.closePane(p) }
}
