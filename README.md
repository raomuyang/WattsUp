# WattsUp

WattsUp is a native macOS menu bar power monitor for Apple Silicon. It shows live watts, component power, energy and estimated electricity cost using local `powermetrics` telemetry.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
![Apple Silicon](https://img.shields.io/badge/Apple-Silicon-orange)
![License](https://img.shields.io/badge/license-MIT-green)

## Screenshots

<p align="center">
  <img src="docs/images/overview.png" width="380" alt="WattsUp Overview with power, energy, cost and coverage, plus a stacked hardware chart" />
  <img src="docs/images/detail.png" width="380" alt="WattsUp Detail with the waveform, selected wattage, sample extrema and weekly heatmap" />
</p>

<details>
<summary>Ledger, storage settings and light mode</summary>

<p align="center">
  <img src="docs/images/ledger.png" width="380" alt="WattsUp Ledger with the monthly energy-cost projection and peak events" />
  <img src="docs/images/settings.png" width="380" alt="WattsUp Settings with storage breakdown, display preferences and collector controls" />
</p>

<p align="center">
  <img src="docs/images/overview-light.png" width="380" alt="WattsUp Overview in light mode" />
</p>
</details>

Screenshots are rendered from the shipping views with deterministic demo telemetry.

## Dashboard

- **Overview** shows the measured range average and peak, energy, estimated cost and monitoring coverage. Switch the stacked chart between power, energy and cost, or group the breakdown by time of day.
- **Detail** shows an interactive waveform, true sample minimum and maximum, a time-weighted average, and a weekday-by-hour heatmap from the latest 28 calendar days.
- **Ledger** lists high-power events with their duration, peak, dominant hardware domain and recorded energy. It estimates the month-end bill from the last seven days and exports daily totals as CSV or Markdown.
- **Settings** shows raw samples, collector logs, rollups and metadata. It supports cache rebuild, privileged log truncation and collector controls. Changes to retention and event thresholds persist in the collector configuration.
- The menu bar can show watts with a bolt, a load indicator or a six-sample sparkline. The dashboard supports English, Simplified Chinese and the system color scheme. The header can open a resizable dashboard window.

## Install or upgrade

Requires Apple Silicon and macOS 14 or later. Administrator authorization is required to install the launchd collector.

1. Open the DMG and drag **WattsUp.app** to Applications.
2. Launch WattsUp. Open the gear menu and use **Install** or **Update** under **Collector**.
3. Wait for the green collecting indicator. Existing daily samples are read automatically.

[简体中文安装与排障指南](INSTALL.md) · [GitHub releases](../../releases)

Build from source with the following commands.

```bash
./build.sh
./scripts/package.sh
```

Pull request builds also upload an unsigned (ad-hoc signed, non-notarized) test DMG artifact (`WattsUp-pr-<num>-unsigned.dmg`) along with its `.sha256` checksum on GitHub Actions. If macOS Gatekeeper blocks the first launch of an unsigned test build, right-click **WattsUp.app** and choose **Open**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/WattsUp.app
```

For a command-line collector installation, use `./scripts/setup-daemon.sh`. The script builds the collector and then requests authorization to install it. The packaged app also exposes start, stop and uninstall controls. Uninstalling the collector preserves recorded samples.

The SwiftPM project includes the small and medium WidgetKit views and provider. The DMG packages the menu bar app and collector. The widget target can be embedded in a signed WidgetKit host during development.

## Measurement and storage

- **SoC telemetry** sums CPU, GPU, ANE, DRAM and other independent domains when the sampler reports them. CPU totals already include their constituent clusters. SoC power is the sum of available rail estimates from `powermetrics`.
- **Wall estimate** uses `(SoC watts + platform baseline) / 0.88`. Settings can adjust the platform baseline. Displays, peripherals and efficiency under load can affect real outlet power. Supported laptops can show a separate live battery discharge reading.
- Energy uses time-weighted trapezoidal integration. Intervals longer than **max(30 seconds, five sample periods)** add zero energy. Coverage reflects monitored time. Cost uses your rate per kWh. The forecast extrapolates recorded usage on sampled days during the prior week.
- Daily JSONL and collector logs stay under `/Library/Application Support/WattsUp`. The collector retains 30 calendar days by default and checks both logs against a 2 MiB threshold. The app keeps a rebuildable `rollups_v2.json` under the user's Caches directory.
- The collector runs one continuous sampler, preferring machine-readable plist reports with a text fallback. The widget reads a compact versioned summary when fresh. The app reads history off the main thread and retains prepared snapshots across page switches. When both dashboard windows are closed, only the menu bar's short-tail reads continue after startup.
- WattsUp has no telemetry upload. Ledger exports include dates, energy, electricity cost and monitoring time.

The platform baseline is a WattsUp estimate selected from Apple's model identifiers. [MacBook Air](https://support.apple.com/en-sa/102869) · [MacBook Pro](https://support.apple.com/en-us/108052) · [Mac Studio](https://support.apple.com/en-sg/102231)

## Verify and regenerate screenshots

```bash
# Xcode 16 or newer
swift test

./build.sh
for script in build.sh scripts/*.sh; do bash -n "$script" || exit; done
.build/release/WattsUp --export-screenshots docs/images
```

If the selected standalone Command Line Tools ship `Testing.framework` separately, pass its framework directory to SwiftPM.

```bash
dev_frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
swift test --disable-xctest -Xswiftc -F -Xswiftc "$dev_frameworks"
```

Set `WATTSUP_PROFILE_DATA` to the collector's data directory to include the optional historical-cache benchmark. It reads the selected history and stores benchmark cache files under the local build directory.

## License

[MIT](LICENSE)
