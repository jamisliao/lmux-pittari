# language: zh-TW
功能: 在底部狀態列與右側 Inspector 查看 Agent 用量和活動
  **底部狀態列**顯示目前的 agent 摘要。
  **右側 Inspector** 在「執行記錄」顯示明細。
  As a 使用 lmux 的開發者
  I want 在同一個視窗看見 agent 狀態、子 agent 與用量週期
  So that 我能判斷進度以及何時恢復可用額度

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/AgentHUDUITests.swift
  場景: 在窄視窗保持主要資訊可讀
    假設 一個 **終端機 tab** 的 agent 正在工作
    當 使用者縮窄視窗
    那麼 **底部狀態列**仍顯示 agent 狀態和模型
    而且 主要資訊的字級維持不變
    而且 使用者仍可在 **右側 Inspector** 查看收起的用量明細

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/AgentHUDUITests.swift
  場景: 切換終端機 tab 時顯示對應的活動
    假設 兩個 **終端機 tab** 有不同的 agent 活動和工具記錄
    當 使用者切換到另一個 tab
    那麼 **底部狀態列**顯示該 tab 的活動
    而且 **右側 Inspector** 顯示該 tab 的活動和工具記錄

  @behavior @happy-path
  # @covered-by: App/Sources/lmux-apptest/AgentHUDTraceTests.swift
  場景大綱: 根據 agent 顯示用量週期
    假設 <產品> 已回報所有適用的 **用量週期**
    當 使用者查看「執行記錄」的用量
    那麼 用量區顯示 <週期> 的已用比例和各自的重置倒數

    例子:
      | 產品        | 週期          |
      | Claude Code | 5 小時與每週  |
      | Codex       | 每週          |

  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/AgentHUDTraceTests.swift
  場景: Antigravity 首版顯示沒有可用配額資料
    假設 目前的 **終端機 tab** 正在使用 **Antigravity**
    當 使用者查看「執行記錄」的用量
    那麼 5 小時和每週兩個 **用量週期** 的已用比例和重置倒數均顯示「無資料」

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxTranscriptTests/AgentQuotaTests.swift
  場景: 重置時間已到但近期用量尚未回報
    假設 已快取的 **用量週期** 到達重置時間
    當 用量尚未收到下一次回報
    那麼 已到期的週期顯示「等待更新」
    而且 仍有效的週期繼續顯示原有數值和重置倒數

  @behavior @error-handling
  # @covered-by: Core/Tests/LmuxTranscriptTests/AgentQuotaTests.swift
  場景: 用量資料或重置時間缺失
    假設 **用量週期** 的已用比例或重置時間缺失
    當 使用者查看用量
    那麼 已收到的有效欄位仍可見
    而且 缺失的欄位顯示「無資料」

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/AgentHUDUITests.swift
  場景: 同帳號的不同配額群組各自顯示用量
    假設 兩個 **終端機 tab** 使用同一個 Codex 帳號，但各自的 **配額群組** 已回報不同的每週用量和重置時間
    當 使用者在兩個 tab 之間切換並查看「執行記錄」
    那麼 每個 tab 顯示自己的配額群組的已用比例和重置倒數

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/StatusLineTelemetryTests.swift
  場景: 無法核對帳號時用量限於回報的 session
    假設 兩個 **終端機 tab** 使用不同的 Claude Code session，且只有第一個 session 回報了 **用量週期**
    而且 lmux 無法核對這兩個 session 的帳號
    當 使用者分別查看兩個 tab 的「執行記錄」
    那麼 第一個 tab 顯示已回報的用量
    而且 第二個 tab 的用量顯示「無資料」

  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/StatusLineTelemetryTests.swift
  場景: 無法辨識目前的配額群組
    假設 目前的 Codex 帳號回報了多個 **配額群組** 的每週用量
    而且 lmux 無法核對目前 agent 所屬的配額群組
    當 使用者查看「執行記錄」的用量
    那麼 每週用量顯示「無資料」

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxHooksTests/SubagentActivityTests.swift
  場景: 依子 agent 顯示狀態、耗時和 token
    假設 同一個 **終端機 tab** 有兩個不同的 **子 agent**
    當 其中一個子 agent 完成並回報用量
    那麼 完成的子 agent 顯示固定的耗時與收到的輸入和輸出 token
    而且 另一個子 agent 的耗時繼續更新
    而且 **底部狀態列** 的進行中數量只計入仍在工作的子 agent

  @behavior @error-handling
  # @covered-by: Core/Tests/LmuxHooksTests/SubagentActivityTests.swift
  場景: 子 agent 的用量只有主回合的總量
    假設 主 agent 已回報總用量，且 **子 agent** 沒有可歸屬的 token 資料
    當 使用者查看該子 agent
    那麼 子 agent 的 token 欄位顯示「無資料」
    而且 已收到的狀態和耗時仍可見

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/AgentHUDUITests.swift
  場景: 等待新事件時倒數從既有資料更新
    假設 畫面已收到 **用量週期** 的重置時間和 **子 agent** 的開始時間
    當 時間經過而沒有新事件
    那麼 畫面從既有時間更新耗時與倒數
    而且 更新畫面不觸發外部指令或重新讀取對話紀錄

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/StatusLineTelemetryTests.swift
  場景: 切換帳號後等待新帳號的用量
    假設 目前帳號已回報 **用量週期**
    當 agent 換到另一個帳號且新帳號尚未回報用量
    那麼 用量區顯示「無資料」

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/StatusLineTelemetryTests.swift
  場景: 重新綁定後收到舊 session 的用量
    假設 一個 **終端機 tab** 已改綁到尚未回報用量的 Claude Code session
    當 舊 session 的 **用量週期** 延遲抵達
    那麼 該 tab 的用量仍顯示「無資料」

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/AgentHUDUITests.swift
  場景: 操作 Inspector 時仍可查看來源 tab
    假設 一個 **終端機 tab** 有可見的活動
    當 使用者將焦點移到 **右側 Inspector** 的「執行記錄」
    那麼 執行記錄仍顯示該終端機 tab 的活動
