#!/bin/bash
# Run conversion tests and AppKit unit tests without registering an input method.
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-all}
case "$mode" in
    core|app|input|all|conversion|learning|candidates|long|long-strict) ;;
    *) echo "usage: $0 [core|app|input|all|conversion|learning|candidates|long|long-strict]" >&2; exit 2 ;;
esac
mkdir -p build
# Core and focused runs share SwiftPM's database and generated dictionary.
# Never replace those resources while a long conversion run is using them.
if [[ -x /usr/bin/lockf && -z "${AZOOKEY_TEST_LOCK_HELD:-}" ]]; then
    exec /usr/bin/lockf -k "$PWD/build/.isolated-test.lock" /usr/bin/env \
        AZOOKEY_TEST_LOCK_HELD=1 "$PWD/Tools/test-isolated.sh" "$mode"
fi
work=$(mktemp -d "$PWD/build/test-run.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
if [[ "$mode" != app && "$mode" != input ]]; then
    # Every focused run crosses the boundary between selection and learning.
    loops=(ConversionCandidateLoopTests LearningCandidateLoopTests ClauseRoundTripLoopTests AutoWordLearningTests)
    shared=$(IFS='|'; echo "${loops[*]}")'|[Ss]tandardPhrase|[Bb]oundaryCollocations|CounterPhrases|ReadingRepairs|[Hh]omophone|[Gg]rammar'
    args=(--package-path Core -Xswiftc -DAZOOKEY_ISOLATED_TESTS)
    # The release converter avoids per-keystroke debug logging for the full corpus.
    strict=0
    if [[ "$mode" == long-strict ]]; then strict=1; fi
    report=${AZOOKEY_LONG_REPORT:-"$PWD/build/long-sentences.tsv"}
    TMPDIR="$work/" NO_COLOR=1 AZOOKEY_LONG_STRICT="$strict" AZOOKEY_LONG_REPORT="$report" \
        swift test "${args[@]}" -c release --filter LongSentenceConversionTests 2>&1 | tee "$work/long.log"
    grep -aFq 'Long sentences: total=1000 ' "$work/long.log" || { echo "Missing long sentence run" >&2; exit 1; }
    if [[ "$mode" == long || "$mode" == long-strict ]]; then exit 0; fi
    args+=(--skip LongSentenceConversionTests)
    case "$mode" in
        learning)   args+=(--filter "$shared|[Ll]earning|[Rr]ecent|[Pp]hraseConnection") ;;
        candidates) args+=(--filter "$shared|[Cc]andidate|[Cc]lause|[Pp]article|[Bb]oundary") ;;
        conversion) args+=(--filter "$shared|[Cc]andidate|[Cc]lause|[Pp]article|[Bb]oundary|[Ll]earning|[Rr]ecent|[Pp]hraseConnection") ;;
    esac
    TMPDIR="$work/" NO_COLOR=1 swift test "${args[@]}" 2>&1 | tee "$work/core.log"
    for suite in "${loops[@]}"; do
        if ! LC_ALL=C grep -aFq "Suite $suite passed" "$work/core.log"; then
            echo "Missing completed Swift test suite: $suite" >&2
            exit 1
        fi
    done
fi
if [[ "$mode" != core ]]; then
    derived="$PWD/build/IsolatedTests"
    tests=azooKeyMacTests
    if [[ "$mode" != app && "$mode" != all ]]; then tests+=/InputFieldTests; fi
    args=(-project azooKeyMac.xcodeproj -scheme azooKeyMac -configuration Debug
          -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived"
          "-only-testing:$tests" -parallel-testing-enabled NO)
    xcodebuild -quiet "${args[@]}" build-for-testing CODE_SIGNING_ALLOWED=NO \
        'PRODUCT_BUNDLE_IDENTIFIER=local.azooKey.tests.$(PRODUCT_NAME:rfc1034identifier)' \
        INFOPLIST_FILE= GENERATE_INFOPLIST_FILE=YES INFOPLIST_KEY_LSBackgroundOnly=YES \
        'OTHER_SWIFT_FLAGS=$(inherited) -DAZOOKEY_ISOLATED_TESTS'
    plist="$derived/Build/Products/Debug/azooKeyMac.app/Contents/Info.plist"
    # Never start a host that advertises a keyboard, shares the production ID or loads NSManualApplication.
    [[ $(plutil -extract CFBundleIdentifier raw "$plist") == local.azooKey.tests.azooKeyMac ]]
    [[ $(plutil -extract LSBackgroundOnly raw "$plist") == true ]]
    for key in InputMethodConnectionName InputMethodServerControllerClass ComponentInputModeDict; do
        if plutil -extract "$key" xml1 -o - "$plist" >/dev/null 2>&1; then
            echo "Unexpected input method key $key" >&2
            exit 1
        fi
    done
    principal=$(plutil -extract NSPrincipalClass raw "$plist" 2>/dev/null || true)
    [[ -z "$principal" || "$principal" == NSApplication ]]
    if ! xcodebuild "${args[@]}" test-without-building CODE_SIGNING_ALLOWED=NO >"$work/app.log" 2>&1; then
        cat "$work/app.log" >&2
        exit 1
    fi
    if [[ "$mode" != app && "$mode" != all ]]; then
        grep -E '^Input field:|^Test Case .*InputFieldTests.* passed|^\*\* TEST' "$work/app.log" || true
    else
        cat "$work/app.log"
    fi
    # Xcode can report success with no matching tests after a target or class rename.
    if ! grep -Fq 'Input field: 36 none 漢字 marked=false cursor=2' "$work/app.log"; then
        echo "No successful NSTextView conversion test found" >&2
        exit 1
    fi
    for test in testZenzaiStandardPhraseAsOneClause testZenzaiCompoundTermChoices testZenzaiParticleChoices testZenzaiRemembersTheSelectedParticlePhrase \
                testZenzaiReusesExplicitCompoundInANewSession; do
        if ! LC_ALL=C grep -aEq "^Test Case .*InputFieldTests.*$test.* passed" "$work/app.log"; then
            echo "Missing completed conversion test: $test" >&2
            exit 1
        fi
    done
fi
