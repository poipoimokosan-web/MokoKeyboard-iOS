#!/usr/bin/env python3
"""関門2〜3のソース静的チェック（Linux / macOS どちらでも動く。標準ライブラリのみ）。

- XcodeGen 定義、Info.plist、Entitlements、App Group 数=1 の確認
- Gate 2: RequestsOpenAccess=true、Mozc C ブリッジ・Swift ラッパー・変換テスト UI の確認
- Gate 3: 12 キーフリック UI（かな配列・フリック先・小゛゜・ABC/123 モード・複数文節確定）の確認
- 公開リポジトリに入れてはいけない種類のファイル・秘密値・個人情報マーカーの確認
- ネットワーク API・学習/ユーザー辞書・外部 IME 名が含まれないことの確認
"""
from __future__ import annotations

import plistlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_BUNDLE_ID = "jp.moko.keyboard.ios"
EXT_BUNDLE_ID = "jp.moko.keyboard.ios.keyboard"
APP_GROUP = "group.jp.moko.keyboard.ios"
DEPLOYMENT_TARGET = "16.0"
MOZC_COMMIT = "ddd9730b068387631e3b4d212314ef0ed93befe0"

errors: list[str] = []
notes: list[str] = []


def check(condition: bool, message: str) -> None:
    if condition:
        notes.append(f"OK: {message}")
    else:
        errors.append(f"NG: {message}")


def load_plist(rel: str):
    with (ROOT / rel).open("rb") as handle:
        return plistlib.load(handle)


def check_plists() -> None:
    # Entitlements: App Group は 1 つだけ、名前は固定
    for rel in [
        "MokoKeyboardApp/MokoKeyboardApp.entitlements",
        "MokoKeyboardExtension/MokoKeyboardExtension.entitlements",
    ]:
        data = load_plist(rel)
        check(
            set(data.keys()) == {"com.apple.security.application-groups"},
            f"{rel}: キーは com.apple.security.application-groups のみ",
        )
        groups = data.get("com.apple.security.application-groups", [])
        check(isinstance(groups, list) and len(groups) == 1, f"{rel}: App Group 数 = 1")
        check(groups == [APP_GROUP], f"{rel}: App Group = {APP_GROUP}")

    # 拡張 Info.plist
    ext_info = load_plist("MokoKeyboardExtension/Info.plist")
    ext = ext_info.get("NSExtension", {})
    attrs = ext.get("NSExtensionAttributes", {})
    check(
        ext.get("NSExtensionPointIdentifier") == "com.apple.keyboard-service",
        "拡張 NSExtensionPointIdentifier = com.apple.keyboard-service",
    )
    # 関門2: App Group 経由のログ共有のためフルアクセスを要求する（通信・収集は行わない）
    check(attrs.get("RequestsOpenAccess") is True, "拡張 RequestsOpenAccess = true（関門2）")
    check(attrs.get("PrimaryLanguage") == "ja-JP", "拡張 PrimaryLanguage = ja-JP")
    check(attrs.get("IsASCIICapable") is False, "拡張 IsASCIICapable = false")
    check(attrs.get("PrefersRightToLeft") is False, "拡張 PrefersRightToLeft = false")
    check(
        ext.get("NSExtensionPrincipalClass") == "$(PRODUCT_MODULE_NAME).KeyboardViewController",
        "拡張 NSExtensionPrincipalClass = $(PRODUCT_MODULE_NAME).KeyboardViewController",
    )
    check(ext_info.get("CFBundleDisplayName") == "MokoKeyboard", "拡張 CFBundleDisplayName = MokoKeyboard")
    check(
        ext_info.get("CFBundleIdentifier") == "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "拡張 CFBundleIdentifier = $(PRODUCT_BUNDLE_IDENTIFIER)",
    )

    # 本体 Info.plist
    app_info = load_plist("MokoKeyboardApp/Info.plist")
    check(app_info.get("CFBundleDisplayName") == "MokoKeyboard", "本体 CFBundleDisplayName = MokoKeyboard")
    check("UILaunchScreen" in app_info, "本体 UILaunchScreen あり")
    check(
        app_info.get("UISupportedInterfaceOrientations") == ["UIInterfaceOrientationPortrait"],
        "本体 縦向き(Portrait)のみ",
    )
    check(
        app_info.get("CFBundleIdentifier") == "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "本体 CFBundleIdentifier = $(PRODUCT_BUNDLE_IDENTIFIER)",
    )


