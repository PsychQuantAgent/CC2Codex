---
name: status
description: "列出 Claude Code 外掛在 Codex 的載入狀態，找出尚未同步或需要另外設定的項目。"
---

使用這台 Mac 的 CC2Codex。若 command 找不到，請確認已安裝 CC2Codex.app，
也可從個人或共用「應用程式」資料夾中的 CC2Codex.app/Contents/Helpers/cc2codex 執行。
路徑與外掛內容屬於使用者的本機資料，勿上傳或寫入公開文件。

執行 cc2codex status，若使用者指定外掛，再以 cc2codex find '外掛名稱' --json 查詢該外掛的實際載入名稱。
區分原生、已連結、待同步、停用及需另外設定。這個操作只讀取狀態。
