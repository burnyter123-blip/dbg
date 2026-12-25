#!/bin/sh
set -eu
cd "$(dirname "$0")/../app"

rm -rf ../dist/apps
mkdir -p ../dist/apps
for system in ${@:-android linux}; do
    case $system in
    android)
        flutter build apk --release
        cp build/app/outputs/flutter-apk/app-release.apk ../dist/apps/rdbg-android.apk
        ;;
    linux)
        flutter build linux --release
        tar -C build/linux/x64/release -czf ../dist/apps/rdbg-linux-x64.tar.gz --transform 's/^bundle/rdbg/' bundle
        ;;
    *)
        echo "apps.sh: there is no system $system" >&2
        exit 1
        ;;
    esac
done
ls -lh ../dist/apps
