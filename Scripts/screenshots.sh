#!/bin/zsh
# Photographs the app with made-up agents, in dark (panel.png) and light (panel-light.png).
#
#   Scripts/screenshots.sh [pictures folder]
#
# Needs Xcode, Bun and a checkout of the agentlayer plugin, beside this one or in AGENTLAYER_PLUGIN. The panel shows for
# a few seconds while it works; leave the Mac alone until it's done.
set -euo pipefail

repo=${0:A:h:h}
plugin=${AGENTLAYER_PLUGIN:-"$repo/../agentlayer-agent"}
plugin=${plugin:A}
pictures=${1:-"$repo/docs/images"}
pictures=${pictures:A}
temp=${TMPDIR:-/tmp}
stage=$(mktemp -d "${temp%/}/oppi-screenshots-XXXXXX")
app="$repo/build/Build/Products/Debug/Oppi.app"
# The copy it builds goes too: macOS could open that one, not yours, when you click a notification.
trap 'rm -rf "$stage" "$app"' EXIT

bun "$plugin/skills/dashboard/scripts/demo-home.ts" --agents "$stage/Documents/Agents" > /dev/null
xcodebuild -project "$repo/Oppi.xcodeproj" -scheme Oppi -configuration Debug \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$repo/build" -quiet build
# In a made-up home folder, so Settings shows ~/Documents/Agents/Oppi and none of your own paths.
mkdir "$stage/Developer"
ln -s "$plugin" "$stage/Developer/agentlayer-agent"
CFFIXED_USER_HOME="$stage" "$app/Contents/MacOS/Oppi" screenshots \
  "$stage/Documents/Agents" "$stage/Developer/agentlayer-agent" "$pictures"
