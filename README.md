# QuotaBar

**Lightweight native menu bar (macOS Apple Silicon & Intel) and system tray (Windows 10/11) widget to track your AI quotas and API spend in one click.**

No Electron. No browser windows. Pure Swift (AppKit + SwiftUI) on macOS and native WinForms (.NET 8 single-file) on Windows. API keys stay encrypted locally in **macOS Keychain** or **Windows DPAPI**.

[![Release](https://img.shields.io/github/v/release/Andl4l/quotabar?style=flat-square&color=d97757)](https://github.com/Andl4l/quotabar/releases/latest)
[![Platforms](https://img.shields.io/badge/platforms-macOS%20arm64%20%7C%20x86__64%20%7C%20Windows%20x64-1e1e2e?style=flat-square)](https://andl4l.github.io/quotabar/)
[![License](https://img.shields.io/badge/license-MIT-green?style=flat-square)](LICENSE)

🌐 **Website:** [https://andl4l.github.io/quotabar/](https://andl4l.github.io/quotabar/)

---

## Install

### Homebrew (macOS Apple Silicon & Intel)

```bash
brew install --cask Andl4l/tap/quotabar
```

Homebrew automatically selects `arm64` or `x86_64` for your Mac.

### Direct Downloads (`v1.1.0`)

| Platform | Asset |
| :--- | :--- |
| **macOS Apple Silicon** (M1–M4, macOS 13+) | [`QuotaBar-1.1.0-arm64.dmg`](https://github.com/Andl4l/quotabar/releases/download/v1.1.0/QuotaBar-1.1.0-arm64.dmg) |
| **macOS Intel** (x86_64, macOS 13+) | [`QuotaBar-1.1.0-x86_64.dmg`](https://github.com/Andl4l/quotabar/releases/download/v1.1.0/QuotaBar-1.1.0-x86_64.dmg) |
| **Windows 10 / 11** (x64, standalone) | [`QuotaBar-1.1.0-win-x64.exe`](https://github.com/Andl4l/quotabar/releases/download/v1.1.0/QuotaBar-1.1.0-win-x64.exe) |

> **First launch notes:**
> - **macOS:** Ad-hoc signed without a paid Apple Developer ID. Right-click `QuotaBar.app` → **Open**, or run:
>   ```bash
>   xattr -cr /Applications/QuotaBar.app
>   ```
> - **Windows:** Unsigned standalone `.exe`. If SmartScreen prompts, click **More info → Run anyway**.

---

## Supported Providers

| Provider | What It Tracks | How It Connects |
| :--- | :--- | :--- |
| **Antigravity** | Gemini & Claude/GPT 5-hour and weekly quotas + reset countdowns | Official `agy usage --json` CLI (auto-detected) |
| **OpenRouter** | Remaining credit / limit % (or total spend) | `GET /api/v1/auth/key` |
| **OpenAI API** | Month-to-date org spend vs. your budget | `GET /v1/organization/costs` (Admin key) |
| **Anthropic API** | Month-to-date org spend vs. your budget | `GET /v1/organizations/cost_report` (Admin key) |
| **DeepSeek API** | Available balance (topped up + bonus) | `GET /user/balance` |

External providers are completely optional — leave their key blank and they stay hidden.

---

## Features

- **Native macOS & Windows UI:** Borderless floating panel anchored below the macOS menu bar or above the Windows taskbar tray.
- **3 Menu Bar Modes (macOS):** `Icon`, `Icon + %`, or `%` only with monospaced tabular digits; color-coded gauge tray icon on Windows.
- **Low-Quota Alerts:** Native macOS notifications / Windows tray balloon tips when any tracked bucket drops below `20%`.
- **Configurable Auto-Refresh:** `1m`, `5m`, `15m`, or manual (`Off`), plus instant refresh on click when stale (`>30s`).
- **Start at Login:** LaunchAgent plist on macOS; `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` on Windows.
- **Light & Dark Mode:** Follows OS appearance automatically.
- **Privacy First:** Zero telemetry, zero proxy servers. API keys live exclusively in **macOS Keychain** (`com.andl4l.quotabar`) or **Windows DPAPI** (`%LOCALAPPDATA%\QuotaBar\secrets.dat`).

---

## Build from Source

### macOS (Apple Silicon + Intel DMGs)

Requires macOS 13+ with Xcode Command Line Tools (`swiftc`):

```bash
git clone https://github.com/Andl4l/quotabar.git
cd quotabar
./scripts/build_release.sh
```

This builds and signs both `build/QuotaBar-1.1.0-arm64.dmg` and `build/QuotaBar-1.1.0-x86_64.dmg`, and installs the `arm64` build to `/Applications/QuotaBar.app`.

### Windows (Single-File `.exe`)

Requires the .NET 8 SDK on Windows (or trigger `.github/workflows/build-windows.yml` in GitHub Actions):

```powershell
dotnet publish windows/QuotaBar.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o dist
```

## License

MIT © [Andl4l](https://github.com/Andl4l)
