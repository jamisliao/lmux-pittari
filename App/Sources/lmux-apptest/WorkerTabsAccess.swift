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
