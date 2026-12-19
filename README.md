<p align="center"><img src="Design/Mark.svg" width="96" alt="Tucklet’s orange fold icon"></p>

# Tucklet

A native Mac menu bar organizer. Click the fold to reveal your apps. Click again to tuck them away, or let the timer do it.

Tucklet is a single SwiftUI and AppKit app with no external package dependencies. It runs without a Dock icon and can start when you sign in.

Practice the three main controls under **General → Quick tour**. The tour opens once on first launch and uses sample icons. Login launches stay quiet.

You can also [download the offline demo](Design/Preview.html) and open it in a browser. Try the three layouts, find a sample icon or simulate a new login. Everything stays in that browser tab.

<p align="center"><img src="Design/General.png" width="720" alt="Light appearance design for Tucklet’s General settings"></p>
<p align="center"><em>General settings design in Figma. The shipping controls follow your Mac’s appearance.</em></p>

## Get started

Build with a recent Swift 6 toolchain on macOS. Apple's Command Line Tools are sufficient. The app targets macOS 13 and later. The macOS 27 filter was tested locally on 27.2.1 on Apple silicon.

```sh
git clone https://github.com/bl4ck0uc4st/Tucklet.git
cd Tucklet
./Scripts/build.sh
open dist
```

1. Drag **Tucklet.app** into **Applications** on the startup disk. On macOS 27 it must run from `/Applications`.
2. Quit any other menu bar organizer. Open Tucklet from Applications.
3. Check **Launch at login** in General. On first launch from Applications, Tucklet registers itself using [Apple’s login item service](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp). macOS may ask you to approve it.
4. On macOS 27, choose **Apps** to keep your favorites visible. On earlier macOS releases, hold Command and drag icons to the left of the divider.

Local builds use an ad hoc signature and have no Apple notarization. The build script also writes a ZIP for the architecture of the build Mac.

## Controls

| Action | Result |
| --- | --- |
| Click Tucklet or press **Control + Option + H** | Toggle the hidden section |
| **Option-click** | Show all sections, including Always hide |
| **Shift-click** | Use Tucklet’s shorter application menus for one reveal |
| Right-click | Open quick actions, settings, timed reveals and Quit |
| **Command + Q** in Tucklet | Close Tucklet’s windows and keep the menu bar icon, shortcuts and timers running |
| **Quit Tucklet** in quick actions or About | Stop Tucklet and restore the full menu bar |
| Reopen Tucklet in Finder | Show all icons and the settings window |
| **Command + 1** through **Command + 5** in settings | Switch panes |

The General pane lets you change or clear the toggle shortcut, set auto-hide from 3 seconds to 5 minutes or Never, and choose one of five menu bar icons. The timer waits while you use the bar or a newly opened menu. For a longer pause, choose **Show all for…** from the menu.

Under **Gestures**, configure hover, scroll, pointer shake, empty-space click, double-click, click away and pointer exit. They start off. You can also record shortcuts for the icon finder and presentation mode.

## Layouts and search on macOS 27

**Everyday**, **Work** and **Personal** have independent app rules. Switch from the sidebar or the menu. Optionally load Work when you attach another display and restore your previous layout when you disconnect.

| Setting | Collapsed | Revealed | Show all |
| --- | --- | --- | --- |
| Keep | Visible | Visible | Visible |
| Hide | Hidden | Visible | Visible |
| Always hide | Hidden | Hidden | Visible |

- Choose how to treat new apps. **Ask me** marks the fold with a dot and brings new entries to the top of Apps.
- **Find an icon** searches by name or bundle identifier. Use the arrow keys and Return to reveal the selected app. Command-Return keeps it visible. Option-Return assigns Always hide.
- **Presenting** hides third-party icons, with exclusions for sensitive apps during a normal reveal. Start it manually or when mirroring a display. Show all ends presentation mode.
- By default Tucklet temporarily reveals the entire bar when the camera or microphone starts so macOS can show its recording controls. This can expose marked apps. Presentation mode is a visual convenience and offers no security guarantees.

## Permissions and compatibility

Manual organization works without Accessibility. This mode lists running apps, including some with no menu icon. A search selection temporarily exposes an app for 12 seconds. Optional Accessibility access supports menu-item detection, Command-drag placement, direct menu opening, bare-space clicks, clock support and the macOS overflow button. You can lock an app against Command-drag changes.

On macOS 27, Tucklet uses an **undocumented menu bar visibility API** through a small Objective-C bridge. Future macOS updates can restrict it. If the API is missing, refuses the request or times out, Tucklet releases its visibility filter. Quitting also releases it.

[macOS 27 has limitations](https://github.com/consolelabs/hidden/blob/develop/docs/macos27-known-limits.md). Multiple icons from one app move together. Focus, Now Playing and some helper apps outside `/Applications` may disappear whenever filtering is active. If clicking the clock does not open Notification Center, use **Show all** first. On older systems, Tucklet uses movable dividers and offers a second always-hidden section.

Preferences stay on your Mac. The app has no analytics, screen recording or background helper. Optional update checks request the latest release metadata from GitHub. They are off by default and never install code. Turn off **Launch at login**, quit Tucklet and remove the app to uninstall.

## Development

```sh
swift test --disable-xctest
./Scripts/build.sh
codesign --verify --deep --strict dist/Tucklet.app
```

The test suite uses Swift Testing, in-memory preferences and simulated visibility handles. It does not alter the running menu bar. The SVG in [Design](Design/Mark.svg) generates all icon sizes at build time.

Tucklet is an independent project inspired by [Hidden Bar](https://github.com/consolelabs/hidden). It includes MIT-licensed compatibility components from that project. See [credits](NOTICE.md) and the [MIT license](LICENSE).
