import GedcomStudioKit

// Gedcom Studio: the AppKit app, as a plain SwiftPM executable or inside the
// Gedcom Studio.app that scripts/build-app.sh builds. Everything is in
// GedcomStudioKit (a library, so tests can import it).
MainActor.assumeIsolated {
    DesktopApp.main(CommandLine.arguments)
}
