# AirSync personal fork

Personal fork of [AirSync for Mac](https://github.com/sameerasw/airsync-mac) for personal use.
The licence (MPL-2.0 with Additional Terms, see `LICENSE`) allows modifying and building it for
your own use but **not sharing modified builds in any form**, so built apps are never
shared or published, and CI never uploads one.

## What differs from upstream

| Area | Upstream | Fork |
| --- | --- | --- |
| Bundle ids | `sameerasw.airsync-mac` (+ `.share`, `.widget`) | `com.bhavaygoel.airsync-fork` (+ `.share`, `.widget`) |
| App group | `group.sameerasw.airsync-mac.widget` | `group.com.bhavaygoel.airsync-fork` |
| Display name | AirSync | AirSync Fork |
| Signing team | upstream's team | none; pick your personal team in Xcode |
| Sparkle updates | checks the official appcast | off (`ForkConfiguration.isSparkleUpdaterEnabled`), so an official update can't replace the fork |
| CI | builds and uploads Debug/Release apps | runs tests and an unsigned build on pull requests only |

The fork installs beside the official app. It has its own settings and its own encryption key,
so pair your devices with it again.

## Building on your Mac

1. Open `AirSync.xcodeproj` in Xcode 27 or later (the widget extension targets macOS 27).
2. For the targets `AirSync`, `AirSyncShareExtension` and `AirSyncWidgetExtension`, open
   **Signing & Capabilities** and choose your personal team.
3. Select the **AirSync Self Compiled** scheme and run.

## Keeping up with upstream

```sh
git remote add upstream https://github.com/sameerasw/airsync-mac.git   # once
git fetch upstream
git merge upstream/main
```

## CI and screenshots

`.github/workflows/ci.yml` runs on pull requests: `swift test` for the Swift package at the
repository root (when present), then an unsigned build of the Self Compiled scheme. Tests that
render UI snapshots write PNGs to `$SNAPSHOT_OUTPUT_DIR`; CI pushes them to the
`pr-screenshots` branch (`pr-<number>/<sha>/`) so pull requests can link them. That branch is
never merged.

macOS minutes count 10x against GitHub's free allowance on private repositories, which is why
CI runs only on pull requests and cancels superseded runs.
