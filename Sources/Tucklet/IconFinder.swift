import AppKit
import ApplicationServices
import SwiftUI

// The Swift 6.4 command line tools expose the State macro without its plugin.
// The original SwiftUI property wrapper works with macOS 13 and newer.
private typealias FinderState<Value> = SwiftUI.State<Value>

struct FinderEntry: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
    let section: String
}

struct IconFinder: View {
    let entries: [FinderEntry]
    let launch: (String) -> Void
    let dismiss: () -> Void
    var setRule: ((String, SectionRule) -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @FinderState private var query = ""
    @FinderState private var selection = 0
    @FinderState private var hover: String?
    private let clay = Color(red: 214 / 255, green: 91 / 255, blue: 54 / 255)

    // Preserve menu bar order for ties. A short query such as "dpx" can
    // reach Dropbox without displacing exact names or contiguous matches.
    static func ranked(_ entries: [FinderEntry], query: String) -> [FinderEntry] {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: options, locale: .current)
        guard !text.isEmpty else { return entries }
        var exact = [FinderEntry](), prefixes = [FinderEntry](), contains = [FinderEntry]()
        var loose: [(entry: FinderEntry, skips: Int)] = []
        for entry in entries {
            let name = entry.name.folding(options: options, locale: .current)
            if name == text {
                exact.append(entry)
            } else if name.hasPrefix(text) {
                prefixes.append(entry)
            } else if name.contains(text) || entry.section.localizedStandardContains(text)
                        || (text.contains(".") && entry.id.localizedStandardContains(text)) {
                contains.append(entry)
            } else {
                var rest = text[...], skips = 0
                for letter in name {
                    if letter != rest.first { skips += 1; continue }
                    rest.removeFirst()
                    if rest.isEmpty {
                        loose.append((entry, skips))
                        break
                    }
                }
            }
        }
        return exact + prefixes + contains + loose.sorted { $0.skips < $1.skips }.map(\.entry)
    }

