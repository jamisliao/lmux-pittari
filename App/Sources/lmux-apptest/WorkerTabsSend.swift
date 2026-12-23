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
