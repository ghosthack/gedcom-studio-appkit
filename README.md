# Gedcom Studio for macOS (Swift)

A native macOS port of [gedcom-studio](https://github.com/ghosthack/gedcom-studio):
AppKit and Swift, with no third-party packages. The desktop app, the `gedcom-shell`
CLI and the daemon that serves the web app are all ported. See [PORTING.md](PORTING.md).

Everything is built on the same daemon as the Java version and speaks the same HTTP API,
so the Swift and Java shells, desktop apps and the web app can be mixed freely. The Swift
side keeps its own state in `~/.gedcom-shell-swift` and listens on port 7390, so it never
touches a Java install (`~/.gedcom-shell`, port 7380).

## The desktop app (Gedcom Studio)

`GedcomStudioKit` is the AppKit port of the Java desktop app (`desktop/…/ged/desktop`):
sidebar with search and sort, person/family/record pages, ancestors and descendants
charts, edit and relative dialogs (sheets), photo viewer, history (⌘[ ⌘]), live updates
from other front ends, light/dark following the system (or View ▸ Appearance). It is a
client of the gedcom-shell daemon, found through `daemon.json` in the state directory
(`~/.gedcom-shell-swift`, or `GEDCOM_SHELL_HOME`).

Build the app bundle (both executables in `Contents/MacOS`, icon rendered from the app's
own drawing, ad-hoc signed):

```sh
scripts/build-app.sh                 # dist/Gedcom Studio.app
open "dist/Gedcom Studio.app"        # or: open -a "dist/Gedcom Studio.app" family.ged
```

**Hidden families.** A family marked hidden (`edit @F2@ hidden=yes` in the shell, or
"Hide this family on person pages" in the family editor; saved as `1 _HIDE Y`) is left
off person pages behind a "Show 1 hidden family" link, and shown everywhere else, as in
the Java app (see its README's
[Hidden families](https://github.com/ghosthack/gedcom-studio#hidden-families)). Person
pages list a person's own families most recent first, which the Java app doesn't (yet).

When no daemon is running, the app starts one as `gedcom-shell daemon run --background`,
using the `gedcom-shell` beside it in `Contents/MacOS` (or on the `PATH`).

| variable | what |
|---|---|
| `GEDCOM_SHELL_HOME` | the daemon's state directory (default `~/.gedcom-shell-swift`) |
| `GEDCOM_SHELL_DAEMON_CMD` | the command that runs the daemon instead of the bundled `gedcom-shell`; run by `/bin/sh` with `daemon run --background` appended, e.g. `java -jar …/gedcom-shell.jar` to use the Java daemon |
| `GEDCOM_DESKTOP_NO_PREFS` | set: don't read or write the app's preferences (tests, screenshots) |

The app passes its state directory to the daemon it starts, so a Java daemon started this
way writes `daemon.json` where the app looks. Against the Java daemon, without touching a
live install:

```sh
export GEDCOM_SHELL_HOME=$TMPDIR/gsh-test
mkdir -p $GEDCOM_SHELL_HOME && echo port=7391 > $GEDCOM_SHELL_HOME/daemon.properties
GEDCOM_SHELL_DAEMON_CMD="java -jar ../gedcom-studio/core/target/gedcom-shell.jar" \
  "dist/Gedcom Studio.app/Contents/MacOS/Gedcom Studio" Tests/GedcomCoreTests/fixtures/mediciFamily.ged
```

`"Gedcom Studio" --screenshots OUT_DIR FILE.ged` renders every page, chart and dialog in
both themes to PNGs (the Java `Screenshots` tool; it draws the views itself, so it needs
no screen recording permission).

## The shell and the daemon (`gedcom-shell`)

The same commands as the Java `gedcom-shell`, with the same output (checked byte for byte
against the Java jar). See the Java README for the shell itself.

```sh
swift build --product gedcom-shell     # or use the one in "dist/Gedcom Studio.app/Contents/MacOS"
gedcom-shell FILE.ged                  # interactive; starts the daemon if needed
gedcom-shell FILE.ged -c 'ls; show'    # scripted; uses the daemon only if it is running
gedcom-shell -S FILE.ged               # standalone, no daemon
gedcom-shell web FILE.ged              # the web app, in your browser
gedcom-shell daemon start|status|pair FILE.ged|stop [--force]|run [--port N --bind A --tls KS.p12]
```

Differences from the Java daemon:
- TLS takes a PKCS#12 keystore only (`keytool -importkeystore -deststoretype pkcs12`
  converts a JKS one). The password comes from `GEDCOM_SHELL_TLS_PASSWORD` or `tls.password`.
- Shell history goes to `~/.gedcom_shell_swift_history`.
- A Swift daemon started on a port a Java daemon left seconds before can fail to bind for
  about 30 s (TIME_WAIT; Network.framework has no SO_REUSEADDR).
- Outside an app bundle, the `GedcomStudio_GedcomDaemon.bundle` resource bundle (the web
  app) must sit next to the executable.

## Tests

Tests use Swift Testing (the Command Line Tools ship no XCTest). `scripts/test.sh` builds
and runs one target the way the Command Line Tools allow:

```sh
for t in GedcomJSONTests GedcomCoreTests GedcomShellTests GedcomDaemonTests GedcomStudioKitTests; do
  scripts/test.sh $t
done
scripts/test.sh GedcomDaemonTests CrossCompat    # a filter
```

With Xcode installed, plain `swift test` works too.

The comparison tests (the shell's golden run, the daemon's cross-compatibility suite) and
the app's window tests start the Java jar (`../gedcom-studio/core/target/gedcom-shell.jar`,
or `GEDCOM_SHELL_JAR`/`GEDCOM_JAVA_JAR`) in a temp home on a free port, and are skipped
without java.
