import SwiftUI
import ServiceManagement

private typealias Local<Value> = SwiftUI.State<Value>

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Local private var filter = ""
    @Local private var allRunning = false
    private var dark: Bool { scheme == .dark }
    private var accent: Color { Color(hex: dark ? 0xFF936B : 0xC44925) }
    private var paper: Color { Color(hex: dark ? 0x232322 : 0xFCFBF8) }
    private var panel: Color { Color(hex: dark ? 0x2D2D2B : 0xFFFFFF) }
    private var clay: Color { Color(hex: 0xD65B36) }
    private var divider: Color { Color.primary.opacity(dark ? 0.12 : 0.09) }
    private var sidebar: Color { Color(hex: dark ? 0x1E1E1D : 0xF2EFE9) }

    var body: some View {
        HStack(spacing: 0) {
            navigation
            Rectangle().fill(divider).frame(width: 1)
            VStack(alignment: .leading, spacing: 16) {
                header
                if model.tab == .apps && AppModel.native {
                    notices
                    apps
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            notices
                            switch model.tab {
                            case .general: general
                            case .apps: legacy
                            case .gestures: gestures
                            case .presenting: presenting
                            case .about: about
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 18)
                    }.id(model.tab)
                }
            }.padding(.horizontal, 27).padding(.top, 35).padding(.bottom, 9)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 760, height: 540)
        .background(paper).tint(clay)
        .font(.system(size: 13))
        .ignoresSafeArea()
        .sheet(isPresented: $model.tourPresented) {
            QuickTour(prefs: model.prefs) { chooseApps in
                model.tourPresented = false
                if chooseApps {
                    model.tab = .apps
                    model.reloadApps()
                    model.scan()
                }
            }
        }
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
                Text("Tucklet").font(.system(size: 21, weight: .bold, design: .rounded))
            }.padding(.leading, 4).padding(.bottom, 22)
            ForEach(Pane.allCases.filter { AppModel.native || $0 != .presenting }, id: \.self) { pane in
                Button {
                    model.tab = pane
                    if pane == .apps { model.reloadApps(); model.scan() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: pane.symbol).font(.system(size: 15, weight: .medium)).frame(width: 21)
                        Text(pane.rawValue).font(.system(size: 14, weight: model.tab == pane ? .semibold : .regular))
                        Spacer()
                        if pane == .apps && !model.pendingApps.isEmpty && model.prefs.newApp == .ask {
                            Circle().fill(accent).frame(width: 6, height: 6)
                        }
                    }.foregroundStyle(model.tab == pane ? accent : Color.primary.opacity(0.82))
                        .padding(.horizontal, 10).frame(height: 36)
                        .background(model.tab == pane ? clay.opacity(dark ? 0.2 : 0.13) : .clear,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character(String((Pane.allCases.firstIndex(of: pane) ?? 0) + 1))), modifiers: .command)
            }
            Spacer()
            if AppModel.native {
                Menu {
                    ForEach(Layout.allCases) { choice in
                        Button { model.selectLayout(choice) } label: { Label(choice.rawValue, systemImage: choice.symbol) }
                    }
                } label: {
                    HStack {
                        Image(systemName: model.prefs.layout.symbol)
                        Text(model.prefs.layout.rawValue)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }.padding(9).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).padding(.bottom, 7)
            }
            HStack(spacing: 8) {
                Circle().fill(model.appIssue != nil || model.capturePaused ? Color.orange : Color(hex: 0x45A272))
                    .frame(width: 8, height: 8)
                Text(model.statusText).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Button { model.status.showMenu() } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15))
                }.buttonStyle(.plain).accessibilityLabel("Quick actions").help("Open Tucklet menu")
            }.padding(.leading, 9).padding(.trailing, 4).padding(.bottom, 4)
        }
        .padding(.top, 48).padding(.horizontal, 14).padding(.bottom, 19)
        .frame(width: 190).frame(maxHeight: .infinity)
        .background(sidebar)
    }

    private var header: some View {
        HStack {
            Text(model.tab.rawValue).font(.system(size: 25, weight: .bold)).tracking(-0.55)
            Spacer()
            switch model.tab {
            case .general:
                Button { model.tourPresented = true } label: {
                    Label("Quick tour", systemImage: "questionmark.circle")
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 6)
                action(model.collapsed ? "Show icons" : "Hide icons", symbol: model.collapsed ? "eye" : "eye.slash") { model.toggle() }
            case .apps:
                Button { model.openFinder() } label: { Label("Find an icon", systemImage: "magnifyingglass") }
                Button { model.change(.all) } label: { Text("Show all") }
            case .presenting:
                action(model.presenting ? "Stop presenting" : "Start presenting", symbol: "display") {
                    model.setPresentation(!model.presenting)
                }
            case .about:
                Button { model.openURL() } label: { Label("GitHub", systemImage: "arrow.up.right") }
            default: EmptyView()
            }
        }.frame(height: 33)
    }

    private func action(_ label: String, symbol: String, _ press: @escaping () -> Void) -> some View {
        Button(action: press) {
            Label(label, systemImage: symbol).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white).padding(.horizontal, 13).frame(height: 30)
                .background(Color(hex: 0xBF4624), in: Capsule())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var notices: some View {
        if let note = model.appIssue ?? model.message {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(accent)
                Text(note).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if model.appIssue == nil {
                    Button { model.message = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                } else { Button("Show all") { model.change(.all) } }
            }.font(.system(size: 12)).padding(11).background(clay.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        } else if !model.status.isOrdered {
            HStack {
                Text("The divider is on the wrong side of the toggle.")
                Button("Reset positions") { model.status.resetPositions() }
            }
        } else if model.capturePaused {
            HStack {
                Text("All icons are visible while a camera or microphone is in use.")
                Spacer()
                Button("Hide again") { model.change(.collapsed) }
            }.font(.caption)
        } else if let end = model.pauseUntil {
            HStack {
                Text("All icons shown until \(end, style: .time)")
                Spacer()
                Button("Resume") { model.change(.collapsed) }
            }
        }
    }

    private var preview: some View {
        VStack(spacing: 13) {
            HStack(spacing: 13) {
                Image(systemName: "apple.logo").font(.system(size: 15))
                Text("Finder").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 3)
                if !model.collapsed {
                    HStack(spacing: 13) {
                        ForEach(["cloud.fill", "waveform", "headphones"], id: \.self) { name in Image(systemName: name) }
                    }.foregroundStyle(.secondary).transition(.opacity.combined(with: .move(edge: .trailing)))
                }
                Button { model.toggle() } label: {
                    Image(nsImage: StatusBarController.glyph(style: model.prefs.glyph.rawValue, closed: model.collapsed, marker: false))
                        .foregroundStyle(accent).font(.system(size: 14, weight: .bold))
                        .frame(width: 27, height: 25).background(clay.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).accessibilityLabel("Toggle bar preview and menu icons")
                Image(systemName: "wifi")
                Image(systemName: "battery.100").font(.system(size: 17))
                Text("9:41").font(.system(size: 12, weight: .medium))
            }
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 16).frame(height: 39)
            .background(panel.opacity(0.95), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 5, y: 3)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.collapsed)
            Text(model.prefs.rightReveal ? "Option-right-click for settings. Right-click to reveal all." :
                 "Click the menu bar icon to toggle. Right-click for options.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.primary.opacity(0.74))
        }
        .padding(.horizontal, 24).frame(height: 110)
        .background(LinearGradient(colors: dark ? [Color(hex: 0x492E28), Color(hex: 0x3F332B)]
                                     : [Color(hex: 0xFAD7C2), Color(hex: 0xF9E8D6), Color(hex: 0xF9DACF)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(panel, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(divider, lineWidth: 1))
    }

    private var rule: some View { Rectangle().fill(divider).frame(height: 1).padding(.horizontal, 15) }

    private func row<Content: View>(_ title: String, _ icon: String, note: String? = nil,
                                    @ViewBuilder control: () -> Content) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon).foregroundStyle(.secondary).font(.system(size: 15, weight: .medium)).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }.layoutPriority(1)
            Spacer(minLength: 5)
            control()
        }.padding(.horizontal, 15).padding(.vertical, 7).frame(minHeight: 46)
    }

    private func toggle(_ title: String, _ icon: String, _ binding: Binding<Bool>, note: String? = nil) -> some View {
        row(title, icon, note: note) { Toggle(title, isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.small) }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 3)
    }

    @ViewBuilder private var general: some View {
        preview
        group {
            toggle("Launch at login", "power", Binding(get: { model.login == .enabled }, set: { model.setLogin($0) }))
            if model.login == .requiresApproval {
                Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }.padding(.leading, 45).padding(.bottom, 12)
            }
            rule
            toggle("Hide icons at launch", "eye.slash", $model.prefs.filterAtLaunch)
            rule
            row("Auto-hide", "timer") {
                Picker("Auto-hide", selection: $model.prefs.delay) {
                    Text("Never").tag(0)
                    ForEach([3, 5, 10, 15, 30, 60, 120, 300], id: \.self) { delay in
                        Text(delay < 60 ? "\(delay) seconds" : delay == 60 ? "1 minute" : "\(delay / 60) minutes").tag(delay)
                    }
                }.labelsHidden().frame(width: 128)
            }
            rule
            row("Toggle shortcut", "keyboard") { ShortcutRecorder(shortcut: model.prefs.shortcut, onChange: model.record) }
            if let error = model.shortcutError { hint(error).padding(.leading, 44).padding(.bottom, 10) }
        }
        group {
            row("Menu bar icon", "menubar.rectangle") {
                HStack(spacing: 3) {
                    ForEach(Glyph.allCases, id: \.self) { style in
                        Button { model.prefs.glyph = style } label: {
                            Image(nsImage: StatusBarController.glyph(style: style.rawValue, closed: true, marker: false))
                                .frame(width: 32, height: 25)
                                .foregroundStyle(style == model.prefs.glyph ? accent : Color.secondary)
                                .background(style == model.prefs.glyph ? clay.opacity(0.14) : .clear,
                                            in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(style.rawValue.capitalized).accessibilityLabel(style.rawValue)
                    }
                }
            }
            rule
            toggle("Dim the icon when collapsed", "circle.lefthalf.filled", $model.prefs.fade)
        }
        if AppModel.native {
            hint("Choose which apps stay visible in Apps. Option-click Tucklet to show everything.")
        }
    }

    private var filteredApps: [Candidate] {
        let sorted = model.items.filter { app in
            let include = !model.accessible || allRunning || model.verified.isEmpty || model.verified.contains(app.id)
                || model.prefs.rules[app.id] != nil || model.pendingApps.contains(app.id)
            return include && (filter.isEmpty || app.name.localizedCaseInsensitiveContains(filter) ||
                                app.id.localizedCaseInsensitiveContains(filter))
        }
        return sorted.filter { model.pendingApps.contains($0.id) } + sorted.filter { !model.pendingApps.contains($0.id) }
    }

    @ViewBuilder private var apps: some View {
        HStack(spacing: 10) {
            Picker("Layout", selection: Binding(get: { model.prefs.layout }, set: model.selectLayout)) {
                ForEach(Layout.allCases) { layout in Text(layout.rawValue).tag(layout) }
            }.pickerStyle(.segmented).labelsHidden()
            TextField("Filter apps", text: $filter).textFieldStyle(.roundedBorder).frame(width: 166)
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("New apps").fontWeight(.medium)
                Picker("New apps", selection: $model.prefs.newApp) {
                    ForEach(NewApp.allCases, id: \.self) { policy in Text(policy.rawValue).tag(policy) }
                }.labelsHidden().frame(width: 94)
                Spacer()
                if model.accessible {
                    Toggle("All running apps", isOn: $allRunning)
                } else {
                    Button("Enable drag detection…") { Catalog.ask() }
                }
            }
            if model.accessible {
                hint("⌘-drag across Tucklet to switch sides. Lock an app to ignore drags.")
            } else {
                hint("This list includes running apps without menu icons. Keep leaves an icon visible. Always hide reveals it only with Show all.")
            }
        }
        group {
            ScrollView {
                LazyVStack(spacing: 0) {
                    let matching = filteredApps
                    if matching.isEmpty { hint("No matching apps. Try a different filter.").padding(24) }
                    ForEach(matching) { app in
                        HStack(spacing: 8) {
                            Image(nsImage: app.icon).resizable().frame(width: 26, height: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.name).lineLimit(1).truncationMode(.middle)
                                if app.pid == nil { Text("Not running").foregroundStyle(.secondary).font(.caption) }
                                else if app.outsideApplications { Text("Outside /Applications").font(.caption).foregroundStyle(.secondary) }
                                else if model.pendingApps.contains(app.id) { Text("New").font(.caption).foregroundStyle(accent) }
                            }.help(app.id)
                            Spacer(minLength: 0)
                            if model.pendingApps.contains(app.id) {
                                Button("Keep") { model.place(app.id, .visible) }.controlSize(.small)
                            }
                            if model.accessible {
                                Button {
                                    if model.prefs.locked.contains(app.id) { model.prefs.locked.remove(app.id) }
                                    else { model.prefs.locked.insert(app.id) }
                                } label: {
                                    Image(systemName: model.prefs.locked.contains(app.id) ? "lock.fill" : "lock.open")
                                        .foregroundStyle(model.prefs.locked.contains(app.id) ? accent : .secondary)
                                }.buttonStyle(.plain).help("Ignore Command-drags for \(app.name)")
                            }
                            Picker(app.name, selection: Binding(get: { model.prefs.rule(for: app.id) },
                                                               set: { model.place(app.id, $0) })) {
                                ForEach(SectionRule.allCases) { section in Text(section.rawValue).tag(section) }
                            }.pickerStyle(.segmented).labelsHidden().frame(width: 211)
                        }.padding(.horizontal, 12).frame(height: 44)
                        rule
                    }
                }
            }
        }
        HStack {
            Button("Keep all") { massPlace(.visible) }
            Button("Hide all") { massPlace(.hidden) }
            if model.accessible {
                Button("Use icon positions") { model.change(.all); delayedRead() }.disabled(!model.prefs.followDrag)
            }
            Spacer()
            Button { model.reloadApps(); model.scan() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        }.padding(.bottom, 15)
    }

    private func massPlace(_ rule: SectionRule) {
        var prefs = model.prefs
        for app in filteredApps { prefs.place(app.id, in: rule); model.pendingApps.remove(app.id) }
        model.prefs = prefs
    }

    private func delayedRead() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.scan(importAll: true) }
    }

    @ViewBuilder private var gestures: some View {
        group {
            row("Find an icon", "magnifyingglass") {
                ShortcutRecorder(shortcut: model.prefs.finderShortcut, onChange: model.recordFinder, canReset: false)
            }
            if AppModel.native {
                rule
                row("Toggle presenting", "display") {
                    ShortcutRecorder(shortcut: model.prefs.presentationShortcut, onChange: model.recordPresenting, canReset: false)
                }
            }
        }
        group {
            toggle("Hover over Tucklet", "cursorarrow", $model.prefs.hoverIcon)
            rule
            toggle("Hover anywhere in the menu bar", "menubar.rectangle", $model.prefs.hover)
            if model.prefs.hover || model.prefs.hoverIcon {
                rule
                row("Hover delay", "hourglass") {
                    Slider(value: $model.prefs.hoverDelay, in: 0.1...1.5, step: 0.05).frame(width: 150)
                    Text(String(format: "%.2f s", model.prefs.hoverDelay)).monospacedDigit().frame(width: 55)
                }
            }
            rule
            toggle("Scroll down to show, up to hide", "scroll", $model.prefs.scroll)
            rule
            toggle("Shake the pointer to reveal", "cursorarrow.motionlines", $model.prefs.shake)
            rule
            toggle("Click empty menu bar space", "cursorarrow.click", $model.prefs.emptyClick,
                   note: model.accessible ? nil : "Needs Accessibility for hit testing.").disabled(!model.accessible)
            rule
            toggle("Hide when leaving the bar", "arrow.down.to.line", $model.prefs.leave)
            rule
            toggle("Hide after a click elsewhere", "computermouse", $model.prefs.outside)
        }
        group {
            toggle("Use the full menu bar on reveal", "arrow.left.and.right", $model.prefs.openWide,
                   note: "Temporarily switches to Tucklet’s shorter app menus. Shift-click to use this once.")
            rule
            toggle("Right-click to show all", "menubar.arrow.up.rectangle", $model.prefs.rightReveal,
                   note: "Use Option-right-click to open the menu.")
            rule
            toggle("Double-click to show all", "hand.tap", $model.prefs.doubleReveal,
                   note: "Also works with two shortcut presses. Accessibility lets Tucklet open the macOS overflow menu.")
            if AppModel.native {
                rule
                toggle("Follow Command-drags", "command", $model.prefs.followDrag,
                       note: "Move icons left of the fold to hide them.").disabled(!model.accessible)
            }
        }
        if !model.accessible { Button("Enable Accessibility…") { Catalog.ask() } }
    }

    @ViewBuilder private var presenting: some View {
        hint("Start presenting to hide third-party icons. Click the fold to bring back everything except apps marked below and those set to Always hide.")
        group {
            toggle("Start when a display is mirrored", "rectangle.on.rectangle", $model.prefs.automaticPresentation)
            rule
            toggle("Use Work on a second display", "display.2", $model.prefs.deskSwitch,
                   note: "Returns to the previous layout after disconnecting.")
            rule
            toggle("Show all when the camera or mic starts", "video", $model.prefs.monitorCapture,
                   note: "Reveals every icon, including marked apps, so you can see which app is recording.")
            rule
            toggle("Pause for macOS extras", "moon", $model.prefs.pauseForExtras,
                   note: "Keep the full bar when Focus or Now Playing is detected. Requires Accessibility.").disabled(!model.accessible)
        }
        Text("Keep hidden while presenting").font(.headline)
        group {
            ForEach(model.items) { app in
                HStack {
                    Image(nsImage: app.icon).resizable().frame(width: 24, height: 24)
                    Text(app.name)
                    Spacer()
                    Toggle(app.name, isOn: Binding(get: { model.prefs.sensitive.contains(app.id) }, set: { enabled in
                        if enabled { model.prefs.sensitive.insert(app.id) } else { model.prefs.sensitive.remove(app.id) }
                    })).labelsHidden()
                }.padding(.horizontal, 15).frame(height: 41)
            }
        }
        hint("This is a visual aid. It cannot prevent information from appearing in notifications or screen shares.")
    }

    @ViewBuilder private var legacy: some View {
        hint("Hold Command and drag icons left of the divider to hide them. Move favorites to its right.")
        group {
            toggle("Always-hidden section", "eye.slash", $model.prefs.legacyAlways)
            rule
            toggle("Single icon while expanded", "menubar.rectangle", $model.prefs.legacySingle)
            rule
            toggle("Hide divider when collapsed", "line.diagonal", $model.prefs.legacyHideDivider)
        }
        HStack {
            Button("Show all dividers") { model.change(.all) }
            Button("Reset positions") { model.status.resetPositions() }
        }
    }

    @ViewBuilder private var about: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                Text("Tucklet").font(.system(size: 22, weight: .bold, design: .rounded))
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.1"
                Text("Version \(version)  ·  Made for macOS").foregroundStyle(.secondary)
            }
        }
        group {
            row("Updates", "arrow.triangle.2.circlepath", note: model.updateStatus.isEmpty ? nil : model.updateStatus) {
                if model.updateAvailable { Button("View release") { model.openURL("/releases/latest") } }
                Button("Check now") { model.checkForUpdates() }
            }
            rule
            toggle("Check GitHub at launch", "network", $model.prefs.checkUpdates,
                   note: "Optional, once a day at most. No automatic downloads.")
            rule
            toggle("Show settings at launch", "macwindow", Binding(get: { model.prefs.showSettingsAtLaunch ?? false },
                                                                    set: { model.prefs.showSettingsAtLaunch = $0 }))
            rule
            row("Accessibility", "accessibility", note: "Only used for icon positions, menu actions and clock support.") {
                Button(model.accessible ? "Enabled" : "Enable…") { Catalog.ask() }.disabled(model.accessible)
            }
        }
        if AppModel.native {
            hint("macOS 27 uses an undocumented menu bar filter. Some Apple controls and apps outside /Applications can disappear while filtering. Use Show all before clicking the clock if needed.")
        }
        hint("Built with SwiftUI and AppKit. Includes MIT-licensed components from Hidden Bar by Dwarves Foundation and Console Labs.")
        HStack {
            Button("License") { model.openURL("/blob/main/LICENSE") }
            Button("Report an issue") { model.openURL("/issues") }
            Spacer()
            Button("Quit Tucklet") { NSApp.terminate(nil) }
        }
    }
}
