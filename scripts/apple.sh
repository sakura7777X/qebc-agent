#!/bin/bash
# Build and test the Apple apps on a Mac. Commands: core | mac-test | mac-app | mac-check | ios-build | ios-test | ios-screens | ipa
# Set DEVICE to a simulator UDID for the ios-* commands.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/build/out"; DERIVED="$PWD/build/derived"; SHOTS="$PWD/build/screens"
mkdir -p "$OUT" "$SHOTS" build/logs
PROJECT=(-project apple/QENC.xcodeproj -scheme "$([[ $1 == mac-* ]] && echo QENC-Mac || echo QENC)" -derivedDataPath "$DERIVED" COMPILER_INDEX_STORE_ENABLE=NO)

xcode() { # log-name arguments...
    local log="build/logs/$1.log"; shift
    if ! xcodebuild "$@" 2>&1 | tee "$log" | { grep --line-buffered -E "^Test (Case|Suite) |t = .*(Tap|Wait|Find|Check)|画面 |^    (字|键) " || true; }; then
        grep -E "error:|failed:|\*\* .* FAILED|Fatal|crashed" "$log" | sort -u | head -80
        tail -25 "$log"; return 1
    fi
    grep -E "^Test Case .*passed|Executed [0-9]+ tests|\*\* .*SUCCEEDED" "$log" | tail -40 || true
    grep -E "/apple/.*warning:" "$log" | sort -u | head -30 || true
}

case "$1" in
core) ./scripts/build-core.sh apple ;;

mac-test)
    xcode mac-test "${PROJECT[@]}" -destination "platform=macOS,arch=$(uname -m)" -only-testing:QENCTests \
        CODE_SIGN_IDENTITY=- CODE_SIGN_ENTITLEMENTS= ENABLE_APP_SANDBOX=NO test ;;

mac-app)
    xcode mac-app "${PROJECT[@]}" -configuration Release -destination 'generic/platform=macOS' \
        ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
    APP="$DERIVED/Build/Products/Release/QENC.app"
    lipo -archs "$APP/Contents/MacOS/QENC"
    codesign --verify --strict --verbose=2 "$APP"
    codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert xml1 -o - -
    codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q app-sandbox
    if codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -qE 'network|get-task-allow'; then
        echo 'unexpected entitlement'; exit 1
    fi
    rm -f "$OUT/QENC-macOS.zip"
    ditto -c -k --keepParent "$APP" "$OUT/QENC-macOS.zip" ;;

mac-check) # Drive the finished, sandboxed app from outside.
    WORK="$HOME/QENC 检查"; rm -rf "$WORK"; mkdir -p "$WORK/资料"
    ditto -x -k "$OUT/QENC-macOS.zip" "$WORK"
    APP="$WORK/QENC.app"
    DATA=internal/threshold/testdata
    cp $DATA/public.qpub "$WORK/"; for k in A B C; do cp "$DATA/$k.txt" "$WORK/$k.qkey"; done
    cp $DATA/reference.qage "$WORK/资料/旧密文.bin.qage"; printf '你好' > "$WORK/资料/说明.txt"
    until_file() { for _ in $(seq 60); do [ -e "$1" ] && return 0; sleep 0.5; done; screencapture -x "$SHOTS/mac-error.png"; echo "missing $1"; ls -laR "$WORK/资料"; exit 1; }
    open -a "$APP"; sleep 6; screencapture -x "$SHOTS/mac-first.png"
    open -a "$APP" "$WORK/public.qpub" "$WORK/A.qkey" "$WORK/C.qkey"; sleep 2; screencapture -x "$SHOTS/mac-home.png"
    open -a "$APP" "$WORK/资料/说明.txt"; until_file "$WORK/资料/说明.txt.qage"; sleep 1; screencapture -x "$SHOTS/mac-done.png"
    open -a "$APP" "$WORK/资料/旧密文.bin.qage"; until_file "$WORK/资料/旧密文.bin"
    cmp "$WORK/资料/旧密文.bin" $DATA/plaintext.bin
    printf '粘贴' > "$WORK/资料/粘 贴.txt"
    printf '"%s"' "$WORK/资料/粘 贴.txt" | LC_ALL=en_US.UTF-8 pbcopy
    if osascript -e 'tell application "System Events" to keystroke "v" using command down'; then until_file "$WORK/资料/粘 贴.txt.qage"; else echo 'paste keystroke not allowed on this machine'; fi
    cp "$WORK/资料/说明.txt.qage" "$OUT/from-mac.qage"
    pkill -x QENC; sleep 2; open -a "$APP" "$WORK/资料/说明.txt.qage"; until_file "$WORK/资料/说明 (2).txt"
    cmp "$WORK/资料/说明 (2).txt" "$WORK/资料/说明.txt"
    [ "$(stat -f %Lp "$WORK/资料/说明 (2).txt")" = 600 ]
    ls -la "$WORK/资料"; pkill -x QENC; echo 'mac app checks passed'
    DEBUG_APP="$DERIVED/Build/Products/Debug/QENC.app"
    for s in home need needpublic confirm newkeys working done partial failed generated keys settings toast; do
        "$DEBUG_APP/Contents/MacOS/QENC" -screen "$s" & pid=$!
        for _ in $(seq 20); do sleep 0.5; id=$(swift scripts/window-id.swift "$pid" 2>/dev/null || true); [ -n "$id" ] && break; done
        sleep 1.5; [ -n "$id" ] && screencapture -x -l"$id" "$SHOTS/mac-screen-$s.png"; kill "$pid"; wait "$pid" 2>/dev/null || true
    done ;;

