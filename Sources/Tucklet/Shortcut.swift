import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Hardware key code and Carbon modifiers are independent of the visible keyboard layout.
struct Shortcut: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(controlKey | optionKey))

    fileprivate static func flags(_ event: NSEvent) -> UInt32 {
        let flags = event.modifierFlags
        return UInt32((flags.contains(.control) ? controlKey : 0)
            | (flags.contains(.option) ? optionKey : 0)
            | (flags.contains(.shift) ? shiftKey : 0)
            | (flags.contains(.command) ? cmdKey : 0))
    }

    fileprivate static func glyphs(_ flags: UInt32) -> String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .compactMap { (flags & UInt32($0.0)) != 0 ? $0.1 : nil }.joined()
    }

    var displayName: String {
        Self.glyphs(modifiers) + (keyName ?? "?")
    }

    private var keyName: String? {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default: break
        }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8,
                            kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15,
                            kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        if let index = functionKeys.firstIndex(of: Int(keyCode)) { return "F\(index + 1)" }

        // Resolve printable keys from the user's current layout, including dead keys.
        guard keyCode <= UInt32(kVK_ANSI_Period) || keyCode == UInt32(kVK_ANSI_Grave),
              let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        var output = [UniChar](repeating: 0, count: 8)
        var length = 0
        var deadKey: UInt32 = 0
        let status = withExtendedLifetime(data) {
            UCKeyTranslate(
                UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self),
                UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKey, output.count, &length, &output
            )
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: output, count: length).uppercased()
    }

    fileprivate func validate() throws {
        let allowed = UInt32(cmdKey | shiftKey | optionKey | controlKey)
        guard modifiers & ~allowed == 0, modifiers & UInt32(cmdKey | controlKey) != 0,
              modifiers != UInt32(cmdKey) else {
            throw ShortcutError("Use Control or pair Command with another modifier.")
        }
        guard keyName != nil else {
            throw ShortcutError("Try a letter, number, arrow or function key.")
        }

        // Carbon can accept a combination that macOS has already reserved.
        var symbolicKeys: Unmanaged<CFArray>?
        if CopySymbolicHotKeys(&symbolicKeys) == noErr,
           let keys = symbolicKeys?.takeRetainedValue() as? [[String: Any]],
           keys.contains(where: {
               $0[kHISymbolicHotKeyEnabled] as? Bool == true
                   && $0[kHISymbolicHotKeyCode] as? UInt32 == keyCode
                   && $0[kHISymbolicHotKeyModifiers] as? UInt32 == modifiers
           }) {
            throw ShortcutError("macOS uses this shortcut. Try another combination.")
        }
    }
}

private struct ShortcutError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor
final class ShortcutManager {
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var current: Shortcut?
    private var identifier = EventHotKeyID(signature: 0x5475636B, id: 0) // Tuck
    private static var serial: UInt32 = 0
    private var localKeys: Any?
    private var isDown = false
    private let onTrigger: () -> Void

    init(onTrigger: @escaping () -> Void) {
        self.onTrigger = onTrigger
    }

    func register(_ shortcut: Shortcut?) throws {
        guard let shortcut else { unregister(); return }
        guard shortcut != current else { return }
        try shortcut.validate()
        if handler == nil { try installHandler() }

        // Acquire the new combination first. A conflict leaves the old one working.
        var next = identifier
        Self.serial &+= 1
        next.id = Self.serial
        var replacement: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, next,
                                         GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &replacement)
        guard status == noErr, let replacement else {
            if current == nil { unregister() }
            throw ShortcutError("Shortcut unavailable. Try another combination.")
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = replacement
        current = shortcut
        // App-directed keyboard events can bypass the system hot-key route.
        // This local fallback sees events addressed only to Tucklet windows.
        if localKeys == nil {
            localKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let current = self.current, ShortcutCapture.active == nil,
                      UInt32(event.keyCode) == current.keyCode,
                      Shortcut.flags(event) == current.modifiers else { return event }
                if !event.isARepeat && !self.isDown { self.onTrigger() }
                return nil
            }
        }
        identifier = next
        isDown = false
    }

    func unregister() {
        if let localKeys { NSEvent.removeMonitor(localKeys) }
        localKeys = nil
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        current = nil
        isDown = false
    }

    deinit {
        if let localKeys { NSEvent.removeMonitor(localKeys) }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }

    private func installHandler() throws {
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let manager = Unmanaged<ShortcutManager>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated { manager.handle(event) }
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw ShortcutError("Unable to start keyboard shortcuts.") }
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID), nil,
                                       MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard status == noErr, id.signature == identifier.signature, id.id == identifier.id else {
            return OSStatus(eventNotHandledErr)
        }
        let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
        guard pressed != isDown else { return noErr }
        isDown = pressed
        if pressed {
            if let recorder = ShortcutCapture.active { recorder.stop() }
            else { onTrigger() }
        }
        return noErr
    }
}

