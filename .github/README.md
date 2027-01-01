# LiteGauge: a small CPU, memory and disk monitor for the Mac menu bar

**English** · [中文说明](../README.md) · [Full documentation](../README_EN.md)

A native macOS system monitor. CPU, memory and disk sit in the menu bar as three small bars; click for the details.

<p align="center"><img src="../docs/media/menubar.png" width="474" alt="LiteGauge in the menu bar: CPU, memory and disk bars"></p>

<p align="center"><img src="../docs/media/demo-en.gif" width="800" alt="LiteGauge: resource bars in the menu bar and the detail panel"></p>

## Install

Download the DMG from the [latest release](https://github.com/zengtianli/LiteGauge/releases/latest), or with the [GitHub CLI](https://cli.github.com):

```bash
gh release download -R zengtianli/LiteGauge -p '*.dmg'
```

Open the DMG and drag LiteGauge to Applications. macOS 14 or later, Apple Silicon. Signed with a Developer ID and notarized by Apple. The interface is available in English and Chinese.

## What it does

- CPU and memory update every 2 seconds, disk every 60. Sampling pauses while the Mac or its display sleeps.
- Colours change with load, so a glance is enough.
- It can quit idle apps to free memory. Apps are asked to quit, never forced, and you choose which ones are protected.
- `litegauge status --json` and `litegauge watch` print the same readings for scripts.
- With two Macs, the panel can show both side by side. That part reads data from another app of mine, Cadence, and stays empty without it.

[Website](https://litegauge.tianli.cyou/) (Chinese) · [Releases](https://github.com/zengtianli/LiteGauge/releases) · [Report an issue](https://github.com/zengtianli/LiteGauge/issues)

Made by [Tianli Zeng](https://tianli.cyou/en)

MIT license. Swift and AppKit, no third-party runtime dependencies.