ios-build)
    # Xcode only offers simulators the project file itself allows, so lower it in this checkout.
    [ -z "${IOS_MIN:-}" ] || sed -i '' "s/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]*;/IPHONEOS_DEPLOYMENT_TARGET = $IOS_MIN;/" apple/QENC.xcodeproj/project.pbxproj
    xcodebuild "${PROJECT[@]}" -showdestinations 2>&1 | grep "$DEVICE" || true
    xcode ios-build "${PROJECT[@]}" -destination "platform=iOS Simulator,id=$DEVICE" \
        CODE_SIGNING_ALLOWED=NO build-for-testing ;;

ios-test)
    xcrun simctl bootstatus "$DEVICE" -b | tail -3; date
    rm -rf build/ios.xcresult
    status=0
    xcode ios-test "${PROJECT[@]}" -destination "platform=iOS Simulator,id=$DEVICE" \
        CODE_SIGNING_ALLOWED=NO -resultBundlePath build/ios.xcresult -parallel-testing-enabled NO \
        -test-timeouts-enabled YES -default-test-execution-time-allowance 300 test-without-building || status=$?
    date
    mkdir -p "$SHOTS/flow" && xcrun xcresulttool export attachments --path build/ios.xcresult --output-path "$SHOTS/flow" || true
    exit $status ;;

ios-screens)
    xcrun simctl bootstatus "$DEVICE" -b > /dev/null
    xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState charged --batteryLevel 100 || true
    xcrun simctl install "$DEVICE" "$DERIVED/Build/Products/Debug-iphonesimulator/QENC.app"
    for s in home need needpublic confirm newkeys working done partial failed generated keys settings toast; do
        xcrun simctl terminate "$DEVICE" local.qenc.apple 2>/dev/null || true
        xcrun simctl launch "$DEVICE" local.qenc.apple -screen "$s" > /dev/null
        sleep 2.2; xcrun simctl io "$DEVICE" screenshot "$SHOTS/ios-$s.png" > /dev/null 2>&1
    done ;;

ipa)
    xcode ipa "${PROJECT[@]}" -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
    rm -rf build/payload; mkdir -p build/payload/Payload
    cp -R "$DERIVED/Build/Products/Release-iphoneos/QENC.app" build/payload/Payload/
    APP=build/payload/Payload/QENC.app
    # An ad-hoc signature only carries the entitlement list. Without one,
    # TrollStore adds a debugging entitlement that requires Developer Mode.
    codesign --force --sign - --generate-entitlement-der --entitlements apple/QENC-ios.entitlements "$APP"
    plutil -p "$APP/Info.plist" | grep -E 'MinimumOSVersion|ShortVersion|CFBundleIdentifier|FileSharing|InPlace'
    [ "$(plutil -extract MinimumOSVersion raw "$APP/Info.plist")" = 16.5 ]
    [ "$(lipo -archs "$APP/QENC")" = arm64 ]
    rm -f "$OUT/QENC-iOS.ipa"; (cd build/payload && zip -qry "$OUT/QENC-iOS.ipa" Payload); ls -l "$OUT" ;;
*) sed -n 2,4p "$0"; exit 2 ;;
esac
