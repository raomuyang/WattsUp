# WattsUp

[English](README.md) · [简体中文](README_ZH.md)

WattsUp is a native macOS menu bar power monitor for Apple Silicon Macs. It reads local `powermetrics` hardware telemetry to track live wattage, component power breakdown, cumulative energy, and estimated electricity cost—completely offline.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
![Apple Silicon](https://img.shields.io/badge/Apple-Silicon-orange)
![License](https://img.shields.io/badge/license-MIT-green)

---

## Quick Start

**Requirements:** Apple Silicon Mac (M1 / M2 / M3 / M4 series), macOS 14 (Sonoma) or later.

1. **Install the app:** Download the latest `.dmg` from [Releases](../../releases), open it, and drag **WattsUp.app** into **Applications**.
2. **First launch (unsigned app):** WattsUp is currently ad-hoc signed and not notarized by Apple. If macOS Gatekeeper blocks the first launch, right-click **WattsUp.app** and choose **Open** (or go to **System Settings → Privacy & Security → Open Anyway**), or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/WattsUp.app
   ```
3. **Enable the collector:** Click WattsUp in the menu bar, open **Settings** (gear icon), and click **Install** under **Collector**. After entering your administrator password once, wait a few seconds for the green **Collecting telemetry** indicator to appear.

### Build from Source

```bash
./build.sh
./scripts/package.sh
```

For command-line collector setup and troubleshooting, see [INSTALL.md](INSTALL.md).

---

## Features & Screenshots

### Overview (Dark & Light Mode)

Track average and peak power, cumulative energy (Wh / kWh), estimated electricity cost, and monitoring coverage across **Today**, **7 days**, **30 days**, or **All**. Switch the stacked bar chart between **Power**, **Energy**, and **Cost**, or group usage by **Hardware** domain (CPU / GPU / ANE / DRAM) vs. **By time** of day. Supports system Dark/Light appearance and opens into a resizable standalone window on demand.

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/overview.png" width="380" alt="WattsUp Overview in dark mode" />
      <br /><sub>Overview — Dark Mode</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/overview-light.png" width="380" alt="WattsUp Overview in light mode" />
      <br /><sub>Overview — Light Mode</sub>
    </td>
  </tr>
</table>

### Detail & Electricity Ledger

- **Detail:** Inspect an interactive power waveform (with hover crosshair, true sample minimum/peak, time-weighted average, and per-domain filtering) alongside a **28-day weekday × hour heatmap** to spot recurring load patterns.
- **Ledger:** Review **High-power events** (duration, peak wattage, dominant hardware domain, and recorded energy), check your **month-to-date cost** and **month-end projection** (extrapolated from monitored days in the past 7 days), and export daily totals as **CSV** or **Markdown**.

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/detail.png" width="380" alt="WattsUp Detail waveform and 28-day heatmap" />
      <br /><sub>Detail — Power Waveform & 28-Day Heatmap</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/ledger.png" width="380" alt="WattsUp Ledger monthly cost projection and high-power events" />
      <br /><sub>Ledger — Monthly Projection & High-Power Events</sub>
    </td>
  </tr>
</table>

### Settings & Menu Bar Modes

<table>
  <tr>
    <td align="center" width="48%">
      <img src="docs/images/settings.png" width="360" alt="WattsUp Settings pane" />
    </td>
    <td valign="top" width="52%">
      <ul>
        <li><strong>Data &amp; cache:</strong> Visual breakdown of raw samples, collector logs, rollup cache, and config files, with one-click cache rebuild and Finder shortcut.</li>
        <li><strong>Menu bar styles (3 modes):</strong> Choose between <strong>Watts</strong> (bolt icon + live wattage), <strong>Status dot</strong> (color-coded by load), or <strong>Sparkline</strong> (6-sample mini bar chart).</li>
        <li><strong>Electricity &amp; calibration:</strong> Configure currency, rate per kWh, platform baseline wattage, and interface language (System / English / 简体中文).</li>
        <li><strong>Collector lifecycle:</strong> Set sample retention (7–365 days, default 30) and peak event threshold, truncate logs, or start, stop, update, and uninstall the background service directly from the UI.</li>
      </ul>
    </td>
  </tr>
</table>

---

## How It Works & Accuracy

WattsUp supports two measurement modes, switchable anytime in the dashboard:

### 1. SoC Telemetry (Default — Direct Measurement)
- A lightweight background daemon (`wattsup-daemon`) runs macOS's native `/usr/bin/powermetrics` in a single continuous `plist` stream (with automatic text fallback), reading Apple Silicon chip power domains: **CPU**, **GPU**, **ANE**, and **DRAM** (where reported by hardware). CPU totals already encompass their performance and efficiency clusters without double-counting.
- Cumulative energy (`Wh`) is computed via **time-weighted trapezoidal integration** using real sample timestamps.
- **No phantom sleep energy:** Whenever your Mac sleeps or sampling pauses for longer than `max(30s, 5 × sampling interval)`, that gap contributes **0 Wh** and is transparently counted in **Coverage** and gap count.

### 2. Wall Estimate (Optional — Calibrated Reference)
- Converts chip telemetry into estimated wall-outlet draw using:
  ```text
  Wall Power = (SoC Power + Platform Baseline) / 0.88
  ```
  where `0.88` models typical power supply efficiency and `Platform Baseline` defaults to an Apple Silicon model estimate (adjustable from `0–30 W` in **Settings** if you want to calibrate against a physical power meter).
- **Accuracy boundaries:** Software telemetry cannot observe external monitors, Thunderbolt/USB peripherals, or display brightness variations. Treat **Wall Estimate** as a calibrated approximation rather than a replacement for a physical smart plug.
- **Laptop battery discharge:** On supported MacBooks running on battery, WattsUp independently reads live battery discharge wattage via macOS `IOKit` (`AppleSmartBattery`) and displays it in the header tooltip.

---

## Privacy & Security

- **100% local & offline:** WattsUp makes **zero network requests**, requires no account, and sends no analytics or telemetry anywhere.
- **Transparent local storage:**
  - Daily JSONL samples, collector config, and logs: `/Library/Application Support/WattsUp`
  - Rebuildable rollup cache: `~/Library/Caches/com.wattsup.app`
- **Why administrator privileges are required:**
  - macOS restricts `/usr/bin/powermetrics` hardware energy counters to `root`.
  - `wattsup-daemon` is intentionally minimal: it only runs `powermetrics`, appends daily JSONL samples, prunes files older than your retention window, and automatically truncates logs that exceed **2 MiB**. It opens no network sockets and never accesses personal user files.
  - The installer enforces `root:wheel` ownership and non-writable permissions on `/usr/local/bin/wattsup-daemon` and its data directory, refusing symlinks.
- **Open-source & easy to uninstall:**
  - Fully auditable under the [MIT License](LICENSE).
  - Uninstall the collector anytime in **Settings → Collector → Uninstall** (historical samples are preserved by default), then move **WattsUp.app** to Trash.
  - To completely wipe all stored data and caches as well:
    ```bash
    sudo rm -rf "/Library/Application Support/WattsUp"
    rm -rf "$HOME/Library/Caches/com.wattsup.app"
    ```

---

## License

[MIT](LICENSE)