/// Capture only local key events, and only while the user is editing.
@MainActor
private final class ShortcutCapture: ObservableObject {
    static weak var active: ShortcutCapture?
    private var monitor: Any?
    @Published var prompt: String?
    @Published var error: String?

    func start(_ change: @escaping (Shortcut?) throws -> Void) {
        Self.active?.stop()
        Self.active = self
        error = nil
        prompt = "Press keys…"
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .flagsChanged:
                let keys = Shortcut.glyphs(Shortcut.flags(event))
                self.prompt = keys.isEmpty ? "Press keys…" : keys + "…"
                return event
            case .keyDown:
                // Pass the app's Return to Menu Bar command through the recorder.
                if Shortcut.flags(event) == UInt32(cmdKey),
                   event.charactersIgnoringModifiers?.lowercased() == "q" {
                    self.stop()
                    return event
                }
                guard !event.isARepeat else { return nil }
                let code = Int(event.keyCode)
                if code == kVK_Escape { self.stop() }
                else if code == kVK_Delete || code == kVK_ForwardDelete { self.apply(nil, change) }
                else { self.apply(Shortcut(keyCode: UInt32(code), modifiers: Shortcut.flags(event)), change) }
                return nil
            default:
                self.stop()
                return event
            }
        }
        if monitor == nil {
            stop()
            error = "Couldn’t record a shortcut. Try again."
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if Self.active === self { Self.active = nil }
        monitor = nil
        prompt = nil
        error = nil
    }

    func apply(_ shortcut: Shortcut?, _ change: (Shortcut?) throws -> Void) {
        do {
            try change(shortcut)
            stop()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ShortcutRecorder: View {
    let shortcut: Shortcut?
    let onChange: (Shortcut?) throws -> Void
    var canReset = true
    @StateObject private var capture = ShortcutCapture()

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 10) {
                if let prompt = capture.prompt {
                    Label(prompt, systemImage: "keyboard")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 135, minHeight: 24)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                        .overlay(Capsule().stroke(Color.accentColor.opacity(0.7)))
                } else {
                    Button {
                        capture.start(onChange)
                    } label: {
                        Label(shortcut?.displayName ?? "Record shortcut", systemImage: "keyboard")
                            .font(.system(size: 13, weight: .medium))
                            .frame(minWidth: 115)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Record shortcut")
                    .accessibilityValue(shortcut?.displayName ?? "Disabled")
                    .help("Record a keyboard shortcut")
                }
                Button { capture.apply(nil, onChange) } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(shortcut == nil || capture.prompt != nil)
                .accessibilityLabel("Clear shortcut")
                .help("Clear shortcut")
                if canReset {
                    Button { capture.apply(.standard, onChange) } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .buttonStyle(.plain)
                    .disabled(capture.prompt != nil)
                    .accessibilityLabel("Restore default shortcut")
                    .help("Restore \(Shortcut.standard.displayName)")
                }
            }
            if let error = capture.error {
                Text(error).font(.caption).foregroundStyle(.red)
                    .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            } else if capture.prompt != nil {
                Text("Esc to cancel · Delete to clear").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if capture.prompt != nil { capture.stop() }
        }
        .onDisappear { capture.stop() }
    }
}
