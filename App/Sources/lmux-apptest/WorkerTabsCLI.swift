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
    // A program in front: the shell reports its directory at each prompt, which would replace this one.
    w.surface!.sendText("/bin/sleep 600\n")
    _ = await waitFor(10) { c.runningProcess(w) == "sleep" }
    w.cwd = "/private/tmp/x\u{9B}31m\u{7F}y"
    let list = await b.lmux(b.parent, ["list", "--json"])
    r.check("list --json：路徑不跳脫", list.status == 0 && list.out.contains("/private/tmp/x") && !list.out.contains(#"\/"#), list.out)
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
    let front = await b.lmux(b.parent, ["new-tab", "--json"])
    let opened = c.pane(id: b.json(front.out)["pane"] as? String ?? "")
    r.check("只有 --json：開在前景並取得焦點", opened.map(isShown) == true && b.ws.focusedPane === opened
            && b.json(front.out)["spawnedBy"] as? String == b.parent.id, front.out + front.err)
    c.selectTab(b.parent)
    let text = await b.lmux(b.parent, ["new-tab", "--background"])
    let plain = c.pane(id: text.out.split(separator: " ").last.map { $0.trimmingCharacters(in: .newlines) } ?? "")
    r.check("沒有 --json：輸出格式不變", plain != nil && text.out == "workspace \(b.ws.id) pane \(plain!.id)\n", text.out)
    let home = await b.lmux(b.parent, ["new-tab", "--background", "--cwd", "~", "--json"])
    r.check("--cwd 的 ~ 會展開", b.json(home.out)["cwd"] as? String == NSHomeDirectory(), home.out + home.err)
    for path in [".", "../cli dir"] {
        let relative = await b.lmux(b.parent, ["new-tab", "--background", "--cwd", path, "--json"], cwd: dir)
        r.check("--cwd \(path) 以執行 CLI 的目錄為準", b.json(relative.out)["cwd"] as? String == dir, relative.out + relative.err)
    }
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
    let inner = await b.lmux(b.parent, ["send", "--pane", w.id, "echo", "mid", "--", #"--watch-$((3+4))\n"#])
    r.check("文字之後的 -- 是文字的一部分", inner.status == 0, inner.err)
    r.check("…原樣送達", await waitFor(10) { b.text(w).contains("mid -- --watch-7") }, b.text(w))
    let nowhere = await b.lmux(nil, ["send", "x"])
    r.check("LMUX_PANE_ID 是空字串：要求 --pane", nowhere.status != 0 && nowhere.err.contains("--pane"), nowhere.err)
    for p in b.ws.panes where p !== b.parent { c.closePane(p) }
}

// @feature: worker-tab.feature
// @scenario: 父 tab 讀取背景 Worker tab 的終端畫面並可送出後續輸入與控制鍵
// @scenario: 密碼輸入狀態、預覽 tab 與不合法 read 參數應被拒絕
// @scenario: 已完成的互動式 Agent Worker tab 與已回到閒置 shell 的 Worker tab 可免強制安全關閉並回傳 session 資訊
// @scenario: close 的硬不變量即使指定 --force 亦不可繞過
// @scenario: close 的軟守衛預設保護前景檢視中、未完成、失敗或執行中前景程式的 Worker tab
@MainActor
func checkWorkerCLIReadClose(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: cli read"
    let w = await b.adopt()
    w.surface!.sendText("clear; seq 1 150\n")
    _ = await waitFor(10) { b.atPrompt(w) && b.text(w).contains("\n150\n") }
    let plain = await b.lmux(b.parent, ["read", "--pane", w.id])
    func lines(_ out: String) -> [Substring] {
        out.trimmingCharacters(in: .newlines).split(separator: "\n", omittingEmptySubsequences: false)
    }
    r.check("純文字，最後 100 行", plain.status == 0 && lines(plain.out).contains("150") && lines(plain.out).count == 100,
            "\(lines(plain.out).count) \(plain.err)")
    let three = await b.lmux(b.parent, ["read", "--pane", w.id, "--lines", "3", "--json"])
    r.check("--lines 3 --json", b.json(three.out)["pane"] as? String == w.id && b.json(three.out)["ok"] == nil
            && (b.json(three.out)["text"] as? String)?.split(separator: "\n", omittingEmptySubsequences: false).count == 3, three.out)
    let onScreen = await b.lmux(b.parent, ["read", "--pane", w.id, "--viewport"])
    let everything = await b.lmux(b.parent, ["read", "--pane", w.id, "--all"])
    r.check("--viewport 只有畫面上的，--all 有捲上去的", onScreen.status == 0 && lines(onScreen.out).contains("150")
            && !lines(onScreen.out).contains("1") && everything.out.contains("\n1\n2\n"))
    w.surface!.sendText(#"clear; printf 'c1-\302\23331m-\177-end\n'"# + "\n")
    _ = await waitFor(10) { b.atPrompt(w) && b.text(w).contains("\nc1-") }
    let isC1: (UnicodeScalar) -> Bool = { (0x7F...0x9F).contains($0.value) }
    let dirty = await b.lmux(b.parent, ["read", "--pane", w.id])
    r.check("純文字沒有終端機會照做的 C1 與 DEL", dirty.out.contains("-end") && !dirty.out.unicodeScalars.contains(where: isC1),
            "screen has them: \(b.text(w).unicodeScalars.contains(where: isC1)) \(dirty.out.debugDescription.suffix(200))")
    w.claudeSessionID = "s\u{9B}31m\u{7F}t"
    let dirtyJSON = await b.lmux(b.parent, ["read", "--pane", w.id, "--json"])
    r.check("…--json 也沒有", dirtyJSON.out.contains("-end") && !dirtyJSON.out.unicodeScalars.contains(where: isC1)
            && (b.json(dirtyJSON.out)["session"] as? String)?.hasPrefix("s") == true, dirtyJSON.out.debugDescription)
    w.claudeSessionID = nil
    let own = await b.lmux(b.parent, ["read", "--json"])
    r.check("tab 內省略 --pane：讀自己", b.json(own.out)["pane"] as? String == b.parent.id, own.err)
    let wrong: [[String]] = [["--viewport", "--all"], ["--lines", "5", "--all"], ["--lines", "x"], ["--lines", "0"], ["--lines", "1.5"], ["--bogus"], ["--pane", ""]]
    for args in wrong {
        let a = await b.lmux(b.parent, ["read"] + args)
        r.check("read \(args) 被拒絕", a.status != 0 && a.out.isEmpty && !a.err.isEmpty, a.err)
    }
    w.surface!.sendText("clear; /usr/bin/awk 'BEGIN{for(i=1;i<=12000;i++) printf \"%05d %0140d\\n\", i, 0}'\n")
    _ = await waitFor(30) { b.atPrompt(w) && b.text(w).contains("\n12000 ") }
    let big = await b.lmux(b.parent, ["read", "--pane", w.id, "--all", "--json"])
    let bigText = b.json(big.out)["text"] as? String ?? ""
    r.check("接近 1 MiB 的輸出經過 socket 與 CLI 仍完整", big.status == 0 && bigText.utf8.count > 900_000 && bigText.utf8.count <= 1 << 20
            && bigText.contains("\n12000 "), "\(bigText.utf8.count) bytes \(big.err)")
    c.allowExternalSendAtLaunch = true
    let outside = await b.lmux(nil, ["read"])
    r.check("lmux 外面省略 --pane", outside.status != 0 && outside.err.contains("--pane"), outside.err)
    c.allowExternalSendAtLaunch = false

    r.section = "worker tabs: cli close"
    let missing = await b.lmux(b.parent, ["close"]), forced = await b.lmux(b.parent, ["close", "--force"])
    r.check("省略目標：拒絕，不建議 --force，父 tab 還在", missing.status != 0 && forced.status != 0
            && !(missing.err + forced.err).contains("--force") && c.pane(id: b.parent.id) != nil, missing.err + forced.err)
    for args in [["--pane", ""], [""], [w.id, b.parent.id], [w.id, "--bogus"], [w.id, "--pane", w.id]] {
        let a = await b.lmux(b.parent, ["close"] + args)
        r.check("close \(args) 被拒絕，什麼都沒關", a.status != 0 && c.pane(id: w.id) != nil, a.err)
    }
    w.surface!.sendText("/bin/sleep 600\n")
    _ = await waitFor(10) { c.runningProcess(w) == "sleep" }
    let refused = await b.lmux(b.parent, ["close", w.id])
    r.check("前景程式在跑：說明原因與 --force", refused.status == 1 && refused.err.contains("sleep") && refused.err.contains("--force"), refused.err)
    let closed = await b.lmux(b.parent, ["close", "--pane", w.id, "--force", "--json"])
    let info = b.json(closed.out)
    r.check("--force --json：最終 metadata", closed.status == 0 && info["closed"] as? Bool == true && info["pane"] as? String == w.id
            && Set(info.keys) == ["closed", "pane", "workspace", "title", "agent", "session", "state"] && c.pane(id: w.id) == nil, closed.out + closed.err)
    let second = await b.adopt()
    second.claudeSessionID = "abc-123"
    second.titleState.setManualTitle("api")
    let line = await b.lmux(b.parent, ["close", second.id])
    r.check("純文字：關了哪個、怎麼還原", line.out == "closed \(second.id)  api  (claude abc-123)\n", line.out + line.err)
}
