#!/bin/bash
# Run conversion tests and AppKit unit tests without registering an input method.
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-all}
case "$mode" in core|app|all) ;; *) echo "usage: $0 [core|app|all]" >&2; exit 2 ;; esac
mkdir -p build
work=$(mktemp -d "$PWD/build/test-run.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
if [[ "$mode" != app ]]; then
    TMPDIR="$work/" swift test --package-path Core -Xswiftc -DAZOOKEY_ISOLATED_TESTS
fi
if [[ "$mode" != core ]]; then
    derived="$PWD/build/IsolatedTests"
    args=(-project azooKeyMac.xcodeproj -scheme azooKeyMac -configuration Debug
          -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived"
          -only-testing:azooKeyMacTests -parallel-testing-enabled NO)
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
    xcodebuild "${args[@]}" test-without-building CODE_SIGNING_ALLOWED=NO
fi
