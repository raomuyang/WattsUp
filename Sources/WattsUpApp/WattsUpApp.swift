import AppKit
import Observation
import SwiftUI
import WattsUpCore

@main
enum WattsUpApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--export-screenshots"), index + 1 < args.count {
            let directory = URL(fileURLWithPath: args[index + 1], isDirectory: true)
            let language = args.firstIndex(of: "--lang").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "en"
            do {
                try DemoScreenshots.export(to: directory, language: language)
            } catch {
                fputs("WattsUp: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let controller = DashboardController()
    private let item = NSStatusBar.system.statusItem(withLength: 81)
    private let popover = NSPopover()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(togglePopover)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let hosting = NSHostingController(rootView: rootView())
        hosting.sizingOptions = []
        popover.contentViewController = hosting
        popover.contentSize = WattsUpRootView.popoverSize
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        updateButton()
        controller.start()
    }

    private func rootView(standalone: Bool = false) -> WattsUpRootView {
        let actions = DashboardActions(refresh: { [weak self] in self?.controller.refresh(force: true) },
            expand: { [weak self] in self?.expand() }, quit: { NSApp.terminate(nil) },
            audit: { [weak self] in await self?.controller.auditStorage() },
            manage: { [weak self] action, argument in self?.controller.perform(action, value: argument) },
            reveal: { [weak self] in
                guard let url = self?.controller.store.dataDir else { return }
                NSWorkspace.shared.activateFileViewerSelecting([url])
            })
        return WattsUpRootView(dashboard: controller.dashboard, live: controller.panelLive,
                              settings: controller.settings, actions: actions, standalone: standalone)
    }

    func popoverWillShow(_ notification: Notification) { controller.visible = true }
    func popoverDidClose(_ notification: Notification) { controller.visible = window?.isVisible == true }
    func windowWillClose(_ notification: Notification) {
        window = nil
        controller.visible = popover.isShown
    }

    @objc private func togglePopover() {
        guard let button = item.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            let words = controller.settings.words
            let menu = NSMenu()
            let settings = NSMenuItem(title: words("Settings", "设置"), action: #selector(openSettings), keyEquivalent: ",")
            settings.target = self
            menu.addItem(settings)
            let quit = NSMenuItem(title: words("Quit WattsUp", "退出 WattsUp"), action: #selector(quitApp), keyEquivalent: "q")
            quit.target = self
            menu.addItem(quit)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    @objc private func openSettings() {
        controller.dashboard.settingsOpen = true
        if window?.isVisible == true { window?.makeKeyAndOrderFront(nil) }
        else { showPopover() }
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    private func showPopover() {
        guard let button = item.button, !popover.isShown else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func expand() {
        if let window {
            window.makeKeyAndOrderFront(nil)
        } else {
            let screen = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 650),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
            screen.title = "WattsUp"
            screen.contentMinSize = NSSize(width: 680, height: 520)
            let host = NSHostingController(rootView: rootView(standalone: true))
            host.sizingOptions = []
            screen.contentViewController = host
            screen.isReleasedWhenClosed = false
            screen.delegate = self
            screen.center()
            window = screen
            screen.makeKeyAndOrderFront(nil)
        }
        controller.visible = true
        popover.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidMiniaturize(_ notification: Notification) { controller.visible = popover.isShown }
    func windowDidDeminiaturize(_ notification: Notification) { controller.visible = true }

    private func updateButton() {
        withObservationTracking {
            guard let button = item.button else { return }
            let live = controller.live
            let settings = controller.settings
            let value = live.last.map { settings.displayPower($0.totalW) }
            let tint: NSColor = !live.isFresh ? .systemGray : (value ?? 0) < 5 ? .systemGreen :
                (value ?? 0) < 15 ? .systemOrange : .systemRed
            button.attributedTitle = NSAttributedString(
                string: live.isFresh ? String(format: "%.1f W", value ?? 0) : "— W",
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)]
            )
            button.imagePosition = .imageLeading
            switch settings.menu {
            case .figure:
                button.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)
            case .status:
                button.image = NSImage(size: NSSize(width: 9, height: 12), flipped: false) { _ in
                    tint.setFill()
                    NSBezierPath(ovalIn: NSRect(x: 1, y: 3, width: 6, height: 6)).fill()
                    return true
                }
            case .sparkline:
                let values = live.isFresh ? live.points.map { settings.displayPower($0.totalW) } : []
                let top = max(values.max() ?? 0, 1)
                button.image = NSImage(size: NSSize(width: 17, height: 12), flipped: false) { _ in
                    tint.setFill()
                    for index in 0..<6 {
                        let h = values.indices.contains(index) ? 2 + 9 * values[index] / top : 2
                        NSBezierPath(roundedRect: NSRect(x: Double(index) * 2.8, y: 0, width: 2, height: h),
                                     xRadius: 0.6, yRadius: 0.6).fill()
                    }
                    return true
                }
            }
            button.toolTip = settings.basis == .soc ? settings.words("WattsUp · SoC telemetry", "WattsUp · SoC 芯片遥测")
                 : settings.words("WattsUp · Wall estimate", "WattsUp · 整机插座估算")
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateButton() }
        }
    }
}
