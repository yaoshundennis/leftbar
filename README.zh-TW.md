# LeftBar 額度君

[English](README.md) | 繁體中文

以前是電池焦慮，現在是 token 焦慮。

LeftBar（額度君）在 macOS 選單列顯示 Claude 與 Codex 的訂閱用量和重置時間。Claude 在寫 code、Codex 在旁邊跑的時候，瞄一眼右上角就知道用到幾 %、幾點重置，不用再點來點去查用量。

[![macOS CI](https://github.com/yaoshundennis/leftbar/actions/workflows/ci.yml/badge.svg)](https://github.com/yaoshundennis/leftbar/actions/workflows/ci.yml)

## 安裝與使用

1. 在 macOS 14 或更新版本上，從 [最新版本](https://github.com/yaoshundennis/leftbar/releases/latest) 下載 `.dmg`。同一份安裝檔適用於 Apple Silicon 與 Intel Mac。
2. 若已有舊版，先結束它。打開磁碟映像，將 `LeftBar.app` 拖進「應用程式」。若 Finder 詢問是否取代同名 App，選「取代」。退出磁碟映像，再從「應用程式」開啟 LeftBar。
3. 安裝並登入你要查看用量的 CLI。Codex 用量會自動載入。若要透過 Claude Code 的 status line 同步，在 LeftBar 選單按「啟用 Claude 同步」，再讓 Claude Code 完成一次回應。 [Codex CLI](https://developers.openai.com/codex/cli) · [Claude Code](https://docs.anthropic.com/en/docs/claude-code/getting-started)

**從 AIUsage 升級**時，舊版與新版檔名不同，Finder 會保留兩份。若看到「更新 Claude 同步路徑」，按一次並重新啟動 Claude Code。這會更新執行檔路徑，保留原本的 status line。確認 LeftBar 用量顯示及同步正常後，將舊的 `AIUsage.app` 移到垃圾桶。若要備份，請壓縮成 ZIP 保存，以免搜尋時出現多個 App 圖示。已設定同步或即時用量時，選單會隱藏啟用按鈕。

下載版使用 ad hoc 簽章，尚未取得 Apple Developer ID 簽章或公證。若 macOS 提示無法驗證開發者，請先確認下載來源與 SHA-256，再依 Apple 的說明處理，或從原始碼建置。 [Apple 的 macOS App 安全說明](https://support.apple.com/zh-tw/102445)

## 語言

LeftBar 支援繁體中文、英文、簡體中文與日文，預設跟著 macOS 的語言，其他語言一律顯示英文。只想改 LeftBar 時，到「系統設定 > 一般 > 語言與地區 > 應用程式」加入 LeftBar 並選擇語言，再重新開啟 App。

所有介面文字都在 [字典對照表](Resources/translations.tsv)，修改方式見 [貢獻指南](CONTRIBUTING.md#修改翻譯)。日文尚未經母語者校對，歡迎回報修正。

## 用量資料與隱私

- **Codex** 透過 `codex app-server` 的 `account/rateLimits/read` 取得用量，不直接讀取 `~/.codex/auth.json`。
- **Claude** 的 status line 同步只將用量百分比、重置時間與更新時間寫入本機快取。如果 Claude Code 已有 status line，LeftBar 會備份設定並保留既有輸出。同步設定會引用 App 所在路徑，請先把 App 放到固定位置。
- **Claude 即時模式** 需手動啟用。它從 macOS 鑰匙圈讀取 Claude Code 的 access token，透過 Anthropic 的未公開介面查詢用量。到期時由 Claude Code CLI 的 `/usage` 在背景嘗試續期，輪替及儲存憑證由 CLI 負責。若 CLI 確認登入失效，可以從選單重新開啟 Claude Code 的官方登入流程。

## 建置與驗證

需要 macOS 14 或更新版本，以及支援 Swift 6 的 Xcode 或 Command Line Tools。

```sh
git clone https://github.com/yaoshundennis/leftbar.git
cd leftbar
./scripts/build-app.sh
open dist/LeftBar.app
```

執行內建自我測試與本機簽章驗證：

```sh
./dist/LeftBar.app/Contents/MacOS/LeftBar --self-test
codesign --verify --deep --strict dist/LeftBar.app
```

若只要製作安裝檔，請使用完整的 Xcode 工具鏈，直接執行 `./scripts/build-release.sh`。打包完成後只會新增 DMG 和 SHA-256 校驗檔。若先前執行過 `build-app.sh`，`dist/LeftBar.app` 仍會保留。確認已從「應用程式」啟動且同步正常後，可移除這份建置副本，避免 Spotlight 顯示重複圖示。

## 移除

結束 LeftBar，將 `LeftBar.app` 移到垃圾桶。若曾啟用 Claude 同步，請在 `~/.claude/settings.json` 找到指向 `LeftBar.app/Contents/MacOS/LeftBar` 的 `statusLine`。若指令含 `--claude-statusline-proxy`，從該參數指定的備份檔複製原本的 `statusLine` 覆蓋此欄位。若指令只有 `--claude-statusline`，移除此欄位。保留其他設定，然後重新啟動 Claude Code。

## 參與與回報

[版本與更新紀錄](https://github.com/yaoshundennis/leftbar/releases) · [問題回報](https://github.com/yaoshundennis/leftbar/issues) · [貢獻指南](CONTRIBUTING.md) · [安全性回報](SECURITY.md)

## 授權

本專案採用 [MIT License](LICENSE)。Claude 與 Codex 名稱用於說明支援的服務。
