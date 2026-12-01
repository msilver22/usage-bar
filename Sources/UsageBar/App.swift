import AppKit
import Combine
import SwiftUI
import UsageCore

@main
struct UsageBarMain {
    @MainActor
    static func main() async {
        if CommandLine.arguments.contains("--check-live") {
            var failed = false
            for provider in Provider.discover() {
                do {
                    for window in try await provider.fetch() {
                        print("\(provider.label) · \(window.id): \(window.reportedPercent.map { String($0) } ?? "unavailable")% used\(window.exceedsLimit ? " (over the limit)" : "")")
                    }
                } catch {
                    failed = true
                    print("\(provider.label): \(error.localizedDescription)")
                }
            }
            exit(failed ? 1 : 0)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = UsageStore()
    private let hover = HoverState()
    private let updater = UpdateStore()
    private let panel = UsagePanel()
    private var statusItem: NSStatusItem!
    private var highlightPill: StatusHighlightPillView?
    private var updateBadge: NSView?
    private var updateSubscription: AnyCancellable?
    private var hotKey: GlobalShortcut!
    private var shortcut = ShortcutChoice(rawValue: UserDefaults.standard.string(forKey: "shortcut") ?? "") ?? .commandShiftU
    private var shortcutError: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: 40)
        if let button = statusItem.button {
            configureStatusButton(button)
        }
        panel.isPointInAnchor = { [weak self] screenPoint in
            guard let button = self?.statusItem.button, let window = button.window else { return false }
            let buttonRect = window.convertToScreen(button.convert(button.bounds, to: nil))
            return window.frame.union(buttonRect).insetBy(dx: -2, dy: -2).contains(screenPoint)
        }
        panel.onClose = { [weak self] in
            guard let self else { return }
            self.store.cancel()
            self.store.collapseDrawers()
            self.hover.clear()
            self.setStatusPillVisible(false)
        }
        panel.onRefresh = { [weak self] in
            guard let self, !self.store.isLoading else { return }
            self.store.refresh()
        }
        panel.onToggleSettings = { [weak self] in
            self?.store.toggleSettings()
        }
        hotKey = GlobalShortcut { [weak self] in self?.togglePanel() }
        if !hotKey.register(shortcut) {
            shortcutError = "\(shortcut.rawValue) is unavailable. Another app is already using this shortcut."
        }
        updateSubscription = updater.$availableUpdate.sink { [weak self] update in
            self?.updateStatusBadge(hasUpdate: update != nil)
        }
        updater.startMonitoring()
        updateContent()
    }

    private func configureStatusButton(_ button: NSStatusBarButton) {
        button.image = nil
        button.toolTip = "UsageBar — Claude, Codex, and Antigravity usage"
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseDown])
        button.setAccessibilityLabel("UsageBar")

        let pill = StatusHighlightPillView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.isHidden = true
        button.addSubview(pill)
        highlightPill = pill

        let iconView = PassthroughImageView()
        iconView.image = Self.makeMenuBarIcon()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(iconView)

        let dot = PassthroughView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        dot.layer?.cornerRadius = 3
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.isHidden = true
        button.addSubview(dot)
        updateBadge = dot

        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            pill.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            pill.widthAnchor.constraint(equalToConstant: 40),
            pill.heightAnchor.constraint(equalToConstant: 22),

            iconView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: button.centerYAnchor),

            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            dot.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -4),
            dot.topAnchor.constraint(equalTo: button.topAnchor, constant: 3),
        ])
    }

    private static func makeMenuBarIcon() -> NSImage? {
        if let image = Bundle.module.image(forResource: NSImage.Name("MenuBarIcon")) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            image.accessibilityDescription = "UsageBar"
            return image
        }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let fallback = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: "UsageBar")?
            .withSymbolConfiguration(config)
        fallback?.isTemplate = true
        return fallback
    }

    private func setStatusPillVisible(_ visible: Bool) {
        highlightPill?.isHidden = !visible
        if visible {
            highlightPill?.needsDisplay = true
        }
    }

    private func updateStatusBadge(hasUpdate: Bool) {
        guard let button = statusItem.button else { return }
        button.toolTip = hasUpdate
            ? "UsageBar — Update available on main"
            : "UsageBar — Claude, Codex, and Antigravity usage"
        updateBadge?.isHidden = !hasUpdate
    }

    private func updateContent() {
        let selection = Binding(get: { self.shortcut }, set: { choice in
            guard choice != self.shortcut else { return }
            if self.hotKey.register(choice) {
                self.shortcut = choice
                self.shortcutError = nil
                UserDefaults.standard.set(choice.rawValue, forKey: "shortcut")
            } else {
                self.shortcutError = "\(choice.rawValue) is already in use by another app."
            }
            self.updateContent()
        })
        panel.setContent(PanelView(store: store, hover: hover, updater: updater, shortcut: selection, shortcutError: shortcutError))
    }

    @objc private func statusItemClicked() {
        if panel.isOpen {
            panel.close()
            return
        }
        if panel.consumeSuppressedAnchorOpen() {
            return
        }
        openPanel()
    }

    private func togglePanel() {
        if panel.isOpen {
            panel.close()
            return
        }
        openPanel()
    }

    private func openPanel() {
        guard let button = statusItem.button, let window = button.window else { return }
        panel.show(below: window.convertToScreen(button.convert(button.bounds, to: nil)), on: window.screen)
        setStatusPillVisible(true)
        store.refreshIfStale()
        updater.checkIfStale()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.cancel()
        updater.stop()
    }
}

private final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class PassthroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Borderless translucent menu bar selection capsule matching native macOS status item highlights
/// (without `NSGlassEffectView`'s dark outer rim/shadow, which does not match menu bar pills).
private final class StatusHighlightPillView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        guard let layer else { return }
        layer.cornerRadius = bounds.height / 2
        layer.cornerCurve = .continuous
        let isDarkMenuBar = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer.backgroundColor = isDarkMenuBar
            ? NSColor.white.withAlphaComponent(0.16).cgColor
            : NSColor.black.withAlphaComponent(0.13).cgColor
    }
}
