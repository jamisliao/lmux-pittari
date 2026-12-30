import AppKit
import LmuxTerminal
@testable import LmuxUI

/// 讓 p 的前景停在真的密碼提示（關掉回顯），不碰 passwordInput。
@MainActor
func startPasswordPrompt(_ b: WorkerBench, _ p: Pane) async -> Bool {
    p.surface!.sendText("sh -c 'stty -echo; exec sleep 600'\n")
    return await waitFor(10) { p.surface!.asksForPassword }
}

@MainActor
func endPasswordPrompt(_ b: WorkerBench, _ p: Pane) async -> Bool {
    p.surface!.sendText("\u{03}")
    return await waitFor(10) { b.atPrompt(p) && !p.surface!.asksForPassword }
}

// @feature: worker-tab.feature
// @scenario: 密碼輸入狀態、預覽 tab 與不合法 read 參數應被拒絕
@MainActor
func checkHiddenPasswordPrompt(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: password prompt"
    let w = await b.adopt()
    r.check("停在提示字元的 shell 不算", !w.surface!.asksForPassword)
    r.check("藏著的 tab 出現密碼提示：認得出來", await startPasswordPrompt(b, w) && isHidden(w))
    r.check("提示結束：恢復", await endPasswordPrompt(b, w))
    w.surface!.sendText("/bin/sleep 600\n")
    _ = await waitFor(10) { c.runningProcess(w) == "sleep" }
    r.check("一般的前景程式不算", !w.surface!.asksForPassword)
    c.setAutomaticSecureInput(true, for: w.surface!)
    r.check("使用者在提示時切走，殘留的旗標不算", !w.surface!.asksForPassword)
    c.setAutomaticSecureInput(false, for: w.surface!)
    c.closePane(w)
}

// @feature: worker-tab.feature
// @scenario: 父 tab 讀取背景 Worker tab 的終端畫面並可送出後續輸入與控制鍵
// @scenario: 密碼輸入狀態、預覽 tab 與不合法 read 參數應被拒絕
// @scenario: 無效驗證憑證與無憑證分頁內行程不可取得或行使 Worker tab 歸屬權限
// @scenario: Worker tab 受單層隔離限制，不可反控父 tab、存取共享 Inspector 或逃逸建立新分頁與 workspace
@MainActor
func checkWorkerSend(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: send"
    let w = await b.adopt(), sibling = await b.adopt(), other = c.newTab(b.parent, after: b.parent, select: false)!
    func send(_ from: WorkerBench.From, _ to: String, _ text: String) -> String { b.error(from, "send", ["pane": to, "text": text]) }

    r.check("父 tab 送字到藏著的 Worker tab", send(.tab(b.parent), w.id, "echo got-$((6*7))\n") == "(accepted)")
    r.check("…真的執行了，而且仍藏著", await waitFor(10) { b.text(w).contains("got-42") } && isHidden(w), b.text(w))
    _ = send(.tab(b.parent), w.id, "sleep 600\n")
    r.check("佈置：前景是 sleep", await waitFor(10) { c.runningProcess(w) == "sleep" })
    r.check("控制鍵 Ctrl-C 中斷它", send(.tab(b.parent), w.id, "\u{03}") == "(accepted)")
    r.check("…回到提示字元", await waitFor(10) { b.atPrompt(w) })

    let refusal = send(.tab(b.parent), other.id, "x")
    r.check("不是自己開的 tab 仍被拒絕", refusal.contains("allowCrossPaneSend"), refusal)
    r.check("不存在的 ID 得到一樣的回應", send(.tab(b.parent), "nope", "x") == refusal)
    let page = URL(fileURLWithPath: workerDir("send")).appendingPathComponent("a.md")
    try? "# hi\n".write(to: page, atomically: true, encoding: .utf8)
    let preview = c.newPreviewTab(page, after: b.parent)!
    c.selectTab(b.parent)
    r.check("…預覽 tab 也是一樣的回應", send(.tab(b.parent), preview.id, "x") == refusal)
    r.check("Worker tab 不能對父 tab 或兄弟送字，拿掉 token 也不行", send(.tab(w), b.parent.id, "x") == refusal
            && send(.tab(w), sibling.id, "x") == refusal && send(.stripped(w), b.parent.id, "x").contains("allowExternalSend"))
    c.allowExternalSendAtLaunch = true
    r.check("外部送字打開時：無 token 的行程不能跨 tab，無效 token 仍無效",
            send(.stripped(b.parent), w.id, "x") == refusal && send(.stripped(w), b.parent.id, "x") == refusal
            && send(.forged, w.id, "x") == "invalid pane token")
    if let inspector = await b.openInspector() {
        let got = send(.inspector(inspector), w.id, "x")
        r.check("Inspector 終端機不能對中央 tab 送字", got == refusal, "\(got) | \(c.resolveCaller(b.request(.inspector(inspector), "send")))")
        c.closeInspectorTerminal(inspector, restoringFocus: false)
    }
    r.check("外部呼叫者對不存在的 ID", send(.outside, "nope", "x") == "no such pane: nope")
    c.allowExternalSendAtLaunch = false
    r.check("外部送字關閉：不存在與存在的 ID 回應相同", send(.outside, "nope", "x") == send(.outside, w.id, "x"))

    let prompting = await startPasswordPrompt(b, w)
    let refused = send(.tab(b.parent), w.id, "x")
    r.check("藏著的 tab 停在真的密碼提示：拒絕", prompting && refused.contains("password"), "prompting=\(prompting) \(refused)")
    r.check("…提示結束後恢復", await endPasswordPrompt(b, w) && send(.tab(b.parent), w.id, "x") == "(accepted)")
    c.secureKeyboardEntry = true
    r.check("手動開啟 Secure Keyboard Entry 時拒絕，對自己也一樣，並說明是哪個設定",
            send(.tab(b.parent), w.id, "x").contains("Secure Keyboard Entry")
            && send(.tab(b.parent), b.parent.id, "x").contains("password"))
    c.secureKeyboardEntry = false
    w.busy = true
    r.check("倒帶準備中（busy，還沒 inputHeld）拒絕", send(.tab(b.parent), w.id, "x").contains("busy"))
    w.busy = false
    for p in [w, sibling, other, preview] { c.closePane(p) }
}
