#!/usr/bin/env bash
# SideStore / AltStore に App Group の要求を伝えるための ad-hoc 署名版 IPA を作る。
#
# サイドローダー（SideStore / AltStore など）は「既存の署名に埋め込まれた
# Entitlements」を読んで、App ID や App Group の登録内容を決める。
# 完全な未署名バイナリには署名も Entitlements も無いため、App Group が
# 登録されず共有 UserDefaults が使えない。そこで証明書を使わない
# ad-hoc 署名（--sign -）に Entitlements を載せておく。
# サイドローダーはこの署名を自分の証明書で置き換えてインストールする。
#
# 使い方: bash tools/make_adhoc_ipa.sh [ROOT] [APP_PATH] [OUT_IPA]
set -euo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
APP_SRC="${2:-$ROOT/build/DerivedData/Build/Products/Release-iphoneos/MokoKeyboardApp.app}"
OUT="${3:-$ROOT/build/MokoKeyboard-Gate1-adhoc-signed.ipa}"

APP_ENT="$ROOT/MokoKeyboardApp/MokoKeyboardApp.entitlements"
EXT_ENT="$ROOT/MokoKeyboardExtension/MokoKeyboardExtension.entitlements"

[ -d "$APP_SRC" ] || { echo "NG: app bundle なし: $APP_SRC" >&2; exit 1; }
[ -f "$APP_ENT" ] || { echo "NG: entitlements なし: $APP_ENT" >&2; exit 1; }
[ -f "$EXT_ENT" ] || { echo "NG: entitlements なし: $EXT_ENT" >&2; exit 1; }

STAGE="$ROOT/build/ipa-stage/adhoc"
rm -rf "$STAGE"
mkdir -p "$STAGE/Payload" "$(dirname "$OUT")"
cp -R "$APP_SRC" "$STAGE/Payload/"
APP="$STAGE/Payload/MokoKeyboardApp.app"
APPEX="$APP/PlugIns/MokoKeyboardExtension.appex"

[ -d "$APPEX" ] || { echo "NG: appex なし: $APPEX" >&2; exit 1; }

# 内側から順に署名する（framework / dylib → appex → app）
while IFS= read -r -d '' item; do
  /usr/bin/codesign --force --sign - "$item"
done < <(find "$APP" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0)

/usr/bin/codesign --force --sign - --entitlements "$EXT_ENT" "$APPEX"
/usr/bin/codesign --force --sign - --entitlements "$APP_ENT" "$APP"

echo "== ad-hoc signature check =="
/usr/bin/codesign --verify --deep --strict "$APP"
for target in "$APPEX" "$APP"; do
  ent_xml="$(/usr/bin/codesign -d --entitlements - --xml "$target" 2>/dev/null)"
  echo "$ent_xml" | grep -q "com.apple.security.application-groups" \
    || { echo "NG: 署名に application-groups キーなし: $target" >&2; exit 1; }
  echo "$ent_xml" | grep -q "group.jp.moko.keyboard.ios" \
    || { echo "NG: 署名に App Group なし: $target" >&2; exit 1; }
  echo "OK: ad-hoc entitlements on $(basename "$target")"
done

rm -f "$OUT"
(cd "$STAGE" && /usr/bin/zip -qry "$OUT" Payload)

echo "== adhoc IPA contents check =="
unzip -l "$OUT" | grep -F "Payload/MokoKeyboardApp.app/PlugIns/MokoKeyboardExtension.appex/Info.plist" >/dev/null \
  || { echo "NG: IPA 内に appex がない" >&2; exit 1; }
echo "OK: ad-hoc IPA 完成"

ls -la "$OUT"
shasum -a 256 "$OUT"
