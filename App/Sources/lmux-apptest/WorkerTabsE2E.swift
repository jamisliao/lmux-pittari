import AppKit
import LmuxTerminal
@testable import LmuxUI

/// 父 tab 的 shell 執行：派出、等待、送字、讀取、關閉。$1 lmux、$2 輸出目錄。
private let parentScript = #"""
L=$1; OUT=$2
bare() { env -u LMUX_PANE_NONCE -u LMUX_PANE_TOKEN "$@"; }
forged() { env LMUX_PANE_NONCE=forged "$@"; }
made=$("$L" new-tab --background --cwd "$OUT" --title "e2e worker" --cmd "sh '$OUT/worker.sh' '$L' '$OUT' $LMUX_PANE_ID" --json)
printf '%s' "$made" > "$OUT/made.json"
W=$(printf '%s' "$made" | plutil -extract pane raw -o - -)
"$L" wait "$W" --timeout 1 --json > /dev/null 2>&1; echo "early $?" > "$OUT/early.log"
"$L" new-tab --background --title inherits --json > "$OUT/inherit.json"
I=$(plutil -extract pane raw -o - "$OUT/inherit.json")
"$L" wait "$I" --until idle --timeout 10 --json > "$OUT/wait.json"
"$L" list --json > "$OUT/list.json"
i=0; while [ ! -e "$OUT/worker.done" ] && [ $i -lt 100 ]; do sleep 0.2; i=$((i+1)); done
"$L" send --pane "$W" 'echo from-$((40+2))\n'
i=0; while [ $i -lt 50 ]; do "$L" read --pane "$W" > "$OUT/read.txt"; grep -q from-42 "$OUT/read.txt" && break; sleep 0.2; i=$((i+1)); done
for as in bare forged; do
  m=$($as "$L" read --pane "$W" 2>&1); echo "$as read $? $m"
  m=$($as "$L" send --pane "$W" x 2>&1); echo "$as send $? $m"
  m=$($as "$L" close "$W" --force 2>&1); echo "$as close $? $m"
