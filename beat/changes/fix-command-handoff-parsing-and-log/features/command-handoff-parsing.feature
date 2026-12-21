# language: zh-TW
功能: 精準擷取待確認指令並記錄指令解析日誌

  作為 使用 lmux 檢視 Claude Code **待確認指令** 的使用者
  我想要 系統排除助理自述與非指令純文字誤判，並在每次解析時留下結構化 **指令解析日誌**
  這樣我就能 只看到真正需要執行的指令，並在日後發生誤判或漏抓時快速追查原因

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift
  場景: 忽略助理自述與系統動作，只保留同一回覆中的正式交接指令
    假設 Claude Code 回覆包含完整的 lmux-command 區塊
    而且 回覆中另有「我會自己跑」或「系統會自己跑」等非交接敘述
    當 系統解析該助理回覆
    那麼 **待確認指令** 應只包含正式交接區塊中的指令
    而且 助理自述段落不應被列為 **指令候選**

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift
  場景: 拒絕把非指令純文字、單一參數賦值與數字量詞列為歧義待查閱
    假設 Claude Code 回覆在交接語句後緊接純中文說明、單一參數賦值或數字量詞並帶有標點
    當 系統解析該助理回覆
    那麼 這些段落不應產生任何 **待確認指令** 或 **指令候選**

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift
  場景: 同句前方有助理自述時仍保留後方真正的舊式指令候選
    假設 Claude Code 回覆在同一段落先描述助理自行執行的動作，再要求使用者輸入反引號內的指令
    當 系統解析該助理回覆
    那麼 **待確認指令** 應擷取後方交給使用者的 **指令候選**

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift
  場景: 解析回覆時產生結構化解析軌跡說明採用與略過依據
    假設 Claude Code 回覆同時包含正式交接區塊與被規則略過的非交接敘述
    當 系統以追蹤模式解析該助理回覆
    那麼 解析軌跡應記錄被採用項目的來源與類型
    而且 解析軌跡應記錄被略過段落的排除原因

  @behavior @happy-path
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDockTests.swift
  場景: 應用程式解析回合回覆後將指令解析日誌寫入本機狀態目錄
    假設 應用程式完成一個 Claude Code 回合的回覆解析
    當 系統將解析結果寫入 **指令解析日誌**
    那麼 本機狀態目錄的日誌檔應新增一筆包含回合識別、擷取筆數與規則決策事件的 JSONL 紀錄
    而且 日誌檔超過大小上限時應自動輪轉且寫入失敗不中斷主流程
