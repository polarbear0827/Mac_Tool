import AppKit
import SwiftUI

/// Built-in display brightness through the private DisplayServices framework.
enum Brightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getFn: GetFn? = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetFn.self) }
    private static let setFn: SetFn? = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetFn.self) }

    static func get(_ display: CGDirectDisplayID) -> Float? {
        guard let getFn else { return nil }
        var v: Float = 0
        return getFn(display, &v) == 0 ? v : nil
    }

    @discardableResult
    static func set(_ display: CGDirectDisplayID, _ value: Float) -> Bool {
        guard let setFn else { return false }
        return setFn(display, value) == 0
    }

    static func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return ids
    }
}

final class CleanerWindow: NSWindow {
    var onExit: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onExit?() } // Esc
    }
    override func cancelOperation(_ sender: Any?) { onExit?() }
}

/// Full black screen on every display, brightness at maximum, restored on exit.
@MainActor
final class ScreenCleaner {
    static let shared = ScreenCleaner()
    private var windows: [CleanerWindow] = []
    private var savedBrightness: [CGDirectDisplayID: Float] = [:]
    private var mouseMonitor: Any?
    private let hint = HintState()

    var isActive: Bool { !windows.isEmpty }

    func start() {
        guard !isActive else { return }
        for id in Brightness.onlineDisplays() {
            if let v = Brightness.get(id) {
                savedBrightness[id] = v
                Brightness.set(id, 1.0)
            }
        }
        for (i, screen) in NSScreen.screens.enumerated() {
            let w = CleanerWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.level = .screenSaver
            w.backgroundColor = .black
            w.isOpaque = true
            w.appearance = NSAppearance(named: .darkAqua)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.onExit = { [weak self] in self?.stop() }
            w.contentView = NSHostingView(rootView: CleanerOverlay(hint: hint, showHint: i == 0) { [weak self] in self?.stop() })
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKeyAndOrderFront(nil)
        NSCursor.setHiddenUntilMouseMoves(true)
        hint.flash()
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] e in
            self?.hint.flash()
            return e
        }
        windows.forEach { $0.acceptsMouseMovedEvents = true }
    }

    func stop() {
        guard isActive else { return }
        for (id, v) in savedBrightness { Brightness.set(id, v) }
        savedBrightness.removeAll()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        if let m = mouseMonitor { NSEvent.removeMonitor(m); mouseMonitor = nil }
    }
}

@MainActor
final class HintState: ObservableObject {
    @Published var visible = true
    private var work: DispatchWorkItem?
    func flash() {
        visible = true
        work?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.visible = false }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
    }
}

struct CleanerOverlay: View {
    @ObservedObject var hint: HintState
    let showHint: Bool
    let exit: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            if showHint {
                VStack(spacing: T.s3) {
                    Text(L("按 Esc 離開清潔模式", "Press Esc to leave cleaning mode"))
                        .font(.system(size: 13))
                        .foregroundStyle(Color(white: 0.55))
                    Button(L("離開", "Exit"), action: exit)
                        .buttonStyle(TButtonStyle(kind: .outline))
                        .environment(\.colorScheme, .dark)
                }
                .padding(.bottom, 72)
                .opacity(hint.visible ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: hint.visible)
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}
