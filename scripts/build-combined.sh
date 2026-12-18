#!/usr/bin/env bash
# Package the combined LiveContainer + SideStore IPA from:
#   archive.xcarchive (built from this repository)
#   ss/build/SideStore.xcarchive (built from pinned LiveContainer/SideStore + memoryfix patch)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LC_ARCHIVE="${LC_ARCHIVE:-$ROOT/archive.xcarchive}"
SS_APP="${SS_APP:-$ROOT/ss/build/SideStore.xcarchive/Products/Applications/SideStore.app}"
SIDELC="$ROOT/.github/sidelc"
[ -d "$LC_ARCHIVE" ] || { echo "missing $LC_ARCHIVE" >&2; exit 1; }
[ -d "$SS_APP" ] || { echo "missing $SS_APP" >&2; exit 1; }

rm -rf "$ROOT/work" "$ROOT/dist"
mkdir -p "$ROOT/work" "$ROOT/dist"
cd "$ROOT/work"

curl -fsSL -o dylibify https://github.com/LiveContainer/dylibify/releases/download/1.0/dylibify
chmod +x dylibify

if ! command -v ldid >/dev/null 2>&1; then
  brew install ldid
fi

cp -R "$LC_ARCHIVE/Products/Applications" Payload
APP="Payload/LiveContainer.app"
PB=/usr/libexec/PlistBuddy
PLIST="$APP/Info.plist"

# --- SideStore integration keys, copied from .github/build_github.sh ---
$PB -c 'Add :ALTAppGroups array' "$PLIST"
$PB -c 'Add :ALTAppGroups: string group.com.SideStore.SideStore' "$PLIST"

$PB -c "Add :CFBundleURLTypes:1 dict" "$PLIST"
$PB -c "Add :CFBundleURLTypes:1:CFBundleURLName string com.kdt.livecontainer.sidestoreurlscheme" "$PLIST"
$PB -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes array" "$PLIST"
$PB -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes:0 string sidestore" "$PLIST"
$PB -c "Add :CFBundleURLTypes:2 dict" "$PLIST"
$PB -c "Add :CFBundleURLTypes:2:CFBundleURLName string com.kdt.livecontainer.sidestorebackupurlscheme" "$PLIST"
$PB -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes array" "$PLIST"
$PB -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes:0 string sidestore-com.kdt.livecontainer" "$PLIST"

$PB -c "Add :INIntentsSupported array" "$PLIST"
$PB -c "Add :INIntentsSupported:0 string RefreshAllIntent" "$PLIST"
$PB -c "Add :INIntentsSupported:1 string ViewAppIntent" "$PLIST"
$PB -c "Add :NSUserActivityTypes array" "$PLIST"
$PB -c "Add :NSUserActivityTypes:0 string RefreshAllIntent" "$PLIST"
$PB -c "Add :NSUserActivityTypes:1 string ViewAppIntent" "$PLIST"

$PB -c "Add :PreferenceSpecifiers:3:Type string PSToggleSwitchSpecifier" "$APP/Settings.bundle/Root.plist"
$PB -c "Add :PreferenceSpecifiers:3:Title string Open SideStore" "$APP/Settings.bundle/Root.plist"
$PB -c "Add :PreferenceSpecifiers:3:Key string LCOpenSideStore" "$APP/Settings.bundle/Root.plist"
$PB -c "Add :PreferenceSpecifiers:3:DefaultValue bool false" "$APP/Settings.bundle/Root.plist"

# --- Embed patched SideStore.app as SideStoreApp.framework ---
rm -rf "$APP/Frameworks/SideStoreApp.framework"
mv "$SS_APP" "$APP/Frameworks/SideStoreApp.framework"
FRAMEWORK="$APP/Frameworks/SideStoreApp.framework"

./dylibify "$FRAMEWORK/SideStore" "$FRAMEWORK/SideStore.dylib"
rm "$FRAMEWORK/SideStore"
mv "$FRAMEWORK/SideStore.dylib" "$FRAMEWORK/SideStore"
ldid -S"" "$FRAMEWORK/SideStore"
cp "$SIDELC/LCAppInfo.plist" "$FRAMEWORK/"

cp "$FRAMEWORK/Intents.intentdefinition" "$APP/"
cp "$FRAMEWORK/ViewApp.intentdefinition" "$APP/"
rm -rf "$APP/Metadata.appintents"
cp -R "$FRAMEWORK/Metadata.appintents" "$APP/Metadata.appintents"
sed -i '' 's/9SideStore20RefreshAllAppsIntentV/16SideStoreSupport20RefreshAllAppsIntentV/g' "$APP/Metadata.appintents/extract.actionsdata"
sed -i '' 's/9SideStore26RefreshAllAppsWidgetIntentV/16SideStoreSupport26RefreshAllAppsWidgetIntent/g' "$APP/Metadata.appintents/extract.actionsdata"

mkdir -p "$APP/PlugIns"
rm -rf "$APP/PlugIns/LiveWidgetExtension.appex"
mv "$FRAMEWORK/PlugIns/AltWidgetExtension.appex" "$APP/PlugIns/LiveWidgetExtension.appex"
$PB -c "Set :CFBundleIdentifier com.kdt.livecontainer.LiveWidget" "$APP/PlugIns/LiveWidgetExtension.appex/Info.plist"
$PB -c "Set :CFBundleExecutable LiveWidgetExtension" "$APP/PlugIns/LiveWidgetExtension.appex/Info.plist"
mv "$APP/PlugIns/LiveWidgetExtension.appex/AltWidgetExtension" "$APP/PlugIns/LiveWidgetExtension.appex/LiveWidgetExtension"

find Payload -type d -name _CodeSignature -exec rm -rf {} +
ldid -S"$SIDELC/LiveWidgetExtension_adhoc.xml" "$APP/PlugIns/LiveWidgetExtension.appex/LiveWidgetExtension"

GAMEMODE="$($PB -c 'Print :GCSupportsGameMode' "$PLIST" 2>/dev/null || true)"
if [ "$GAMEMODE" != "true" ]; then
  echo "GCSupportsGameMode missing/!= true in host Info.plist" >&2
  exit 1
fi

zip -qr "$ROOT/dist/LiveContainer+SideStore-memoryfix-gamemode.ipa" Payload \
  -x "._*" -x ".DS_Store" -x "__MACOSX/*"

echo "built: $ROOT/dist/LiveContainer+SideStore-memoryfix-gamemode.ipa"
shasum -a 256 "$ROOT/dist/LiveContainer+SideStore-memoryfix-gamemode.ipa"
