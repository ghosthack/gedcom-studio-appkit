#!/bin/sh
# Builds and runs one test target with Swift Testing, as the Command Line Tools
# allow (they ship no XCTest, and `swift test` needs it).
#
#   scripts/test.sh GedcomDaemonTests                 # the whole target
#   scripts/test.sh GedcomDaemonTests DaemonTests     # tests whose name matches a filter
#
# Each target builds in its own scratch folder (.build-<target>), so several
# people can build at once. With Xcode installed, plain `swift test` works too.
set -eu

target=${1:?usage: scripts/test.sh TARGET [FILTER]}
filter=${2:-}
cd "$(dirname "$0")/.."

clt=/Library/Developer/CommandLineTools
scratch=.build-$(printf '%s' "$target" | sed -e 's/Tests$//' -e 's/^Gedcom//' | tr '[:upper:]' '[:lower:]')

swift build --scratch-path "$scratch" \
    -Xswiftc -plugin-path -Xswiftc "$clt/usr/lib/swift/host/plugins/testing" \
    --target "$target"

bundle=$(find "$scratch" -path "*/$target.xctest/Contents/MacOS/$target" -type f -perm -u+x 2>/dev/null | head -n 1)
if [ -z "$bundle" ]; then
    # SwiftPM links the test bundle only when building the test product; do that
    swift build --scratch-path "$scratch" \
        -Xswiftc -plugin-path -Xswiftc "$clt/usr/lib/swift/host/plugins/testing" \
        --build-tests >/dev/null
    bundle=$(find "$scratch" -path "*/$target.xctest/Contents/MacOS/$target" -type f -perm -u+x | head -n 1)
fi
[ -n "$bundle" ] || { echo "no test bundle for $target in $scratch" >&2; exit 1; }
codesign -s - -f "$bundle" >/dev/null 2>&1

set -- --test-bundle-path "$bundle" "$bundle" --testing-library swift-testing
[ -n "$filter" ] && set -- "$@" --filter "$filter"
DYLD_FRAMEWORK_PATH="$clt/Library/Developer/Frameworks" DYLD_LIBRARY_PATH="$clt/Library/Developer/usr/lib" \
    exec "$clt/usr/libexec/swift/pm/swiftpm-testing-helper" "$@"
