#!/usr/bin/env bash
# ビルド済みプロダクトの検証（macOS ランナー専用: plutil / PlistBuddy / nm / od）。
# 関門2: RequestsOpenAccess=true、mozc.data 同梱、Mozc ブリッジのリンク確認を含む。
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
[ "$OPEN" = "true" ] || fail "RequestsOpenAccess が true でない: $OPEN"
PRIMARY="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionAttributes:PrimaryLanguage)"
[ "$PRIMARY" = "ja-JP" ] || fail "PrimaryLanguage 不一致: $PRIMARY"
ASCII="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionAttributes:IsASCIICapable)"
[ "$ASCII" = "false" ] || fail "IsASCIICapable が false でない: $ASCII"
RTL="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionAttributes:PrefersRightToLeft)"
[ "$RTL" = "false" ] || fail "PrefersRightToLeft が false でない: $RTL"
ok "拡張 NSExtension 属性 OK (OpenAccess=true, PrimaryLanguage=ja-JP, ASCII=false, RTL=false)"

PRINCIPAL="$(pb "$APPEX/Info.plist" :NSExtension:NSExtensionPrincipalClass)"
echo "$PRINCIPAL" | grep -q 'KeyboardViewController$' || fail "NSExtensionPrincipalClass 不正: $PRINCIPAL"
ok "NSExtensionPrincipalClass = $PRINCIPAL"

# --- v0.6.1: 音声入力（オンデバイス認識）の利用目的とバージョン ---
for pair in "本体:$APP/Info.plist" "拡張:$APPEX/Info.plist"; do
  label="${pair%%:*}"
  plist="${pair#*:}"
  MIC_DESC="$(pb "$plist" :NSMicrophoneUsageDescription)"
  [ -n "$MIC_DESC" ] || fail "$label Info.plist に NSMicrophoneUsageDescription がない"
  SPEECH_DESC="$(pb "$plist" :NSSpeechRecognitionUsageDescription)"
  [ -n "$SPEECH_DESC" ] || fail "$label Info.plist に NSSpeechRecognitionUsageDescription がない"
  ok "$label Info.plist: NSMicrophoneUsageDescription / NSSpeechRecognitionUsageDescription あり"
done
LABEL="$(pb "$APPEX/Info.plist" :MokoVersionLabel)"
[ "$LABEL" = "v0.6.1" ] || fail "拡張 MokoVersionLabel 不一致: $LABEL"
ok "MokoVersionLabel = $LABEL"
APP_LABEL="$(pb "$APP/Info.plist" :MokoVersionLabel)"
[ "$APP_LABEL" = "v0.6.1" ] || fail "本体 MokoVersionLabel 不一致: $APP_LABEL"
ok "本体 MokoVersionLabel = $APP_LABEL"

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

# --- Gate 2: mozc.data と Mozc ブリッジの確認 ---

DATA="$APPEX/mozc.data"
[ -f "$DATA" ] || fail "appex に mozc.data が同梱されていない: $DATA"
DATA_SIZE="$(stat -f%z "$DATA")"
[ "$DATA_SIZE" -gt 15000000 ] || fail "mozc.data が小さすぎる: $DATA_SIZE bytes"
[ "$DATA_SIZE" -lt 30000000 ] || fail "mozc.data が大きすぎる: $DATA_SIZE bytes"
MAGIC="$(od -An -tx1 -N7 "$DATA" | tr -d ' \n')"
[ "$MAGIC" = "ef4d4f5a430d0a" ] || fail "mozc.data のマジック番号が違う: $MAGIC"
ok "mozc.data 同梱 OK ($DATA_SIZE bytes, magic=$MAGIC)"

# nm は Xcode 16 の llvm-nm で、grep -q が早期終了するとパイプが閉じて
# "LLVM ERROR: ... Broken pipe" で失敗する（pipefail）。ファイルへ一度書いてから照合する。
NM_OUT="$(mktemp)"
trap 'rm -f "$NM_OUT"' EXIT
nm -gU "$APPEX/MokoKeyboardExtension" 2>/dev/null > "$NM_OUT"
grep -q "_moko_mozc_create" "$NM_OUT" \
  || fail "appex に moko_mozc_create シンボルがない（libMozcEngine.a 未リンク）"
grep -q "_moko_mozc_input" "$NM_OUT" \
  || fail "appex に moko_mozc_input シンボルがない（関門3b: Mozc へのキー入力）"
grep -q "_moko_mozc_backspace" "$NM_OUT" \
  || fail "appex に moko_mozc_backspace シンボルがない（関門3b: Mozc 自身の削除）"
grep -q "_moko_mozc_commit_ex" "$NM_OUT" \
  || fail "appex に moko_mozc_commit_ex シンボルがない（関門3: 複数文節対応）"
ok "Mozc ブリッジのシンボル OK (moko_mozc_create / moko_mozc_input / moko_mozc_backspace / moko_mozc_commit_ex)"

echo "verify_products: ALL OK"
