# WattsUp

**Apple Silicon Power Monitor for macOS**

A lightweight, native macOS menu bar application that monitors real-time power consumption on Apple Silicon Macs (M1/M2/M3/M4). View current power draw, historical trends, and energy usage with beautiful charts and desktop widgets.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
![Apple Silicon](https://img.shields.io/badge/Apple-Silicon-orange)
![License](https://img.shields.io/badge/license-MIT-green)

## Features

- **Real-time Monitoring**: Live power consumption display in the menu bar
- **Historical Data**: View power trends over 1 hour, 24 hours, 7 days, or 30 days
- **Component Breakdown**: See power usage for CPU, GPU, ANE, and DRAM
- **Energy Tracking**: Calculate total energy consumption (Wh) with wall-outlet estimation
- **Desktop Widget**: WidgetKit support for desktop and lock screen widgets
- **Configurable**: Adjustable data retention period (1-365 days)
- **Auto-start Daemon**: Optional background daemon with launchd integration
- **Native SwiftUI**: Built with SwiftUI and Swift Charts for a modern macOS experience

## Requirements

- macOS 14.0 or later
- Apple Silicon (M1, M2, M3, M4)
- Administrator privileges for daemon installation

## Installation

> Chinese installation guide: see [INSTALL.md](INSTALL.md).

### From DMG (Recommended)

1. Download the latest `WattsUp-X.X.X.dmg` from [Releases](../../releases)
2. Open the DMG and drag **WattsUp.app** to **Applications**
3. Launch **WattsUp** from Applications
4. Open Settings (gear icon) and click **Install Daemon** to enable background monitoring

### From Source

```bash
# Clone the repository
git clone https://github.com/raomuyang/WattsUp.git
cd WattsUp

# Build all targets (release)
./build.sh
# Or directly via SwiftPM:
# swift build -c release

# Option A: Package as a drag-and-drop DMG installer
./scripts/package.sh

# Option B: Install the background daemon as a launchd service
sudo ./scripts/setup-daemon.sh

# Option C: Run manually for testing
sudo .build/release/wattsup-daemon --interval 5
.build/release/WattsUp
```

## Usage

### Menu Bar App

Click the lightning bolt icon in the menu bar to view:

- **Overview Tab**: Current power draw, component breakdown, and energy summaries
- **Detail Tab**: Interactive power trend chart with selectable time ranges

### Settings

Access settings via the gear icon in the app header:

- **Time Range**: Select display range (1h, 24h, 7d, 30d)
- **Data Retention**: Configure how long to keep historical data
- **Daemon Management**:
  - Install/uninstall the background daemon
  - Start/stop the daemon manually
  - Enable/disable auto-start at login
- **Clear Data**: Remove all historical power data

### Desktop Widget

After installing the app, add the WattsUp widget:

1. Right-click on the desktop → Edit Widgets
2. Find "WattsUp" in the widget gallery
3. Drag to desktop (supports small and medium sizes)

The widget displays:
- Current power consumption
- 1-hour and 24-hour energy totals
- Mini sparkline trend chart

## Architecture

```
WattsUp/
├── Sources/
│   ├── WattsUpApp      # SwiftUI menu bar application
│   ├── WattsUpDaemon   # Background power data collector (wattsup-daemon)
│   ├── WattsUpWidget   # WidgetKit desktop widget
│   └── WattsUpCore     # Shared library (models, parser, storage, energy analysis)
├── Resources/          # Application icon assets
├── scripts/            # Packaging (package.sh) and launchd setup (setup-daemon.sh)
└── build.sh            # Convenience release build script
```

### How It Works

1. **Daemon** (`wattsup-daemon`): Runs as root, executes `powermetrics` to collect power data every N seconds
2. **Storage**: Data stored as JSONL files in `/Library/Application Support/WattsUp/samples/`
3. **App**: Reads data files and displays real-time + historical views
4. **Widget**: Uses TimelineProvider to refresh widget data periodically

## Configuration

### Daemon Auto-start

The daemon can be configured to start automatically at login:

- **Enable**: Settings → Daemon → Toggle "Auto-start at Login"
- **Disable**: Settings → Daemon → Toggle off "Auto-start at Login"

The daemon requires administrator privileges because `powermetrics` needs root access to read CPU power sensors.

### Data Retention

- Default: 30 days
- Range: 1-365 days
- Configure in Settings → Data Storage → Retention

Old data is automatically cleaned up by the daemon.

## Uninstallation

### From the App

1. Open **WattsUp** → Settings (gear icon)
2. Click **Uninstall Daemon**
3. Remove `/Applications/WattsUp.app`

### Manual

```bash
# Stop daemon
sudo launchctl unload /Library/LaunchDaemons/com.wattsup.daemon.plist
sudo killall wattsup-daemon

# Remove files
sudo rm -f /usr/local/bin/wattsup-daemon
sudo rm -f /Library/LaunchDaemons/com.wattsup.daemon.plist
sudo rm -rf /Applications/WattsUp.app

# Optional: Remove data
sudo rm -rf "/Library/Application Support/WattsUp"
```

## Technical Details

### Power Data Source

WattsUp uses macOS's built-in `powermetrics` tool to read power data from Apple Silicon sensors:

- **CPU Power**: Total CPU package power (all cores)
- **GPU Power**: Graphics processor power
- **ANE Power**: Neural Engine power
- **DRAM Power**: Memory power (when available)

### Accuracy

- **SoC Power**: Direct sensor readings, highly accurate
- **Wall Power**: Estimated using PSU efficiency factor (~88%)
- **Note**: Actual wall power may vary based on PSU efficiency, peripherals, and system configuration

### Performance

- **Sampling Interval**: 5 seconds (configurable)
- **CPU Usage**: <1% when idle, <3% during sampling
- **Memory**: ~20MB for app, ~5MB for daemon
- **Storage**: ~1MB per day at 5-second intervals

## Contributing

Contributions are welcome! Please:

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

## License

MIT License - see [LICENSE](LICENSE) for details

## Acknowledgments

- Built with [Swift](https://swift.org/) and [SwiftUI](https://developer.apple.com/xcode/swiftui/)
- Power data from macOS `powermetrics`
- Inspired by [Asitop](https://github.com/tlkh/asitop) and similar tools

## Support

- **Issues**: [GitHub Issues](../../issues)
- **Discussions**: [GitHub Discussions](../../discussions)

---

**Made with ⚡ for Apple Silicon**
