import AppKit
import SwiftUI

private typealias TourState<Value> = SwiftUI.State<Value>

/// Kept separate from AppModel so the demonstration never changes a user's bar.
struct TourDemo: Equatable {
    enum Action { case toggle, menu, all }
    var bar = BarState.collapsed
    var showsMenu = false
    var active: Action? {
        if showsMenu { return .menu }
        switch bar {
        case .collapsed: return nil
        case .expanded: return .toggle
        case .all: return .all
        }
    }

    mutating func click(secondary: Bool, option: Bool, rightReveals: Bool) {
        if secondary { perform(rightReveals && !option ? .all : .menu) }
        else { perform(option ? .all : .toggle) }
    }

    mutating func perform(_ action: Action) {
        switch action {
        case .menu:
            showsMenu.toggle()
        case .toggle:
            showsMenu = false
            bar = bar == .collapsed ? .expanded : .collapsed
        case .all:
            showsMenu = false
            bar = bar == .all ? .collapsed : .all
        }
    }
}

/// A real Mac button gives the practice control the same secondary click and
/// modifier behavior as the status item. No event monitor is installed.
private struct PracticeButton: NSViewRepresentable {
    var image: NSImage
    var press: (Bool, Bool) -> Void

    final class Control: NSButton {
        var press: ((Bool, Bool) -> Void)?
        // NSButton normally routes secondary clicks to the contextual menu.
        override func rightMouseDown(with event: NSEvent) {
            press?(true, event.modifierFlags.contains(.option))
        }

        @objc func picked(_ sender: NSButton) {
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []
            press?(modifiers.contains(.control), modifiers.contains(.option))
        }
    }

    func makeNSView(context: Context) -> Control {
        let button = Control(frame: .zero)
        button.title = ""
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.target = button
        button.action = #selector(Control.picked(_:))
        button.sendAction(on: [.leftMouseUp])
        button.setAccessibilityLabel("Practice with the Tucklet icon")
        return button
    }

    func updateNSView(_ view: Control, context: Context) {
        view.image = image
        view.press = press
    }
}

struct QuickTour: View {
    let prefs: Preferences
    let finish: (Bool) -> Void
    @TourState private var demo = TourDemo()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dark: Bool { scheme == .dark }
    private var accent: Color { Color(hex: dark ? 0xFFA682 : 0xAD3C1B) }
    private var card: Color { Color(hex: dark ? 0x31302F : 0xFFFFFF) }
    private var surface: Color { Color(hex: dark ? 0x242322 : 0xFCFAF7) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
                Text("Welcome to Tucklet").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { finish(false) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("Close tour").keyboardShortcut(.cancelAction)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("One icon, three clicks").font(.system(size: 25, weight: .bold)).tracking(-0.6)
                Text("Try the sample bar below. Your real icons stay in place.")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
            preview
            VStack(spacing: 0) {
                lesson(.toggle, "cursorarrow", "Click", "Toggle hidden icons")
                Divider().padding(.horizontal, 12)
                lesson(.menu, "list.bullet", prefs.rightReveal ? "⌥ Right-click" : "Right-click", "Open quick actions")
                Divider().padding(.horizontal, 12)
                lesson(.all, "option", "Option-click", "Show all icons")
            }
            .background(card, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.09)))
            HStack {
                if let shortcut = prefs.shortcut {
                    Text("Toggle shortcut").foregroundStyle(.secondary)
                    Text(shortcut.displayName).fontWeight(.medium).padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                } else {
                    Text("Set a shortcut in General.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { finish(false) }.keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).tint(Color(hex: 0xBB4522)).controlSize(.large)
            }.font(.system(size: 12))
        }
        .padding(24).frame(width: 440).background(surface)
    }

    private func lesson(_ action: TourDemo.Action, _ icon: String, _ label: String, _ description: String) -> some View {
        Button {
            demo.perform(action)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 20).foregroundStyle(accent)
                Text(label).fontWeight(.semibold)
                Spacer(minLength: 4)
                Text(description).foregroundStyle(.secondary)
                Image(systemName: demo.active == action ? "checkmark.circle.fill" : "play.circle")
                    .foregroundStyle(demo.active == action ? accent : Color.secondary)
            }.font(.system(size: 13)).padding(.horizontal, 13).frame(height: 42)
                .background(accent.opacity(demo.active == action ? 0.08 : 0))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label + ", " + description)
    }

    private var preview: some View {
        VStack(spacing: 9) {
            HStack(spacing: 13) {
                Image(systemName: "apple.logo")
                Spacer(minLength: 1)
                if demo.bar == .all { Image(systemName: "key.fill").foregroundStyle(accent) }
                if demo.bar != .collapsed {
                    Image(systemName: "cloud")
                    Image(systemName: "headphones")
                }
                PracticeButton(image: StatusBarController.glyph(style: prefs.glyph.rawValue, closed: demo.bar == .collapsed, marker: false)) { right, option in
                    demo.click(secondary: right, option: option, rightReveals: prefs.rightReveal)
                }
                .frame(width: 32, height: 27)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                Image(systemName: "wifi")
                Image(systemName: "battery.100").font(.system(size: 17))
                Text("9:41").font(.system(size: 12, weight: .semibold))
            }
            .font(.system(size: 14, weight: .medium)).padding(.horizontal, 15).frame(height: 41)
            .background(card, in: RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.10), radius: 5, y: 3)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: demo.bar)
            Group {
                if demo.showsMenu {
                    HStack(spacing: 12) {
                        Button(demo.bar == .collapsed ? "Show icons" : "Hide icons") { demo.perform(.toggle) }
                        Button("Settings → Apps") { finish(true) }
                    }.controlSize(.small)
                } else {
                    switch demo.bar {
                    case .collapsed: Text("The cloud and headphones are hidden.")
                    case .expanded: Text("Hidden icons are visible. The key stays hidden.")
                    case .all: Text("All icons are visible, including the key.")
                    }
                }
            }.font(.system(size: 12, weight: .medium)).frame(height: 23)
        }
        .padding(.horizontal, 18).frame(height: 111)
        .background(LinearGradient(colors: dark ? [Color(hex: 0x522F26), Color(hex: 0x3E342E)] :
            [Color(hex: 0xFCE9D0), Color(hex: 0xF6D0BE)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 15))
    }
}
