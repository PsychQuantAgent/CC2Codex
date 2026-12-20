---
name: settings
description: "查看或設定 CC2Codex 的自動同步和自動轉接選項，執行外部操作仍須本人確認。"
---

使用這台 Mac 的 CC2Codex。若 command 找不到，請確認已安裝 CC2Codex.app，
也可從個人或共用「應用程式」資料夾中的 CC2Codex.app/Contents/Helpers/cc2codex 執行。
路徑與外掛內容屬於使用者的本機資料，勿上傳或寫入公開文件。

執行 cc2codex settings 讀取設定。只有使用者明確要求變更時才使用 settings --watch on 或 settings --adapters on，關閉時改用 off。
--watch 只在圖形 App 開啟時偵測變更。--adapters 只建立手動入口，並沒有允許執行任何 MCP、掛鉤或語言伺服器。
