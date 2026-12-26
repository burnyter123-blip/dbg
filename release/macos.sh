#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

MACOSX_DEPLOYMENT_TARGET=12.0 cargo rustc --package rdbg-app-core --lib --locked --no-default-features \
    --features http --release --crate-type staticlib --target aarch64-apple-darwin
mkdir -p app/build/macos-core
cp target/aarch64-apple-darwin/release/librdbg_app_core.a app/build/macos-core/

cd app
flutter build macos --release
mkdir -p ../dist/apps
rm -f ../dist/apps/rdbg-macos-arm64.zip
ditto -c -k --keepParent build/macos/Build/Products/Release/rdbg.app ../dist/apps/rdbg-macos-arm64.zip
ls -lh ../dist/apps
