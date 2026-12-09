# OSC 7501 agent 狀態整合

## Approach

在 Ghostty 解析 OSC 7501 查詢時，直接寫回該 tab 的 PTY。回覆以固定內容表示支援，並沿用查詢的結尾格式。狀態回報繼續透過現有的 GhosttyKit callback 傳入 lmux。lmux 將 `claude-code` 和 `antigravity` 路由到對應 agent，並在接受回報前驗證發送端所屬 tab 的前景程序符合該 agent。

## Key Decisions

1. **以每次前景程序的有效回報判定狀態來源。** 成功回覆查詢只代表終端機的能力。收到同一前景程序的首筆有效回報後，OSC 才接手該次執行的常規狀態。程序清除、退出或被下一個前景程序取代時，解除這段關聯。已完成但尚未查看的結果沿用目前退出行為，下一個程序的工作獨立計算。
2. **一個回合的同一次等待或完成只產生一筆通知。** OSC 決定一般狀態，hook 補入可配對的工具名稱、回覆與 session 資料。若 hook 比首筆有效回報先產生通知，之後的對應回報沿用該通知；反向順序也一樣。完成後回到提示列的 idle 回報保留待查看結果；中斷從進行中回到閒置時靜默更新。
3. **保留 hook 提供的特殊狀態。** 用量限制等待、背景子 agent 延續的工作和已有的壓縮狀態，依其現行業務條件解除。一般的 idle 或 done 回報不能提早清除仍有效的等待或工作。
4. **保留尚未收到有效 OSC 回報時的狀態路徑。** Claude Code 繼續用 hook 與畫面提示，Antigravity 繼續用 hook。有效 OSC 回報可在 hooks 未安裝時提供 tab 狀態；session 資料仍由 hook 提供。

這些決策延伸目前每個 tab 的狀態模型，可以分別調整來源順序與配對方式，無需資料遷移或新增公開設定。

## Components

| 元件 | 變更 |
|---|---|
| `scripts/ghostty.patch` | 使用現有 OSC parser 的查詢格式與回覆常數。回覆只含能力宣告，不帶任何回報內容或 session 資料。用 BEL 與 ST 各驗證一次，並確認每次查詢只在原 PTY 收到一筆回覆。 |
| `App/Sources/LmuxUI/Agent.swift` 與 `Core/Sources/LmuxHooks/` | 依 CLI 對應前景程序名稱，處理程序更替與回報歸屬。沿用既有 Codex 路徑和一般程式的狀態路徑。 |
| lmux agent 狀態、通知與等待 | 讓 sidebar、通知、`lmux list` 與 `lmux wait` 讀取相同的狀態。驗證 hook 與 OSC 兩種抵達順序、通知去重、清除、退出與特殊狀態。 |
| 端到端驗證 | 使用隔離 PTY 驗證協商及回報，使用 Claude Code 驗證直接 shell 指令和權限核准，並覆蓋停用標題的情境。驗證 Antigravity 預設協商與 Codex 直接回報。 |
