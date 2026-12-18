# AIUsage

AIUsage 是一款 macOS 選單列工具，集中顯示 Claude 與 Codex 的訂閱用量及重置時間。

## 資料來源

- Codex：透過官方 `codex app-server` 的 `account/rateLimits/read` 讀取，不直接解析或複製 `~/.codex/auth.json`。
- Claude：透過 Claude Code 官方 status line 傳入的 `rate_limits` 欄位，僅把百分比、重置時間及更新時間寫入本機快取。
- 工具不讀取對話正文、其他終端機的輸出、程式碼或客戶資料。背景續期只讀取自己啟動的官方 `/usage` 指令結果，且不保存該完整回應。

Claude status line 用量會在 Claude Code 登入並完成一次模型回應後出現。即時模式讀取 macOS 鑰匙圈中的 Claude Code access token，透過 Anthropic 的相容介面查詢用量。refresh token 的傳送、輪替、鎖定與儲存由 Claude Code CLI 處理。Claude 桌面 App 與 Claude Code CLI 的登入狀態可能不同。

短期 access token 到期或用量查詢收到 HTTP 401 時，會先執行官方 Claude Code 內建的 `/usage` 指令，在背景嘗試續期，再重新讀取 Keychain 並查詢用量。這個本機指令以 safe mode 執行，不呼叫模型、不執行使用者 hooks 或工具，也不開啟登入瀏覽器。需使用支援非互動 `/usage` 的 Claude Code；已在 2.1.289 驗證。CLI 版本或回應格式不相容時，只顯示暫時無法更新並自動重試。

只有缺少登入資料、CLI 明確回報登入失效，或 CLI 在伺服器回傳 invalid_grant 後寫入失效標記時，Claude 區塊才顯示「重新登入 Claude」。網路、逾時、CLI 執行或格式錯誤不會要求登入；續期中斷時不把舊快取當成目前用量顯示。按下後由官方 `claude auth login --claudeai` 開啟瀏覽器並處理登入回呼、憑證儲存；AIUsage 不接收登入碼。登入成功後會自動跳過 30 分鐘的快取重新查詢用量，仍遵守伺服器的 Retry-After。可以取消登入，或在等待五分鐘逾時後重試。

## 建置

需要 macOS 14 或更新版本，以及支援 Swift 6 的 Xcode 或 Command Line Tools。要查詢任一服務的用量，請先安裝對應的 CLI 並在本機登入。 [Claude Code](https://docs.anthropic.com/en/docs/claude-code/getting-started) · [Codex CLI](https://developers.openai.com/codex/cli)

```sh
git clone https://github.com/yaoshundennis/ai-usage.git
cd ai-usage
./scripts/build-app.sh
open dist/AIUsage.app
```

啟動後點選選單列的用量文字，再按「啟用 Claude 同步」。如果 Claude 已有其他 status line，工具會先備份設定，再用共存代理保留原本輸出並同步用量。請在固定路徑啟動 App，Claude 的 status line 設定會引用該路徑。

## 驗證

```sh
./scripts/build-app.sh
./dist/AIUsage.app/Contents/MacOS/AIUsage --self-test
codesign --verify --deep --strict dist/AIUsage.app
```

## 移除

刪除 `AIUsage.app` 即可移除 App。若曾啟用 Claude 同步，可從 `~/.claude/settings.json` 移除由本工具加入、命令含 `--claude-statusline` 的 `statusLine` 欄位；若原本已有 status line，請以同資料夾的 `settings.backup-<日期>.json` 還原。工具修改設定前一定會先留下這份備份。

## 授權

本專案採用 [MIT License](LICENSE)。Claude 與 Codex 名稱用於說明支援的服務。
