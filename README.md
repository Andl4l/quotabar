# QuotaBar

**Ultra-slim native macOS menu bar widget to track your AI quotas and API spend in one click.**

No Electron. No browser windows. No Dock icon. Pure Swift (AppKit + SwiftUI) with API keys stored exclusively in **macOS Keychain**.

[![Release](https://img.shields.io/github/v/release/Andl4l/quotabar?style=flat-square&color=d97757)](https://github.com/Andl4l/quotabar/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon-1e1e2e?style=flat-square)](https://andl4l.github.io/quotabar/)
[![License](https://img.shields.io/badge/license-MIT-green?style=flat-square)](LICENSE)

🌐 **Website:** [https://andl4l.github.io/quotabar/](https://andl4l.github.io/quotabar/)

---

## Install

### Homebrew (recommended)

```bash
brew install --cask Andl4l/tap/quotabar
```

### Direct Download (.dmg)

Download the latest **`QuotaBar-1.0.0-arm64.dmg`** from [GitHub Releases](https://github.com/Andl4l/quotabar/releases/latest), drag `QuotaBar.app` into **Applications**, and launch it.

> **First launch note:** QuotaBar is ad-hoc signed without a paid Apple Developer ID. If macOS displays an unidentified developer prompt, right-click `QuotaBar.app` → **Open**, or run:
> ```bash
> xattr -cr /Applications/QuotaBar.app
> ```

---

## Supported Providers

| Provider | What It Tracks | How It Connects |
| :--- | :--- | :--- |
| **Antigravity** | Gemini & Claude/GPT 5-hour and weekly quotas + reset countdowns | Official `agy usage --json` CLI (auto-detected) |
| **OpenRouter** | Remaining credit / limit % (or total spend) | `GET /api/v1/auth/key` (Keychain) |
| **OpenAI API** | Month-to-date org spend vs. your budget | `GET /v1/organization/costs` (Admin key, Keychain) |
| **Anthropic API** | Month-to-date org spend vs. your budget | `GET /v1/organizations/cost_report` (Admin key, Keychain) |
| **DeepSeek API** | Available balance (topped up + bonus) | `GET /user/balance` (Keychain) |

External providers are completely optional — leave their key blank and they stay hidden.

---

## Features

- **Featherweight Native UI:** Pure Swift / AppKit floating frosted-glass panel (`NSVisualEffectView`), `LSUIElement = true` (zero Dock clutter), positioned cleanly below the menu bar.
- **3 Menu Bar Modes:** `Icon`, `Icon + %`, or `%` only with monospaced tabular digits.
- **Low-Quota Alerts:** Optional macOS notification when any tracked bucket drops below `20%`.
- **Configurable Auto-Refresh:** `1m`, `5m`, `15m`, or manual (`Off`), plus instant refresh on click when stale.
- **Launch at Login:** One-click toggle managing a clean user LaunchAgent.
- **Light & Dark Mode:** Follows macOS appearance automatically.
- **Privacy First:** Zero telemetry, zero proxy servers. API keys live only in your local **macOS Keychain**.

---

## Build from Source

Requires macOS 13+ with Xcode Command Line Tools (`swiftc`):

```bash
git clone https://github.com/Andl4l/quotabar.git
cd quotabar
./scripts/build_release.sh
```

This compiles the app, generates the `.icns` icon, ad-hoc signs it, installs `/Applications/QuotaBar.app`, and builds `build/QuotaBar-1.0.0-arm64.dmg`.

## License

MIT © [Andl4l](https://github.com/Andl4l)
