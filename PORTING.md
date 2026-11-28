# Swift port — conventions

The native macOS port of [gedcom-studio](https://github.com/ghosthack/gedcom-studio)
(the Java app, checked out at `../gedcom-studio`; the commit ported is in
`Shared/upstream.commit`). Its Java sources are the specification: port behaviour
faithfully, including comments that explain *why*. Don't redesign. Where Java uses a
JVM-only facility (`com.sun.net.httpserver`, FlatLaf, Swing, `FileChannel.lock`, JKS
keystores), use the native macOS equivalent.

## Module map

| Swift target | Java source | Notes |
|---|---|---|
| `GedcomJSON` | `core/…/ged/json` | `Json` parser/writer. Output must match Java byte for byte (key order, escaping, number formatting). |
| `GedcomClient` | `core/…/ged/daemon/Home`, `core/…/ged/client/DaemonClient` | State dir, token, finding/starting the daemon. Used by the app and the CLI. |
| `GedcomCore` | `ged/gedcom`, `ged/model`, `ged/text`, `ged/store`, `ged/vfs`, `ged/edit` | Parser, charsets (ANSEL…), dates and calendars, the model, the virtual filesystem, the edit forms. |
| `GedcomShell` | `ged/shell` | The commands, completer, line editor. |
| `GedcomDaemon` | `ged/daemon` minus `Home`, `ged/client/RemoteShell` | HTTP server (Network.framework), API, views, workspace, shell sessions; serves `Resources/web` verbatim. |
| `gedcom-shell` | `ged/Main` | Executable: the CLI *and* the daemon (`gedcom-shell daemon …`), like the jar. |
| `GedcomStudioKit` | `desktop/…/ged/desktop` | The AppKit app: windows, sidebar, views, charts, edit dialogs. Library so tests can import it. |
| `GedcomStudio` | `DesktopApp` main | Thin `main.swift` that starts `GedcomStudioKit`. Product name `Gedcom Studio`. |

## Rules

- **Swift 6 toolchain, language mode 5** (set in `Package.swift`), macOS 14+. No
  third-party packages: Foundation, Darwin, Network, Security, AppKit, CoreText,
  CoreGraphics, CoreImage only.
- **Names.** Keep Java class and method names (Swift-cased) so modules ported in
  parallel line up. Records → structs, enums stay enums, interfaces → protocols. API
  another module uses is `public`.
- **Concurrency.** Threads + locks (`NSLock`, `DispatchQueue`) the way Java does it are
  fine. Don't fight strict concurrency; mark shared mutable classes `@unchecked Sendable`.
- **Paths and ports.** Never touch `~/.gedcom-shell` (the user's live Java install). The
  Swift default state dir is `~/.gedcom-shell-swift` (override `GEDCOM_SHELL_HOME`, as in
  Java) and the default port is **7390** (Java: 7380). Everything else in the home dir
  (`token`, `daemon.json`, `daemon.properties`, `recent.json`, `recovery/`) keeps Java's
  names and formats.
- **Wire compatibility.** The HTTP API (`../gedcom-studio/docs/api.md`: paths, JSON field
  names and order, status codes, errors, signed addresses) must match Java, so the
  unmodified web app, the Java shell (`GEDCOM_SHELL_HOME=~/.gedcom-shell-swift
  gedcom-shell …`) and the Java desktop app work against the Swift daemon, and the Swift
  app works against the Java daemon. GEDCOM files written by `save` must match Java's
  output byte for byte.
- **Tests.** Swift Testing (`@Suite`/`@Test`; the Command Line Tools here ship no XCTest) in `Tests/<Target>Tests`, with the small `XCTCompat` assert shim. Run them with `scripts/test.sh`. Port the Java tests that pin behaviour;
  GEDCOM fixtures are in `Tests/GedcomCoreTests/fixtures` (`Bundle.module`). Tests that
  start a daemon use a temp `GEDCOM_SHELL_HOME` and port 0 / a free port, never the
  real home.
- **Building in parallel.** Several people build at once: always pass your own scratch
  path, e.g. `swift build --scratch-path .build-core` / `swift test --scratch-path
  .build-core --filter GedcomCoreTests`. Only edit files in your own targets. If you must
  touch `Package.swift`, change only your own target's entry, with a minimal Edit.
- Delete your target's `_Placeholder.swift` / `PlaceholderTests.swift` once it has real files.
- Commit your own files only (`git add Sources/<yours> Tests/<yours>`), small commits,
  with messages that say what was ported.
