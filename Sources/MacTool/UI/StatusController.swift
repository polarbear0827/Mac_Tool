import AppKit
import SwiftUI

/// Borderless floating panel that can still take clicks without stealing focus.
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

/// Menu bar icon + the floating panel shown under it.
@MainActor
final class StatusController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var panel: FloatingPanel?
    private var hosting: NSView?
    private var measurer: NSHostingView<PanelView>?
    private var clickMonitor: Any?
    private let monitor = SystemMonitor.shared

    override init() {
        super.init()
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "Mac Tool")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    var isOpen: Bool { panel?.isVisible ?? false }

    @objc func toggle() {
        isOpen ? close() : open()
    }

    func open() {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        let panel = self.panel ?? makePanel()
        monitor.start()

        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        // Natural height of the content; scroll when the screen is shorter.
        let measure = measurer ?? NSHostingView(rootView: PanelView(monitor: monitor))
        measurer = measure
        measure.layoutSubtreeIfNeeded()
        let natural = measure.fittingSize.height
        let maxHeight = buttonFrame.minY - 6 - visible.minY - 8
        let size = NSSize(width: PanelView.width, height: min(natural, maxHeight))
        var x = buttonFrame.midX - size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        let y = buttonFrame.minY - 6 - size.height
        panel.setFrame(NSRect(x: x, y: max(y, visible.minY + 8), width: size.width, height: size.height), display: true)
        hosting?.frame = NSRect(origin: .zero, size: size)
        panel.orderFrontRegardless()
        panel.makeKey()
        statusItem.button?.highlight(true)

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
    }

    func close() {
        panel?.orderOut(nil)
        statusItem.button?.highlight(false)
        monitor.stop()
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
    }

    private func makePanel() -> FloatingPanel {
        let p = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 392, height: 600),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false // Terroir: no shadows; a 1px line separates the panel instead.
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false

        let view = NSHostingView(rootView:
            ScrollView(.vertical) { PanelView(monitor: monitor) }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.automatic)
                .background(T.surface)
        )
        view.sizingOptions = [] // the controller sizes the panel itself
        view.wantsLayer = true
        view.layer?.cornerRadius = T.rLg
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 1
        view.layer?.borderColor = T.nsLine.cgColor
        p.contentView = view
        hosting = view
        panel = p

        // Keep the border colour in step with light/dark changes.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
        ) { [weak view] _ in
            Task { @MainActor in
                view?.effectiveAppearance.performAsCurrentDrawingAppearance {
                    view?.layer?.borderColor = T.nsLine.cgColor
                }
            }
        }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.borderColor = T.nsLine.cgColor
        }
        return p
    }
}
