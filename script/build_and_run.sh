#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-run}"
config="${CONFIGURATION:-debug}"
app="$PWD/dist/Sufler.app"
if [[ "$mode" != --build-only ]]; then
    pkill -f "^$app/Contents/MacOS/Sufler([[:space:]]|$)" >/dev/null 2>&1 || true
fi
./script/prepare.sh
swift build -c "$config" --product Sufler
binDir="$(swift build -c "$config" --show-bin-path)"
mkdir -p "$app/Contents/"{MacOS,Resources,Frameworks}
cp "$binDir/Sufler" "$app/Contents/MacOS/Sufler"
# Replace the entire framework, preserving Sparkle's signed helpers and symlinks.
framework="$app/Contents/Frameworks/Sparkle.framework"
if [[ -d "$framework" ]]; then rm -rf "$framework"; fi
ditto "$binDir/Sparkle.framework" "$framework"
cp Resources/Info.plist "$app/Contents/"
cp .vendor/{ru.tzf,vad.onnx} LICENSE Licenses/* "$app/Contents/Resources/"
if [[ -f Resources/Sufler.icns ]]; then cp Resources/Sufler.icns "$app/Contents/Resources/"; fi
codesign --force --sign "${SIGN_IDENTITY:--}" --identifier io.github.vvvivaldy.Sufler "$app"
codesign --verify --deep --strict "$app"
case "$mode" in
    --build-only) echo "$app" ;;
    run) /usr/bin/open -n "$app" ;;
    --verify) /usr/bin/open -n "$app"; sleep 2; pgrep -x Sufler ;;
    --debug) lldb -- "$app/Contents/MacOS/Sufler" ;;
    --logs|--telemetry) /usr/bin/open -n "$app"; /usr/bin/log stream --info --style compact --predicate 'process == "Sufler"' ;;
    *) echo "usage: $0 [run|--verify|--build-only|--debug|--logs|--telemetry]" >&2; exit 2 ;;
esac
