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

// @feature: worker-tab.feature
// @scenario: 父 tab 以背景方式開啟具指定目錄與標題的 Worker tab 且不搶走鍵盤焦點
// @scenario: new-tab 拒絕無效目錄、不合法標題控制字元與超過單一父 tab 數量上限
@MainActor
func checkWorkerCLICreate(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: cli new-tab"
    let dir = workerDir("cli dir")
    let made = await b.lmux(b.parent, ["new-tab", "--background", "--cwd", dir, "--title", "fix\nlogin", "--cmd", "echo hi", "--json"])
    let info = b.json(made.out), w = c.pane(id: info["pane"] as? String ?? "")
    r.check("--json：一個物件，路徑不跳脫", made.status == 0 && info["cwd"] as? String == dir && info["title"] as? String == "fix login"
            && info["spawnedBy"] as? String == b.parent.id && info["workspace"] as? String == b.ws.id && info["ok"] == nil
            && made.out.contains(dir), made.out + made.err)
    r.check("背景旗標與 --json 並用時仍有效", w.map(isHidden) == true)
    let text = await b.lmux(b.parent, ["new-tab", "--background"])
    let plain = c.pane(id: text.out.split(separator: " ").last.map { $0.trimmingCharacters(in: .newlines) } ?? "")
    r.check("沒有 --json：輸出格式不變", plain != nil && text.out == "workspace \(b.ws.id) pane \(plain!.id)\n", text.out)
    let home = await b.lmux(b.parent, ["new-tab", "--background", "--cwd", "~", "--json"])
    r.check("--cwd 的 ~ 會展開", b.json(home.out)["cwd"] as? String == NSHomeDirectory(), home.out + home.err)
    let bad = await b.lmux(b.parent, ["new-tab", "--cwd", dir + "/nope"])
    r.check("無效目錄：非 0 並說明", bad.status != 0 && bad.err.contains("no such directory"), bad.err)
    for option in ["--cwd", "--title", "--pane"] {
        let empty = await b.lmux(b.parent, ["new-tab", option, ""])
        r.check("\(option) 空值：錯誤，不當成沒給", empty.status != 0 && empty.err.contains(option), empty.err)
    }
    r.check("未知旗標", await b.lmux(b.parent, ["new-tab", "--bogus"]).status == 2)

    r.section = "worker tabs: cli send"
    guard let w else { return }
    _ = await waitFor(15) { b.atPrompt(w) }
    let sent = await b.lmux(b.parent, ["send", "--pane", w.id, "--", #"echo --pane x-$((1+1))\n"#])
    r.check("-- 之後都是文字", sent.status == 0, sent.err)
    r.check("…原樣送達", await waitFor(10) { b.text(w).contains("--pane x-2") }, b.text(w))
    let trailing = await b.lmux(b.parent, ["send", #"echo tail-$((2+3))\n"#, "--pane", w.id])
    r.check("--pane 放在文字後面仍可用", trailing.status == 0, trailing.err)
    r.check("…送到指定的 tab", await waitFor(10) { b.text(w).contains("tail-5") }, b.text(w))
    let nowhere = await b.lmux(nil, ["send", "x"])
    r.check("LMUX_PANE_ID 是空字串：要求 --pane", nowhere.status != 0 && nowhere.err.contains("--pane"), nowhere.err)
    for p in b.ws.panes where p !== b.parent { c.closePane(p) }
}
