import AppKit
import LmuxTerminal
@testable import LmuxUI

// @feature: worker-tab.feature
// @scenario: 無效驗證憑證與無憑證分頁內行程不可取得或行使 Worker tab 歸屬權限
@MainActor
func checkWorkerCallers(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: callers"
    guard let inspector = await b.openInspector() else { return r.check("佈置：Inspector 終端機開得起來", false) }
    let worker = await b.adopt(), other = c.newTab(b.parent, after: b.parent, select: false)!
    _ = await waitFor(15) { b.atPrompt(other) }

    func kind(_ from: WorkerBench.From) -> String { kind(c.resolveCaller(b.request(from, "read"))) }
    func kind(_ caller: ControlCaller) -> String {
        switch caller {
        case .invalidToken: return "invalid"
        case .pane(let p): return "pane " + p.id
        case .tokenlessPane(let p): return "tokenless " + p.id
        case .inspector: return "inspector"
        case .external: return "external"
        }
    }
    r.check("有 token：就是那個 tab", kind(.tab(b.parent)) == "pane " + b.parent.id)
    r.check("沒有 token 但在 tab 的 tty 上：認得出是哪個 tab", kind(.stripped(b.parent)) == "tokenless " + b.parent.id, kind(.stripped(b.parent)))
    r.check("lmux 外面", kind(.outside) == "external")
    r.check("Inspector 終端機", kind(.inspector(inspector)) == "inspector")
    r.check("無效的 token 不會降級成外部呼叫", kind(.forged) == "invalid")
    r.check("無效的 token 加上真的 tty 仍然無效",
            kind(c.resolveCaller(token: "forged", peerPID: Int(b.parent.foregroundPID))) == "invalid")
    r.check("不是字串的 token 也是無效", kind(c.resolveCaller(["token": 7])) == "invalid")
    r.check("空字串等於沒有 token", kind(c.resolveCaller(["token": ""])) == "external")

    func denial(_ from: WorkerBench.From, _ target: Pane, external: Bool = false, cross: Bool = false) -> LmuxController.SendResult? {
        c.accessDenial(c.resolveCaller(b.request(from, "send")), to: target.id, allowExternal: external, allowCrossPane: cross)
    }
    r.check("父 tab 可以存取自己的 Worker tab", denial(.tab(b.parent), worker) == nil)
    r.check("父 tab 可以存取自己", denial(.tab(b.parent), b.parent) == nil)
    r.check("父 tab 不能存取不是自己開的 tab", denial(.tab(b.parent), other) == .crossPaneDenied)
    r.check("Worker tab 不能反過來存取父 tab", denial(.tab(worker), b.parent) == .crossPaneDenied)
    r.check("Worker tab 拿掉 token 也不行（外部送字開或關）",
            denial(.stripped(worker), b.parent) == .externalDenied
            && denial(.stripped(worker), b.parent, external: true) == .crossPaneDenied)
    r.check("父 tab 內沒有 token 的行程沒有歸屬權限", denial(.stripped(b.parent), worker, external: true) == .crossPaneDenied)
    r.check("allowCrossPaneSend 維持既有的放行", denial(.tab(b.parent), other, cross: true) == nil
            && denial(.stripped(b.parent), other, external: true, cross: true) == nil)
    r.check("無效 token 在兩個設定都打開時仍被拒絕", denial(.forged, worker, external: true, cross: true) == .invalidToken)
    r.check("Inspector 終端機不能存取中央 tab（外部送字開或關）", denial(.inspector(inspector), worker) == .externalDenied
            && denial(.inspector(inspector), worker, external: true) == .crossPaneDenied)
    r.check("外部呼叫只看 allowExternalSend", denial(.outside, worker) == .externalDenied && denial(.outside, worker, external: true) == nil)

    r.check("只有 Worker tab 受 containment 限制，拿掉 token 也一樣",
            c.containmentDenial(.pane(worker)) != nil && c.containmentDenial(.tokenlessPane(worker)) != nil
            && c.containmentDenial(.pane(b.parent)) == nil && c.containmentDenial(.external) == nil)
    c.closeInspectorTerminal(inspector, restoringFocus: false)
    c.closePane(worker)
    c.closePane(other)
}

