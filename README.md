# LeftBar

English | [繁體中文](README.zh-TW.md)

We used to have battery anxiety. Now we have token anxiety.

LeftBar shows your Claude and Codex subscription usage and reset times in the macOS menu bar. While Claude writes code and Codex runs alongside it, a glance at the top right tells you how much you have used and when it resets.

[![macOS CI](https://github.com/yaoshundennis/leftbar/actions/workflows/ci.yml/badge.svg)](https://github.com/yaoshundennis/leftbar/actions/workflows/ci.yml)

## Install and use

1. On macOS 14 or later, download the `.dmg` from the [latest release](https://github.com/yaoshundennis/leftbar/releases/latest). The same file works on Apple silicon and Intel Macs.
2. If you have an older version, quit it first. Open the disk image and drag `LeftBar.app` into Applications. If Finder asks whether to replace the existing app, choose Replace. Eject the disk image, then open LeftBar from Applications.
3. Install and sign in to the CLI whose usage you want to see. Codex usage loads automatically. To sync through the Claude Code status line, click "Enable Claude sync" in the LeftBar menu, then let Claude Code complete a response. [Codex CLI](https://developers.openai.com/codex/cli) · [Claude Code](https://docs.anthropic.com/en/docs/claude-code/getting-started)

**Upgrading from AIUsage:** the app was renamed, so Finder keeps both copies. If you see "Update Claude sync path", click it once and restart Claude Code. This updates the executable path and keeps your existing status line. Once LeftBar shows usage and sync works, move the old `AIUsage.app` to the Trash. If you want a backup, keep it as a ZIP so that search does not show two app icons. The setup buttons are hidden once sync or live usage is configured.

The download is ad hoc signed. It does not yet have an Apple Developer ID signature or notarization. If macOS says it cannot verify the developer, check the download source and SHA-256 first, then follow Apple's instructions or build from source. [Apple's guide to opening apps safely](https://support.apple.com/en-us/102445)

## Languages

LeftBar supports English, Traditional Chinese, Simplified Chinese, and Japanese. It follows your macOS language and falls back to English. To change only LeftBar, open System Settings > General > Language & Region > Applications, add LeftBar, choose a language, and reopen the app.

All interface text is in one [translation table](Resources/translations.tsv). See [Translating LeftBar](CONTRIBUTING.md#translating-leftbar) to change it or add a language. The Japanese text has not been reviewed by a native speaker, and corrections are welcome.

## Usage data and privacy

- **Codex** usage comes from `account/rateLimits/read` in `codex app-server`. LeftBar does not read `~/.codex/auth.json` directly.
- **Claude** status line sync writes only usage percentages, reset times, and the update time to a local cache. If Claude Code already has a status line, LeftBar backs up the settings and keeps the existing output. The sync setting refers to the app's path, so put the app in its permanent location first.
- **Live Claude usage** must be turned on manually. It reads the Claude Code access token from the macOS Keychain and queries an undocumented Anthropic endpoint. When the token expires, the Claude Code CLI's `/usage` command tries to renew it in the background, and the CLI handles credential rotation and storage. If the CLI confirms that the sign-in is no longer valid, you can restart Claude Code's official sign-in flow from the menu.

## Build and verify

You need macOS 14 or later and Xcode or Command Line Tools with Swift 6 support.

```sh
git clone https://github.com/yaoshundennis/leftbar.git
cd leftbar
./scripts/build-app.sh
open dist/LeftBar.app
```

Run the built-in self-test and verify the local signature:

```sh
./dist/LeftBar.app/Contents/MacOS/LeftBar --self-test
codesign --verify --deep --strict dist/LeftBar.app
```

To build only the installer, run `./scripts/build-release.sh` with the full Xcode toolchain. It adds only a DMG and a SHA-256 checksum file. If you ran `build-app.sh` earlier, `dist/LeftBar.app` stays in place. After you have opened LeftBar from Applications and confirmed that sync works, you can delete that build copy so Spotlight does not show a duplicate icon.

## Uninstall

Quit LeftBar and move `LeftBar.app` to the Trash. If you enabled Claude sync, find the `statusLine` in `~/.claude/settings.json` that points to `LeftBar.app/Contents/MacOS/LeftBar`. If the command contains `--claude-statusline-proxy`, copy the original `statusLine` from the backup file named in that argument over this field. If the command has only `--claude-statusline`, remove the field. Keep the other settings, then restart Claude Code.

## Contribute and report issues

[Releases](https://github.com/yaoshundennis/leftbar/releases) · [Issues](https://github.com/yaoshundennis/leftbar/issues) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

## License

LeftBar is available under the [MIT License](LICENSE). The names Claude and Codex are used to describe the supported services.
