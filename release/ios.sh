#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

case ${1:-device} in
device)
    target=aarch64-apple-ios
    platform=iphoneos
    ;;
simulator)
    target=aarch64-apple-ios-sim
    platform=iphonesimulator
    ;;
*)
    echo "ios.sh: device or simulator, not $1" >&2
    exit 1
    ;;
esac

IPHONEOS_DEPLOYMENT_TARGET=15.0 cargo rustc --package rdbg-app-core --lib --locked --no-default-features --release \
    --crate-type staticlib --target "$target"
mkdir -p "app/build/ios-core/$platform"
cp "target/$target/release/librdbg_app_core.a" "app/build/ios-core/$platform/"

cd app
if [ "$platform" = iphonesimulator ]; then
    flutter build ios --simulator --debug
    exit
fi
flutter build ios --release --no-codesign
rm -rf build/ios/Payload ../dist/apps/rdbg-ios-unsigned.ipa
mkdir -p build/ios/Payload ../dist/apps
cp -R build/ios/iphoneos/Runner.app build/ios/Payload/
(cd build/ios && zip -qry ../../../dist/apps/rdbg-ios-unsigned.ipa Payload)
ls -lh ../dist/apps
