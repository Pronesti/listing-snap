#!/bin/sh
# Builds ListingSnap and installs it in your personal Applications folder.
set -e
cd "$(dirname "$0")"
xcodebuild -quiet -project App/ListingSnap.xcodeproj -scheme ListingSnap \
    -configuration Release -derivedDataPath DerivedData build
pkill -x ListingSnap || true
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/ListingSnap.app"
# Moved, not copied, so Spotlight can't open a leftover copy instead.
mv DerivedData/Build/Products/Release/ListingSnap.app "$HOME/Applications/ListingSnap.app"
echo "Installed $HOME/Applications/ListingSnap.app"