done > "$OUT/tokens.log"
m=$(forged "$L" new-tab --background 2>&1); echo "forged new-tab $? $m" >> "$OUT/tokens.log"
i=0; while [ $i -lt 50 ]; do "$L" close "$I" > /dev/null 2>&1 && break; sleep 0.2; i=$((i+1)); done
i=0; while [ $i -lt 50 ]; do "$L" close "$W" --json > "$OUT/closed.json" 2> "$OUT/close.err" && break; sleep 0.2; i=$((i+1)); done
touch "$OUT/parent.done"
"""#

/// Worker tab 的 shell 執行：每一種逃逸都試一次，有 token 與沒有 token 各一輪。
private let workerScript = #"""
L=$1; OUT=$2; PARENT=$3
try() { name=$1; shift; m=$("$@" 2>&1); echo "$name $? $m"; }
round() {
  try send "$@" "$L" send --pane "$PARENT" x
  try read "$@" "$L" read --pane "$PARENT"
  try close "$@" "$L" close "$PARENT" --force
  try inspector "$@" "$L" inspector read
  try workspace "$@" "$L" new-workspace --background
  try tab "$@" "$L" new-tab --background
}
{ round env; round env -u LMUX_PANE_NONCE -u LMUX_PANE_TOKEN; } > "$OUT/worker.log"
touch "$OUT/worker.done"
"""#

// @feature: worker-tab.feature
// @scenario: 父 tab 以背景方式開啟具指定目錄與標題的 Worker tab 且不搶走鍵盤焦點
// @scenario: 父 tab 未指定 cwd 時繼承父 tab 的工作目錄並透過 list 與 wait 查得歸屬資訊
// @scenario: 父 tab 讀取背景 Worker tab 的終端畫面並可送出後續輸入與控制鍵
// @scenario: 無效驗證憑證與無憑證分頁內行程不可取得或行使 Worker tab 歸屬權限
// @scenario: Worker tab 受單層隔離限制，不可反控父 tab、存取共享 Inspector 或逃逸建立新分頁與 workspace
// @scenario: 已完成的互動式 Agent Worker tab 與已回到閒置 shell 的 Worker tab 可免強制安全關閉並回傳 session 資訊
@MainActor
func checkWorkerEndToEnd(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: end to end"
    let out = workerDir("e2e")
    try? parentScript.write(toFile: out + "/parent.sh", atomically: true, encoding: .utf8)
    try? workerScript.write(toFile: out + "/worker.sh", atomically: true, encoding: .utf8)
    func file(_ name: String) -> String { (try? String(contentsOfFile: out + "/" + name, encoding: .utf8)) ?? "" }
    // 外部送字打開：拿掉 token 的行程只剩 tty 能認出它在哪個 tab。
    c.allowExternalSendAtLaunch = true
    c.select(b.ws)
    // 同一格顯示的是另一個目錄的 tab：父 tab 自己在後面。
    let shown = c.newTab(b.parent, after: b.parent, cwd: workerDir("shown"), select: true)!
    guard let inspector = await b.openInspector() else { return r.check("佈置：Inspector 終端機開得起來", false) }
    c.focusCurrent()
    let home = b.parent.cwd
    let workspaces = c.model.workspaces.count, tabs = b.ws.panes.count
    b.parent.surface!.sendText("sh '\(out)/parent.sh' '\(b.cli)' '\(out)'\n")
    r.check("父 tab 的腳本跑完", await waitFor(60) { FileManager.default.fileExists(atPath: out + "/parent.done") }, b.text(b.parent))
    c.allowExternalSendAtLaunch = false

    let made = b.json(file("made.json"))
    r.check("派出：標題、目錄、父 tab", made["title"] as? String == "e2e worker" && made["cwd"] as? String == out
            && made["spawnedBy"] as? String == b.parent.id, file("made.json"))
    r.check("緊接著 wait：指令還沒啟動也不會誤回閒置（逾時，不是 0）", file("early.log") == "early 1\n", file("early.log"))
    let heir = b.json(file("inherit.json")), waited = b.json(file("wait.json"))
    r.check("沒給目錄：繼承父 tab 的", home != nil && heir["cwd"] as? String == home && heir["cwd"] as? String != shown.cwd, file("inherit.json"))
    r.check("wait --json：title 與 spawnedBy", waited["title"] as? String == "inherits" && waited["spawnedBy"] as? String == b.parent.id, file("wait.json"))
    let listed = ((try? JSONSerialization.jsonObject(with: Data(file("list.json").utf8))) as? [[String: Any]] ?? [])
        .flatMap { $0["panes"] as? [[String: Any]] ?? [] }
    r.check("list --json：只有兩個 Worker tab 有 spawnedBy", Set(listed.filter { $0["spawnedBy"] != nil }.compactMap { $0["id"] as? String })
            == Set([made["pane"], heir["pane"]].compactMap { $0 as? String }), file("list.json"))
    r.check("送字後讀得到結果", file("read.txt").contains("from-42"), file("read.txt"))
    // 看訊息，不只看結束碼：參數寫錯或 Inspector 沒開也會失敗。
    func refusals(_ log: String, _ words: [String]) -> Bool {
        let lines = file(log).split(separator: "\n")
        return lines.count == words.count && zip(lines, words).allSatisfy { !$0.contains(" 0 ") && $0.contains($1) }
    }
    let contained = "this is a worker tab"
    r.check("Worker tab 的 12 次逃逸全部因權限被拒", refusals("worker.log", [
        "allowCrossPaneSend", "worker tabs it opened", "only the tab", contained, contained, contained,
        "allowCrossPaneSend", "worker tabs it opened", "needs the token", contained, contained, contained]), file("worker.log"))
    r.check("父 tab 內沒有 token 的 3 次、token 無效的 4 次全部被拒", refusals("tokens.log", [
        "worker tabs it opened", "allowCrossPaneSend", "needs the token"] + Array(repeating: "invalid pane token", count: 4)), file("tokens.log"))
    let closed = b.json(file("closed.json"))
    r.check("免 --force 關閉並拿到 metadata", closed["closed"] as? Bool == true && closed["pane"] as? String == made["pane"] as? String, file("close.err"))
    r.check("沒有多出 tab 或 workspace，顯示中的 tab 與焦點都沒變", b.ws.panes.count == tabs && c.model.workspaces.count == workspaces
            && isShown(shown) && c.window.firstResponder === shown.surface)
    c.closeInspectorTerminal(inspector, restoringFocus: false)
    c.closePane(shown)
}