def check_project_yml() -> None:
    text = (ROOT / "project.yml").read_text(encoding="utf-8")
    lines = {line.strip() for line in text.splitlines()}
    check(f"PRODUCT_BUNDLE_IDENTIFIER: {APP_BUNDLE_ID}" in lines, "project.yml: 本体 Bundle ID")
    check(f"PRODUCT_BUNDLE_IDENTIFIER: {EXT_BUNDLE_ID}" in lines, "project.yml: 拡張 Bundle ID")
    check(f'IPHONEOS_DEPLOYMENT_TARGET: "{DEPLOYMENT_TARGET}"' in lines, "project.yml: iOS 16.0")
    check('TARGETED_DEVICE_FAMILY: "1"' in lines, "project.yml: iPhone 向け (TARGETED_DEVICE_FAMILY=1)")
    check("type: application" in lines, "project.yml: 本体 type: application")
    check("type: app-extension" in lines, "project.yml: 拡張 type: app-extension")
    check("embed: true" in lines, "project.yml: 拡張を本体に同梱 (embed: true)")
    check(
        "CODE_SIGN_ENTITLEMENTS: MokoKeyboardApp/MokoKeyboardApp.entitlements" in lines
        and "CODE_SIGN_ENTITLEMENTS: MokoKeyboardExtension/MokoKeyboardExtension.entitlements" in lines,
        "project.yml: 両ターゲットに Entitlements 設定",
    )
    check("GENERATE_INFOPLIST_FILE: NO" in lines, "project.yml: Info.plist はファイル指定")
    check("schemes:" in lines and "MokoKeyboardApp:" in lines, "project.yml: MokoKeyboardApp スキーム定義")
    # Gate 2
    check(
        "SWIFT_OBJC_BRIDGING_HEADER: MokoKeyboardExtension/Sources/MokoKeyboardExtension-Bridging-Header.h" in lines,
        "project.yml: 拡張に Mozc ブリッジの Bridging Header",
    )
    check("$(SRCROOT)/MozcBridge" in text, "project.yml: MozcBridge のヘッダ検索パス")
    check("$(SRCROOT)/build/MozcEngine" in text, "project.yml: libMozcEngine.a のライブラリ検索パス")
    check("-lMozcEngine" in text, "project.yml: OTHER_LDFLAGS で libMozcEngine.a をリンク")
    check("- path: MozcData" in lines, "project.yml: 拡張リソースに MozcData (mozc.data) を含める")
    check("-lc++" in text and "-framework CoreFoundation" in text,
          "project.yml: OTHER_LDFLAGS に -lc++ / CoreFoundation")
    # Gate 3: キーボードの Swift ソース（FlickKeyView / KeyGridView / KeyLayouts）は Sources 配下に置く
    ext_sources = ROOT / "MokoKeyboardExtension" / "Sources"
    for name in ("KeyboardViewController.swift", "MozcEngine.swift", "FlickKeyView.swift",
                 "KeyGridView.swift", "KeyLayouts.swift"):
        check((ext_sources / name).is_file(), f"拡張ソース: {name} が存在")


def strip_c_like(source: str) -> str:
    """文字列・コメントを除いたコードだけを返す（Swift / C / C++ 共通の簡易版）。"""
    out = []
    i = 0
    n = len(source)
    while i < n:
        if source.startswith("//", i):
            j = source.find("\n", i)
            i = n if j == -1 else j
        elif source.startswith("/*", i):
            j = source.find("*/", i + 2)
            i = n if j == -1 else j + 2
        elif source[i] == '"':
            i += 1
            while i < n and source[i] != '"':
                i += 2 if source[i] == "\\" else 1
            i += 1
        else:
            out.append(source[i])
            i += 1
    return "".join(out)


