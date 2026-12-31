#!/bin/zsh
# Builds Oppi and puts it in Applications. To update, pull and run it again.
#
#   Scripts/install.sh
#
# Needs Xcode. An Oppi that is open hands over to the new one.
set -euo pipefail

repo=${0:A:h:h}
app=/Applications/Oppi.app
number=$(git -C "$repo" rev-list --count HEAD)
temp=${TMPDIR:-/tmp}
# Built outside the repo and thrown away: macOS could open a second copy when you click a notification.
build=$(mktemp -d "${temp%/}/oppi-install-XXXXXX")
trap 'rm -rf "$build"' EXIT

# Xcode's generated scheme turns code coverage on, and an app built with it leaves a default.profraw where it runs.
xcodebuild -project "$repo/Oppi.xcodeproj" -scheme Oppi -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$build" \
  CURRENT_PROJECT_VERSION="$number" CLANG_COVERAGE_MAPPING=NO -quiet build
rm -rf "$app"
ditto "$build/Build/Products/Release/Oppi.app" "$app"
open -n "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
echo "Installed Oppi $version ($number). It's open in the menu bar, and any Oppi that was open is closing."
