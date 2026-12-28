# DroidProxy

<p align="center">
  <img src="logo.png" alt="DroidProxy" width="128">
</p>

A native macOS menu bar app (with a [Windows preview](#windows-preview)) that proxies Claude Code, Codex, Antigravity, GitHub Copilot, Grok, and Mistral authentication for use with [<img src="factory-logo.svg" alt="Factory.ai" height="16">](https://app.factory.ai) Droids. Built on [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI).

https://github.com/user-attachments/assets/d57592a2-3d3e-4ad3-b81a-91da63bb579c

<p align="center">
  <img width="592" height="1119" alt="image" src="https://github.com/user-attachments/assets/2f7e1db6-9167-4d4b-a0a1-cb2e34311623" />
</p>


## Download

Grab the latest release from [Releases](https://github.com/anand-92/droidproxy/releases/latest):

- **DroidProxy-arm64.zip** -- Apple Silicon

Each release also ships a `DroidProxy-arm64.zip.sha256` checksum. Unzip and drag `DroidProxy.app` into your Applications folder. All releases are code-signed and notarized by Apple.

Existing installs update via Sparkle. For the previous three releases, Sparkle can download a small signed patch instead of the full ZIP. If no patch matches or a patch can't be applied, Sparkle uses the full ZIP. You don't need to download `.delta` files yourself.

## Features

- **One-click OAuth auth** -- Claude Code, Codex, and Antigravity login launched from the Settings window, with credential monitoring and automatic OAuth token refresh.
- **GitHub Copilot** -- Sign in through the Settings window, then select up to three models available to your Copilot subscription. Only those selected models are added to Factory's custom-model configuration.
- **Every model, every reasoning level** -- Fable 5.2, Opus 5.6, Sonnet 5.6, Haiku 5.5, GPT 6.3 Astra, GPT 6.2 Sol, GPT 6.1 Terra, GPT 6 Luna, and Gemini models are registered as Factory custom models with their full set of native reasoning levels. Reasoning effort is chosen per session from Droid CLI's model selector; DroidProxy preserves the selection by default and the bundled backend translates it to each provider's native request format.
- **Fast Mode** -- Optional `service_tier=priority` for GPT 6.3 Astra, GPT 6.2 Sol, GPT 6.1 Terra, and GPT 6 Luna. Grok 4.7 Fast is a separate SuperGrok model (`grok-4.7-build-fast`).
- **Persistent effort** -- In Settings → Services → Codex → Model options, enable **Persistent effort** next to GPT 6.3 Astra to override the session effort on Astra 6.3 Responses requests. DroidProxy uses [Codex’s Persistent effort value](https://github.com/openai/codex/blob/547196451d6f22f1cca932183b7d549ab3008a1c/codex-rs/protocol/src/openai_models/reasoning_effort.rs#L36-L37) and adds instructions to keep improving and verifying the result. It supplies a 24-hour deadline, renewed on the next request after 12 hours, and time reminders at five-minute intervals as input grows. This is guidance, not a timeout or a guarantee that Droid keeps running. Without a session ID or prompt cache key, each request gets a fresh deadline. The clock can also restart if history changes (including compaction), the in-memory cache clears, or DroidProxy restarts. May increase token use. Off by default and independent of Fast mode.
- **Usage tracking** -- Claude (5-hour + weekly), Codex (whichever of 5-hour, weekly, or monthly the plan has), SuperGrok (weekly), and Mistral (monthly Vibe and API budgets) quota windows rendered as compact ring-gauge cards in the **OAuth Quota Usage** section of the Settings window. Fetched directly from each provider's OAuth API (no `codex` CLI dependency) and refreshed on demand via the inline refresh button.
- **Mistral** -- Sign in with your Mistral account (the same browser flow as Vibe CLI) or paste a Vibe or Studio API key, with several keys and automatic failover. Mistral Large 4, Medium 3.5, Small 4, and GLM 5.3 / GLM 5.3 Flash (hosted by Mistral) are registered as Factory custom models over Chat Completions. Monthly Vibe and API budgets are read from the (undocumented) `/v1/billing/budget` endpoint and shown as quota rings; the endpoint can return no budget for some keys (HTTP 403/404), in which case no rings appear.
- **Grok Imagine (image gen)** -- With Grok OAuth connected, DroidProxy also forwards OpenAI-compatible image requests (`POST /v1/images/generations` for `grok-imagine-*` models) to `api.x.ai` — no `XAI_API_KEY`. Factory/Droid does not call that endpoint on its own; use the bundled skill below.
- **GPT Image (Codex OAuth)** -- The bundled skill defaults to GPT Image 2.6 Sunburst, with optional Flare, complexity and markup-guided edits. Requests go to `/v1/images/generations` or `/v1/images/edits`, not chat. SVG and GIF output are not available through this backend. Older 2.5 models remain explicitly selectable. No `OPENAI_API_KEY`. See [compatibility](skills/gpt-image/COMPATIBILITY.md).

## Setup

See [SETUP.md](SETUP.md) for authentication and manual Factory configuration instructions. **(OR use the 1-click options in the UI!)**

### Image generation skills

If you have **Grok** and/or **Codex** auth set up in DroidProxy, you can generate images through the same proxy. Grab the skills from this repo:

```bash
# From a clone of this repo, copy into your personal Factory skills
mkdir -p ~/.factory/skills
cp -R skills/grok-imagine ~/.factory/skills/
cp -R skills/gpt-image ~/.factory/skills/
```

Copy the whole GPT skill directory, including its dependency-free Bun helper in `scripts/`. See [`skills/grok-imagine/SKILL.md`](skills/grok-imagine/SKILL.md) and [`skills/gpt-image/SKILL.md`](skills/gpt-image/SKILL.md).

Then in Droid, ask to generate an image (or invoke the skill). Both skills post to `http://localhost:8317/v1/images/generations` with `Authorization: Bearer dummy-not-used`:

- **Grok** — model `grok-imagine-image-2.0`; ThinkingProxy injects your Grok OAuth token and forwards to xAI.
- **GPT** — `gpt-image-2.6-sunburst` requests maximum quality and the largest exact size for a ratio such as `16:9`. Run `bun skills/gpt-image/scripts/image.ts sizes` for the full list. Codex OAuth can return smaller images.

**Requirements:** DroidProxy running, the matching provider connected in Settings. Image gen is separate from chat — selecting “DroidProxy: Grok 4.7” or “DroidProxy: GPT 5.x” alone does not generate images.

## Requirements

- macOS 13.0+ (Ventura or later)
- Apple Silicon 

## Build from source

For new Droid Office worktrees, [`.droid-office.json`](.droid-office.json) runs `node tools/setup-worktree.mjs` to install both npm projects, resolve Swift packages on macOS or restore the .NET solution on Windows, and copies no local files.

The Swift package lives in `src/`, so run `swift` commands from there.

```bash
# Debug build
cd src && swift build

# Release build + signed .app bundle (run from the repo root)
./create-app-bundle.sh

# Preferred dev loop: rebuild the signed .app and relaunch it
./dev-relaunch.sh
```

See [AGENTS.md](AGENTS.md) for the full build, notarization, and release workflow.

## Windows (preview)

A native WinUI 3 app in [`windows/`](windows/) runs the same Go daemon as the [Omarchy build](https://github.com/nikships/droidproxy-omarchy) and manages it from a settings window and the tray. It handles Claude Code, Codex, Antigravity, and Grok accounts, Factory models, quota rings, and remote access. Older daemon builds can still route retired providers outside the Windows app. GitHub Copilot is not supported on Windows yet.

<p align="center">
  <img src="windows/screenshots/overview.png" alt="DroidProxy for Windows: Overview" width="49%">
  <img src="windows/screenshots/providers.png" alt="DroidProxy for Windows: Providers" width="49%">
</p>
<p align="center">
  <img src="windows/screenshots/providers-expanded.png" alt="DroidProxy for Windows: a provider's accounts and models" width="49%">
  <img src="windows/screenshots/network.png" alt="DroidProxy for Windows: Network and remote" width="49%">
</p>

**Requirements:** Windows 10 1809 or later, or Windows 11, on x64. The app ships the Windows App SDK 2.6.5 runtime in its own folder, and the installer installs the [.NET 10 Desktop Runtime](https://dotnet.microsoft.com/download/dotnet/10.0) when it is missing.

**Install:** download `nikships.DroidProxy-win-Setup.exe` from the [`windows-latest` release](https://github.com/nikships/droidproxy/releases/tag/windows-latest) and run it. It installs for the current user into `%LOCALAPPDATA%\nikships.DroidProxy`, with no admin prompt, and adds Start menu and desktop shortcuts. The installer is not code-signed, so SmartScreen warns first: choose **More info**, then **Run anyway**. Closing the window keeps it in the tray. Use **Quit** there to stop the app and the daemon. **Launch at login** in Advanced adds a per-user Run entry for the installed launcher. Uninstall from **Settings > Apps**; accounts and settings in `~\.cli-proxy-api`, `~\.factory` and `~\.local\state\droidproxy` stay.

**Updates:** the installed app checks the `windows-latest` release at launch and then daily, downloads a new version in the background (a delta when it can), and installs it when you choose **Restart to update** in About or **Quit** from the tray. It stops the daemon before the update is applied.

**Build from source:** you need the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0), [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) (`pwsh`), and [Go](https://go.dev/dl/) for the daemon. Run these from the repository root.

```powershell
dotnet build windows/DroidProxy -c Debug -p:Platform=x64
dotnet test windows

# Package: publishes the app, copies in a Windows daemon tree and runs Velopack
dotnet tool install -g vpk --version 1.2.161
pwsh windows/package.ps1 -DaemonRoot <daemon-tree> -Version 0.1.0
```

This writes the installer, update packages and `releases.win.json` to `DroidProxy-Windows/`, which git ignores. To release, run the **Windows Release** workflow from the Actions tab with a version higher than the last one. It builds the daemon tree and uploads everything to the `windows-latest` release, which the installed app updates from. Every Windows release goes to that one release because Velopack's GitHub source reads only the newest ten releases, and the Mac releases would push Windows ones out.

The daemon tree is a folder with three files:

- `bin\droidproxy.exe`: the Go daemon from [droidproxy-omarchy](https://github.com/nikships/droidproxy-omarchy). Build `./cmd/droidproxy` from its `main` branch with `GOOS=windows GOARCH=amd64`.
- `libexec\cli-proxy-api.exe`: from the `windows_amd64` zip of the [CLIProxyAPI release](https://github.com/router-for-me/CLIProxyAPI/releases) named in that repo's `CLIPROXYAPI_VERSION`.
- `share\config.yaml`: that repo's `packaging/config.yaml`.

For UI work without a daemon or real accounts, run the fake daemon in [`windows/tools/`](windows/tools/README.md). [`windows/DroidProxy/AGENTS.md`](windows/DroidProxy/AGENTS.md) describes the layout.

**Known limitations:** unsigned, x64 only so far. Starting a second copy exits quietly instead of focusing the first.

## Project Structure

```
src/
├── Sources/
│   ├── main.swift                   # NSApplication entry point
│   ├── AppDelegate.swift            # App lifecycle, menu bar, settings window, Sparkle updater
│   ├── ServerManager.swift          # cli-proxy-api process control, config merge, auth flows
│   ├── ThinkingProxy.swift          # TCP proxy on :8317 (Anthropic-Beta rewrite, fast mode, Gemini path rewrite)
│   ├── SettingsView.swift           # SwiftUI settings UI
│   ├── DroidProxyModelCatalog.swift # Authoritative catalog of exposed Factory models
│   ├── AuthStatus.swift             # AuthManager: account parsing, expiry, enable/disable
│   ├── AuthDirectoryMonitor.swift   # Debounced watcher on ~/.cli-proxy-api
│   ├── AuthPaths.swift              # Auth directory location constant
│   ├── AppPreferences.swift         # UserDefaults-backed preferences
│   ├── OAuthUsageTracker.swift      # OAuth quota windows for SettingsView
│   ├── OAuthUsageViews.swift        # Compact ring-gauge quota cards
│   ├── CopilotSupport.swift          # Local Copilot API gateway, device login, and selected-model persistence
│   ├── IconCatalog.swift            # NSImage caching for menu-bar / settings icons
│   ├── NotificationNames.swift      # Shared Notification.Name constants
│   ├── LogoView.swift               # Inline-SVG logo used in the settings UI
│   └── Resources/
│       ├── cli-proxy-api            # Bundled CLIProxyAPI binary
│       ├── config.yaml              # Server config (port 8318, localhost)
│       ├── AppIcon.icns             # App icon
│       ├── icon-active.png          # Menu bar icon (active)
│       ├── icon-inactive.png        # Menu bar icon (inactive)
│       ├── icon-claude.png          # Claude service icon
│       ├── icon-codex.png           # Codex service icon
│       ├── icon-copilot.png         # GitHub Copilot service icon
│       ├── icon-gemini.png          # Gemini service icon
│       └── glyph.png                # App glyph
├── Package.swift
├── Package.resolved
└── Info.plist
```

> See [AGENTS.md](AGENTS.md) for a per-file breakdown of what each source file does.

## Stargazers over time
[![Stargazers over time](https://starchart.cc/anand-92/droidproxy.svg?variant=dark)](https://starchart.cc/anand-92/droidproxy)
## License

MIT