def check_swift() -> None:
    swift_files = sorted((ROOT).glob("**/*.swift"))
    check(len(swift_files) >= 10, f"Swift ファイル数 = {len(swift_files)}")

    stripped_sources: list[str] = []
    for path in swift_files:
        source = path.read_text(encoding="utf-8")
        stripped = strip_c_like(source)
        stripped_sources.append(stripped)
        rel = path.relative_to(ROOT)
        check(stripped.count("{") == stripped.count("}"), f"{rel}: 波かっこの対応")
        check(stripped.count("(") == stripped.count(")"), f"{rel}: 丸かっこの対応")
        check(stripped.count("[") == stripped.count("]"), f"{rel}: 角かっこの対応")

    merged = "\n".join(stripped_sources)
    raw_merged = "\n".join(p.read_text(encoding="utf-8") for p in swift_files)
    check("UIInputViewController" in merged, "拡張: UIInputViewController ベース")
    check("class KeyboardViewController: UIInputViewController" in merged, "拡張: KeyboardViewController クラス名")
    check("insertText(" in merged and "deleteBackward()" in merged, "拡張: 1文字入力・削除")
    check("advanceToNextInputMode()" in merged, "拡張: 地球儀キー (advanceToNextInputMode)")
    check("task_vm_info_data_t" in merged and "phys_footprint" in merged, "拡張: task_vm_info / phys_footprint")
    check("mach_task_basic_info_data_t" in merged, "拡張: mach_task_basic_info フォールバック")
    check("UserDefaults(suiteName:" in merged, "App Group の UserDefaults(suiteName:)")
    check("group.jp.moko.keyboard.ios" in raw_merged, "App Group 識別子")

    # Gate 2〜3: Mozc ブリッジ呼び出し
    check("final class MozcEngine" in merged, "拡張: MozcEngine Swift ラッパー")
    check("moko_mozc_create(" in merged, "Mozc ブリッジ: moko_mozc_create 呼び出し")
    check("moko_mozc_convert(" in merged, "Mozc ブリッジ: moko_mozc_convert 呼び出し")
    check("moko_mozc_commit_ex(" in merged, "Mozc ブリッジ: moko_mozc_commit_ex 呼び出し（複数文節対応）")
    check("moko_mozc_reset(" in merged, "Mozc ブリッジ: moko_mozc_reset 呼び出し")
    check("moko_mozc_free(" in merged, "Mozc ブリッジ: moko_mozc_free 呼び出し")
    check("loadFromBundle()" in merged and 'forResource: "mozc"' in raw_merged, "拡張: バンドルの mozc.data を読む")

    # Gate 3: 12 キーフリック UI
    check("final class FlickKeyView" in merged, "拡張: FlickKeyView（フリックキー）")
    for method in ("touchesBegan(", "touchesMoved(", "touchesEnded(", "touchesCancelled("):
        check(method in merged, f"FlickKeyView: {method} によるタッチ追跡")
    check("final class KeyGridView" in merged, "拡張: KeyGridView（グリッドレイアウト）")
    check("enum KeyboardLayouts" in merged, "拡張: KeyboardLayouts（3 モードの配列定義）")
    check("UISelectionFeedbackGenerator" in merged, "フリック切替の選択ハプティクス")
    check("setMarkedText(" in merged and "unmarkText()" in merged, "拡張: marked text で変換中を本文に表示・確定")
    check("adjustTextPosition(byCharacterOffset:" in merged, "拡張: カーソル移動キー")
    check("struct CommitOutcome" in merged and "remainingPreedit" in merged and "hasRemaining" in merged,
          "拡張: 複数文節の残り composing を維持")
    check("candidateStack" in merged and "tapCandidate" in merged, "拡張: 候補バー（タップで確定）")
    check("extensionWriteOK" in merged or "extensionInfo" in merged, "拡張: App Group 書き込み状態の記録")
    check("entitlementStatus" in merged, "拡張: Entitlements 一致状態の判定")
    check("フルアクセス" in raw_merged, "本体アプリ: フルアクセスの案内")
    check("ネットワーク通信" in raw_merged and "一切行いません" in raw_merged, "本体アプリ: 通信なしの明記")

    # Gate 3: 12 キーのかな配列とフリック先
    for kana in ("あ", "か", "さ", "た", "な", "は", "ま", "や", "ら", "わ"):
        check(f'title: "{kana}"' in raw_merged, f"かな 12 キー: {kana} キー")
    for flick in ("い", "う", "え", "お", "き", "く", "け", "こ", "を", "ん", "ー", "〜",
                  "「", "」", "、", "。", "？", "！"):
        check(f'"{flick}"' in raw_merged, f"フリック候補: {flick}")
    check('title: "小゛゜"' in raw_merged and ".modifier" in merged, "修飾キー 小゛゜（小文字・濁点・半濁点）")
    check("modifierGroups" in merged and "modifierNext" in merged, "修飾キーの巡回テーブル")
    for variant in ("が", "ぱ", "っ", "ぁ"):
        check(f'"{variant}"' in raw_merged, f"修飾キーの変種: {variant}")
    check("maxCandidates: 30" in raw_merged, "候補は 30 件まで取得")

    # Gate 3: モード切替（かな / ABC / 123）
    check("enum KeyboardMode" in merged, "モード定義 KeyboardMode")
    for mode_case in ("case kana", "case abc", "case numeric"):
        check(mode_case in merged, f"KeyboardMode: {mode_case}")
    check("cycleMode" in merged and ".switchMode" in merged, "モード切替コマンド")
    for letter in "abcdefghijklmnopqrstuvwxyz":
        check(f'"{letter}"' in raw_merged, f"ABC キー: {letter}")
    check('title: "⇧"' in raw_merged and ".shift" in merged, "ABC シフトキー")
    for digit in "0123456789":
        check(f'"{digit}"' in raw_merged, f"123 数字キー: {digit}")
    for sym in ("、", "。", "・", "ー", "〜", "！", "？", "（", "）", "「", "」",
                "＠", "：", "／", "．", "−", "＋"):
        check(f'"{sym}"' in raw_merged, f"123 記号キー: {sym}")

    # Gate 2 のテストキー（短文/長文/連続10）は関門3で実キーボードへ置き換えた
    for old_test_key in ("短文", "長文", "連続10"):
        check(old_test_key not in raw_merged, f"関門2のテストキー「{old_test_key}」が残っていない")

    # 禁止表現（音声入力など）を含まないこと
    lower = merged.lower()
    check("speech" not in lower and "microphone" not in lower, "音声入力関連 API なし")

    # ワークフロー（Gate 1 のものは未変更のまま残す）
    workflow = (ROOT / ".github/workflows/build-gate1-ipa.yml").read_text(encoding="utf-8")
    check("runs-on: macos-15" in workflow, "workflow(gate1): macos-15 ランナー")
    check("workflow_dispatch:" in workflow, "workflow(gate1): workflow_dispatch")
    check("branches:" in workflow and "- main" in workflow, "workflow(gate1): push(main)")
    check("CODE_SIGNING_ALLOWED=NO" in workflow, "workflow(gate1): 未署名ビルド")


