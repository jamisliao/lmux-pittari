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

// @feature: worker-tab.feature
// @scenario: 父 tab 未指定 cwd 時繼承父 tab 的工作目錄並透過 list 與 wait 查得歸屬資訊
// @scenario: new-tab 拒絕無效目錄、不合法標題控制字元與超過單一父 tab 數量上限
// @scenario: 無效驗證憑證與無憑證分頁內行程不可取得或行使 Worker tab 歸屬權限
// @scenario: Worker tab 受單層隔離限制，不可反控父 tab、存取共享 Inspector 或逃逸建立新分頁與 workspace
@MainActor
func checkNewTabCommand(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: new-tab"
    let dir = workerDir("with space")
    let file = dir + "/file.txt"
    FileManager.default.createFile(atPath: file, contents: Data())

    b.parent.cwd = dir
    let shown = c.newTab(b.parent, after: b.parent, cwd: "/tmp", select: true)!
    let inherited = b.ask(.tab(b.parent), "new-tab", ["background": true])
    let heir = c.pane(id: inherited["pane"] as? String ?? "")
    r.check("沒給目錄：繼承父 tab 的，不是同格顯示中那個 tab 的", inherited["cwd"] as? String == dir && shown.cwd == "/tmp", "\(inherited)")
    r.check("…插在父 tab 的正後面，顯示中的 tab 沒變",
            b.ws.root.find(b.parent)?.tabs.map(\.id) == [b.parent.id, heir?.id ?? "", shown.id] && isShown(shown))
    if let heir { c.closePane(heir) }
    c.closePane(shown)
    c.selectTab(b.parent)

    let made = b.ask(.tab(b.parent), "new-tab", ["background": true, "cwd": dir, "title": "fix\n\tlogin\u{1B}\u{07}", "command": "echo hi"])
    let w = c.pane(id: made["pane"] as? String ?? "")
    r.check("回應有 workspace、pane、清理後的 title、cwd 與 spawnedBy",
            made["ok"] as? Bool == true && made["workspace"] as? String == b.ws.id && made["title"] as? String == "fix login"
            && made["cwd"] as? String == dir && made["spawnedBy"] as? String == b.parent.id, "\(made)")
    r.check("真的是父 tab 的 Worker tab，藏在後面", w?.spawnedByPaneID == b.parent.id && w.map(isHidden) == true)

    let count = b.ws.panes.count
    r.check("不存在的目錄", b.error(.tab(b.parent), "new-tab", ["cwd": dir + "/nope"]).contains("no such directory"))
    r.check("不是目錄", b.error(.tab(b.parent), "new-tab", ["cwd": file]).contains("no such directory"))
    r.check("相對路徑（CLI 會先展開）", b.error(.tab(b.parent), "new-tab", ["cwd": "relative"]).contains("no such directory"))
    r.check("清完是空的標題", b.error(.tab(b.parent), "new-tab", ["title": "\n\u{1B} "]).contains("title"))
    r.check("以上都沒有開出 tab", b.ws.panes.count == count)

    r.check("標題：折疊空白、去掉 C0／C1／DEL", LmuxController.cleanWorkerTitle(" a \r\n\t b\u{7F}\u{9B}c ") == "a bc")
    r.check("標題：最多 128 字元", LmuxController.cleanWorkerTitle(String(repeating: "字", count: 200))?.count == 128)

    guard let w else { return }
    // 沒有 token 的呼叫靠 tty 認出是哪個 tab：shell 啟動前 tty 上沒有行程。
    _ = await waitFor(15) { b.atPrompt(w) }
    r.check("Worker tab 不能再開 tab", b.error(.tab(w), "new-tab") == LmuxController.workerContained)
    r.check("…拿掉 token 也不行", b.error(.stripped(w), "new-tab") == LmuxController.workerContained)
    r.check("Worker tab 不能開 workspace，不帶指令也不行", b.error(.tab(w), "new-workspace") == LmuxController.workerContained
            && b.error(.stripped(w), "new-workspace") == LmuxController.workerContained)
    c.allowExternalSendAtLaunch = true
    r.check("無效 token：外部送字打開也拒絕", b.error(.forged, "new-tab") == "invalid pane token"
            && b.error(.forged, "new-workspace", ["command": "true"]) == "invalid pane token")
    c.allowExternalSendAtLaunch = false
    r.check("…關閉時也拒絕", b.error(.forged, "new-tab") == "invalid pane token")

    let bare = b.ask(.stripped(b.parent), "new-tab", ["background": true])
    r.check("父 tab 內沒有 token 的行程：開在自己旁邊，但不建立歸屬",
            bare["ok"] as? Bool == true && bare["spawnedBy"] == nil && c.pane(id: bare["pane"] as? String ?? "")?.isWorker == false, "\(bare)")
    r.check("…不能指定別的 tab", b.error(.stripped(b.parent), "new-tab", ["pane": w.id]).contains("another pane"))
    r.check("…不能帶指令", b.error(.stripped(b.parent), "new-tab", ["command": "true"]).contains("allowExternalSend"))
    let outside = b.ask(.outside, "new-tab", ["pane": b.parent.id, "background": true])
    r.check("外部不帶指令維持放行，沒有歸屬", outside["ok"] as? Bool == true && outside["spawnedBy"] == nil)

    if let inspector = await b.openInspector() {
        let made = b.ask(.inspector(inspector), "new-tab", ["pane": b.parent.id, "background": true])
        r.check("Inspector 終端機不帶指令維持放行，沒有歸屬", made["ok"] as? Bool == true && made["spawnedBy"] == nil)
        r.check("…帶指令與外部一樣要 allowExternalSend",
                b.error(.inspector(inspector), "new-tab", ["pane": b.parent.id, "command": "true"]).contains("allowExternalSend"))
        c.closeInspectorTerminal(inspector, restoringFocus: false)
    }

    let elsewhere = c.newWorkspace(cwd: "/tmp", select: false)
    let far = b.ask(.tab(b.parent), "new-tab", ["pane": elsewhere.panes[0].id, "background": true])
    r.check("開到別的 workspace 維持放行，但不建立歸屬", far["ok"] as? Bool == true && far["spawnedBy"] == nil)
    c.closeWorkspace(elsewhere)

    while b.ws.panes.filter({ $0.spawnedByPaneID == b.parent.id }).count < LmuxController.maxWorkers {
        c.newTab(b.parent, after: b.parent, spawnedBy: b.parent, select: false)
    }
    r.check("第 17 個被拒絕並說明上限", b.error(.tab(b.parent), "new-tab", ["background": true]).contains("16"))
    c.defaults.set(true, forKey: "allowCrossPaneSend")
    r.check("allowCrossPaneSend 不放寬上限", b.error(.tab(b.parent), "new-tab", ["background": true]).contains("16"))
    let freed = b.ask(.tab(w), "new-tab", ["background": true])
    r.check("…它讓 Worker tab 可以開 tab，但仍沒有歸屬（深度 1）", freed["ok"] as? Bool == true && freed["spawnedBy"] == nil, "\(freed)")
    c.defaults.removeObject(forKey: "allowCrossPaneSend")
    c.closePane(w)
    let again = b.ask(.tab(b.parent), "new-tab", ["background": true])
    r.check("關掉一個就能再開一個", again["spawnedBy"] as? String == b.parent.id, "\(again)")
    for p in b.ws.panes where p !== b.parent { c.closePane(p) }
}

