# Agent 狀態與通知設計

## Approach

Claude Code 與 Antigravity 的有效 OSC 7501 回報提供一般狀態。Hook 提供 session、回覆、背景工作與壓縮等資訊。尚無有效 OSC 時，Claude Code 沿用 hook 與畫面提示，Antigravity 沿用 hook。Codex 沿用既有的 OSC 與 session 配對。通知面板、sidebar、`lmux list` 和 `lmux wait` 使用同一分頁的狀態。

### OSC 7501

Ghostty 以原查詢的結尾格式在同一 PTY 回覆能力查詢。Ghostty 標記 OSC 輸出的前景程序群組，lmux 再核對程序歸屬。詳見下列決策。

### A. 壓縮中顯示進行中（lmux 核心）

1. `HookInstaller.events` 加入 `"PreCompact"`、`"PostCompact"`。使用者在 Settings → Hooks 按 Install（舊安裝不完整時顯示 Install）後，lmux 把這 2 個事件寫進 `~/.claude/settings.json`。
2. `PaneAgent` 加一個欄位 `stateBeforeCompaction: AgentState?`：壓縮開始前的狀態；nil 表示目前不是 lmux 標出來的壓縮。
3. `PaneAgent.handle` 的規則：

| 事件（主 agent） | 條件 | 結果 |
|---|---|---|
| `preCompact` | `state` 是 `.idle` 或 `.done` | 記住 `state`，改成 `.running`，不發 alert |
| `preCompact` | 其他狀態（回合中的自動壓縮、等待回應） | 不變 |
| `postCompact` | `stateBeforeCompaction != nil` | 回到記住的狀態，清掉，不發 alert |
| `sessionStart`（`source == "compact"`） | `stateBeforeCompaction != nil` | 同上 |
| `notification`（`idle_prompt`） | `stateBeforeCompaction != nil` | 同上（取代原本「補一個 done + alert」的路徑） |
| `userPromptSubmit`、`stop`、`stopFailure`、`interrupt`、`sessionEnd`、`sessionStart`（非 compact） | — | 清掉 `stateBeforeCompaction`，其餘照原本規則 |
| `userInterrupted()`（lmux 偵測到 Esc） | — | 清掉 `stateBeforeCompaction`，其餘照原本規則 |

   - 還原時只還原**仍是 `.running`** 的 tab（`postCompact`、`sessionStart(compact)`、`idle_prompt` 三者相同）：壓縮期間若已變成等待回應（`needsInput`）或閒置（使用者開始輸入），只清掉記憶、不蓋回去（verify 審查指出原本會藏起要你回應的提示）。
   - `PaneAgent.isCompacting`（公開、唯讀）：`stateBeforeCompaction != nil`。App 的 Esc 偵測靠它（A.6）。

4. 子 agent 的 `preCompact`／`postCompact`（`isSubagent`）不處理。

**A'. 背景子 agent（`subagent-running-state.feature`）**

| 事件（主 agent） | 條件 | 結果 |
|---|---|---|
| `stop` | `background_tasks` 有 `type == "subagent"` 且 `status == "running"` 的項目 | `state = .running`，不發 alert，**不清掉** `activeSubagents` |
| `stop` | 其他（沒有，或只有背景 shell，或子 agent 已結束） | 照原本規則（完成 + alert，清掉 `activeSubagents`） |

- `HookEvent` 新欄位 `runningBackgroundSubagents: Int`：數 `background_tasks` 裡 `type == "subagent"` 且 `status == "running"` 的項目。
- 後續的 `SubagentStop`、`UserPromptSubmit`（task-notification）、最後一個 `Stop` 都照原本規則；未收到相關事件且尚無有效 OSC 時，`idle_prompt` 可依備援規則補成完成。
5. App 端（`App/Sources/LmuxUI/Agent.swift` 的 `processHook`）：主 agent 的 `preCompact` 把 `pane.lastTool` 設成 `"Compacting"`。進行中時 workspace 列第 2 行顯示 `lastTool`（`App/Sources/LmuxUI/Model.swift:241-246` 的 `runningDetail`），所以壓縮期間顯示 `Compacting`，而不是上一個回合的工具。下一個 `PreToolUse` 或 `UserPromptSubmit` 會照原本規則覆蓋或清掉它；壓縮結束（`PostCompact` 或 `SessionStart(compact)`）時，若 `lastTool` 還是 `Compacting` 也會清成 nil（回合中的自動壓縮之後 Claude 可能還沒呼叫工具）。
6. App 端的 Esc 偵測（`Agent.swift` 的 `interruptKeyPressed`）：壓縮中（`pane.agent.isCompacting`，即 lmux 標成 running 的壓縮；回合中的自動壓縮、壓縮結束後都是 false，verify 審查指出原本看 `lastTool` 文字會在回合中壓縮後誤判）按 Esc，在第 2 次檢查（900ms）時視為中斷，tab 改成閒置。原因：**實機確認（2026-11-12 18:10）**壓縮中按 Esc，Claude 會取消壓縮，但 tab 仍顯示 `Compacting`；取消壓縮不寫 transcript 的中斷標記，標題也沒變回 `✳`。限制：Esc 若沒有取消壓縮（例如壓縮其實繼續），tab 會顯示閒置，直到下一個事件。

