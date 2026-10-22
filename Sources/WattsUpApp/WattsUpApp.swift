import SwiftUI
import AppKit
import Combine
import WattsUpCore

@main
struct WattsUpApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No windows — pure menu bar app
        Settings {
            EmptyView()
        }
    }
}

// MARK: - App Delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let data = DataService()
    private let statusBarController = StatusBarController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide from Dock, show only in menu bar
        NSApplication.shared.setActivationPolicy(.accessory)

        // Wire up and start
        statusBarController.configure(data: data)
        data.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false  // Keep running even with no windows
    }
}

// MARK: - Status Bar Controller

@MainActor
final class StatusBarController {
    private var data: DataService?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()

    func configure(data: DataService) {
        self.data = data
        setupStatusItem()
        setupPopover()
        observeData()
    }

    // MARK: - Setup

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        guard let button = item.button else { return }
        updateButton(button, powerW: 0, connected: false)

        button.action = #selector(togglePopover(_:))
        button.target = self
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func setupPopover() {
        guard let data = data else { return }

        let pop = NSPopover()
        pop.contentSize = NSSize(width: 420, height: 440)
        pop.behavior = .transient
        pop.animates = true

        let hostingController = NSHostingController(rootView:
            MonitorView().environmentObject(data)
        )
        pop.contentViewController = hostingController
        popover = pop

        // Close popover when it loses key focus (click outside, switch apps)
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, let pop = self.popover,
                  let popWindow = pop.contentViewController?.view.window,
                  note.object as? NSWindow === popWindow else { return }
            pop.performClose(nil)
        }
    }

    private func observeData() {
        guard let data = data else { return }

        data.$currentPowerW
            .combineLatest(data.$isConnected)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] powerW, connected in
                guard let self, let button = self.statusItem?.button else { return }
                self.updateButton(button, powerW: powerW, connected: connected)
            }
            .store(in: &cancellables)
    }

    // MARK: - Actions

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }

        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showContextMenu(button)
        } else {
            guard let popover else { return }
            if popover.isShown {
                popover.performClose(sender)
            } else {
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                popover.contentViewController?.view.window?.makeKey()
            }
        }
    }

    private func showContextMenu(_ button: NSStatusBarButton) {
        let menu = NSMenu()

        let powerText = data?.isConnected == true ?
            String(format: "%.1f W", data?.currentPowerW ?? 0) : "Disconnected"
        menu.addItem(NSMenuItem(title: "Power: \(powerText)", action: nil, keyEquivalent: ""))
        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit WattsUp", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func openSettings() {
        guard let button = statusItem?.button, let popover else { return }
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NotificationCenter.default.post(name: .showSettings, object: nil)
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Button appearance

    private func updateButton(_ button: NSStatusBarButton, powerW: Double, connected: Bool) {
        let title: String
        let icon: String

        if connected {
            icon = "bolt.fill"
            title = String(format: "%.1fW", powerW)
        } else {
            icon = "bolt.slash"
            title = ""
        }

        let attributedTitle = NSMutableAttributedString()

        let iconAttachment = NSTextAttachment()
        if let iconImage = NSImage(systemSymbolName: icon, accessibilityDescription: nil) {
            iconImage.size = NSSize(width: 10, height: 10)
            iconAttachment.image = iconImage
        }
        attributedTitle.append(NSAttributedString(attachment: iconAttachment))

        if !title.isEmpty {
            attributedTitle.append(NSAttributedString(string: " \(title)"))
        }

        button.attributedTitle = attributedTitle
    }
}

// MARK: - Notification names

extension Notification.Name {
    static let showSettings = Notification.Name("showSettings")
}
