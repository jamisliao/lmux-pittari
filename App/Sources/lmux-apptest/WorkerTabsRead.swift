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