// @feature: worker-tab.feature
// @scenario: 父 tab 未指定 cwd 時繼承父 tab 的工作目錄並透過 list 與 wait 查得歸屬資訊
@MainActor
func checkWorkerMetadata(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: list and wait"
    let w = c.newTab(b.parent, after: b.parent, title: "review-auth", spawnedBy: b.parent, select: false)!
    let all = (b.ask(.outside, "list")["workspaces"] as? [[String: Any]] ?? []).flatMap { $0["panes"] as? [[String: Any]] ?? [] }
    r.check("list：Worker tab 有 spawnedBy", all.first { $0["id"] as? String == w.id }?["spawnedBy"] as? String == b.parent.id)
    let plain = all.filter { $0["id"] as? String != w.id }
    r.check("list：其他 tab 沒有這個 key", !plain.isEmpty && plain.allSatisfy { !$0.keys.contains("spawnedBy") })
    let answer = c.waitAnswer(w.id), parentAnswer = c.waitAnswer(b.parent.id)
    r.check("wait：有 title 與 spawnedBy", answer["title"] as? String == "review-auth" && answer["spawnedBy"] as? String == b.parent.id, "\(answer)")
    r.check("wait：一般 tab 有 title，沒有 spawnedBy", parentAnswer["title"] is String && !parentAnswer.keys.contains("spawnedBy"))

    // 直接看 socket 上的位元組：CLI 會重新排版，看不出跳脫。
    func raw(_ line: String) async -> String {
        await runProcess("/usr/bin/nc", ["-U", paths.controlSocket], stdin: Data((line + "\n").utf8)).out
    }
    b.parent.cwd = "/private/tmp"
    let list = await raw(#"{"cmd":"list"}"#)
    r.check("list 的路徑沒有 \\/", list.contains("/private/tmp") && !list.contains(#"\/"#), String(list.prefix(200)))
    w.titleState.setManualTitle("a/b")
    let wait = await raw(#"{"cmd":"wait","target":"\#(w.id)","until":"idle"}"#)
    r.check("wait 的標題沒有 \\/", wait.contains("a/b"), wait)
    c.closePane(w)
}
