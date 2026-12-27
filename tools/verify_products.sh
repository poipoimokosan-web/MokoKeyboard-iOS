#!/usr/bin/env bash
# ビルド済みプロダクトの検証（macOS ランナー専用: plutil / PlistBuddy）。
# 使い方: bash tools/verify_products.sh [ROOT] [APP_PATH]
set -euo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
APP="${2:-$ROOT/build/DerivedData/Build/Products/Release-iphoneos/MokoKeyboardApp.app}"
APPEX="$APP/PlugIns/MokoKeyboardExtension.appex"

fail() { echo "NG: $*" >&2; exit 1; }
ok() { echo "OK: $*"; }

[ -d "$APP" ] || fail "app bundle が見つからない: $APP"
[ -d "$APPEX" ] || fail "appex が app に同梱されていない: $APPEX"

plutil -lint "$APP/Info.plist" >/dev/null || fail "app Info.plist lint"
plutil -lint "$APPEX/Info.plist" >/dev/null || fail "appex Info.plist lint"
ok "plutil -lint (built Info.plist x2)"

[ -f "$APP/MokoKeyboardApp" ] || fail "app 実行ファイルなし"
[ -f "$APPEX/MokoKeyboardExtension" ] || fail "appex 実行ファイルなし"
ok "実行ファイルあり (app / appex)"

pb() { /usr/libexec/PlistBuddy -c "Print $2" "$1"; }

APP_ID="$(pb "$APP/Info.plist" :CFBundleIdentifier)"
[ "$APP_ID" = "jp.moko.keyboard.ios" ] || fail "app bundle id 不一致: $APP_ID"
EXT_ID="$(pb "$APPEX/Info.plist" :CFBundleIdentifier)"
[ "$EXT_ID" = "jp.moko.keyboard.ios.keyboard" ] || fail "appex bundle id 不一致: $EXT_ID"
[ "$EXT_ID" = "$APP_ID.keyboard" ] || fail "拡張 Bundle ID が本体の子ではない: $EXT_ID"
ok "Bundle ID: $APP_ID / $EXT_ID"

POINT="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionPointIdentifier)"
[ "$POINT" = "com.apple.keyboard-service" ] || fail "NSExtensionPointIdentifier 不一致: $POINT"
ok "NSExtensionPointIdentifier = $POINT"

OPEN="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionAttributes:RequestsOpenAccess)"
[ "$OPEN" = "false" ] || fail "RequestsOpenAccess が false でない: $OPEN"
PRIMARY="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionAttributes:PrimaryLanguage)"
[ "$PRIMARY" = "ja-JP" ] || fail "PrimaryLanguage 不一致: $PRIMARY"
ASCII="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionAttributes:IsASCIICapable)"
[ "$ASCII" = "false" ] || fail "IsASCIICapable が false でない: $ASCII"
RTL="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionAttributes:PrefersRightToLeft)"
[ "$RTL" = "false" ] || fail "PrefersRightToLeft が false でない: $RTL"
ok "拡張 NSExtension 属性 OK (OpenAccess=false, PrimaryLanguage=ja-JP, ASCII=false, RTL=false)"

PRINCIPAL="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionPrincipalClass)"
echo "$PRINCIPAL" | grep -q 'KeyboardViewController$' || fail "NSExtensionPrincipalClass 不正: $PRINCIPAL"
ok "NSExtensionPrincipalClass = $PRINCIPAL"

for pair in \
  "本体:$ROOT/MokoKeyboardApp/MokoKeyboardApp.entitlements" \
  "拡張:$ROOT/MokoKeyboardExtension/MokoKeyboardExtension.entitlements"; do
  label="${pair%%:*}"
  ent="${pair#*:}"
  [ -f "$ent" ] || fail "$label entitlements ファイルなし: $ent"
  plutil -lint "$ent" >/dev/null || fail "$label entitlements lint"
  count="$(pb "$ent" :com.apple.security.application-groups | grep -c '^ *group\.' || true)"
  [ "$count" = "1" ] || fail "$label App Group 数が1でない: $count"
  group0="$(pb "$ent" :com.apple.security.application-groups:0)"
  [ "$group0" = "group.jp.moko.keyboard.ios" ] || fail "$label App Group 名が違う: $group0"
  ok "$label Entitlements: App Group 1つ ($group0)"
done

echo "verify_products: ALL OK"
