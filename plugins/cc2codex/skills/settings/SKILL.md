---
name: settings
description: "調整外掛清單的更新時機，或讓沒有現成指令的外掛也能在 Codex 叫用。"
---

使用這台 Mac 的 CC2Codex。若找不到命令列工具，請確認已安裝 CC2Codex.app，
也可從個人或共用「應用程式」資料夾中的 CC2Codex.app/Contents/Helpers/cc2codex 執行。
路徑與外掛內容屬於使用者的本機資料，勿上傳或寫入公開文件。

執行 cc2codex settings 讀取設定。只有使用者明確要求變更時才使用 settings --watch on 或 settings --adapters on，關閉時改用 off。
--watch 決定何時更新清單，只在 CC2Codex 開啟時偵測變更。--adapters 決定是否替外掛補上 Codex 指令。關閉只會移除額外指令，保留原始外掛。執行 MCP、掛鉤和語言伺服器仍需每次確認。
