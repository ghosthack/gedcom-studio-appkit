# Gedcom Studio for macOS (Swift)

A native macOS port of [gedcom-studio](https://github.com/ghosthack/gedcom-studio):
AppKit and Swift, with no third-party packages. The desktop app, the `gedcom-shell`
CLI and the daemon that serves the web app are all ported. See [PORTING.md](PORTING.md).

Work in progress.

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

Tests use Swift Testing (the Command Line Tools ship no XCTest). With only the Command
Line Tools, SwiftPM may not find the Testing macros; pass their plugin path:

```sh
swift test --scratch-path .build-app -Xswiftc -plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing \
  --filter 'GedcomJSONTests|GedcomStudioKitTests'
```

The tests that talk to a daemon start the Java one (`../gedcom-studio/core/target/gedcom-shell.jar`,
or `GEDCOM_SHELL_JAR`) in a temp home on a free port, and are skipped without java.
