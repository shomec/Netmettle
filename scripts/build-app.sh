#!/bin/zsh
# Builds dist/Netmettle.app and dist/Netmettle.dmg, for Apple silicon and Intel Macs.
# Needs only Apple's Command Line Tools.
#
#   ./scripts/build-app.sh            app and disk image
#   ./scripts/build-app.sh --app-only just the app, for this Mac's processor (quicker)
#
# Optional, with a paid Apple Developer account, so the download opens without a warning:
#   SIGN_ID         name of your "Developer ID Application" certificate
#   NOTARY_PROFILE  profile saved with: xcrun notarytool store-credentials
set -euo pipefail
cd "${0:A:h}/.."
[[ -d /Library/Developer/CommandLineTools ]] && export DEVELOPER_DIR=${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}
app_only=false
case "${1:-}" in
  "") ;;
  --app-only) app_only=true ;;
  *) echo "Usage: $0 [--app-only]" >&2; exit 2 ;;
esac
version=1.1
sign_id=${SIGN_ID:--}
notary=${NOTARY_PROFILE:-}
if [[ -n "$notary" && "$sign_id" == "-" ]]; then echo "NOTARY_PROFILE also needs SIGN_ID" >&2; exit 2; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

swift build -c release
binaries=(.build/release/Netmettle)
if ! $app_only; then
  # The other processor gets its own folder, so .build/release always holds this Mac's version.
  [[ $(uname -m) == arm64 ]] && other=x86_64 || other=arm64
  build=(swift build -c release --product Netmettle --triple $other-apple-macosx14.0 --scratch-path .build/$other)
  $build
  binaries+=("$($build --show-bin-path)/Netmettle")
fi

app=dist/Netmettle.app
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create $binaries -output "$app/Contents/MacOS/Netmettle"
set_dir=$work/AppIcon.iconset; mkdir -p "$set_dir"
swift scripts/icon.swift "$set_dir"
iconutil -c icns "$set_dir" -o "$app/Contents/Resources/AppIcon.icns"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Netmettle</string>
<key>CFBundleIdentifier</key><string>local.netmettle.demo</string>
<key>CFBundleExecutable</key><string>Netmettle</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.education</string>
<key>NSHumanReadableCopyright</key><string>Copyright © 2026 Shome Choudhury. All rights reserved.</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
P
if [[ "$sign_id" == "-" ]]; then codesign --force --sign - "$app"
else codesign --force --options runtime --timestamp --sign "$sign_id" "$app"; fi
codesign --verify --strict "$app"
echo "Built $PWD/$app"
if $app_only; then exit 0; fi

# The disk image: the app beside a shortcut to Applications, to drag it onto.
dmg=dist/Netmettle.dmg
mkdir "$work/image"
ditto "$app" "$work/image/Netmettle.app"
ln -s /Applications "$work/image/Applications"
cp LICENSE "$work/image/License.txt"
if [[ -z "$notary" ]]; then cat > "$work/image/How to install.txt" <<T
1. Drag Netmettle onto the Applications folder.
2. Open Netmettle from Applications. macOS will say it cannot check the app, because
   it is not registered with Apple. Click Done, not Move to Trash.
3. Open System Settings, then Privacy & Security. Scroll down to the message about
   Netmettle and click Open Anyway. You only need to do this once.

On macOS 14 you can instead Control-click the app, choose Open, then click Open.

Netmettle needs macOS 14 or later.
T
fi
rm -f "$dmg"
hdiutil create -quiet -volname Netmettle -srcfolder "$work/image" -fs HFS+ -format UDZO "$dmg"
if [[ "$sign_id" != "-" ]]; then codesign --timestamp --sign "$sign_id" "$dmg"; fi
if [[ -n "$notary" ]]; then
  xcrun notarytool submit "$dmg" --keychain-profile "$notary" --wait
  xcrun stapler staple "$dmg"
fi
hdiutil verify -quiet "$dmg"
echo "Built $PWD/$dmg"