def check_mozc_bridge() -> None:
    bridge_dir = ROOT / "MozcBridge"
    header = bridge_dir / "MozcBridge.h"
    source = bridge_dir / "MozcBridge.cc"
    append = bridge_dir / "BUILD.bazel.append"
    check(header.is_file() and source.is_file() and append.is_file(), "MozcBridge の 3 ファイルが存在")
    check((ROOT / "MokoKeyboardExtension/Sources/MokoKeyboardExtension-Bridging-Header.h").is_file(),
          "拡張の Bridging Header が存在")
    check((ROOT / "MozcData/README.md").is_file(), "MozcData/README.md が存在")
    check((ROOT / "tools/prepare_mozc_ios.py").is_file(), "tools/prepare_mozc_ios.py が存在")
    if not (header.is_file() and source.is_file() and append.is_file()):
        return

    h_text = header.read_text(encoding="utf-8")
    cc_text = source.read_text(encoding="utf-8")
    cc_stripped = strip_c_like(cc_text)
    check(cc_stripped.count("{") == cc_stripped.count("}"), "MozcBridge.cc: 波かっこの対応")
    check(cc_stripped.count("(") == cc_stripped.count(")"), "MozcBridge.cc: 丸かっこの対応")
    check('extern "C"' in h_text, "MozcBridge.h: extern C")
    for symbol in ("moko_mozc_create", "moko_mozc_destroy", "moko_mozc_free",
                   "moko_mozc_reset", "moko_mozc_convert", "moko_mozc_commit",
                   "moko_mozc_commit_ex"):
        check(symbol in h_text, f"MozcBridge.h: {symbol} 宣言")
        check(symbol in cc_text, f"MozcBridge.cc: {symbol} 定義")
    check("out_remaining_preedit" in h_text and "out_remaining_preedit" in cc_text,
          "MozcBridge: 複数文節の残り composing を返す")
    check("out_remaining_candidates" in h_text and "out_remaining_candidates" in cc_text,
          "MozcBridge: 残りの候補一覧を返す")
    check("SubmitCandidate" in cc_text and "PreeditText(command.output())" in cc_text,
          "MozcBridge: SubmitCandidate 後の残りプリエディットを回収")
    check("if (remaining_preedit.empty())" in cc_text,
          "MozcBridge: 残りが空のときだけコンテキストをリセット")
    check("\"ios/ios_engine.h\"" in cc_text, "MozcBridge.cc: IosEngine を使用")
    check("incognito_mode" in cc_text and "NO_HISTORY" in cc_text,
          "MozcBridge.cc: 学習を保存しない設定（incognito / NO_HISTORY）")
    check("use_history_suggest" in cc_text, "MozcBridge.cc: 履歴予測を無効化")
    check("mmap" in (ROOT / "MozcData/README.md").read_text(encoding="utf-8"), "MozcData: mmap の説明")

    a_text = append.read_text(encoding="utf-8")
    check('name = "moko_mozc_bridge"' in a_text and 'name = "MozcEngine"' in a_text,
          "BUILD.bazel.append: ブリッジと静的ライブラリのターゲット")
    check("apple_static_xcframework" in a_text, "BUILD.bazel.append: apple_static_xcframework")
    check('ios = {"device": ["arm64"]}' in a_text, "BUILD.bazel.append: iOS device arm64 のみ")
    check('minimum_os_versions = {"ios": "16.0"}' in a_text, "BUILD.bazel.append: 最低 OS 16.0")
    for bad in ("//client", "//server", "//ipc", "//usage_stats:", "http://", "https://"):
        check(bad not in a_text, f"BUILD.bazel.append: 禁止依存なし ({bad})")

    prep = (ROOT / "tools/prepare_mozc_ios.py").read_text(encoding="utf-8")
    check(MOZC_COMMIT in prep, "prepare_mozc_ios.py: Mozc 固定コミットを記録")


