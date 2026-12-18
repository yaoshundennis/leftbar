# AIUsage

AIUsage 在 macOS 選單列顯示 Claude 與 Codex 的訂閱用量和重置時間。

[![macOS CI](https://github.com/yaoshundennis/ai-usage/actions/workflows/ci.yml/badge.svg)](https://github.com/yaoshundennis/ai-usage/actions/workflows/ci.yml)

## 安裝與使用

1. 在 macOS 14 或更新版本上，從 [最新版本](https://github.com/yaoshundennis/ai-usage/releases/latest) 下載 `.dmg`。同一份安裝檔適用於 Apple Silicon 與 Intel Mac。
2. 打開磁碟映像，將 `AIUsage.app` 拖進「應用程式」，再從「應用程式」開啟。
3. 安裝並登入你要查看用量的 CLI。Codex 用量會自動載入。若要透過 Claude Code 的 status line 同步，在 AIUsage 選單按「啟用 Claude 同步」，再讓 Claude Code 完成一次回應。 [Codex CLI](https://developers.openai.com/codex/cli) · [Claude Code](https://docs.anthropic.com/en/docs/claude-code/getting-started)

下載版使用 ad hoc 簽章，尚未取得 Apple Developer ID 簽章或公證。若 macOS 提示無法驗證開發者，請先確認下載來源與 SHA-256，再依 Apple 的說明處理，或從原始碼建置。 [Apple 的 macOS App 安全說明](https://support.apple.com/zh-tw/102445)

## 用量資料與隱私

- **Codex** 透過 `codex app-server` 的 `account/rateLimits/read` 取得用量，不直接讀取 `~/.codex/auth.json`。
- **Claude** 的 status line 同步只將用量百分比、重置時間與更新時間寫入本機快取。如果 Claude Code 已有 status line，AIUsage 會備份設定並保留既有輸出。同步設定會引用 App 所在路徑，請先把 App 放到固定位置。
- **Claude 即時模式** 需手動啟用。它從 macOS 鑰匙圈讀取 Claude Code 的 access token，透過 Anthropic 的未公開介面查詢用量。到期時由 Claude Code CLI 的 `/usage` 在背景嘗試續期，輪替及儲存憑證由 CLI 負責。若 CLI 確認登入失效，可以從選單重新開啟 Claude Code 的官方登入流程。

## 建置與驗證

需要 macOS 14 或更新版本，以及支援 Swift 6 的 Xcode 或 Command Line Tools。

```sh
git clone https://github.com/yaoshundennis/ai-usage.git
cd ai-usage
./scripts/build-app.sh
open dist/AIUsage.app
```

執行內建自我測試與本機簽章驗證：

```sh
./dist/AIUsage.app/Contents/MacOS/AIUsage --self-test
codesign --verify --deep --strict dist/AIUsage.app
```

## 移除

結束 AIUsage，將 `AIUsage.app` 移到垃圾桶。若曾啟用 Claude 同步，請在 `~/.claude/settings.json` 移除 AIUsage 設定的 `statusLine` 欄位。如果原本已有 status line，從同資料夾的 `settings.backup-<日期>.json` 複製原有的 `statusLine` 欄位，保留其他設定。

## 參與與回報

[版本與更新紀錄](https://github.com/yaoshundennis/ai-usage/releases) · [問題回報](https://github.com/yaoshundennis/ai-usage/issues) · [貢獻指南](CONTRIBUTING.md) · [安全性回報](SECURITY.md)

## 授權

本專案採用 [MIT License](LICENSE)。Claude 與 Codex 名稱用於說明支援的服務。