    var body: some View {
        let matches = Self.ranked(entries, query: query)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(clay)
                FinderField(query: $query, move: { step in
                    if !matches.isEmpty {
                        selection = (selection + step + matches.count) % matches.count
                    }
                }, open: { rule in
                    guard matches.indices.contains(selection) else { return }
                    let id = matches[selection].id
                    if let rule { setRule?(id, rule) } else { launch(id) }
                }, close: dismiss)
                .frame(height: 26)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Clear search")
                }
                Button(action: dismiss) { key("esc") }
                    .accessibilityLabel("Close icon finder").help("Close")
            }
            .padding(.horizontal, 18).frame(height: 56)
            Divider()
            if matches.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: entries.isEmpty ? "menubar.rectangle" : "magnifyingglass")
                        .font(.system(size: 27)).foregroundStyle(.secondary)
                    Text(entries.isEmpty ? "No icons available" : "No matching icons")
                        .font(.system(size: 15, weight: .semibold))
                    Text(entries.isEmpty ? "Open a menu bar app and try again." : "Try another app name or section.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(matches.indices, id: \.self) { index in
                                row(matches[index], selected: selection == index).id(index)
                            }
                        }
                        .padding(9)
                    }
                    .onChange(of: selection) { index in
                        if matches.indices.contains(index) { reader.scrollTo(index) }
                    }
                    .onChange(of: query) { _ in reader.scrollTo(0, anchor: .top) }
                }
            }
            Divider()
            HStack(spacing: 4) {
                if setRule == nil {
                    Text(matches.count == 1 ? "1 icon" : "\(matches.count) icons")
                        .monospacedDigit()
                    Spacer()
                }
                key("↑↓")
                Text("Move")
                Spacer(minLength: 8)
                key("↩")
                Text(entries.first?.section == "Reveal" ? "Reveal icon" : "Open menu")
                if let setRule {
                    Spacer(minLength: 8)
                    Button {
                        if matches.indices.contains(selection) { setRule(matches[selection].id, .visible) }
                    } label: { HStack(spacing: 4) { key("⌘↩"); Text("Keep") } }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(matches.isEmpty)
                    Spacer(minLength: 8)
                    Button {
                        if matches.indices.contains(selection) { setRule(matches[selection].id, .always) }
                    } label: { HStack(spacing: 4) { key("⌥↩"); Text("Always hide") } }
                    .keyboardShortcut(.return, modifiers: .option)
                    .disabled(matches.isEmpty)
                }
            }
            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9)
            .padding(.horizontal, 18).frame(height: 38)
        }
        .frame(width: 465, height: 365)
        .buttonStyle(.plain)
        .background(scheme == .dark ? Color(nsColor: .windowBackgroundColor)
                    : Color(red: 0.988, green: 0.980, blue: 0.960))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.13), lineWidth: 1).allowsHitTesting(false))
        .onChange(of: query) { _ in selection = 0; hover = nil }
        .onExitCommand(perform: dismiss)
    }

    private func key(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 18)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.15), lineWidth: 0.75))
    }

    private func row(_ entry: FinderEntry, selected: Bool) -> some View {
        let background = selected ? clay.opacity(scheme == .dark ? 0.25 : 0.13)
                                  : Color.primary.opacity(hover == entry.id ? 0.055 : 0)
        return Button { launch(entry.id) } label: {
            HStack(spacing: 10) {
                Image(nsImage: entry.icon).resizable().interpolation(.high)
                    .scaledToFit().frame(width: 28, height: 28)
                Text(entry.name).font(.system(size: 14, weight: selected ? .semibold : .medium))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                Text(entry.section).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "return").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(clay).opacity(selected ? 1 : 0)
            }
            .padding(.horizontal, 11).frame(height: 40)
            .background(background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .onHover { inside in
            if inside { hover = entry.id }
            else if hover == entry.id { hover = nil }
        }
        .accessibilityLabel("\(entry.name), \(entry.section)")
        .accessibilityHint(entry.section == "Reveal" ? "Reveal icon" : "Open menu")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Using the field editor's commands keeps text navigation and IME composition native.
// No event monitor is installed for the palette.
private struct FinderField: NSViewRepresentable {
    @Binding var query: String
    let move: (Int) -> Void
    let open: (SectionRule?) -> Void
    let close: () -> Void

    func makeCoordinator() -> Delegate { Delegate(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.placeholderString = "Find an icon"
        field.setAccessibilityLabel("Find an icon")
        field.font = .systemFont(ofSize: 19)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        DispatchQueue.main.async { [weak field] in
            guard let field else { return }
            field.window?.makeFirstResponder(field)
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.owner = self
        if field.stringValue != query { field.stringValue = query }
    }

    final class Delegate: NSObject, NSTextFieldDelegate {
        var owner: FinderField
        init(_ owner: FinderField) { self.owner = owner }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { owner.query = field.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.moveUp(_:)): owner.move(-1)
            case #selector(NSResponder.moveDown(_:)): owner.move(1)
            case #selector(NSResponder.insertNewline(_:)),
                 #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
                 #selector(NSResponder.insertLineBreak(_:)):
                // Some field editors handle Option-Return before menu shortcuts.
                let flags = NSApp.currentEvent?.modifierFlags.intersection([.command, .option, .control, .shift]) ?? []
                if flags == .command { owner.open(.visible) }
                else if flags == .option { owner.open(.always) }
                else if flags.isEmpty { owner.open(nil) }
                else { return false }
            case #selector(NSResponder.cancelOperation(_:)): owner.close()
            default: return false
            }
            return true
        }
    }
}

// Accessibility approach based on Hidden Bar's PaletteItemPresser.
// Copyright 2019 Dwarves Foundation, 2026 Console Labs (MIT).
enum ExtraMenu {
    @MainActor
    static func press(bundleID: String, completion: @escaping (Bool) -> Void) {
        let pids = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !$0.isTerminated }.map(\.processIdentifier)
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let bars = NSScreen.screens.map { screen in
            CGRect(x: screen.frame.minX, y: top - screen.frame.maxY, width: screen.frame.width,
                   height: max(NSStatusBar.system.thickness, screen.safeAreaInsets.top, 32))
        }
        Task {
            let success = await Task.detached(priority: .userInitiated) {
                guard AXIsProcessTrusted() else { return false }
                for pid in pids {
                    let app = AXUIElementCreateApplication(pid)
                    guard let bar = attribute(app, kAXExtrasMenuBarAttribute),
                          CFGetTypeID(bar) == AXUIElementGetTypeID() else { continue }
                    for item in children(bar as! AXUIElement) where visible(item, in: bars) {
                        if let result = tryPress(item) { return result }
                        // Newer menu bars wrap the button in a hosting view.
                        for child in children(item) {
                            if let result = tryPress(child) { return result }
                        }
                    }
                }
                return false
            }.value
            completion(success)
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, 0.45)
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func visible(_ item: AXUIElement, in bars: [CGRect]) -> Bool {
        var point = CGPoint.zero, size = CGSize.zero
        guard let origin = attribute(item, kAXPositionAttribute), CFGetTypeID(origin) == AXValueGetTypeID(),
              AXValueGetValue(origin as! AXValue, .cgPoint, &point),
              let bounds = attribute(item, kAXSizeAttribute), CFGetTypeID(bounds) == AXValueGetTypeID(),
              AXValueGetValue(bounds as! AXValue, .cgSize, &size), size.width > 0, size.height > 0
        else { return false }
        let center = CGPoint(x: point.x + size.width / 2, y: point.y + size.height / 2)
        return bars.contains { $0.contains(center) }
    }

    // nil means this is a container. After sending a press, never send it twice,
    // even if a menu opens modally and the accessibility request times out.
    private static func tryPress(_ item: AXUIElement) -> Bool? {
        AXUIElementSetMessagingTimeout(item, 0.45)
        var actions: CFArray?
        guard AXUIElementCopyActionNames(item, &actions) == .success,
              (actions as? [String])?.contains(kAXPressAction) == true else { return nil }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }
}
