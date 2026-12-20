# 自動同步與額外指令

先在 App 左下角開啟需要的選項，或使用以下指令。

```bash
cc2codex settings --watch on --adapters on
cc2codex settings
cc2codex status
```

「自動同步外掛清單」控制何時更新。「替外掛補上 Codex 指令」控制要多轉接哪些來源。

`--watch` 讓開著的 App 留意 Claude Code 的使用者設定和安裝清單。它不會在背景另裝服務。若只改原技能內文，下一次叫用會讀到新內容。若直接修改本機檔案而安裝清單沒有變動，新增或改名的指令可使用 `cc2codex sync` 更新。

`--adapters` 用在本來沒有技能和命令的外掛。掃描不會執行外部指令。依原始宣告建立的額外指令會關閉隱含叫用。若同一外掛提供多個服務或事件，名稱可能含有服務名稱或數字。請以 App「手動指令」頁和下列查詢為準。

```bash
cc2codex find 關鍵字
cc2codex render '外掛@市集' '指令名稱'
```

`render` 顯示指引，`invoke` 才會要求執行。執行外部程式或連線到遠端 MCP 時，Mac 上會先出現確認視窗，只允許這次指定的操作。拒絕時不執行。沒有可用的圖形工作階段時不提供自動同意方式。

## 例子

假設你已經有一個名為 outline 的寫作技能，以及提供 Swift 語言服務的 swift-lsp。關掉「替外掛補上 Codex 指令」後，你仍可使用 outline，Claude Code 中的 swift-lsp 也會保留。變動的是 Codex 裡的額外指令，例如 $swift-lsp:symbols 會從清單移除。

## MCP

下面以範例外掛為例。每次呼叫會建立一次連線，完成指定操作後結束。本機支援標準輸入輸出，遠端支援 HTTPS。請先查詢可用工具，再依該服務提供的參數格式呼叫。參數是標準輸入的 JSON 物件，大小上限 64 KiB。

```bash
cc2codex invoke 'example@demo' mcp tools
printf '%s\n' '{"topic":"swift"}' | cc2codex invoke 'example@demo' mcp call lookup --input
```

CC2Codex 不會替服務完成 OAuth 登入、安裝相依工具或從鑰匙圈擷取密碼。若服務宣告需要環境變數，請用自己的憑證管理方式在本機提供。切勿把權杖貼進對話。取消操作、逾時或遇到不明確的回應時，先確認原要求是否生效，再決定是否重試。

## 掛鉤

可把可辨識的命令式掛鉤當成按需指令。它不會監聽 Codex 實際事件，也不會憑空建立工具操作紀錄。執行時會使用選定外掛的原始命令，請在確認視窗核對來源、工作目錄和指令。只對信任的來源按「允許這次」。

```bash
cc2codex invoke 'example@demo' hook-sessionstart run
```

若原始程式需要實際事件資料，可加 `--input` 讀取一個 JSON 物件。掛鉤事件名稱、這次的識別碼和目前工作目錄由 CC2Codex 設定。Claude 專用的條件判斷、畫面模組、背景重新喚醒與持續攔截不會自動套用。

## 語言伺服器

對指定檔案執行一次符號查詢。需有該語言的執行檔，支援的副檔名以外掛宣告為準，檔案上限 1 MiB。語言工具可能讀取原始碼所屬目錄，請只對信任的專案使用。

```bash
cc2codex invoke 'example@demo' symbols Example.swift
```

使用 TypeScript 時，可依需求安裝相容的 Node.js、TypeScript 和 typescript-language-server。若要與全域 npm 隔離，工具會優先查詢 `$CODEX_HOME/cc2codex/tools/typescript/node_modules/.bin` 下的 TypeScript 語言伺服器。沒有設定 CODEX_HOME 時使用 `~/.codex`。CC2Codex 不會自動下載相依套件。

## 角色與介面模組

- 角色指令讀取外掛的 Markdown 指引，不會另開子代理，也不會自動採用角色的工具或權限設定。
- progress-bar 可用 `progress 已完成數 總數` 顯示文字進度，token-weather 可用 `usage 已使用詞元數 上下文容量` 顯示占比。這兩個指令只使用輸入的整數，不會載入原本的畫面模組或推算沒有提供的資訊。
- 無法辨識或不支援的格式會保留在「需另外設定」。指令出現在清單裡代表 Codex 找得到它，服務可用性仍取決於授權、相依工具和服務本身。