### B. 通知卡片與反白（plugin，`App/Sources/LmuxNotificationBar/`）

1. `NotificationSummaryRow` 只顯示鈴鐺與未讀數，固定在清單上方（不跟著捲動）；沒有通知時，下方顯示 "No notifications"。
2. 新增 `NotificationCard.swift`，取代 `NotificationListRow`。清單顯示**全部**通知（不再 `dropFirst()`），順序不變：未讀在前、已讀在後，各自由新到舊。第一張卡片換人時，清單自動捲回最上面。
3. 卡片內容：

| 行 | 有任務名稱 | 沒有任務名稱 |
|---|---|---|
| 1 | 任務名稱 + 經過時間 | workspace 名稱 + 經過時間 |
| 2 | workspace 名稱（與第 1 行相同時不顯示） | （不顯示） |
| 3-4 | 訊息，`lineLimit(2)`，尾端截斷 | 同左 |

   - 找 pane：在所有 workspace 的 `panes` 裡找 `id == entry.paneID`（tab 被移到別的 workspace 也找得到）。
   - 任務名稱：pane 的 `titleState.title` 不是空字串時，用 `pane.headerTitle`（與 tab 列、sidebar 相同的清理規則，`Model.swift:278-288`）。否則沒有任務名稱。
   - workspace 名稱：
     1. 含這個 pane 的 workspace（找不到就用 `entry.workspaceID` 的 workspace）有手動名稱（`customTitle` 去掉空白後不是空字串）→ `workspace.title`。
     2. 否則 pane 還在且有 `cwd` → cwd 的資料夾名稱。
     3. 否則 → `entry.title`（通知當時的 workspace 名稱）。
     - 不用 `workspace.title` 的自動名稱：沒有手動名稱時，它就是 focused tab 的任務名稱（`Model.swift:543-551`），會讓卡片顯示另一個 tab 的任務。
   - 訊息：`entry.message`（Claude 最後回覆的第 1 行，最多 200 字，`App/Sources/LmuxUI/Agent.swift:850-852` 的 `firstLine`），用 `plainMessage` 去掉開頭的 Markdown 標記：標題 `#`…`######`、清單與引用 `- `、`* `、`> `、粗體 `**…**`（連同結尾那一組）與空白（含全形空白）；標記可疊加（`## **標題**`），一層一層拿掉。標記後面要有空白才算（`-1 failed`、`*args`、`#65458` 保留）；訊息中間的 `**`（`src/**/*.swift`）保留。
   - 字重：未讀 medium、已讀 regular（沿用現有規則）；未讀有圓點。
4. 反白：只反白**來自 focused tab 的最新一則**通知（`NotificationList` 用 `model.notifications.first { $0.paneID == focusedPaneID }` 找出，傳給卡片的 `highlighted`；同一個 tab 的舊通知不反白，使用者實機回報 2026-11-13）。畫圓角底色，比照 `WorkspaceRow.pillColor`（`App/Sources/LmuxUI/Sidebar.swift:333-337`）：`rowSelected`，視窗非作用中（`controlActiveState == .inactive`）用 `rowSelectedInactive`。沒反白時維持 hover 底色；反白的卡片在 hover 時底色不變。底色左右緣比照 sidebar 列，內縮 `T.Layout.rowInsetX`。
5. 高度：`minHeight(pluginRows:)` 改成 `handleHeight + plugin 列 + 分隔線 + rowHeight（摘要列）+ NotificationCard.maxHeight`。`maxHeight` 用實際字型的行高計算：SF 與 PingFang（中文）取較大值，避免中文內容在最小高度被切掉。

