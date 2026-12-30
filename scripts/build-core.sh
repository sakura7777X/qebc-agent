#!/bin/sh
# Build the Go encryption core as a C static library.
# Usage: build-core.sh linux | windows | apple
set -eu
cd "$(dirname "$0")/.."
export GOTOOLCHAIN=local GOTELEMETRY=off GOPROXY=off GOSUMDB=off CGO_ENABLED=1
core() { # output-directory
    mkdir -p "build/$1"
    go build -buildvcs=false -mod=vendor -trimpath -ldflags='-s -w' \
        -buildmode=c-archive -o "build/$1/libqenc.a" ./cmd/qenc-core
}
case "${1:?linux, windows or apple}" in
linux) core linux ;;
windows) # mingw-w64; set CC=gcc when already on Windows
    export GOOS=windows GOARCH=amd64 GOAMD64=v1 CC="${CC:-x86_64-w64-mingw32-gcc}"
    core windows ;;
apple)
    slice() { # name goos goarch sdk clang-arch min-version-flag [extra tags]
        sdk=$(xcrun --sdk "$4" --show-sdk-path)
        CC="$(xcrun --sdk "$4" --find clang)"
        export CC GOOS="$2" GOARCH="$3"
        export CGO_CFLAGS="-isysroot $sdk -arch $5 $6" CGO_LDFLAGS="-isysroot $sdk -arch $5 $6"
        core "apple/$1"
    }
    slice macos-arm64 darwin arm64 macosx arm64 -mmacosx-version-min=15.0
    slice macos-x86_64 darwin amd64 macosx x86_64 -mmacosx-version-min=15.0
    slice ios-arm64 ios arm64 iphoneos arm64 -miphoneos-version-min=16.4
    slice sim-arm64 ios arm64 iphonesimulator arm64 -mios-simulator-version-min=16.4
    slice sim-x86_64 ios amd64 iphonesimulator x86_64 -mios-simulator-version-min=16.4
    cd build/apple
    rm -rf headers macos sim QencCore.xcframework
    mkdir -p headers macos sim
    cp ../../cmd/qenc-core/qenc_core.h headers/
    printf 'module QencCore {\n    header "qenc_core.h"\n    export *\n}\n' > headers/module.modulemap
    lipo -create macos-arm64/libqenc.a macos-x86_64/libqenc.a -output macos/libqenc.a
    lipo -create sim-arm64/libqenc.a sim-x86_64/libqenc.a -output sim/libqenc.a
    xcodebuild -create-xcframework \
        -library macos/libqenc.a -headers headers \
        -library ios-arm64/libqenc.a -headers headers \
        -library sim/libqenc.a -headers headers \
        -output QencCore.xcframework ;;
*) echo 'linux, windows or apple' >&2; exit 2 ;;
esac
