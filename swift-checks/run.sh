#!/usr/bin/env bash
# Run the content checks against the app's CURRENT model sources.
#
# The real suite (CFAL3Tests/QuestionBankIntegrityTests.swift) needs Xcode,
# because every test there loads content through ContentLoader and that imports
# SwiftData and SwiftUI. This package covers the part that does not need them:
# the content models are Foundation-only, so on Linux they decode the JSON
# exactly as the app will, and the house-style ratchets run with the suite's own
# regexes under Foundation's own regex engine.
#
# The app's sources are COPIED IN at build time rather than duplicated in the
# repository, so this can never check a stale copy of a model. The copy is
# gitignored. If a model gains a dependency on SwiftData or SwiftUI, the build
# breaks here, which is the correct signal: the content layer stopped being
# testable without Xcode.
set -euo pipefail

cd "$(dirname "$0")"
APP=../CFAL3
DEST=Sources/ContentCheck/_app

if ! command -v swift >/dev/null 2>&1; then
    echo "no swift toolchain on PATH." >&2
    echo "On Linux: download a release from https://download.swift.org and put its usr/bin on PATH." >&2
    echo "On macOS: run the real suite instead -- xcodebuild test -scheme CFAL3" >&2
    exit 127
fi

rm -rf "$DEST"
mkdir -p "$DEST"
# Every Foundation-only model the content files decode into, plus the one
# utility a model reaches for. StudySchedule.swift is deliberately absent: its
# statics take a SwiftData type, so it cannot build here and no content file
# checked below needs it.
for f in "$APP"/Models/Content/*.swift; do
    case "$(basename "$f")" in
        StudySchedule.swift) continue ;;
    esac
    cp "$f" "$DEST/"
done
cp "$APP"/Utilities/Formatting.swift "$DEST/"

echo "copied $(ls "$DEST" | wc -l) app source file(s)"

# The ratchet regexes in Ratchets.swift are copies of the suite's. Verify them
# before running, or this is just a second mirror with the same weakness as the
# Python one.
if command -v python3 >/dev/null 2>&1; then
    ( cd .. && python3 -I scripts/verify_swift_patterns.py ) || {
        echo "pattern verification failed; not running the ratchets" >&2
        exit 1
    }
fi

swift run -c release ContentCheck "$@"
