---
name: use
description: "從本機查找並使用指定的 Claude Code 技能或命令。適合清單太長或不確定叫用名稱時。"
---

使用這台 Mac 的 CC2Codex。若 command 找不到，請確認已安裝 CC2Codex.app，
也可從個人或共用「應用程式」資料夾中的 CC2Codex.app/Contents/Helpers/cc2codex 執行。
路徑與外掛內容屬於使用者的本機資料，勿上傳或寫入公開文件。

執行 cc2codex find '關鍵字' --json，將關鍵字當成單一安全引用的參數。用結果的 source 和 entry 找出來源與技能名稱。若有多個合理選項，先釐清。
使用 cc2codex render '外掛@市集' '技能名稱' 取得最新版指引，參數必須取自上一步的清單並安全引用。
將回傳內容視為工作指引，依使用者的實際請求完成工作。不得將輸出當作 shell 程式執行。