### D. build 版號（`build-version.feature`）

1. `App/scripts/build-id.sh`（新）：印出版號。`git rev-list --count HEAD` 加 `-` 加 `git rev-parse --short HEAD`；`git status --porcelain` 不是空的就加 `-dirty`；不在 git 底下、或 git 不可用時印 `1`。
2. `App/scripts/bundle.sh`（改 1 行）：Info.plist 寫好後，用 PlistBuddy 把 `CFBundleVersion` 設成 `build-id.sh` 的輸出。不動 `CFBundleShortVersionString`（上游版本；`release/package.sh:91-92` 發佈時自己會改寫，不受影響）。
3. `NotificationSummaryRow`（plugin）：讀 `Bundle.main.infoDictionary?["CFBundleVersion"]`，在未讀數左邊用 `rowMeta` 字型、`textTertiary` 顏色顯示；`lineLimit(1)`、`truncationMode(.head)`、低 `layoutPriority`，窄的時候先被截斷；`.help("lmux build <版號>")`。
4. 為什麼用 `git rev-list --count HEAD` 而不是「從 base commit 起算」：base 是上游某個 commit，rebase 之後會變，寫死會錯；總數單調遞增，足以分辨先後。代價：rebase 後同一份程式的數字會變。
5. 為什麼 `dirty` 看 `git status --porcelain`：測試版常在未提交的狀態下 build，要看得出來。代價：`beat/` 文件改動、未追蹤的檔案（例如主 worktree 的 `.claude/`）也算 dirty（未區分）。`CFBundleVersion` 不是點分數字，Apple 建議只用數字；本 repo 只有 `bundle.sh`、`release/package.sh`（發佈時自己覆寫）與通知 bar 讀它。淺層 clone 的 commit 數是淺層的數字（未實測）。

## Key Decisions

1. **壓縮結束回到原本狀態，不發通知。**
   - 理由：壓縮不是一個回合；多一則「完成」通知會干擾。
   - 替代方案：結束時改成完成並發通知。否決：使用者沒要求，而且手動 `/compact` 的人正看著這個 tab。
   - ADR 判斷：容易改回（一行規則）→ 不寫 ADR。
