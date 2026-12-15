# OSC 7501 回合驗證矩陣

2026-12-14 · f28bde0 · Claude Code · [第七輪驗證](verify.md)

修復前，四個已知問題都能重現。另找到 F30 的第二條觸發路徑。

修復後，六個情境全部通過。Agent 測試通過 251 項，指令面板測試通過 147 項。測試使用相同 App 原始碼與已套用本版 Ghostty 修補的獨立副本。本次未執行完整驗證。

## 第八輪新增的回歸案例

[回合生命週期檢討](turn-lifecycle-review.md)列出各事件的歸屬規則。以下四個案例在修復前均失敗，修復後均通過。

| 問題 | 事件順序 | 驗收條件 |
|---|---|---|
| F32-A | working → done → 三秒內 working | 回合 ID 改變。3.5 秒後仍在執行，wait 仍在等，沒有完成通知。 |
| F32-B | working → done → 三秒內 blocked | 回合 ID 改變。3.5 秒後仍在等待核准，只有一筆等待通知，wait 仍在等完成。 |
| F33 | 未綁定時 blocked → 同前景群組首次 SessionStart(startup) → 再次 blocked | 綁定成功。保留回合、HUD、等待狀態和原通知。 |
| F34 | 舊 Stop 回覆 OLD → working → blocked → 新 Stop 回覆 NEW → done | 等待核准時 CLI 回傳空回覆。完成時只回傳 NEW。 |

F32 兩例都在舊期限後送達一筆早於新回合的 Stop，確認它無法寫入新回覆。F10 先確認兩次等待各有不同通知 ID，再送達第一次等待的核准事件。

## 第七輪固定驗收條件

每列使用獨立的已連線分頁。每一步都檢查狀態、通知及指令，避免最後一個事件遮住先前的錯誤。

| 規則 | 事件順序 | 必須符合 | 修復前實測 |
|---|---|---|---|
| F14 · OneFailure | 1 StopFailure → 2 OSC error | 同一次失敗只通知一次 | 1 筆變 2 筆 |
| F29 · NoEarlyItems | 1 working → 2 done → 3 等三秒 → 4 更新並讀取逐字稿 → 5 Stop 回報背景工作 | 允許暫時完成。背景工作結束前不得公布指令 | 第 4 步出現 2 筆。第 5 步回到執行中 |
| F30-A · CurrentStop | 1 僅 hook 完成上回合 → 2 PreToolUse → 3 working → 4 done → 5 新 Stop | 第 4 步仍須等待。第 5 步保留兩回合通知 | 提早完成，舊通知被覆寫 |
| F30-B · CurrentStop | 同 A，第 2 步改為 PermissionRequest | 同 A | 同樣覆寫。這是新增的測試路徑 |
| 對照組 · CurrentStop | 同 A，第 2 步改為 UserPromptSubmit | 同 A | 通過。保留新舊兩筆通知 |
| F31 · KeepWait | 1 working → 2 blocked → 3 CLI 送出換行，畫面仍有忙碌字樣 → 4 重送 blocked | 保持等待，且只有原本的一筆通知 | 只有一筆，但第 3、4 步都顯示執行中 |

## 重播條件

- 用 App 的原生回報測試建立前景 PTY 和 Claude SessionStart。以控制器注入 hook 及 OSC 狀態。尚未確認真實 Claude CLI 會產生每一種順序。
- F14 在 OSC 首次綁定前送出 StopFailure。
- F29 使用首回合，省略 UserPromptSubmit。在暫時完成後重新寫入含一般指令及 Beat Handoff 的逐字稿，再呼叫 refreshTurns。先確認讀到回覆。只讀取已快取的內容可能漏掉問題。
- F30 上回合依序送 UserPromptSubmit 和 Stop。兩回合分別使用 OLD 和 NEW。比對第一筆通知的 ID 和內容。兩個失敗案例最後只剩 NEW。
- F31 先讓 PTY 程式送出 working 並開始讀取輸入。送出換行後讓畫面顯示 esc to interrupt。等 950 毫秒，再重送同一個 blocked。

## 結案判準

六列已加入 [NativeProgram.test.swift](../../../../App/Sources/lmux-apptest/NativeProgram.test.swift) 的 `checkClaudeSequence`。另測試還原歷史指令，以及新回合清除舊指令。

六列及原有功能測試都必須通過。新順序若違反同一規則，加入該規則的測試。其他違反規格的缺陷仍需追蹤。F25 另以完整套件的記憶體門檻驗證。

## 修復前的模型範圍

TLC 檢查 20 個狀態及 25 個步驟。圖省略 5 個終點自循環。模型依已知程式分支建立，用於選取重播路徑。它沒有窮舉所有排列，也不包含晚到 Stop 的後續處理、跨工作階段、其他 CLI 或 GPU。表格另列實際重播的後續觀察。

```mermaid
stateDiagram-v2
  state "Legend" as legend {
    lg0: Breaks CurrentStop or KeepWait or NoEarlyItems or OneFailure
    lg1: Path to the CurrentStop or KeepWait or NoEarlyItems or OneFailure bug
  }
  class lg0 breaks
  class lg1 bugPath
  s0: 已連線
  s1: 已通知失敗
  s2: 首回合執行中
  s3: 上回合完成
  s4: 等待核准
  s5: 重複通知失敗
  s6: 首回合等 Stop
  s7: 先要求核准
  s8: 先送提示
  s9: 先呼叫工具
  s10: 首回合暫時完成
  s11: 畫面判為執行中
  s12: 已清除舊 Stop
  s13: 沿用舊 Stop
  s14: 等新 Stop
  s15: 以舊 Stop 完成
  s16: 提早顯示指令
  s17: 重送後仍在執行
  s18: 暫時完成
  s19: 未顯示指令
  [*] --> s0
  s0 --> s1: StopFailure
  s0 --> s2: OSC working
  s0 --> s3: 僅 hook 完成
  s1 --> s5: OSC error
  s2 --> s4: OSC blocked
  s2 --> s6: OSC done
  s3 --> s7: PermissionRequest
  s3 --> s8: UserPromptSubmit
  s3 --> s9: PreToolUse
  s4 --> s11: 送出換行且畫面顯示忙碌
  s6 --> s10: 等三秒
  s7 --> s13: OSC working
  s8 --> s12: OSC working
  s9 --> s13: OSC working
  s10 --> s16: 讀取對話
  s11 --> s17: 重送 blocked
  s12 --> s14: OSC done
  s13 --> s15: OSC done
  s14 --> s18: 等三秒
  s18 --> s19: 讀取對話
  classDef breaks fill:#ffecee,stroke:#e72e3b,stroke-width:2.5px,color:#cd2834
  class s0 bugPath
  class s1 bugPath
  class s2 bugPath
  class s3 bugPath
  class s4 bugPath
  class s5 breaks
  class s5 bugPath
  class s6 bugPath
  class s7 bugPath
  class s10 bugPath
  class s11 bugPath
  class s13 bugPath
  class s15 breaks
  class s15 bugPath
  class s16 breaks
  class s16 bugPath
  class s17 breaks
  class s17 bugPath
```
