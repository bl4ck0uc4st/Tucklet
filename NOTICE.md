# Credits

Tucklet is an independent macOS utility. [Hidden Bar](https://github.com/consolelabs/hidden) inspired the interaction model and supplied MIT-licensed compatibility code. The original project and its maintainers have no affiliation with this distribution.

The following work comes from or adapts [Hidden Bar at 57a18cf](https://github.com/consolelabs/hidden/tree/57a18cf3ae11e48a5cc345a27eaac486794040a5/hidden). The [MIT license](LICENSE) retains the upstream copyright and permission notice.

- The Objective-C visibility shim and Swift bridge resolve the private macOS 27 menu bar interface at runtime.
- The capture monitor tracks public camera and audio-input activity signals.
- The popup guard, clock support and gesture detection adapt the upstream interaction and recovery logic.

The macOS 27 permission-free selection design also draws on [Ellipsis](https://github.com/ronny/ellipsis). Tucklet includes no Ellipsis source or bundled third-party frameworks.
