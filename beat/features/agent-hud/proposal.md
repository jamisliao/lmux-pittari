# Agent HUD

## Why

底部狀態列的字太小。使用者需要從 lmux 看出 agent 是否在工作、子 agent 跑了多久，以及使用量何時重置。

## What Changes

- **底部狀態列**顯示目前終端機 tab 的模型、狀態、執行時間、進行中的子 agent 數和 Context 用量。寬度足夠時顯示用量摘要。主要資訊 16 pt，狀態 15 pt，次要資訊 14 pt。
- **右側 Inspector** 的「執行記錄」顯示本次活動、子 agent、用量與原有的工具記錄。可取得的子 agent 資料包含狀態、執行時間、輸入與輸出 token。
- Claude Code 顯示 5 小時和每週用量，Codex 顯示每週用量。各週期顯示已用比例和重置倒數，缺值時顯示「無資料」。同一帳號的各配額群組各自顯示對應用量。
- Antigravity 首版在「執行記錄」的 5 小時和每週用量欄位顯示「無資料」。真實配額的接入與驗收等到結構化來源確認後另行進行。

## Impact

沿用既有 Agent 遙測、Hook 事件與增量解析。Claude Code 的用量接入依賴 `feat/claude-statusline-telemetry` 的實作。倒數和耗時從快取時間戳計算。HUD 不新增定期啟動 git、python 或 bun 的工作。HTML 預覽屬於另一個 change。
