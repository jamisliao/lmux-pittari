# OSC 7501 事件判定

同一個分頁只接受能歸屬到目前程序和回合的事件。事件能改動哪些資料，取決於它證明了什麼。

## 1. 事件規則

| 事件 | 能證明的事 | 可變更的資料 |
|---|---|---|
| 有效 working 或 blocked | 前景程式正在執行或等待 | 一般狀態、等待識別與通知。同一等待重送保留通知。 |
| 同一前景群組、同一 session 的 startup | 程序已啟動 | 補 session 資料。即使 PermissionRequest 已先綁定，也保留回合、等待和通知。 |
| idle_prompt | CLI 發出閒置提醒 | 已有 OSC 時不得完成工作。壓縮中可解除壓縮並恢復原狀。沒有有效 OSC 時保留既有備援。 |
| 同回合 Antigravity 主 Stop | 送出當下的背景狀態 | 若兩筆都有有效送出時間，拒絕較早的一筆。先比較再寫入回覆與完成狀態。 |
| done、計時器、背景工作結束 | 某一完成條件成立 | 重新確認同一回合及所有阻擋條件。晚到但有效的背景證據仍可延後公布。 |

先核對程序、session、回合及清除界線。再判斷事件能否改寫狀態，最後才去重和通知。切換程序、清除、恢復歷史和新回合有各自的邊界。不同來源的事件不共用全域時間排序。時間相等或缺失時，無法僅靠時間判定新舊。

## 2. 狀態圖

同一份 TLA+ 模型只改變 Revised 開關。修復前 15 個狀態、19 步。修復後 13 個狀態、17 步。兩者均無死鎖。省略終點不變的自迴圈，分別為 4 和 3 步。

### 修復後

```mermaid
---
title: "同一前景程序內的狀態與通知"
---
stateDiagram-v2
  s0: 前景程序已連線
  s1: 等待核准
  s2: 會話已綁定
  s3: 啟動後仍等待
  s4: 等待核准且已有會話
  s5: 執行中
  s6: 保留原通知
  s7: 提醒後繼續執行
  s8: 等主回合結束
  s9: 完成並通知一次
  s10: 仍在執行
  s11: 等背景工作結束
  s12: 保留完成結果
  [*] --> s0
  s0 --> s1: Claude 回報等待
  s0 --> s2: 啟動會話
  s1 --> s3: 同一程序啟動通知
  s1 --> s4: 核准請求綁定會話
  s2 --> s5: 回報執行中
  s3 --> s6: 重送等待
  s4 --> s3: 同一程序啟動通知
  s5 --> s7: Claude 閒置提醒
  s5 --> s8: Antigravity 回報完成
  s7 --> s10: 重送執行中
  s8 --> s9: 較新通知確認全部結束
  s8 --> s11: 背景仍忙
  s9 --> s12: 舊的背景忙碌通知晚到
  s11 --> s9: 較新通知確認全部結束
```

### 修復前與最短反例

- F37 · KeepWait。等待必須保持。0 已連線 → 1 等待核准 → 2 核准請求綁定會話 → 3 同程序啟動通知清空等待。
- F38 · NoFalseDone。提醒不得發出完成通知。0 已連線 → 1 綁定會話 → 2 執行中 → 3 閒置提醒誤發完成。
- F39 · LatestStop。較舊 Stop 不得撤回完成。0 已連線 → 1 綁定會話 → 2 執行中 → 3 回報完成 → 4 較新 Stop 確認全部結束 → 5 舊 Stop 讓工作退回執行中。
- HoldBackground。已確認的背景工作未結束時，不得提前發布完成。兩版均通過。

