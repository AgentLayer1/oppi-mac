#!/bin/zsh
# Makes a release in dist: Oppi.dmg, signed, notarized, and opening on a window that says to drag Oppi to Applications,
# and appcast.xml, the signed feed every Oppi already out there reads to update itself.
#
#   Scripts/release.sh
#
# Needs uv, your team in Config/Local.xcconfig, a Developer ID Application certificate, the update key in your Keychain
# (AGENTS.md, Release) and, once, Apple's notary sign-in:
#
#   xcrun notarytool store-credentials oppi
set -euo pipefail

repo=${0:A:h:h}
# The tag has to name exactly what was built.
[[ -z $(git -C "$repo" status --porcelain) ]] || { echo "Commit or put away your changes first." >&2; exit 1 }
commit=$(git -C "$repo" rev-parse HEAD)
number=$(git -C "$repo" rev-list --count HEAD)
image="$repo/dist/Oppi.dmg"
feed="$repo/dist/appcast.xml"
temp=${TMPDIR:-/tmp}
build=$(mktemp -d "${temp%/}/oppi-release-XXXXXX")
trap 'rm -rf "$build"' EXIT

# Xcode's generated scheme turns code coverage on, and an app built with it leaves a default.profraw where it runs.
xcodebuild -project "$repo/Oppi.xcodeproj" -scheme Oppi -configuration Release -destination "generic/platform=macOS" \
  -derivedDataPath "$build/derived" -archivePath "$build/Oppi.xcarchive" \
  CURRENT_PROJECT_VERSION="$number" ENABLE_HARDENED_RUNTIME=YES CLANG_COVERAGE_MAPPING=NO -quiet archive
plutil -create xml1 "$build/export.plist"
plutil -insert method -string developer-id "$build/export.plist"
xcodebuild -exportArchive -archivePath "$build/Oppi.xcarchive" -exportPath "$build/export" \
  -exportOptionsPlist "$build/export.plist" -allowProvisioningUpdates -quiet
app="$build/export/Oppi.app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
# The key every installed copy trusts. A new one has to be put in here too, on purpose.
[[ $(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist") == JcSIcbTGM+Hs0pUU67v9ji+ugrXIw0Q+4eQeTdtN62A= ]] || { echo "The update key changed: installed copies would refuse this for 20 days." >&2; exit 1 }

mkdir -p "$repo/dist"
rm -f "$image" "$feed"
uvx dmgbuild@2.0.0 -s "$repo/Scripts/dmg/settings.py" -D app="$app" -D here="$repo/Scripts/dmg" Oppi "$image"
codesign --sign "Developer ID Application" --timestamp "$image"
xcrun notarytool submit "$image" --keychain-profile oppi --wait
# Fails when Apple turned the image down, so nothing after it runs.
xcrun stapler staple "$image"
# The build read the files here, so they must still be the ones that commit holds.
[[ $(git -C "$repo" rev-parse HEAD) == $commit && -z $(git -C "$repo" status --porcelain) ]] || { echo "Files changed during the build. Run it again." >&2; exit 1 }

mkdir "$build/feed"
cp "$image" "$build/feed"
"$build/derived/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast" --account oppi --maximum-deltas 0 \
  --download-url-prefix "https://github.com/AgentLayer1/oppi-mac/releases/download/v$version/" -o "$feed" "$build/feed"
# Only there when the Keychain's key is the one in Info.plist. With another, no copy would install the update.
grep -q 'sparkle:edSignature=' "$feed"

echo "Oppi $version is ready: $image"
echo "Open it and drag Oppi across once. Then tag this commit and publish it, which the download button points at:"
echo "  ( cd ${(q)repo} && git tag v$version $commit && git push --atomic origin main v$version && gh release create v$version dist/Oppi.dmg dist/appcast.xml --verify-tag --title 'Oppi $version' --generate-notes )"
