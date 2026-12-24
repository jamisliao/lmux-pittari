import AppKit
import LmuxHooks
import LmuxTerminal
@testable import LmuxUI

// Worker tab（beat: worker-tab.feature）：父 tab 派出、讀、寫、關閉自己的子分頁。
// 面板跑隔離的 zsh（見 isolated-shell.sh），不是 sink.sh：關閉守衛要看得到提示字元。

@MainActor
func runWorkerTabs() async -> Int32 {
    let r = Report()
    let c = makeController()
    c.assumeAppActive = true
    // apptest.sh 替所有套件開了外部送字；這裡預設關閉，個別檢查自己打開。
    c.allowExternalSendAtLaunch = false
    let b = await WorkerBench.make(c, r)
    await checkWorkerCallers(b)
    await checkWorkerFocus(b)
    await checkWorkerCreation(b)
    await checkNewTabCommand(b)
    await checkWorkerMetadata(b)
    await checkWorkerRelease(b)
    await checkHiddenPasswordPrompt(b)
    await checkWorkerSend(b)
    checkTerminalRead(b)
    await checkWorkerReadCommand(b)
    await checkWorkerInspector(b)
    await checkNotifyAndAskCallers(b)
    await checkWorkerClose(b)
    await checkWorkerSplitClose(b)
    await checkWorkerStrip(b)
    await checkWorkerSidebar(b)
    await checkWorkerCLIOutput(b)
    await checkWorkerCLICreate(b)
    await checkWorkerCLIReadClose(b)
    await checkWorkerEndToEnd(b)
    return finish(r, c)
}

/// 一個父 tab，加上以各種身分發出控制請求的方法。
@MainActor
struct WorkerBench {
    enum From { case tab(Pane), stripped(Pane), forged, inspector(SurfaceView), outside }

    let c: LmuxController
    let r: Report
    let ws: Workspace
    let parent: Pane
    let cli = paths.binDir!.appendingPathComponent("lmux").path

    static func make(_ c: LmuxController, _ r: Report) async -> WorkerBench {
        let ws = c.newWorkspace(cwd: "/tmp")
        let b = WorkerBench(c: c, r: r, ws: ws, parent: ws.panes[0])
        r.section = "worker tabs: setup"
        r.check("佈置：父 tab 的 shell 停在提示字元", await waitFor(15) { b.atPrompt(b.parent) })
        return b
    }

    /// shell 在前景而且停在提示字元（關閉不需要 --force 的狀態）。
    func atPrompt(_ p: Pane) -> Bool {
        p.foregroundPID > 0 && c.runningProcess(p) == nil && p.surface?.needsConfirmQuit == false
    }

    func request(_ from: From, _ cmd: String, _ more: [String: Any] = [:]) -> [String: Any] {
        var req = more
        req["cmd"] = cmd
        switch from {
        case .tab(let p): req["token"] = c.token(for: p) ?? ""
        case .stripped(let p): req["_peerpid"] = Int(p.foregroundPID)
        case .forged: req["token"] = "forged"
        case .inspector(let s): req["_peerpid"] = Int(ClaudeProcess.representative(ofGroup: s.foregroundPID) ?? 0)
        case .outside: break
        }
        return req
    }

    func ask(_ from: From, _ cmd: String, _ more: [String: Any] = [:]) -> [String: Any] {
        c.handleControl(request(from, cmd, more))
    }

    func error(_ from: From, _ cmd: String, _ more: [String: Any] = [:]) -> String {
        let a = ask(from, cmd, more)
        return a["ok"] as? Bool == true ? "(accepted)" : a["error"] as? String ?? "(no error text)"
    }

    /// 真正的 lmux CLI，環境與在 from 這個 tab 裡執行時相同；nil 是 lmux 外面。
    func lmux(_ from: Pane?, _ args: [String], cwd: String? = nil) async -> (status: Int32, out: String, err: String) {
        await runProcess(cli, args, env: ["LMUX_CONTROL_SOCKET": paths.controlSocket, "LMUX_PANE_ID": from?.id ?? "",
                                          "LMUX_PANE_NONCE": from.flatMap { c.token(for: $0) } ?? "", "LMUX_PANE_TOKEN": ""], cwd: cwd)
    }

    func json(_ out: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] ?? [:]
    }

    func text(_ p: Pane) -> String { p.surface?.readText(viewportOnly: false) ?? "" }

    /// 直接建立一個已歸屬的 Worker tab，不經過 new-tab 命令。
    func adopt(_ owner: Pane? = nil) async -> Pane {
        let owner = owner ?? parent
        let w = c.newTab(owner, after: owner, select: false)!
        w.spawnedByPaneID = owner.id
        _ = await waitFor(15) { atPrompt(w) }
        return w
    }

    /// 這個 workspace 的 Inspector 終端機，不拿焦點。
    func openInspector() async -> SurfaceView? {
        c.openInspectorTerminal(in: ws, command: "/bin/sh", focus: false)
        // 剛開時前景可能還認不出來（啟動中的 login）：等到它的行程查得到這個 tty。
        _ = await waitFor(10) {
            guard let pid = ws.inspectorTerminal?.foregroundPID, pid > 0 else { return false }
            return c.isInspectorPeer(Int(ClaudeProcess.representative(ofGroup: pid) ?? 0))
        }
        return ws.inspectorTerminal
    }
}
