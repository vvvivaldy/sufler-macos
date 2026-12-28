#!/usr/bin/env bash
# Run only on a trusted release Mac with the Sufler signing key in Keychain.
set -euo pipefail
out="$(cd "${1:?Pass the directory containing the release DMG}" && pwd)"
cd "$(dirname "$0")/.."
bin="${SPARKLE_TOOLS:?Point SPARKLE_TOOLS at Sparkle 2.11.1 bin}"
account="io.github.vvvivaldy.Sufler.updates"
plist=Resources/Info.plist
read_key() { /usr/bin/plutil -extract "$1" raw "$plist"; }
version="$(read_key CFBundleShortVersionString)"
build="$(read_key CFBundleVersion)"
minimum="$(read_key LSMinimumSystemVersion)"
bundle="$(read_key CFBundleIdentifier)"
base="https://github.com/vvvivaldy/sufler-macos/releases"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
[[ "$minimum" =~ ^[0-9.]+$ && "$bundle" == io.github.vvvivaldy.Sufler ]]
[[ "$(read_key SUFeedURL)" == "$base/latest/download/appcast.xml" ]]
image="$out/Sufler-$version.dmg"
test -f "$image"
if [[ "$("$bin/generate_keys" --account "$account" -p)" != "$(read_key SUPublicEDKey)" ]]; then
    echo "Missing or mismatched Sufler update signing key." >&2
    exit 1
fi
# Check the actual bundle before signing. An old build number or Ed key can
# leave installed users unable to reach the next release.
tmp="$(mktemp -d "$out/.feed.XXXXXXXX")"
mkdir "$tmp/volume"
cleanup() {
    if mount | grep -Fq " on $tmp/volume ("; then hdiutil detach -quiet "$tmp/volume" || return; fi
    rm -f "$tmp/appcast.xml"
    rmdir "$tmp/volume" "$tmp"
}
trap cleanup EXIT
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$tmp/volume" "$image"
cmp "$plist" "$tmp/volume/Sufler.app/Contents/Info.plist"
codesign --verify --deep --strict "$tmp/volume/Sufler.app"
hdiutil detach -quiet "$tmp/volume"
sign() { "$bin/sign_update" --account "$account" "$@"; }
sig="$(sign -p "$image")"
sign --verify "$image" "$sig"
feed="$tmp/appcast.xml"
cat > "$feed" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Суфлёр</title>
    <sparkle:bundleIdentifier>$bundle</sparkle:bundleIdentifier>
    <item>
      <title>Суфлёр $version</title>
      <link>$base/tag/v$version</link>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="$base/download/v$version/Sufler-$version.dmg" type="application/octet-stream" length="$(stat -f %z "$image")" sparkle:edSignature="$sig" />
    </item>
  </channel>
</rss>
XML
sign "$feed"
sign --verify "$feed"
xmllint --noout "$feed"
mv "$feed" "$out/appcast.xml"
echo "Verified signed update for $version ($build) in $out/appcast.xml"