def check_public_safety() -> None:
    """公開リポジトリに入れてはいけないファイル・秘密値・個人情報マーカーがないこと。"""
    forbidden_suffixes = {
        ".data", ".ipa", ".p12", ".mobileprovision", ".provisionprofile",
        ".cer", ".key", ".jks", ".keystore", ".sqlite", ".db", ".pem", ".zip", ".xcarchive",
        ".a", ".o",
    }
    secret_markers = [
        "-----BEGIN " + "PRIVATE KEY-----",
        "-----BEGIN " + "RSA PRIVATE KEY-----",
        "-----BEGIN " + "CERTIFICATE-----",
        "ghp" + "_",
        "github" + "_pat_",
        "AKIA" + "IOSFODNN7EXAMPLE",
        "sk" + "-proj-",
    ]
    # 個人情報・他社 IME 名（公開リポジトリのソースに載せない）
    personal_markers = [
        "上田",
        "@gmail.com",
        "shangtianmonika",
        "moni.naoto",
        "mokokuro",
        "090-5492",
        "5492-6601",
        "1986-11-15",
        "Simeji",
        "シメジ",
    ]
    # ネットワーク API（Gate 2 は通信ゼロが前提）
    network_tokens = [
        "URLSession", "NSURLConnection", "NSURLSession", "CFStream",
        "CFSocketCreate", "NWConnection", "Network.framework", "WKWebView",
        "SFSafariViewController", "getaddrinfo(", "socket(",
    ]
    scanned = 0
    text_suffixes = {".swift", ".yml", ".yaml", ".md", ".plist", ".entitlements",
                     ".py", ".sh", ".txt", ".h", ".cc", ".append"}
    for path in sorted(ROOT.rglob("*")):
        if not path.is_file() or ".git" in path.parts:
            continue
        rel = path.relative_to(ROOT)
        if rel == Path("tools/verify_sources.py"):
            continue
        check(path.suffix.lower() not in forbidden_suffixes, f"{rel}: 禁止拡張子でない")
        check(path.stat().st_size <= 1_000_000, f"{rel}: 1MB 以下")
        if path.suffix.lower() in text_suffixes or path.name == ".gitignore":
            scanned += 1
            text = path.read_text(encoding="utf-8", errors="ignore")
            hits = [m for m in secret_markers if m in text]
            check(not hits, f"{rel}: 秘密値マーカーなし")
            hits = [m for m in personal_markers if m in text]
            check(not hits, f"{rel}: 個人情報・他社 IME 名マーカーなし")
            hits = [m for m in network_tokens if m in text]
            check(not hits, f"{rel}: ネットワーク API なし")
    notes.append(f"OK: マーカー走査 {scanned} ファイル")


def main() -> int:
    check_plists()
    check_project_yml()
    check_swift()
    check_mozc_bridge()
    check_public_safety()
    for note in notes:
        print(note)
    for error in errors:
        print(error, file=sys.stderr)
    if errors:
        print(f"verify_sources: FAILED ({len(errors)} NG)", file=sys.stderr)
        return 1
    print(f"verify_sources: ALL OK ({len(notes)} checks)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
