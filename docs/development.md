# 建置與驗證

## 本機建置

使用 Xcode 26 或以上版本、支援 Swift 6.2 的工具鏈，以及具備本機市集和 app-server 指令的 Codex CLI。0.1.0 在 Apple 晶片、macOS 27.4、Xcode 27 與 Codex CLI 0.179.0 上實測。

```bash
git clone https://github.com/PsychQuantAgent/CC2Codex.git
cd CC2Codex
swift test
swift build --product cc2codex
/bin/bash scripts/test-codex.sh
/bin/bash scripts/build-app.sh
/bin/bash scripts/build-installer.sh
/bin/bash scripts/check-plugin.sh .build/CC2Codex.app/Contents/Helpers/cc2codex
open .build/CC2Codex.app
```

開發版採用臨時簽章。這種安裝程式可用於驗證封裝，但會拒絕在使用者的應用程式資料夾裝入臨時簽章版。要測試圖形介面，直接開啟建置完成的 App。

## 如何運作

1. `BridgeCore` 從 Claude Code 的使用者設定和安裝紀錄建立清單。只取已啟用的使用者範圍，略過停用的內容、專案範圍和內嵌的參考技能。多行說明以純文字處理，不求值任何內嵌指令。
2. 透過 Codex app-server 的 `config/read` 和 `skills/list` 取得外掛及實際啟用的入口。與原生外掛重疊的入口沿用原版，若有命名衝突則另取名稱。
3. 在 Codex 使用者目錄建立 CC2Codex 專用的本機市集，為每個來源產生極小的技能入口和原生外掛描述檔。入口只含簡介、轉接提示及取得指引的命令，沒有腳本副本或伺服器設定。管理外掛另提供 `status`、`sync`、`settings` 和 `use` 四個技能。
4. 使用 Codex CLI 安裝有差異的外掛，重新查詢載入結果。原始技能內容更新後，`render` 會依目前安裝紀錄重新找到來源。沒有新增或移除入口、名稱或簡介等變動時，重跑不會改寫設定。
5. 同步採用檔案鎖與暫存目錄。失敗時先交換回原市集，嘗試透過 Codex CLI 回復本次操作，再檢查實際的載入結果。若無法完整回復，工具會提示使用者。這不是 Codex 本身提供的跨外掛交易保證。

## 測試範圍

| 層級 | 內容 |
| --- | --- |
| Swift Testing | 44 項。涵蓋識別碼與名稱衝突、停用、原生外掛、指令不求值、同版重跑、同步失敗、安裝與回復。 |
| 隔離環境 | `scripts/test-codex.sh` 在暫存目錄建立虛構資料與獨立的 CODEX_HOME。實際透過 Codex CLI 安裝、更新、暫停、回復及移除，並在其中一個外掛安裝時模擬中斷。 |
| 實機 | 以 ZIP 測試首次安裝、原位更新和同步，核對應用程式、CLI、原有 Codex 設定及 Claude Code 設定，並從安裝位置逐一讀取入口。沒有啟動原外掛的服務或執行其工作流程。另用測試替身驗證每次詢問、取消不啟動、協定回應與設定檔原子替換。 |

本機的 Codex 與 Claude Code 清單、絕對路徑、設定檔、金鑰、產生的市集和公證紀錄都不應加入 Git。示範畫面使用虛構外掛資料。

## 發布

- 先將版本同步到 `Resources/Info.plist` 和 `Bridge.version`，並遞增組建編號。在暫存目錄執行 `cc2codex export-plugin` 產生管理外掛與市集，更新專案中的對應檔案。檢查腳本會比對它們。
- `scripts/release.sh --sign-only` 使用本機 Developer ID Application 簽章，沒有上傳動作。多張憑證可透過 `SIGN_IDENTITY` 指定。
- 設定 `NOTARY_PROFILE` 後，`scripts/release.sh --notarize` 會提交 Apple 公證。先簽署 CLI，然後簽署 App、送公證並附上票證。再以此 App 建置安裝程式，完成安裝程式的簽章與第二次公證。
- 已收到送件編號但等待中斷時，執行 `scripts/release.sh --resume`。腳本會接續已有的申請，視進度完成剩下的封裝與送件。送件狀態未知時先核對紀錄。
- 發布前從最終 ZIP 解壓縮，驗證兩層 App 的簽章、票證、Gatekeeper 和校驗值。以實際的安裝程式驗證更新目標及啟動狀態。僅上傳 ZIP 和對應的 SHA-256 檔案，發布後從公開連結重新下載比對。

## 參考

- [OpenAI 外掛封裝與本機市集](https://developers.openai.com/plugins/build/plugins)
- [Skills 說明與叫用方式](https://learn.chatgpt.com/docs/build-skills)
- [Apple 公證流程](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
