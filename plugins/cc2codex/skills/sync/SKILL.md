---
name: sync
description: "同步這台 Mac 上啟用的 Claude Code 技能與命令到 Codex，保留既有原生外掛。"
---

使用這台 Mac 的 CC2Codex。若 command 找不到，請確認已安裝 CC2Codex.app，
也可從個人或共用「應用程式」資料夾中的 CC2Codex.app/Contents/Helpers/cc2codex 執行。
路徑與外掛內容屬於使用者的本機資料，勿上傳或寫入公開文件。

先執行 cc2codex status 確認範圍。使用者要求同步時執行 cc2codex sync。
若只要求查看狀態，停在查詢步驟。同步不啟用 MCP、掛鉤、語言伺服器或子代理。
回報載入與待處理的數量。既有工作階段若未看到新入口，請開啟新的 Codex 對話。
