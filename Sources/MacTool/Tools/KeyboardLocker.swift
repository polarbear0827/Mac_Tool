import AppKit
import ApplicationServices
import SwiftUI

/// Swallows every keyboard event (keys, modifiers, media/brightness keys) with a
/// session event tap. Needs Accessibility permission. The mouse keeps working,
/// so the overlay's Unlock button and the countdown can end the lock.
@MainActor
final class KeyboardLocker: ObservableObject {
    static let shared = KeyboardLocker()

    enum Phase: Equatable { case setup, locked, needsPermission }

    @Published var phase: Phase = .setup
    @Published var duration: Int = 60
    @Published var remaining: Int = 0

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var window: NSWindow?

    static var hasPermission: Bool { AXIsProcessTrusted() }

    func present() {
        phase = Self.hasPermission ? .setup : .needsPermission
        showWindow()
    }

    func requestPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func recheckPermission() {
        if Self.hasPermission { phase = .setup }
    }

    func lock() {
        guard Self.hasPermission else { phase = .needsPermission; return }
        guard installTap() else { phase = .needsPermission; return }
        remaining = duration
        phase = .locked
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.remaining -= 1
                if self.remaining <= 0 { self.unlock() }
            }
        }
    }

    func unlock() {
        timer?.invalidate(); timer = nil
        removeTap()
        dismiss()
    }

    func dismiss() {
        if phase == .locked { removeTap(); timer?.invalidate(); timer = nil }
        phase = .setup
        window?.orderOut(nil)
    }

    // MARK: Event tap

    private func installTap() -> Bool {
        removeTap()
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        var mask: CGEventMask = types.reduce(0) { $0 | (1 << CGEventMask($1.rawValue)) }
        mask |= 1 << 14 // NSEventTypeSystemDefined: media, volume, brightness keys

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let refcon {
                    let me = Unmanaged<KeyboardLocker>.fromOpaque(refcon).takeUnretainedValue()
                    if let tap = me.tapForCallback { CGEvent.tapEnable(tap: tap, enable: true) }
                }
                return Unmanaged.passUnretained(event)
            }
            return nil // swallow
        }
        guard let t = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        tap = t
        tapForCallback = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    nonisolated(unsafe) private var tapForCallback: CFMachPort?

    private func removeTap() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil; tapForCallback = nil
    }

    // MARK: Window

    private func showWindow() {
        if window == nil {
            guard let screen = NSScreen.main else { return }
            let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.contentView = NSHostingView(rootView: KeyboardLockView(locker: self))
            window = w
        }
        if let screen = NSScreen.main { window?.setFrame(screen.frame, display: true) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

struct KeyboardLockView: View {
    @ObservedObject var locker: KeyboardLocker
    private let options = [30, 60, 120]

    var body: some View {
        ZStack {
            T.surface.opacity(0.96).ignoresSafeArea()
            VStack(alignment: .leading, spacing: T.s6) {
                switch locker.phase {
                case .needsPermission: permission
                case .setup: setup
                case .locked: locked
                }
            }
            .padding(T.s10)
            .frame(width: 460, alignment: .leading)
            .background(T.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: T.rLg))
            .overlay(RoundedRectangle(cornerRadius: T.rLg).strokeBorder(T.line, lineWidth: 1))
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: T.s6) {
            VStack(alignment: .leading, spacing: T.s2) {
                Eyebrow(text: L("清潔鍵盤", "Keyboard cleaning"), rule: true)
                Text(L("要鎖多久", "Lock the keys for")).font(.tH3).foregroundStyle(T.ink)
                Text(L("鎖定期間所有按鍵都沒有作用。滑鼠與觸控板照常可用，隨時可以按「解鎖」提早結束。",
                       "Every key stops working while locked. The mouse and trackpad still work, so you can click Unlock at any time."))
                    .font(.tBody).foregroundStyle(T.inkBody).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: T.s2) {
                ForEach(options, id: \.self) { s in
                    Chip(title: s < 60 ? L("\(s) 秒", "\(s) s") : L("\(s / 60) 分鐘", "\(s / 60) min"),
                         selected: locker.duration == s) { locker.duration = s }
                }
            }
            HStack(spacing: T.s3) {
                Button(L("開始鎖定", "Lock keyboard")) { locker.lock() }.buttonStyle(.tPrimary)
                Button(L("取消", "Cancel")) { locker.dismiss() }.buttonStyle(.tOutline)
            }
        }
    }

    private var locked: some View {
        VStack(alignment: .leading, spacing: T.s6) {
            VStack(alignment: .leading, spacing: T.s2) {
                Eyebrow(text: L("鍵盤已鎖定", "Keyboard locked"), rule: true)
                Text(String(format: "%d:%02d", locker.remaining / 60, locker.remaining % 60))
                    .font(.tSerif(72)).monospacedDigit().foregroundStyle(T.ink)
                Text(L("可以開始擦拭。時間到會自動解鎖。", "Go ahead and wipe. The keys come back when the timer ends."))
                    .font(.tBody).foregroundStyle(T.inkBody)
            }
            Button(L("解鎖", "Unlock")) { locker.unlock() }.buttonStyle(.tPrimary)
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: T.s6) {
            VStack(alignment: .leading, spacing: T.s2) {
                Eyebrow(text: L("需要權限", "Permission needed"), rule: true)
                Text(L("允許輔助使用", "Allow Accessibility")).font(.tH3).foregroundStyle(T.ink)
                Text(L("要攔截按鍵，Mac Tool 需要「輔助使用」權限。到「系統設定 › 隱私權與安全性 › 輔助使用」打開 Mac Tool，再回來按「重新檢查」。",
                       "To block keys, Mac Tool needs Accessibility access. Turn on Mac Tool in System Settings › Privacy & Security › Accessibility, then come back and click Check again."))
                    .font(.tBody).foregroundStyle(T.inkBody).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: T.s3) {
                Button(L("開啟系統設定", "Open System Settings")) { locker.requestPermission() }.buttonStyle(.tPrimary)
                Button(L("重新檢查", "Check again")) { locker.recheckPermission() }.buttonStyle(.tOutline)
                Button(L("取消", "Cancel")) { locker.dismiss() }.buttonStyle(.tOutline)
            }
        }
    }
}
