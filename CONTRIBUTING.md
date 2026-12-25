# 參與 LeftBar 開發

遇到問題或有使用上的建議，請先搜尋 [Issues](https://github.com/yaoshundennis/leftbar/issues)。回報時附上 LeftBar、macOS 和相關 CLI 的版本，以及重現步驟、預期與實際結果。請先移除帳號資訊、私人路徑和權杖。安全性問題請依 [安全性政策](SECURITY.md) 私下回報。

1. Fork 專案並建立分支。涉及使用流程或資料處理的大改動，可先開 issue 討論。
2. 依 [建置與驗證說明](README.zh-TW.md#建置與驗證) 執行測試。涉及解析或憑證處理時，請使用測試資料，並在 `Sources/LeftBar/SelfTests.swift` 補上對應案例。
3. 向 `main` 開 pull request，說明要解決的問題、變更內容與本機驗證結果。GitHub Actions 會在 Apple Silicon 與 Intel 環境建置和測試。

要從原始碼製作通用安裝檔，請用完整的 Xcode 工具鏈執行 `./scripts/build-release.sh`。`dist/` 會產生 `.dmg` 與對應的 `.sha256`。

## 修改翻譯

[Resources/translations.tsv](Resources/translations.tsv) 是介面文字的唯一來源。每列是一句話，每欄是一種語言，以 Tab 分隔。

- **改文字**：直接改對應的格子，不用動程式。`{time}` 這類大括號內容會換成實際數值，請原樣保留，位置可以移動。第一欄的代號不要改。
- **新增語言**：在最右邊加一欄，標題填語言代碼（例如 `ko`），再把同一個代碼加進 `Resources/Info.plist` 的 `CFBundleLocalizations`。
- **新增句子**：加一列，並在 `Sources/LeftBar/Localization.swift` 的 `L10nKey` 加上同名代號。

改完執行 `./scripts/build-app.sh` 與 `./dist/LeftBar.app/Contents/MacOS/LeftBar --self-test`。漏翻、欄數不對或大括號內容不一致都會讓測試失敗，並指出是哪一列。

### Translating LeftBar

All interface text lives in [Resources/translations.tsv](Resources/translations.tsv), one row per string and one tab-separated column per language. Edit a cell to change wording, and keep placeholders such as `{time}` as they are. To add a language, add a column headed with its language code and list the same code under `CFBundleLocalizations` in `Resources/Info.plist`. The self-test reports missing translations and mismatched placeholders.

參與討論時請遵守 [社群行為準則](CODE_OF_CONDUCT.md)。
