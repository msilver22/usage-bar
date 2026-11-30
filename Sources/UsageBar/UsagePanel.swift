import AppKit
import SwiftUI

@MainActor
private final class PanelLayoutState: ObservableObject {
    @Published var maxScrollHeight: CGFloat?
}

private struct PanelHostContainer<Content: View>: View {
    @ObservedObject var layoutState: PanelLayoutState
    let content: Content
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        Group {
            if let maxHeight = layoutState.maxScrollHeight {
                ScrollView(.vertical) {
                    measuredContent
                }
                .scrollIndicators(.hidden)
                .frame(maxWidth: .infinity, maxHeight: maxHeight, alignment: .top)
            } else {
                measuredContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var measuredContent: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                onHeightChange(height)
            }
    }
}

/// Borderless Liquid Glass panel pinned under the status item.
///
/// Replaces NSPopover, which repositions itself incorrectly (far below the menu bar, or pushed above it)
/// when its SwiftUI content changes height while shown — which every refresh does. Here the top edge
/// stays fixed under the icon and the panel only grows or shrinks downward.
@MainActor
final class UsagePanel: NSPanel {
    static let width: CGFloat = 340
    private let hosting = NSHostingView(rootView: AnyView(EmptyView()))
    private let layoutState = PanelLayoutState()
    private var anchor: NSRect = .zero
    private var visibleFrame: NSRect?
    private var contentHeight: CGFloat = 0
    private var outsideClickMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var suppressNextAnchorOpenUntil: Date?
    private var layoutScheduled = false
    private(set) var isOpen = false
    var isPointInAnchor: ((NSPoint) -> Bool)?
    var onClose: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onToggleSettings: (() -> Void)?

    /// Consumes a short-lived guard set when clicking the status item already closed the panel
    /// via the global click monitor or `resignKey()` before the button's action fired.
    func consumeSuppressedAnchorOpen() -> Bool {
        guard let deadline = suppressNextAnchorOpenUntil else { return false }
        suppressNextAnchorOpenUntil = nil
        return Date() <= deadline
    }

    init() {
        let initialRect = NSRect(x: 0, y: 0, width: Self.width, height: 300)
        super.init(contentRect: initialRect,
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false

        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: initialRect)
            glass.style = .regular
            glass.cornerRadius = 18
            glass.contentView = hosting
            contentView = glass
        } else {
            let background = NSVisualEffectView(frame: initialRect)
            background.material = .popover
            background.blendingMode = .behindWindow
            background.state = .active
            background.wantsLayer = true
            background.layer?.cornerRadius = 16
            background.layer?.masksToBounds = true
            background.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.topAnchor.constraint(equalTo: background.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: background.bottomAnchor),
                hosting.leadingAnchor.constraint(equalTo: background.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            ])
            contentView = background
        }
    }

    override var canBecomeKey: Bool { true }

    /// We explicitly clamp to `visibleFrame` ourselves so AppKit never shifts the panel away from the menu bar anchor.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "r":
                onRefresh?()
                return true
            case ",":
                onToggleSettings?()
                return true
            case "q":
                NSApp.terminate(nil)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    func setContent(_ view: some View) {
        hosting.rootView = AnyView(
            PanelHostContainer(layoutState: layoutState, content: view) { [weak self] height in
                guard let self, height > 0, abs(height - self.contentHeight) > 0.5 else { return }
                self.contentHeight = height
                if self.isOpen {
                    self.scheduleLayout()
                }
            }
        )
    }

    /// Shows the panel below `anchor`, a rect in screen coordinates.
    func show(below anchor: NSRect, on screen: NSScreen?) {
        self.anchor = anchor
        suppressNextAnchorOpenUntil = nil
        let targetScreen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }
            ?? screen
            ?? NSScreen.main
        visibleFrame = targetScreen?.visibleFrame
        isOpen = true
        layout()
        makeKeyAndOrderFront(nil)
        scheduleLayout()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.isOpen else { return }
                if event.type == .leftMouseDown, self.matchesAnchor(NSEvent.mouseLocation) {
                    self.suppressNextAnchorOpenUntil = Date().addingTimeInterval(0.25)
                }
                self.close()
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    override func close() {
        guard isOpen else { return }
        isOpen = false
        layoutScheduled = false
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        super.close()
        onClose?()
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func resignKey() {
        super.resignKey()
        if isOpen {
            if matchesAnchor(NSEvent.mouseLocation) {
                suppressNextAnchorOpenUntil = Date().addingTimeInterval(0.25)
            }
            close()
        }
    }

    private func matchesAnchor(_ screenPoint: NSPoint) -> Bool {
        if let isPointInAnchor {
            return isPointInAnchor(screenPoint)
        }
        return anchor.insetBy(dx: -2, dy: -2).contains(screenPoint)
    }

    private func scheduleLayout() {
        guard !layoutScheduled else { return }
        layoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutScheduled = false
            guard self.isOpen else { return }
            self.layout()
        }
    }

    private func layout() {
        let targetHeight = contentHeight > 0 ? contentHeight : frame.height
        guard targetHeight > 0, let visibleFrame else { return }
        let margin: CGFloat = 8
        let top = min(anchor.minY, visibleFrame.maxY) - 5
        let maxAvailable = max(top - visibleFrame.minY - margin, 120)
        let desiredScrollMax: CGFloat? = targetHeight > maxAvailable + 0.5 ? maxAvailable : nil
        if layoutState.maxScrollHeight != desiredScrollMax {
            layoutState.maxScrollHeight = desiredScrollMax
        }
        let height = min(targetHeight, maxAvailable)
        let x = min(max(anchor.midX - Self.width / 2, visibleFrame.minX + margin), visibleFrame.maxX - Self.width - margin)
        let targetFrame = NSRect(x: x, y: top - height, width: Self.width, height: height)
        if abs(frame.minX - targetFrame.minX) > 0.5
            || abs(frame.minY - targetFrame.minY) > 0.5
            || abs(frame.width - targetFrame.width) > 0.5
            || abs(frame.height - targetFrame.height) > 0.5 {
            setFrame(targetFrame, display: true)
            layoutIfNeeded()
            invalidateShadow()
        }
    }
}