// @feature: worker-tab.feature
// @scenario: 父 tab 關閉或任一方跨 workspace 移動時立即解除歸屬並釋放配額
@MainActor
func checkWorkerRelease(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: release"
    let ws = c.newWorkspace(cwd: "/tmp"), away = c.newWorkspace(cwd: "/tmp", select: false)
    let parent = ws.panes[0], dest = away.panes[0]
    func worker() -> Pane { c.newTab(parent, after: parent, spawnedBy: parent, select: false)! }
    func owned() -> Int { ws.panes.filter { $0.spawnedByPaneID == parent.id }.count }

    let a = worker()
    c.moveTab(a, splitting: parent, .right)
    r.check("同一個 workspace 內拖成分割：歸屬保留", a.spawnedByPaneID == parent.id)
    c.moveTab(a, into: dest)
    r.check("Worker tab 移到別的 workspace：解除", !a.isWorker && a.workspace === away)
    r.check("…不再受隔離限制", b.ask(.tab(a), "new-tab", ["background": true])["ok"] as? Bool == true)
    c.moveTab(a, into: parent)
    r.check("…移回來也不復活", !a.isWorker && a.workspace === ws && owned() == 0)

    let s = worker()
    c.moveTab(s, splitting: dest, .down)
    r.check("拖到別的 workspace 的邊緣：解除", !s.isWorker && s.workspace === away)
    let n = worker()
    c.moveTabToNewWorkspace(n)
    r.check("移到新的 workspace：解除", !n.isWorker && n.workspace !== ws)

    let kids = [worker(), worker()]
    r.check("佈置：父 tab 有兩個 Worker tab", owned() == 2)
    c.moveTab(parent, into: dest)
    r.check("父 tab 移走：全部解除", kids.allSatisfy { !$0.isWorker })
    c.moveTab(parent, into: kids[0])
    r.check("…父 tab 移回來也不復活，配額歸零", kids.allSatisfy { !$0.isWorker } && owned() == 0)

    let last = worker()
    c.closePane(parent)
    r.check("父 tab 關閉：Worker tab 留著，變成一般 tab", last.workspace === ws && !last.isWorker)
    r.check("…可以自己再開 tab", b.ask(.tab(last), "new-tab", ["background": true])["ok"] as? Bool == true)
    let saved = (try? JSONEncoder().encode(c.snapshotLayout())).map { String(decoding: $0, as: UTF8.self) } ?? ""
    r.check("歸屬不寫進 layout.json", !saved.isEmpty && !saved.lowercased().contains("spawnedby"))
    for x in [ws, away, n.workspace!] { c.closeWorkspace(x) }
    c.select(b.ws)
}

@MainActor
private func startInspectorPrompt(_ inspector: SurfaceView) async -> Bool {
    inspector.sendText("stty -echo; sleep 600\n")
    return await waitFor(10) { inspector.asksForPassword }
}

// @feature: worker-tab.feature
// @scenario: Worker tab 受單層隔離限制，不可反控父 tab、存取共享 Inspector 或逃逸建立新分頁與 workspace
@MainActor
func checkWorkerInspector(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: inspector"
    let w = await b.adopt()
    let commands: [(String, [String: Any])] = [("inspector-status", [:]), ("inspector-open", ["background": true]),
                                               ("inspector-read", [:]), ("inspector-send", ["text": "x"])]
    for (cmd, more) in commands {
        r.check("Worker tab 不能用 \(cmd)", b.error(.tab(w), cmd, more) == LmuxController.workerContained)
        c.allowExternalSendAtLaunch = true
        r.check("…拿掉 token、外部送字打開也不行", b.error(.stripped(w), cmd, more) == LmuxController.workerContained)
        c.allowExternalSendAtLaunch = false
    }
    r.check("以上沒有開出 Inspector 終端機", b.ws.inspectorTerminal == nil)
    if let inspector = await b.openInspector() {
        let prompting = await startInspectorPrompt(inspector)
        if c.model.inspectorVisible { c.toggleInspector() }
        let status = b.ask(.tab(b.parent), "inspector-status")
        r.check("收起來的 Inspector 停在真的密碼提示：status 回報密碼輸入", prompting && status["passwordInput"] as? Bool == true, "\(status)")
        r.check("…讀寫都拒絕", prompting && b.error(.tab(b.parent), "inspector-read").contains("password")
                && b.error(.tab(b.parent), "inspector-send", ["text": "x"]).contains("password"))
        r.check("…而且沒有展開 Inspector", !c.model.inspectorVisible)
        if !c.model.inspectorVisible { c.toggleInspector() }
        c.closeInspectorTerminal(inspector, restoringFocus: false)
    }
    r.check("父 tab 照舊可用", b.ask(.tab(b.parent), "inspector-status")["ok"] as? Bool == true)
    c.closePane(w)
}

// @feature: worker-tab.feature
// @scenario: 無效驗證憑證與無憑證分頁內行程不可取得或行使 Worker tab 歸屬權限
@MainActor
func checkNotifyAndAskCallers(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: notify and ask"
    let w = await b.adopt()
    let late = b.ask(.forged, "notify", ["text": "late", "pane": w.id])
    r.check("notify：沒人認得的 token 也送得出去（行程可能活得比 tab 或 lmux 久）", late["ok"] as? Bool == true && b.ws.notification == "late", "\(late)")
    r.check("notify：有效 token 照舊", b.ask(.tab(b.parent), "notify", ["text": "x"])["ok"] as? Bool == true)
    r.check("notify：沒有 token 的外部呼叫照舊", b.ask(.outside, "notify", ["text": "x", "pane": w.id])["ok"] as? Bool == true)
    let spec: [String: Any] = ["intro": "short", "questions": []]
    let asked = b.error(.tab(w), "ask-create", ["spec": spec])
    r.check("Worker tab 仍可對自己的 tab 發問（走到 spec 檢查，不是權限錯誤）", !asked.isEmpty
            && ![LmuxController.workerContained, "invalid pane token"].contains(asked)
            && !asked.contains("allowCrossPaneSend") && !asked.contains("allowExternalSend"), asked)
    r.check("ask：無效 token 拒絕", b.error(.forged, "ask-create", ["spec": spec]) == "invalid pane token")
    c.closePane(w)
}