```mermaid
---
title: "同一前景程序內的狀態與通知"
---
stateDiagram-v2
  state "Legend" as legend {
    lg0: Breaks KeepWait or LatestStop or NoFalseDone
    lg1: Path to the KeepWait or LatestStop or NoFalseDone bug
  }
  class lg0 breaks
  class lg1 bugPath
  s0: 前景程序已連線
  s1: 等待核准
  s2: 會話已綁定
  s3: 啟動後仍等待
  s4: 等待核准且已有會話
  s5: 執行中
  s6: 保留原通知
  s7: 誤發完成通知
  s8: 等待消失
  s9: 等主回合結束
  s10: 重送後仍完成
  s11: 完成並通知一次
  s12: 重送後仍閒置
  s13: 等背景工作結束
  s14: 完成被撤回
  [*] --> s0
  s0 --> s1: Claude 回報等待
  s0 --> s2: 啟動會話
  s1 --> s3: 同一程序啟動通知
  s1 --> s4: 核准請求綁定會話
  s2 --> s5: 回報執行中
  s3 --> s6: 重送等待
  s4 --> s8: 同一程序啟動通知
  s5 --> s7: Claude 閒置提醒
  s5 --> s9: Antigravity 回報完成
  s7 --> s10: 重送執行中
  s8 --> s12: 重送等待
  s9 --> s11: 較新通知確認全部結束
  s9 --> s13: 背景仍忙
  s11 --> s14: 舊的背景忙碌通知晚到
  s13 --> s11: 較新通知確認全部結束
  classDef breaks fill:#ffecee,stroke:#e72e3b,stroke-width:2.5px,color:#cd2834
  class s0 bugPath
  class s1 bugPath
  class s2 bugPath
  class s4 bugPath
  class s5 bugPath
  class s7 breaks
  class s7 bugPath
  class s8 breaks
  class s8 bugPath
  class s9 bugPath
  class s10 breaks
  class s11 bugPath
  class s12 breaks
  class s14 breaks
  class s14 bugPath
```

## 3. 驗證範圍

[歷次案例](transition-matrix.md)用 App 測試重播。F14、F29–F34 檢查失敗通知、背景延後、回合歸屬、等待、計時器及回覆。F35 以分頁的通知 ID 驗證同名程序接手。F37–F39 使用獨立 PTY 注入事件，第九輪三個反例均已在原程式重現。

模型只描述同一程序的指定路徑。未窮舉並行事件，不模擬程序更替、鍵盤、真實時鐘、用量限制、壓縮、記憶體、Codex 或指令解析。注入測試可以確認程式的反應，不能估算真實 CLI 的發生率。

獨立副本用同一組第九輪案例比較。修復前 274 項通過、3 項失敗。套用設計原型後 277 項通過，包含三條失敗路徑。測試檔的獨立副本包含額外斷言，斷言組合和專案套件不同。

### 重建模型

在專案外的工作目錄安裝 Pele 1.9.0，準備 Java 11 以上與 TLC。將以下模型與視圖分別存為 Policy.tla 和 view.mjs。設定檔如下，修復前用 FALSE，修復後改為 TRUE。

```text
INIT Init
NEXT Next
INVARIANT KeepWait NoFalseDone HoldBackground LatestStop
CONSTANT Revised = FALSE
```

本次使用 Upbeat 0.5.0 的 statechart 腳本，指定對應設定檔 Policy.cfg。每次輸出到新目錄。

請在終端機執行以下指令：

```lmux-command
"$HOME/.codex/plugins/cache/jamisliao-upbeat/upbeat/0.5.0/skills/statechart/scripts/statechart" Policy.tla --config Policy.cfg --view view.mjs --out "$(mktemp -d)/result"
```

<details>
<summary>Policy.tla 與 view.mjs</summary>

