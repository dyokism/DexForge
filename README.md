# DexForge

<p align="center">
  <img src="DexForge.webp" alt="DexForge banner" width="600">
</p>

<p align="center">
  <strong>Background ART app compilation tuned to your SoC with a Material You WebUI.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Version-v4.0.0-d35400?style=for-the-badge&logo=github&logoColor=white" alt="Version">
  <img src="https://img.shields.io/badge/Android-10%2B-ff7300?style=for-the-badge&logo=android&logoColor=white" alt="Android">
  <img src="https://img.shields.io/badge/Root-KSU%20%7C%20APatch%20%7C%20Magisk-e65c00?style=for-the-badge&logo=linux&logoColor=white" alt="Root">
  <img src="https://img.shields.io/badge/License-MIT-4b5563?style=for-the-badge" alt="License">
</p>

## What it does

Android's background app compiler either waits forever to run or turns your phone into a hand warmer when you force it manually. DexForge pins background ART compilation to your SoC's cooler CPU clusters and compiles apps in short, interruptible batches while you charge with the screen off. Foreground app installs stay at full speed.

You don't need terminal commands or config files. Everything lives in a Material You WebUI that picks up your wallpaper colors automatically, and CPU profile changes apply live without a reboot.

## Preview

<p align="center">
  <img src="assets/webui-home.webp" alt="DexForge WebUI Home tab" width="31%">
  <img src="assets/webui-engine.webp" alt="DexForge WebUI Engine tab" width="31%">
  <img src="assets/webui-logs.webp" alt="DexForge WebUI Logs tab" width="31%">
</p>

## Getting started

1. Download `DexForge-v4.0.0.zip` from [Releases](https://github.com/dyokism/DexForge/releases/latest).
2. Flash it in **KernelSU**, **APatch**, **MMRL**, or **Magisk**.
3. Reboot once (KernelSU users can open it right away via hot-install), then tap **WebUI** on the module card.

On Magisk? Tapping **Action** opens the WebUI if you have KsuWebUIStandalone or WebUI-X installed. Otherwise it prints live status and kicks off a manual batch.

## WebUI options

| Option | Default | What it does |
| :--- | :--- | :--- |
| Background CPU pinning | Balanced | `Eco` sticks to the lowest-power cluster, `Balanced` uses all non-Prime cores (up to 4 threads), and `Fast` uses every core. Takes effect immediately without rebooting. |
| Compiler filter | `speed-profile` | `speed-profile` compiles only hot methods from app profiles and keeps storage usage small. `speed` compiles everything ahead of time for faster cold starts at a higher `/data` cost. |
| Target scope | All Apps | `All Apps` compiles your user apps first, then system apps. `User Only` skips system packages. |
| Autonomous idle mode | On | Runs short batches when charging, screen off for 2 minutes, cool, and above your battery floor. Stops right away if you wake the screen. |
| Auto ART cleanup | On | Runs `pm art cleanup` after a finished pass on Android 14+ to clear out old dexopt files. |
| Minimum battery | 50% | Pauses idle runs below this charge level (20% to 90%). |
| Thermal ceiling | 38°C | Stops starting new batches above this battery temperature and aborts active workers at +1°C. |
| Micro-batch size | 3 | How many apps get compiled per cycle before cooling down (1 to 10). |

> [!WARNING]
> Setting the compiler filter to `speed` (full AOT) creates much larger `.odex` and `.art` files on `/data`. Keep at least 1 GB free; DexForge pauses automatically if free space drops below 1024 MB.

## Requirements

| Requirement | Details |
| :--- | :--- |
| Android | Android 10 or newer (API 29 to API 37+) |
| Root | KernelSU, APatch, MMRL, or Magisk v26+ |
| Storage | At least 1024 MB free on `/data` |

## License

Released under the [MIT License](LICENSE).
