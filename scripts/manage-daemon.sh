#!/bin/bash
# Install and manage the system collector. Run as an administrator.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 022

[[ $EUID -eq 0 ]] || { echo "WattsUp requires administrator privileges." >&2; exit 1; }
action="${1:-}"
source_binary="${2:-}"
value="${3:-}"
service="com.wattsup.daemon"
target="system/$service"
plist="/Library/LaunchDaemons/$service.plist"
data_dir="/Library/Application Support/WattsUp"
binary="/usr/local/bin/wattsup-daemon"
config="$data_dir/config.json"
temp=""

cleanup() {
    if [[ -n "$temp" ]]; then rm -f "$temp"; fi
}
trap cleanup EXIT

assert_trusted_directory() {
    local mode
    [[ -d "$1" && ! -L "$1" && $(stat -f %u "$1") == 0 ]] || {
        echo "The system collector directory must be owned by root and cannot be a symbolic link." >&2
        exit 1
    }
    mode=$(stat -f %Lp "$1")
    if (( (8#$mode & 8#022) != 0 )); then
        echo "The system collector directory is writable by non-administrative users." >&2
        exit 1
    fi
}

ensure_data_directory() {
    [[ ! -L "$data_dir" ]] || { echo "The WattsUp data directory is a symbolic link." >&2; exit 1; }
    mkdir -p "$data_dir"
    [[ $(stat -f %u "$data_dir") == 0 ]] || { echo "The data directory must be owned by root." >&2; exit 1; }
    chmod 755 "$data_dir"
    if [[ -e "$data_dir/samples" || -L "$data_dir/samples" ]]; then
        assert_trusted_directory "$data_dir/samples"
    fi
}

loaded() { launchctl print "$target" >/dev/null 2>&1; }
stop() {
    if loaded; then launchctl bootout "$target"; fi
}
start() {
    assert_trusted_directory /usr/local
    assert_trusted_directory /usr/local/bin
    [[ ! -L "$binary" && -f "$binary" && -x "$binary" && $(stat -f %u "$binary") == 0 ]] || {
        echo "The system collector binary is missing or has unexpected ownership." >&2
        exit 1
    }
    launchctl enable "$target"
    if ! loaded; then launchctl bootstrap system "$plist"; fi
}
notify_collector() {
    if loaded; then launchctl kill SIGUSR1 "$target"; fi
}

case "$action" in
    install)
        [[ -f "$source_binary" && -x "$source_binary" ]] || { echo "Collector binary missing." >&2; exit 1; }
        interval="${value:-5}"
        [[ "$interval" =~ ^[1-9][0-9]?$ && "$interval" -le 60 ]] || { echo "Interval must be 1–60 seconds." >&2; exit 1; }
        ensure_data_directory
        mkdir -p /usr/local
        assert_trusted_directory /usr/local
        mkdir -p /usr/local/bin
        assert_trusted_directory /usr/local/bin
        for log in daemon.log daemon.err.log; do
            file="$data_dir/$log"
            [[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || { echo "Invalid collector log." >&2; exit 1; }
        done
        stop
        temp=$(mktemp /usr/local/bin/.wattsup.XXXXXX)
        install -o root -g wheel -m 755 "$source_binary" "$temp"
        /usr/bin/xattr -d com.apple.quarantine "$temp" 2>/dev/null || true
        mv -fh "$temp" "$binary"
        temp=$(mktemp /Library/LaunchDaemons/.wattsup.XXXXXX)
        cat > "$temp" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$service</string>
    <key>ProgramArguments</key>
    <array>
        <string>$binary</string>
        <string>--interval</string><string>$interval</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>StandardOutPath</key><string>$data_dir/daemon.log</string>
    <key>StandardErrorPath</key><string>$data_dir/daemon.err.log</string>
</dict>
</plist>
PLIST
        plutil -lint "$temp" >/dev/null
        chown root:wheel "$temp"
        chmod 644 "$temp"
        mv -fh "$temp" "$plist"
        temp=""
        start
        ;;
    start) start ;;
    stop) stop ;;
    uninstall)
        stop
        rm -f "$plist" "$binary"
        ;;
    retention|threshold)
        ensure_data_directory
        [[ ! -L "$config" && ( ! -e "$config" || -f "$config" ) ]] || { echo "Invalid configuration file." >&2; exit 1; }
        [[ "$value" =~ ^[1-9][0-9]{0,2}$ ]] || { echo "Enter a positive integer." >&2; exit 1; }
        temp=$(mktemp "$data_dir/.config.XXXXXX")
        if [[ -f "$config" ]]; then
            cat "$config" > "$temp"
        else
            interval=$(plutil -extract ProgramArguments.2 raw "$plist" 2>/dev/null || echo 5)
            [[ "$interval" =~ ^[1-9][0-9]?$ && "$interval" -le 60 ]] || interval=5
            echo "{\"retentionDays\":30,\"intervalSeconds\":$interval,\"spikeThresholdW\":8}" > "$temp"
        fi
        if [[ "$action" == retention ]]; then
            [[ "$value" -le 365 ]] || { echo "Retention must be 1–365 days." >&2; exit 1; }
            plutil -replace retentionDays -integer "$value" "$temp"
        else
            plutil -replace spikeThresholdW -integer "$value" "$temp"
        fi
        plutil -convert json "$temp"
        chmod 644 "$temp"
        mv -fh "$temp" "$config"
        temp=""
        # The daemon also checks config every five seconds.
        notify_collector
        ;;
    logs)
        ensure_data_directory
        for log in daemon.log daemon.err.log; do
            file="$data_dir/$log"
            [[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || { echo "Invalid collector log." >&2; exit 1; }
            if [[ -f "$file" ]]; then : > "$file"; fi
        done
        ;;
    *)
        echo "Usage: manage-daemon.sh install|start|stop|uninstall|retention|threshold|logs [binary] [value]" >&2
        exit 2
        ;;
esac
