import AppKit
import LmuxTerminal
@testable import LmuxUI

// @feature: worker-tab.feature
// @scenario: 密碼輸入狀態、預覽 tab 與不合法 read 參數應被拒絕
@MainActor
func checkTerminalRead(_ b: WorkerBench) {
    let r = b.r
    r.section = "worker tabs: read limits"
    func tail(_ s: String, _ n: Int) -> String { LmuxController.tailLines(s, count: n) }
    r.check("最後 N 行", tail("a\nb\nc", 2) == "b\nc" && tail("a\nb\nc", 9) == "a\nb\nc")
    r.check("去掉結尾的空白行，保留最後一行自己的空白", tail("a\nb  \n   \n\n", 1) == "b  ")
    r.check("中間的空行保留", tail("a\n\nb\n", 2) == "\nb")
    r.check("全空白與空字串", tail(" \n \n", 5) == "" && tail("", 5) == "")
    r.check("多位元組字元", tail("中文\n第二行\n", 1) == "第二行")

    func parse(_ req: [String: Any]) -> String {
        do { return "\(try TerminalRead(req))" } catch { return error.message }
    }
    r.check("預設 100 行", parse([:]) == "lines(100)")
    r.check("行數夾在 1 到 10,000", parse(["lines": 0]) == "lines(1)" && parse(["lines": Int.max]) == "lines(10000)")
    r.check("viewport 與 all", parse(["mode": "viewport"]) == "viewport" && parse(["mode": "all"]) == "all")
    r.check("未知模式", parse(["mode": "tail"]).contains("unknown read mode") && parse(["mode": 3]).contains("unknown read mode"))
    // 從 JSON 進來的 true 是 NSNumber，會悄悄變成 1。
    let bridged = (try? JSONSerialization.jsonObject(with: Data(#"{"lines":true}"#.utf8))) as? [String: Any] ?? [:]
    r.check("行數不是整數", [bridged, ["lines": 1.5], ["lines": "20"]].allSatisfy { parse($0).contains("whole number") })
    r.check("行數與其他模式互斥", parse(["mode": "all", "lines": 5]).contains("only with"))
}

// @feature: worker-tab.feature
// @scenario: 父 tab 讀取背景 Worker tab 的終端畫面並可送出後續輸入與控制鍵
// @scenario: 密碼輸入狀態、預覽 tab 與不合法 read 參數應被拒絕
// @scenario: 無效驗證憑證與無憑證分頁內行程不可取得或行使 Worker tab 歸屬權限
// @scenario: Worker tab 受單層隔離限制，不可反控父 tab、存取共享 Inspector 或逃逸建立新分頁與 workspace
@MainActor
func checkWorkerReadCommand(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: read"
    let w = await b.adopt(), first = c.window.firstResponder
    func read(_ from: WorkerBench.From, _ more: [String: Any]) -> [String: Any] { b.ask(from, "read", more) }
    func lines(_ a: [String: Any]) -> [Substring] { (a["text"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false) }

    w.surface!.sendText("clear; seq 1 150\n")
    r.check("佈置：150 行輸出", await waitFor(10) { b.atPrompt(w) && b.text(w).contains("\n150\n") })
    let plain = read(.tab(b.parent), ["pane": w.id])
    r.check("預設最後 100 行，結尾是最新的輸出", lines(plain).count == 100 && lines(plain).contains("150") && !lines(plain).contains("5"), "\(lines(plain).count)")
    r.check("--lines 3", lines(read(.tab(b.parent), ["pane": w.id, "lines": 3])).count == 3)
    let viewport = read(.tab(b.parent), ["pane": w.id, "mode": "viewport"]), all = read(.tab(b.parent), ["pane": w.id, "mode": "all"])
    r.check("--viewport 只有畫面上的，--all 有捲上去的", lines(viewport).contains("150") && !lines(viewport).contains("1") && lines(all).contains("1"))
    r.check("回應的 key 與值", Set(plain.keys) == ["ok", "pane", "workspace", "title", "state", "agent", "session", "running", "text"]
            && plain["pane"] as? String == w.id && plain["workspace"] as? String == b.ws.id && plain["state"] as? String == "idle"
            && plain["running"] as? String == "", "\(plain.keys.sorted())")
    r.check("讀完仍藏著，焦點沒動", isHidden(w) && c.window.firstResponder === first)
    r.check("省略 pane 就是自己", read(.tab(b.parent), [:])["pane"] as? String == b.parent.id)

    w.surface!.sendText("clear; seq 1 12000\n")
    r.check("佈置：12,000 行短輸出", await waitFor(30) { b.atPrompt(w) && b.text(w).contains("\n12000\n") })
    let many = lines(read(.tab(b.parent), ["pane": w.id, "mode": "all"]))
    r.check("--all 剛好留最後 10,000 行", many.count == 10_000 && many.contains("12000"), "\(many.count)")
    w.surface!.sendText("clear; /usr/bin/awk 'BEGIN{for(i=1;i<=12000;i++) printf \"%05d %0140d\\n\", i, 0}'\n")
    r.check("佈置：12,000 行長輸出", await waitFor(30) { b.atPrompt(w) && b.text(w).contains("\n12000 ") })
    let big = read(.tab(b.parent), ["pane": w.id, "mode": "all"])
    r.check("--all 受 1 MiB 限制，保留結尾", (big["text"] as? String ?? "").utf8.count > 900_000 && (big["text"] as? String ?? "").utf8.count <= 1 << 20
            && (big["text"] as? String ?? "").contains("\n12000 "), "\(lines(big).count) lines, \((big["text"] as? String ?? "").utf8.count) bytes")

    let page = URL(fileURLWithPath: workerDir("preview")).appendingPathComponent("a.md")
    try? "# hi\n".write(to: page, atomically: true, encoding: .utf8)
    let preview = c.newPreviewTab(page, after: b.parent)!
    c.selectTab(b.parent)
    let refusal = b.error(.tab(b.parent), "read", ["pane": preview.id])
    r.check("未授權：預覽 tab 與不存在的 ID 回應相同", refusal.contains("worker tabs it opened") && refusal == b.error(.tab(b.parent), "read", ["pane": "nope"]), refusal)
    let sibling = await b.adopt()
    r.check("Worker tab 不能讀父 tab 或兄弟", b.error(.tab(w), "read", ["pane": b.parent.id]) == refusal
            && b.error(.tab(w), "read", ["pane": sibling.id]) == refusal)
    c.closePane(sibling)
    let off = b.error(.outside, "read", ["pane": w.id])
    r.check("外部送字關閉時外部不能讀，訊息說的是讀取", off.contains("allowExternalSend") && off.hasPrefix("reading"), off)
    c.allowExternalSendAtLaunch = true
    r.check("外部一定要指定 pane", b.error(.outside, "read").contains("--pane"))
    r.check("外部可讀指定的 tab", read(.outside, ["pane": w.id])["ok"] as? Bool == true)
    r.check("有權限的呼叫者才看得到類型與存在性", b.error(.outside, "read", ["pane": preview.id]).contains("not a terminal")
            && b.error(.outside, "read", ["pane": "nope"]).contains("no such pane"))
    r.check("沒有 token 的行程只能讀自己", read(.stripped(b.parent), [:])["pane"] as? String == b.parent.id
            && b.error(.stripped(b.parent), "read", ["pane": w.id]) == refusal && b.error(.stripped(w), "read", ["pane": b.parent.id]) == refusal)
    r.check("無效 token", b.error(.forged, "read", ["pane": w.id]) == "invalid pane token")
    c.defaults.set(true, forKey: "allowCrossPaneSend")
    r.check("allowCrossPaneSend 打開：有 token 的可讀別的 tab，沒有 token 的仍只能讀自己",
            read(.tab(w), ["pane": b.parent.id])["ok"] as? Bool == true && b.error(.stripped(b.parent), "read", ["pane": w.id]) == refusal)
    if let inspector = await b.openInspector() {
        r.check("Inspector 終端機不能讀中央 tab，兩個設定都打開也不行", b.error(.inspector(inspector), "read", ["pane": w.id]) == refusal)
        c.closeInspectorTerminal(inspector, restoringFocus: false)
    }
    c.defaults.removeObject(forKey: "allowCrossPaneSend")
    c.allowExternalSendAtLaunch = false

    r.check("不合法的參數", b.error(.tab(b.parent), "read", ["pane": w.id, "mode": "tail"]).contains("unknown read mode")
            && b.error(.tab(b.parent), "read", ["pane": w.id, "lines": 1.5]).contains("whole number"))
    let prompting = await startPasswordPrompt(b, w)
    r.check("藏著的 tab 停在真的密碼提示：拒絕", prompting && b.error(.tab(b.parent), "read", ["pane": w.id]).contains("password"))
    r.check("…提示結束後恢復", await endPasswordPrompt(b, w) && read(.tab(b.parent), ["pane": w.id])["ok"] as? Bool == true)
    c.secureKeyboardEntry = true
    r.check("手動開啟 Secure Keyboard Entry 時拒絕，讀自己也一樣", b.error(.tab(b.parent), "read", ["pane": w.id]).contains("Secure Keyboard Entry")
            && b.error(.tab(b.parent), "read").contains("Secure Keyboard Entry"))
    c.secureKeyboardEntry = false
    w.surface!.inputHeld = true
    r.check("倒帶中仍可讀（與 inspector read 相同）", read(.tab(b.parent), ["pane": w.id])["ok"] as? Bool == true)
    w.surface!.inputHeld = false
    c.closePane(preview)
    c.closePane(w)
}
