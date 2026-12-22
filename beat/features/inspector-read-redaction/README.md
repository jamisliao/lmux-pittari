# Inspector 終端機讀取脫敏

`lmux inspector read` 預設在本機遮蔽敏感資訊。語意模型無法完成掃描時，系統會標示降級原因。使用 `--raw` 會略過脫敏。

- [行為規格](inspector-read-redaction.feature)
- [提案](proposal.md)
- [設計](design.md)
- [驗收紀錄](../../changes/archive/2026-12-20-inspector-read-redaction/verify.md)
