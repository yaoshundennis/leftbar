# 參與 AIUsage 開發

遇到問題或有使用上的建議，請先搜尋 [Issues](https://github.com/yaoshundennis/ai-usage/issues)。回報時附上 AIUsage、macOS 和相關 CLI 的版本，以及重現步驟、預期與實際結果。請先移除帳號資訊、私人路徑和權杖。安全性問題請依 [安全性政策](SECURITY.md) 私下回報。

1. Fork 專案並建立分支。涉及使用流程或資料處理的大改動，可先開 issue 討論。
2. 依 [建置與驗證說明](README.md#建置與驗證) 執行測試。涉及解析或憑證處理時，請使用測試資料，並在 `Sources/AIUsage/SelfTests.swift` 補上對應案例。
3. 向 `main` 開 pull request，說明要解決的問題、變更內容與本機驗證結果。GitHub Actions 會在 Apple Silicon 與 Intel 環境建置和測試。

要從原始碼製作通用安裝檔，請用完整的 Xcode 工具鏈執行 `./scripts/build-release.sh`。`dist/` 會產生 `.dmg` 與對應的 `.sha256`。

參與討論時請遵守 [社群行為準則](CODE_OF_CONDUCT.md)。
