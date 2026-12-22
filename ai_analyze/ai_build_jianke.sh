#!/bin/bash
# Build the app, tests, or an isolated in-memory fixture using Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

mode=${1:-build}
build=output/JianKeBuild
app="${2:-output}/简刻.app"
sources=../Sources/JianKe
common=("$sources"/Model/*.swift "$sources"/UI/*.swift
        "$sources"/App/Installation.swift "$sources"/App/MenuCountdown.swift)
entry="$sources/App/JianKeApp.swift"
args=(-module-cache-path "$build/modules" -target arm64-apple-macos14 -parse-as-library)
flags=(-Osize -whole-module-optimization)
executable=JianKe
identifier=local.hu.JianKe
case "$mode" in
    build|test) ;;
    fixture|verify-rest)
        executable=JianKeFixture
        identifier=local.hu.JianKeFixture
        app="$build/$executable.app"
        flags=(-D JK_FIXTURE)
        ;;
    *) echo "Usage: $0 [build|test|fixture|verify-rest]" >&2; exit 2 ;;
esac

mkdir -p "$build" "$app/Contents/MacOS" "$app/Contents/Resources"
if [[ ! -e "$build/AppIcon.icns" || ai_jianke_icon.swift -nt "$build/AppIcon.icns" ]]; then
    swiftc -module-cache-path "$build/modules" -Osize ai_jianke_icon.swift -o "$build/icon"
    "$build/icon" "$build/AppIcon.iconset"
    iconutil -c icns "$build/AppIcon.iconset" -o "$build/AppIcon.icns"
fi

cp "$build/AppIcon.icns" "$app/Contents/Resources/"
swiftc "${args[@]}" "${flags[@]}" "${common[@]}" "$entry" -o "$build/$executable"
cp "$build/$executable" "$app/Contents/MacOS/$executable"
info="$app/Contents/Info.plist"
cp ../Resources/Info.plist "$info"
if [[ "$executable" == JianKeFixture ]]; then
    for key in CFBundleName CFBundleDisplayName CFBundleExecutable; do
        plutil -replace "$key" -string "$executable" "$info"
    done
    plutil -replace CFBundleIdentifier -string "$identifier" "$info"
fi
plutil -lint "$info"
codesign --force --sign - --identifier "$identifier" "$app"
codesign --verify --strict --verbose=2 "$app"
du -sh "$app"

if [[ "$mode" == test ]]; then
    swiftc "${args[@]}" "${common[@]}" ../Tests/JianKeTests.swift -o "$build/tests"
    "$build/tests" "$build" "$app" | tee output/jianke_test_results.txt
elif [[ "$mode" == verify-rest ]]; then
    "$app/Contents/MacOS/$executable" --verify-rest | tee "$build/rest-alarm.log"
    grep -q '^PASS automatic break' "$build/rest-alarm.log"
    grep -q '^PASS real one-minute break' "$build/rest-alarm.log"
fi
