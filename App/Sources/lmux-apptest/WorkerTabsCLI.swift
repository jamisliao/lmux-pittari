import AppKit
import LmuxTerminal
@testable import LmuxUI

// @feature: worker-tab.feature
// @scenario: 父 tab 未指定 cwd 時繼承父 tab 的工作目錄並透過 list 與 wait 查得歸屬資訊
// @scenario: 父 tab 讀取背景 Worker tab 的終端畫面並可送出後續輸入與控制鍵
@MainActor
func checkWorkerCLIOutput(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: cli output"
    let w = await b.adopt()
    w.titleState.setManualTitle("a/b")
    w.cwd = "/private/tmp/x\u{9B}31m\u{7F}y"
    let list = await b.lmux(b.parent, ["list", "--json"])
    r.check("list --json：路徑不跳脫", list.status == 0 && list.out.contains("/private/tmp/x") && !list.out.contains(#"\/"#), String(list.out.prefix(300)))
    r.check("…沒有終端機會照做的 C1 與 DEL", !list.out.unicodeScalars.contains { (0x7F...0x9F).contains($0.value) })
    r.check("…有 spawnedBy", list.out.contains(#""spawnedBy" : "\#(b.parent.id)""#))
    let wait = await b.lmux(b.parent, ["wait", w.id, "--until", "idle", "--timeout", "5", "--json"])
    r.check("wait --json：有 title 與 spawnedBy", wait.status == 0 && b.json(wait.out)["title"] as? String == "a/b"
            && b.json(wait.out)["spawnedBy"] as? String == b.parent.id, wait.out + wait.err)
    let bad = await b.lmux(b.parent, ["send", "--pane", "x\u{9B}31m", "y"])
    r.check("錯誤訊息也過濾控制字元", bad.status != 0 && !bad.err.unicodeScalars.contains { (0x7F...0x9F).contains($0.value) }, bad.err)
    c.closePane(w)
}
