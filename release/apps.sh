#!/bin/sh
set -eu
cd "$(dirname "$0")/../app"

flutter build apk --release
flutter build linux --release

rm -rf ../dist/apps
mkdir -p ../dist/apps
cp build/app/outputs/flutter-apk/app-release.apk ../dist/apps/rdbg-android.apk
tar -C build/linux/x64/release -czf ../dist/apps/rdbg-linux-x64.tar.gz --transform 's/^bundle/rdbg/' bundle
ls -lh ../dist/apps
