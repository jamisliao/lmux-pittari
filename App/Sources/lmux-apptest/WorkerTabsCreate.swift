import AppKit
import LmuxHooks
import LmuxTerminal
@testable import LmuxUI

/// 測試用目錄 name（在這次執行的暫存 state dir 底下）。
@MainActor
func workerDir(_ name: String) -> String {
    let url = paths.stateDir.appendingPathComponent("dirs/" + name)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.path
}

// @feature: worker-tab.feature
// @scenario: 父 tab 以背景方式開啟具指定目錄與標題的 Worker tab 且不搶走鍵盤焦點
// @scenario: 父 tab 未指定 cwd 時繼承父 tab 的工作目錄並透過 list 與 wait 查得歸屬資訊
@MainActor
func checkWorkerCreation(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: newTab"
    let a = workerDir("A"), other = workerDir("B")
    b.parent.cwd = a
    let shown = c.newTab(b.parent, after: b.parent, cwd: other, select: true)!
    r.check("佈置：同一格顯示的是另一個目錄的 tab", shown.cwd == other && isShown(shown))

    let w = c.newTab(b.parent, after: b.parent, title: "review-auth", spawnedBy: b.parent, command: "echo hi", select: false)!
    r.check("繼承父 tab 的目錄，不是顯示中 tab 的", w.cwd == a, w.cwd ?? "nil")
    r.check("插在父 tab 的正後面", b.ws.root.find(w)?.tabs.map(\.id) == [b.parent.id, w.id, shown.id])
    r.check("標題鎖定", w.headerTitle == "review-auth" && w.titleState.isManual)
    r.check("記下父 tab", w.spawnedByPaneID == b.parent.id && w.isWorker)
    let state = c.waitState(w.id)
    r.check("剛送出指令：wait 不會把還沒啟動當成閒置",
            state?.state == "idle" && WaitUntil.settled.reached("idle", fresh: state!.fresh, changed: false) == false)
    r.check("指令真的在藏著的 tab 裡執行", await waitFor(15) { b.text(w).contains("\nhi") }, b.text(w))
    _ = sendHook(pane: w.id, hook("SessionStart", session: "title-lock"))
    _ = await waitFor { w.claudeSessionID == "title-lock" }
    r.check("agent 開始 session 後標題仍是指定的", w.headerTitle == "review-auth", w.headerTitle)

    let explicit = c.newTab(b.parent, after: b.parent, cwd: other, select: false)!
    r.check("有指定目錄就用指定的", explicit.cwd == other)
    r.check("沒有指令：不設送出時間，也不是 Worker tab", explicit.lastSentAt == nil && !explicit.isWorker)
    for p in [w, shown, explicit] { c.closePane(p) }
}