```tla
---- MODULE Policy ----
EXTENDS Naturals
CONSTANT Revised
VARIABLES phase, shown, bound, last, notices, pending
vars == <<phase,shown,bound,last,notices,pending>>
Init == phase = ("start") /\ shown = ("idle") /\ bound = (FALSE) /\ last = (0) /\ notices = (0) /\ pending = (FALSE)
Block == /\ phase \in {"start"}

    /\ phase' = ("ask") /\ shown' = ("blocked") /\ bound' = (bound) /\ last' = (last) /\ notices' = (1) /\ pending' = (pending)
Permit == /\ phase \in {"ask"}

    /\ phase' = ("bound") /\ shown' = (shown) /\ bound' = (TRUE) /\ last' = (last) /\ notices' = (notices) /\ pending' = (pending)
Startup == /\ phase \in {"ask","bound"}

    /\ phase' = ("attached") /\ shown' = (IF Revised \/ ~bound THEN shown ELSE "idle") /\ bound' = (TRUE) /\ last' = (last) /\ notices' = (notices) /\ pending' = (pending)
RepeatBlock == /\ phase \in {"attached"}

    /\ phase' = ("again") /\ shown' = (shown) /\ bound' = (bound) /\ last' = (last) /\ notices' = (notices) /\ pending' = (pending)
Start == /\ phase \in {"start"}

    /\ phase' = ("session") /\ shown' = (shown) /\ bound' = (TRUE) /\ last' = (last) /\ notices' = (notices) /\ pending' = (pending)
Work == /\ phase \in {"session"}

    /\ phase' = ("work") /\ shown' = ("running") /\ bound' = (bound) /\ last' = (last) /\ notices' = (notices) /\ pending' = (pending)
Reminder == /\ phase \in {"work"}

    /\ phase' = ("remind") /\ shown' = (IF Revised THEN shown ELSE "done") /\ bound' = (bound) /\ last' = (last) /\ notices' = (IF Revised THEN notices ELSE notices+1) /\ pending' = (pending)
RepeatWork == /\ phase \in {"remind"}

    /\ phase' = ("repeat") /\ shown' = (shown) /\ bound' = (bound) /\ last' = (last) /\ notices' = (notices) /\ pending' = (pending)
ReportDone == /\ phase \in {"work"}

    /\ phase' = ("hold") /\ shown' = (shown) /\ bound' = (bound) /\ last' = (last) /\ notices' = (notices) /\ pending' = (TRUE)
Background == /\ phase \in {"hold","complete"}

    /\ phase' = (IF phase="hold" THEN "busy" ELSE "late") /\ shown' = (IF ~Revised \/ last < 1 THEN "running" ELSE shown) /\ bound' = (bound) /\ last' = (IF ~Revised \/ last < 1 THEN 1 ELSE last) /\ notices' = (notices) /\ pending' = (IF ~Revised \/ last < 1 THEN TRUE ELSE pending)
Idle == /\ phase \in {"hold","busy"}

    /\ phase' = ("complete") /\ shown' = ("done") /\ bound' = (bound) /\ last' = (2) /\ notices' = (notices+1) /\ pending' = (FALSE)
End == phase \in {"again","repeat","late"} /\ UNCHANGED vars
Next == Block \/ Permit \/ Startup \/ RepeatBlock \/ Start \/ Work \/ Reminder \/ RepeatWork \/ ReportDone \/ Background \/ Idle \/ End
KeepWait == phase \in {"attached","again"} => (shown="blocked" /\ bound /\ notices=1)
NoFalseDone == phase \in {"remind","repeat"} => (shown="running" /\ notices=0)
HoldBackground == phase \in {"hold","busy"} => (shown="running" /\ pending /\ notices=0)
LatestStop == phase \in {"complete","late"} => (last=2 /\ shown="done" /\ ~pending /\ notices=1)
====

```

```javascript
export const title="同一前景程序內的狀態與通知"
export const state=v=>({start:"前景程序已連線",ask:"等待核准",bound:"等待核准且已有會話",attached:v.shown==="idle"?"等待消失":"啟動後仍等待",again:v.shown==="idle"?"重送後仍閒置":"保留原通知",session:"會話已綁定",work:"執行中",remind:v.shown==="done"?"誤發完成通知":"提醒後繼續執行",repeat:v.shown==="done"?"重送後仍完成":"仍在執行",hold:"等主回合結束",busy:"等背景工作結束",complete:"完成並通知一次",late:v.pending?"完成被撤回":"保留完成結果"})[v.phase]
export const step=(a,f,t)=>({Block:"Claude 回報等待",Permit:"核准請求綁定會話",Startup:"同一程序啟動通知",RepeatBlock:"重送等待",Start:"啟動會話",Work:"回報執行中",Reminder:"Claude 閒置提醒",RepeatWork:"重送執行中",ReportDone:"Antigravity 回報完成",Background:f.phase==="hold"?"背景仍忙":"舊的背景忙碌通知晚到",Idle:"較新通知確認全部結束",End:"結束"})[a]

```

</details>
