#!/usr/bin/env bash
# 未署名 .app を Payload/ に固めて未署名 IPA を作る。
# 使い方: bash tools/package_ipa.sh [ROOT] [APP_PATH] [OUT_IPA]
set -euo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
APP="${2:-$ROOT/build/DerivedData/Build/Products/Release-iphoneos/MokoKeyboardApp.app}"
OUT="${3:-$ROOT/build/MokoKeyboard-Gate1-unsigned.ipa}"

[ -d "$APP" ] || { echo "NG: app bundle なし: $APP" >&2; exit 1; }
[ -d "$APP/PlugIns/MokoKeyboardExtension.appex" ] || { echo "NG: appex が app に同梱されていない" >&2; exit 1; }

STAGE="$ROOT/build/ipa-stage/unsigned"
rm -rf "$STAGE"
mkdir -p "$STAGE/Payload" "$(dirname "$OUT")"
cp -R "$APP" "$STAGE/Payload/"
rm -f "$OUT"
(cd "$STAGE" && /usr/bin/zip -qry "$OUT" Payload)

echo "== IPA contents check =="
LIST="$(unzip -l "$OUT")"
echo "$LIST" | grep -F "Payload/MokoKeyboardApp.app/PlugIns/MokoKeyboardExtension.appex/Info.plist" >/dev/null \
  || { echo "NG: IPA 内に appex の Info.plist がない" >&2; exit 1; }
echo "$LIST" | grep -F "Payload/MokoKeyboardApp.app/PlugIns/MokoKeyboardExtension.appex/MokoKeyboardExtension" >/dev/null \
  || { echo "NG: IPA 内に appex 実行ファイルがない" >&2; exit 1; }
echo "$LIST" | grep -F "Payload/MokoKeyboardApp.app/MokoKeyboardApp" >/dev/null \
  || { echo "NG: IPA 内に app 実行ファイルがない" >&2; exit 1; }
echo "OK: Payload/MokoKeyboardApp.app/PlugIns/MokoKeyboardExtension.appex 同梱"

ls -la "$OUT"
shasum -a 256 "$OUT"