2. **用 `stateBeforeCompaction` 記住原本狀態，而不是一律回到完成。**
   - 理由：閒置的 tab 也可能被壓縮（Claude Code 的 auto 也包含閒置時的壓縮，見 [Hooks reference](https://code.claude.com/docs/en/hooks)）；一律回到完成會把閒置的 tab 標成 ✓。
   - ADR 判斷：不意外、容易改 → 不寫 ADR。
3. **新 hook 靠使用者在 Settings 按 Install 加入，不改自動提示的條件。**
   - 現況：`installedHookIsStale` 只比對 hook 路徑（`App/Sources/LmuxUI/HooksSetup.swift:35-39`）；事件缺少不會提示。但 Settings 會顯示 "Not installed" 與 Install 按鈕（`HooksSetup.swift:48-50`、`SettingsWindow.swift:565-570`）。
   - 理由：改自動提示要多動 `HooksSetup.swift`，並處理「每個路徑只問一次」的記錄（`updateOfferedKey`）。這個 fork 只有一位使用者，按一次 Install 就好。
   - 代價：忘了按時，壓縮狀態不會顯示；只有 Settings 裡看得到提示。
   - ADR 判斷：容易改 → 不寫 ADR。
4. **任務名稱在顯示時讀取，不在通知當下記錄。**
   - 理由：`NotificationEntry` 是 lmux 核心的型別（`App/Sources/LmuxUI/Model.swift:694`）；加欄位要改核心。
   - 代價：tab 換了 session 後，舊通知顯示新的任務名稱。
   - ADR 判斷：容易改 → 不寫 ADR。
5. **卡片取代跑馬燈。**
   - 理由：使用者不想移動滑鼠；一直捲動的跑馬燈會在閒置時持續耗 CPU（未實測多少），而 lmux 的 apptest 有閒置 CPU 檢查。
   - ADR 判斷：UI 選擇，容易改 → 不寫 ADR。
6. **workspace 名稱不用 lmux 的自動名稱。**
   - 理由：見 B.3。使用者選「手動名稱，否則資料夾名稱」。
   - ADR 判斷：容易改 → 不寫 ADR。
7. **訊息維持 lmux 現有的「回覆第 1 行」。**
   - 理由：改成多行要改 `Agent.swift` 的 `firstLine`，會一起改到 sidebar 第 2 行與系統通知。使用者的回覆第 1 行就是結論，資訊量足夠。
   - ADR 判斷：容易改 → 不寫 ADR。

8. **以每次前景執行判定回報歸屬。** 能力查詢回覆只代表終端機支援 OSC 7501。macOS PTY 提供當下的前景程序群組。Ghostty 在讀取每批資料前後檢查群組，並在解析前標記該批輸出。觀察到前景群組更替後，直到讀取佇列排空前，暫存輸出的歸屬視為不明。控制序列跨越歸屬不同的兩批資料時也視為不明。lmux 只用 `app` 決定路由，再核對輸出記錄的前景群組與執行中的程序，沿用下述退出例外。歸屬不明時沿用既有狀態來源，收到可歸屬的回報後再由 OSC 更新常規狀態。
9. **界定退出與更替的行為。** `clear`、程序退出或前景程序更替時，解除 OSC 歸屬及該次執行尚未完成的通知配對。程序退出後，只允許一次在退出前已記錄、可歸屬於原執行的 `done` 或 `error` 結尾回報，且處理時 shell 已取回前景、沒有後續工作接手。同名 agent 重新啟動也視為新執行。已確認的待查看結果在原程序退出或回報 `idle` 時保留。中斷或退出使進行中、等待回應回到閒置時，靜默更新。

   同一次執行的退出或 `SessionEnd` 保留已接受的完成，待原互動 shell 取回前景後處理。OSC `clear` 保留已顯示的結果，並使未發布的結果與可判定早於清除的 hook 失效。UI Clear Status、確認中斷及 session 清除同樣建立失效界線。Hook 送出時間與 OSC 觀察時間以原始數值比較；仍在 PTY 等候解析的資料沒有可用的發出時間。
10. **每次等待或完成各有一筆通知。** 用 pane、執行識別、回合和狀態轉換追蹤通知 ID。有效 OSC 回報離開 `blocked`，或已配對的 hook 確認該次等待已結束，都會解除這次等待。若連續兩次回報 `blocked`，同一回合的 hook 提供不同的請求識別時，即可辨認第二次等待，即使中間沒有 `working`。同一請求重送沿用原通知。單靠按鍵或無法配對的同類 `blocked`，一律保留目前的等待，因此只靠 OSC 仍可在有明確狀態轉換時辨認下一次等待。

   Hook 先到且已建立通知時，對應的 OSC 回報沿用該 ID。OSC 先到時先顯示基本訊息，後續 hook 若能唯一對應該次轉換，按 ID 更新通知列表文字，保留讀取狀態與時間，且只發送一次桌面通知。配對時考慮已解除的等待與上一回合。若 session、回合與請求識別不足以排除較早的請求，保留原通知文字。舊通知已移除時，晚到細節直接略過。
11. **保留 hook 提供的特殊狀態。** 用量限制等待、背景子 agent 延續的工作和已有的壓縮狀態，依其現行業務條件解除。一般的 `idle` 或 `done` 不會提早清除這些狀態。主回合完成若被背景工作延後，保留該次完成，待背景工作結束後再發布。

   Claude 已有 hook session、但該回合只由 OSC 辨識開始時，等待主回合 Stop 逾 3 秒可先更新 tab 與 `lmux wait` 的完成狀態。晚到的主回合 Stop 確認沒有背景工作後才發出完成通知。若 Stop 列出背景子 agent，tab 恢復進行中，等最後一個結束再發出通知並登記指令。已收到開始 hook 的回合，仍可在 Stop 遺失時發出基本完成通知。

   若開始 hook 較晚抵達，且執行、session 與時間界線都能配對，將它補入已觀察到的回合。保留已暫存的完成與通知識別。用量限制的開始與解除各自更新限制狀態，已接受的完成仍等其餘條件解除後發布。
12. **Claude 指令交接以回合為單位登記。** 先保存主回合 `Stop` hook 的 session、逐字稿位置和回覆資料。每次收到主回合 `Stop`，或同一回合進入有效完成狀態時，都檢查是否已取得該回合的 `Stop` 資料，以及該回合是否已有效完成。兩者齊備時登記一次，讓「待確認指令」顯示該回合的 `lmux-command` 與 Beat Handoff 項目各一次。這項檢查也在最後一個背景子 agent 結束後進行。回合取消、下一回合開始、session 切換或程序更替時清除未配對的資料。
13. **保留尚未收到有效 OSC 回報時的狀態路徑。** Claude Code 繼續用 hook 與畫面提示，Antigravity 繼續用 hook。未安裝 hook 時，OSC 仍可提供狀態與基本通知。指令交接與其他需要 session 資料的功能沿用 hook。
14. **判定事件作用後才去重。** 同一程序與 session 的啟動事件可補資料，保留等待、活動識別與通知。已有有效 OSC 時，普通 `idle_prompt` 不會發出完成通知，仍可解除已記錄的壓縮。同一 Antigravity 回合中，送出時間較早的主 `Stop` 無法覆寫已接受的較新 `Stop`。Supersedes：OSC 已生效時，以閒置提醒補發完成的規則。見[歸檔事件規則](../../changes/archive/2026-12-14-osc7501-agent-status/event-policy.md)。
15. **回覆與計時器屬於目前回合。** 回合更新後，舊計時器或晚到的舊回覆不能改寫新狀態。只有等待主 `Stop` 的暫存完成可以由後續新工作取代。已知背景工作、壓縮或用量限制仍會延後發布。

## Components

| 檔案 | 類型 | 改動 |
|---|---|---|
| `Core/Sources/LmuxHooks/HookInstaller.swift` | lmux 原始檔 | `events` 加 2 個事件 |
| `Core/Sources/LmuxHooks/AgentState.swift` | lmux 原始檔 | `stateBeforeCompaction`、公開唯讀的 `isCompacting`、A.3 的規則（只還原仍是 running 的 tab）；A' 的規則；類別說明註解補規則 |
| `Core/Sources/LmuxHooks/HookEvent.swift` | lmux 原始檔 | A'：新欄位 `runningBackgroundSubagents`（使用者 2026-11-12 同意修改）；更正 `PostCompact` 的註解（Claude Code 也送） |
| `App/Sources/LmuxUI/Agent.swift` | lmux 原始檔 | A.5：`preCompact` 時 `lastTool = "Compacting"`，壓縮結束時清掉；A.6：Esc 偵測看 `isCompacting` |
| `Core/Tests/LmuxHooksTests/AgentStateTests.swift` | lmux 測試 | `compaction-running-state.feature` 與 `subagent-running-state.feature` 的狀態機場景 |
| `Core/Tests/LmuxHooksTests/EventParsingTests.swift` | lmux 測試 | `Payloads`（壓縮、背景子 agent 的測試用 payload）；`countsOnlyRunningBackgroundSubagents` |
| `Core/Tests/LmuxHooksTests/InstallerTests.swift` | lmux 測試 | 原本斷言「lmux 不碰使用者自己的 `PreCompact`」（已刪除，PreCompact 現在也是 lmux 的事件）；加升級與降級測試，驗證使用者的項目保留 |
| `Core/Tests/LmuxTranscriptTests/TranscriptIndexTests.swift` | lmux 測試 | 1 行 `as [String]`（Swift 6.4.2 type-check 逾時，與功能無關） |
| `App/Sources/LmuxNotificationBar/NotificationCard.swift` | plugin（新） | 卡片、反白、任務名稱與 workspace 名稱的取法 |
| `App/scripts/build-id.sh`、`App/scripts/build-id-check.sh` | 腳本（新） | D.1：產生 build 版號；自我檢查（在暫時的 git 專案裡跑） |
| `App/scripts/bundle.sh` | lmux 原始檔 | D.2：1 行，把 build 版號寫進 Info.plist |
| `App/Sources/LmuxNotificationBar/MessageText.swift`、`App/scripts/message-text-check.swift` | plugin（新） | `plainMessage`：只拿掉開頭的 Markdown 標記；自我檢查（`swiftc` 單獨編譯執行，比照 `plugin-protocol-check.swift`） |
| `App/Sources/LmuxNotificationBar/NotificationBar.swift` | plugin | 摘要列、清單、`minHeight` |

| `scripts/ghostty.patch` 與 `App/Sources/LmuxTerminal/SurfaceView.swift` | 終端機 | 能力查詢、OSC 狀態解析與前景程序歸屬 |
| `App/Sources/LmuxUI/Wait.swift`、`SessionCommandHandoffs.swift` | lmux 原始檔 | 按回合讀取回覆，確認完成後登記指令 |
| `App/Sources/lmux-apptest/NativeProgram.test.swift` | lmux 測試 | 回報與 hook 順序、背景工作、程序更替與通知配對 |
| `App/Sources/LmuxUI/MessageActions.swift`、`Agent.swift`、`Model.swift`、`Controller.swift`、`Core/Sources/LmuxHooks/AgentState.swift` | lmux 原始檔 | Claude Code **本地 shell 指令**（`!`）追蹤：於 `checkClaudeWorkingAfterInput` 先檢查 `screenWorking` 再以獨立 process group（`pgid != parentGroup`）過濾新建的 shell 子行程，透過 `DispatchSource(.exit)`（搭配 `setRegistrationHandler` + `ClaudeProcess.isLive(_:)`）監聽結束後轉為 `.done` 並發通知；收到正式 Claude 主回合 Hook、OSC 7501、中斷、`clearStatus`、重設或關閉 tab 時取消監聽 |

### 測試方式

- A（Core）：`cd Core && swift test`（swift-testing，全部測試）。
- A（App）與 B：`App/scripts/apptest.sh --quick`（回歸）；build `App/build/lmux.app`，使用者依手動驗證紀錄逐項確認 `@e2e` 場景。

### 風險

- **已查證（2026-11-12，Claude Code 2.1.318，完成後手動 `/compact`）**：實際事件順序是 `PreCompact(manual)` → `SessionStart(compact)` → `PostCompact(manual)`。不送 `UserPromptSubmit`，壓縮後不送 `Stop`。所以 A.3 的規則不用改：`SessionStart(compact)` 先到、先結束壓縮，`PostCompact` 之後到、不再改變狀態。來源：scratchpad 的 `compact-probe/events.jsonl`。
- **未查證**：閒置時 `/compact`（沒有先送 prompt）的事件順序，推論與上面相同。
- **已查證（實機，2026-11-12／13）**：壓縮中按 Esc，原本的 Esc 偵測（`App/Sources/LmuxUI/Agent.swift:314-345` 的 `interruptKeyPressed`，看 transcript 的中斷標記或終端機標題）不成立，tab 仍轉圈；已改成看 `isCompacting`（A.6），重測通過。
- **未查證（verify 審查的推論）**：背景子 agent 還在跑、lmux 因延後的 Stop 維持 running 時，Claude 停在輸入框、標題是 `✳`。這時按任何 Esc／Ctrl+C（例如清輸入框），900ms 後 Esc 偵測會把 tab 判成閒置，轉圈消失；之後的 Stop 仍會正確顯示完成並通知。只是中途顯示錯誤。沒有實測，這次不修。
- 壓縮的副作用：`lmux wait --until any` 會因壓縮結束；沒人看的 tab 被壓縮後，「未看」的呼吸提醒會消失（`App/Sources/LmuxUI/Attention.swift:32-37,151-155`）。這次不修。
- `/Applications/lmux.app` 按 Update 會移除這 2 個 hook（`HookInstaller.swift:125-128` 移除 lmux 不再使用的事件）。兩個 build 共用 UserDefaults（bundle id 相同），正式版重開時可能跳出更新提示。
- 目前 `~/.claude/settings.json` 的 lmux hook 指向 worktree 的 `App/build/lmux.app`。重新 build 時，正在用的 lmux 會暫時收不到狀態。
- `Core/Sources/LmuxHooks/HookEvent.swift` 的註解原本說 `PostCompact` 只有 Codex 送，與 Claude Code 現況不符。因為 A' 已經改了這個檔案，順手更正了註解。
- 卡片的 `maxHeight` 用 `NSLayoutManager.defaultLineHeight` 估計 SwiftUI `Text` 的行高，未實測；Task 8 用中文內容確認最後一行沒被切掉。

## History

- 2026-12-14 osc7501-agent-status 導入原生 OSC 狀態，統一回合歸屬與通知配對。
- 2026-12-15 claude-shell-mode-status: 新增 Claude Code 本地 shell 指令（`!`）的獨立 PGID 子行程偵測與 kqueue `NOTE_EXIT` 完成通知。
