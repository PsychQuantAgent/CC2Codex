# CC2Codex

把這台 Mac 上已啟用的 **Claude Code 技能和命令**接到 Codex。開啟「自動同步外掛清單」，App 就會在執行時偵測外掛的新增、更新與停用。原始技能、腳本與參考文件留在原位置。

**[下載「安裝 CC2Codex」0.1.0](https://github.com/PsychQuantAgent/CC2Codex/releases/download/v0.1.0/CC2Codex-0.1.0.zip)**　·　[SHA-256 校驗檔](https://github.com/PsychQuantAgent/CC2Codex/releases/download/v0.1.0/CC2Codex-0.1.0.zip.sha256)　·　[版本說明](https://github.com/PsychQuantAgent/CC2Codex/releases)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/dark.png">
  <img src="docs/light.png" alt="CC2Codex 的示範資料。可依連結狀態或市集篩選，選取外掛後即能查看技能和命令。" width="1100">
</picture>

畫面使用示範資料。左欄顯示 Codex 實際載入的數量，中欄可搜尋外掛和市集，右欄可複製叫用名稱。

## 開始使用

1. 準備 Apple 晶片的 Mac、macOS 15 或以上版本，以及支援本機外掛市集的 [Codex CLI](https://developers.openai.com/codex/cli/)。Claude Code 需已安裝並啟用至少一個使用者層級的外掛。
2. 下載 ZIP 並解壓縮。按兩下「安裝 CC2Codex」。首次安裝使用個人「應用程式」資料夾，之後更新會沿用既有的個人或共用安裝位置。安裝程式會開啟 App，並在沒有同名命令時建立命令列捷徑。
3. 在 App 確認要同步的外掛，按「同步至 Codex」。這會建立本機市集和管理外掛，並由 Codex CLI 加入技能與指令。原本已在 Codex 啟用的同名、同市集技能會沿用原生版本。
4. 開啟新的 Codex 對話，在 CLI 或 IDE 中輸入 $ 選取技能。長清單不一定會完整出現在模型的初始上下文，可在 App 複製完整名稱，或請管理外掛搜尋。

## 兩個開關有什麼不同？

第一個決定**何時更新**，第二個決定**哪些外掛會多出指令**。兩個開關可分開使用，首次安裝預設關閉。

| 左下角的設定 | 打開 | 關閉 |
| --- | --- | --- |
| **自動同步外掛清單** | CC2Codex 開著時追蹤 Claude Code 的外掛新增、版本更新和停用。再次開啟 App 時補上差異。 | 保留現有連結，之後按「同步至 Codex」才更新清單。 |
| **替外掛補上 Codex 指令** | 原本沒有技能或命令的外掛，也會出現在「額外指令」清單中。 | 移除額外指令，保留原有技能與命令。 |

例如，你在 Claude Code 安裝一個新技能，第一個開關會讓 Codex 自動找到它。若某個外掛原本只有語言伺服器，第二個開關會替它加上手動指令，例如 `$swift-lsp:symbols` 可以列出 Swift 檔案內的函式和類別。

只開第二項也可以使用額外指令，日後新增外掛時按「同步至 Codex」即可。兩項都開也不會自動執行 MCP 或掛鉤。

透過命令列開啟兩項設定，請執行 `cc2codex settings --watch on --adapters on`。查詢目前設定可用 `cc2codex settings`。要停用其中一項，把該項設為 `off` 即可。

### 有哪些額外指令？

| 原本的功能 | 在 Codex 裡可以做什麼 |
| --- | --- |
| MCP | 使用 `mcp` 列出工具或呼叫指定工具，支援標準輸入輸出和 HTTPS。每次操作前會詢問。 |
| 命令式掛鉤 | 使用 `hook-事件名稱` 手動執行一次。確認視窗會顯示來源與命令。沒有自動監聽對話事件。 |
| 語言伺服器 | 使用 `symbols` 查詢選定原始碼檔案中的符號。啟動前會詢問，需先安裝對應的語言工具。 |
| 角色指引 | 讀取 `agents/*.md` 的文字供目前對話使用，沒有另啟子代理。 |
| 進度與用量介面 | `progress-bar` 和 `token-weather` 有純文字替代指令，依使用者提供的數字計算，不載入原本的畫面模組。 |

額外指令必須由使用者明確叫用。MCP、掛鉤與語言伺服器的確認只對當次有效，取消後不執行。其他不支援的外掛仍會列在「需另外設定」。詳見[操作範例與限制](docs/adapters.md)。

## 什麼時候需要再同步？

| 變更 | 做法 |
| --- | --- |
| 同名技能的內文、原始腳本或參考文件更新 | 叫用時直接讀取最新的原始檔，不必重新匯入。 |
| 安裝、移除、改名，或變更啟用狀態、命令及技能清單 | 已開啟「自動同步外掛清單」時，App 會更新有差異的技能與指令。也可按「同步至 Codex」或執行 `cc2codex sync`。 |
| Claude Code 停用來源 | 這個外掛的指令會停止提供內容，下次同步時從清單移除。 |
| 希望只在 Codex 暫停某個來源 | 在 App 選取該外掛，按「暫停…」。可在「已停用」恢復。 |
| 已由其他 Codex 市集或原生外掛管理 | 既有外掛的版本由原市集更新，CC2Codex 不替換它。 |

## 在 Codex 裡使用

第一次同步後，管理外掛提供四個技能。可以直接輸入下列提示。

```text
$cc2codex:status 有哪些外掛還沒載入？
$cc2codex:sync 我剛在 Claude Code 裝了新外掛，幫我同步。
$cc2codex:settings 開啟自動同步與自動轉接。
$cc2codex:use 找出產生發行說明的技能，依照它的步驟撰寫草稿。
```

若已有命令列工具，也可以直接安裝這個 GitHub 專案提供的管理外掛。已經由 App 安裝過的人不需要再做一次。

```bash
codex plugin marketplace add PsychQuantAgent/CC2Codex
codex plugin add cc2codex@cc2codex
```

## 命令列

安裝程式會嘗試在 `~/.local/bin/cc2codex` 建立捷徑。如果這個目錄沒有加入 PATH，可直接使用完整路徑。CLI 和 App 共用相同的同步狀態。

```bash
cc2codex status
cc2codex sync --dry-run
cc2codex sync
cc2codex find outline
cc2codex list --json
```

以下使用假設已安裝的 `paper@examples` 為例。`render` 只輸出指引。請勿將輸出傳給 shell 執行。

```bash
cc2codex render paper@examples outline
cc2codex pause paper@examples
cc2codex resume paper@examples
```

## 支援範圍與限制

- 讀取 Claude Code 使用者層級的 `plugins/installed_plugins.json` 和 `settings.json`。專案限定或停用中的外掛不會被提升為全域技能。
- 支援 `skills/…/SKILL.md` 和 `commands/…/*.md`。舊式命令轉為手動叫用的技能。同名命令會加上 `cmd-`，市集名稱衝突時會區分命名空間。以 App 顯示的名稱為準。
- 同步的是文字指引及資源位置。外掛內的 shell 指令、相依套件、第三方服務或 Claude 專用工具可能需要另外調整。載入數量代表 Codex 已辨認這些指令，不能保證每個工作流程都能執行到底。
- 同步時不啟動 MCP 伺服器、掛鉤、語言伺服器或子代理。已有技能或命令的外掛沿用既有的文字指引，不會再為它的每個組件建立額外命令。
- 只同步信任的來源。叫用技能時，原文會交給目前的 Codex 工作階段，後續動作仍受使用者授權與工具權限限制。CC2Codex 不會自行啟動模型對話。
- Codex CLI 的外掛與 app-server 介面可能隨版本變動。若 CLI 不在預設搜尋位置，請使用環境變數 `CC2CODEX_CLI` 指定可執行檔的完整路徑。

## 本機資料與移除

同步使用 Codex 的本機市集功能。預設在 `~/.codex/cc2codex/marketplace` 保存指令名稱、簡介、同步設定、暫停清單和管理紀錄。Codex 會在自己的快取中保存這些指令。Claude Code 和 Codex 的自訂目錄可分別由 `CLAUDE_CONFIG_DIR` 和 `CODEX_HOME` 指定。

移除前先在 App 按「管理連結」→「取消所有連結」，或執行 `cc2codex disconnect --yes`。這只解除 CC2Codex 管理的本機市集與外掛，不移除 Claude Code 原檔和其他 Codex 外掛。之後可刪除 App 及指向它的命令列捷徑。若自行從 GitHub 加入獨立管理外掛，請另外使用 Codex 的外掛管理功能移除。

[建置與驗證](docs/development.md)　·　[回報問題](https://github.com/PsychQuantAgent/CC2Codex/issues)　·　[第三方授權](NOTICE.md)
