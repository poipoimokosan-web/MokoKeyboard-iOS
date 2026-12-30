#!/usr/bin/env python3
"""関門2〜3bのソース静的チェック（Linux / macOS どちらでも動く。標準ライブラリのみ）。

- XcodeGen 定義、Info.plist、Entitlements、App Group 数=1 の確認
- Gate 2: RequestsOpenAccess=true、Mozc C ブリッジ・Swift ラッパー・変換テスト UI の確認
- Gate 3b: Android 版 MokoKeyboard（v0.9.30）と同じ QWERTY / SYMBOLS / NUMERIC 配列、
  言語切替（あA / return_modes）、NUMERIC 3 キーのみのフリック、複数文節確定の確認
- 公開リポジトリに入れてはいけない種類のファイル・秘密値・個人情報マーカーの確認
- ネットワーク API・学習/ユーザー辞書・外部 IME 名が含まれないことの確認
"""
from __future__ import annotations

import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_BUNDLE_ID = "jp.moko.keyboard.ios"
EXT_BUNDLE_ID = "jp.moko.keyboard.ios.keyboard"
APP_GROUP = "group.jp.moko.keyboard.ios"
DEPLOYMENT_TARGET = "16.0"
MOZC_COMMIT = "ddd9730b068387631e3b4d212314ef0ed93befe0"
VERSION_LABEL = "v0.6.1"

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

    # v0.5.0-exp1: 音声入力（オンデバイス認識の実験）の利用目的とバージョン表記
    for label, info in (("本体", app_info), ("拡張", ext_info)):
        for key in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"):
            value = info.get(key)
            check(
                isinstance(value, str) and len(value.strip()) > 0,
                f"{label} Info.plist: {key} あり",
            )
        check(info.get("MokoVersionLabel") == VERSION_LABEL, f"{label} Info.plist: MokoVersionLabel = {VERSION_LABEL}")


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
    # v0.5.0-exp1: 音声入力の実験（WebKit / Speech / AVFoundation）とバージョン
    check('MARKETING_VERSION: "0.6.1"' in lines, "project.yml: MARKETING_VERSION = 0.6.1")
    for framework in ("WebKit.framework", "Speech.framework", "AVFoundation.framework"):
        check(
            text.count(f"- sdk: {framework}") == 2,
            f"project.yml: {framework} を本体と拡張の両方でリンク",
        )
    # Gate 3: キーボードの Swift ソース（FlickKeyView / KeyGridView / KeyLayouts）は Sources 配下に置く
    ext_sources = ROOT / "MokoKeyboardExtension" / "Sources"
    for name in ("KeyboardViewController.swift", "MozcEngine.swift", "FlickKeyView.swift",
                 "KeyGridView.swift", "KeyLayouts.swift", "DictationManager.swift"):
        check((ext_sources / name).is_file(), f"拡張ソース: {name} が存在")
    check((ROOT / "Shared" / "Sources" / "DictationCapability.swift").is_file(),
          "共有ソース: DictationCapability.swift が存在")
    check((ROOT / "Shared" / "Sources" / "QuickPhraseStore.swift").is_file(),
          "共有ソース: QuickPhraseStore.swift が存在（v0.6.1 定型文）")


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

    # Gate 3b: Android 版と同じ QWERTY 配列（QWERTY / SYMBOLS / NUMERIC）
    check("final class FlickKeyView" in merged, "拡張: FlickKeyView（キービュー。フリックは NUMERIC の 3 キーのみ）")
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

    # Gate 3b: 状態を持った Mozc キー入力（Android 版と同じ経路：ローマ字→かなは Mozc が変換）
    check("moko_mozc_input(" in merged, "Mozc ブリッジ: moko_mozc_input 呼び出し（キー入力）")
    check("moko_mozc_backspace(" in merged, "Mozc ブリッジ: moko_mozc_backspace 呼び出し（削除は Mozc 自身）")
    check("candidateLimit: Int32 = 16" in raw_merged, "候補は 16 件まで取得（v0.4 適正化）")

    # v0.4: テンポ改善（爆速化）＋ Android SAKURA テーマに寄せた見た目
    check("enum MokoTheme" in merged, "v0.4: MokoTheme（固定のさくらピンク配色）")
    for hex in ("0x662C42", "0xFCEBF1", "0xF5D2E0", "0xD84D7B"):
        check(hex in raw_merged, f"v0.4 テーマ色: {hex}")
    check("CAGradientLayer" in merged and "backgroundGradient" in merged,
          "v0.4: パステルピンクのグラデーション背景")
    check("final class KeyGlyphView" in merged, "v0.4: コード描画のキーアイコン（外部画像なし）")
    check("UIImpactFeedbackGenerator" in merged, "v0.4: 押し下げ時の軽いハプティクス")
    check("immediateFired" in merged, "v0.4: 通常キーは touchesBegan で即時実行")
    check("bringSubviewToFront" not in merged, "v0.4: 押下のたびに subview 順を並べ替えない")
    check("candidateButtons" in merged, "v0.4: 候補チップのボタン再利用（毎打鍵で作り直さない）")
    check("delaysContentTouches = false" in merged, "v0.4: 候補バーのタップ遅延なし")
    check("memoryQueue" in merged and "minPersistInterval" in merged,
          "v0.4: メモリ計測をバックグラウンド化・App Group 書込を間引き")
    check("UIFont(name:" not in merged and "UIImage(named:" not in merged and "UIImage(systemName:" not in merged,
          "v0.4: 外部フォント・外部画像・SF Symbols に依存しない")
    check(".ttf" not in raw_merged and ".otf" not in raw_merged, "v0.4: フォントファイルを追加しない")

    # v0.4.1: 取りこぼし解消（隙間・余白を最寄りキーへ吸いつける hitTest）とメモリ軽量化
    ext_sources_path = ROOT / "MokoKeyboardExtension" / "Sources"
    key_grid_source = (ext_sources_path / "KeyGridView.swift").read_text(encoding="utf-8")
    flick_source = (ext_sources_path / "FlickKeyView.swift").read_text(encoding="utf-8")
    store_source = (ROOT / "Shared/Sources/FootprintLogStore.swift").read_text(encoding="utf-8")
    check("override func hitTest(_ point: CGPoint" in key_grid_source,
          "v0.4.1: KeyGridView.hitTest でキー間の隙間・余白を最寄りキーへ吸いつける")
    check("override func point(inside point: CGPoint" in key_grid_source,
          "v0.4.1: KeyGridView.point(inside:) でグリッド外（候補バー等）のタッチは奪わない")
    check("nearestKey(to:" in key_grid_source, "v0.4.1: KeyGridView 最寄りキーのスナップ")
    check("isMultipleTouchEnabled = false" in merged and "isExclusiveTouch = false" in merged,
          "v0.4.1: FlickKeyView のマルチタッチ設定を明示（1 キー 1 タッチ・他キーをブロックしない）")
    check("static let selectionFeedback = UISelectionFeedbackGenerator()" in raw_merged,
          "v0.4.1: 選択ハプティクスは static 共有 1 個")
    check(raw_merged.count("UISelectionFeedbackGenerator()") == 1,
          "v0.4.1: UISelectionFeedbackGenerator の生成は 1 か所だけ（キーごとに作らない）")
    check("private var previewView: UIView?" in raw_merged and "private var previewLabel: UILabel?" in raw_merged,
          "v0.4.1: フローティングプレビューは optional（フリック 3 キーだけ遅延生成）")
    check("if spec.hasFlicks {" in flick_source and "previewView = preview" in flick_source,
          "v0.4.1: previewView は spec.hasFlicks のときだけ生成")
    check("shadowPath" in flick_source, "v0.4.1: プレビューの影は shadowPath 固定でオフスクリーン計算を避ける")
    check("private var glyphView: KeyGlyphView?" in raw_merged and "private var centerLabel: UILabel?" in raw_merged,
          "v0.4.1: グリフ・ラベルも必要な面だけ生成")
    check("private func fireKeyFeedback()" in merged and "fireKeyFeedback()" in flick_source,
          "v0.4.1: 触覚は入力コマンドの実行後（fireKeyFeedback）に返す")
    check("if activeTouch != nil {\n            endTouch()\n        }\n        activeTouch = touch" in flick_source,
          "v0.4.1: 新しいタッチは前の activeTouch が残っていても受け付ける")
    check("touchesCancelled" in flick_source and "// キャンセル時は押下状態を必ずクリア" in flick_source,
          "v0.4.1: touchesCancelled で押下状態を確実にクリア")
    check("scheduleRebuildKeyboard()" in merged and "rebuildScheduled" in merged,
          "v0.4.1: モード切替の再構築は次の RunLoop ターンへ（押下中キーの解放と瞬間ピーク対策）")
    check("keyGridView.setRows([])" in merged, "v0.4.1: 再構築前に旧キーを先に解放")
    check("Array(outcome.remainingCandidates.prefix(Int(Self.candidateLimit)))" in raw_merged,
          "v0.4.1: 複数文節の残り候補も 16 件に制限（候補チップのプールを増やさない）")
    check("cachedDefaults" in store_source and "resolvedIdentifier()" in store_source,
          "v0.4.1: FootprintLogStore は UserDefaults(suiteName:) / App Group 解決をプロセス内でキャッシュ")
    check("extensionInfo.groupIdentifier.isEmpty" in store_source,
          "v0.4.1: recordSample は拡張側の解決済み App Group 識別子を使う")

    # Gate 3b: モードは Android と同じ QWERTY / SYMBOLS / NUMERIC
    check("enum KeyboardMode" in merged, "モード定義 KeyboardMode")
    for mode_case in ("case qwerty", "case symbols", "case numeric"):
        check(mode_case in merged, f"KeyboardMode: {mode_case}")
    check("case kana" not in merged and ".kana(" not in merged, "旧 12 キーかなモードのコマンドが残っていない")
    check("modifierGroups" not in merged and "modifierNext" not in merged, "旧 小゛゜ 巡回テーブルが残っていない")
    check("小゛゜" not in raw_merged, "旧 小゛゜ キーが残っていない")
    check("toggleLanguage" in merged and "returnToQwerty" in merged and "returnModes" in merged,
          "言語・モードの戻りコマンド（あA / return_modes）")
    check("isJapanese" in merged, "日本語・英語の切替状態 isJapanese")
    check("ShiftState" in merged and "shiftLock" in merged, "英語 QWERTY のシフト（1 文字・2 回タップ/長押しで固定）")
    check(".switchMode" in merged and "advanceToNextInputMode()" in merged, "モード切替と地球儀キー")

    # Gate 3b: キー配列（Android KeyboardLayout.kt v0.9.30 と同じ）
    ext_sources = ROOT / "MokoKeyboardExtension" / "Sources"
    layout_source = (ext_sources / "KeyLayouts.swift").read_text(encoding="utf-8")
    qwerty_mark = layout_source.index("// MARK: - QWERTY")
    symbols_mark = layout_source.index("// MARK: - SYMBOLS")
    numeric_mark = layout_source.index("// MARK: - NUMERIC")
    entry_mark = layout_source.index("// MARK: - エントリ")
    qwerty_sec = layout_source[qwerty_mark:symbols_mark]
    symbols_sec = layout_source[symbols_mark:numeric_mark]
    numeric_sec = layout_source[numeric_mark:entry_mark]

    # QWERTY / SYMBOLS にはフリックなし、NUMERIC の 3 キーだけ（Android と同じ）
    for label, sec in (("QWERTY", qwerty_sec), ("SYMBOLS", symbols_sec)):
        check(all(tok not in sec for tok in ("up:", "left:", "right:", "down:")),
              f"{label} 配列にフリックはない（Android と同じ）")
    for direction in ("up:", "left:", "right:", "down:"):
        check(numeric_sec.count(direction) == 3, f"NUMERIC のフリックは 3 キーだけ ({direction})")
    for hint in ('up: "~"', 'left: "&"', 'right: "…"', 'down: "_"',
                 'up: "="', 'left: "+"', 'right: "%"', 'down: "/"',
                 'up: "^"', 'left: ","', 'right: "#"', 'down: "?"'):
        check(hint in numeric_sec, f"NUMERIC フリック: {hint}")
    check("flickLabel" in merged and ".insert(label)" in merged, "フリック先は記号の直接挿入")

    # QWERTY の文字キー・数字列・日本語/英語の差分
    for letter in "abcdefghijklmnopqrstuvwxyz":
        check(f'"{letter}"' in qwerty_sec, f"QWERTY 文字キー: {letter}")
    for digit in "0123456789":
        check(f'"{digit}"' in raw_merged, f"数字列: {digit}")
    for key_label in ("ー", "、", "。"):
        check(f'title: "{key_label}"' in qwerty_sec, f"日本語 QWERTY キー: {key_label}")
    for key_label in ("あA", "⇧", "⌫", "←", "→", "␣", "↵", "123", "記号", "ABC", "🌐", "．"):
        check(f'title: "{key_label}"' in raw_merged, f"共通キー: {key_label}")
    check('title: "-"' in qwerty_sec and 'title: ","' in qwerty_sec and 'title: "."' in qwerty_sec,
          "英語 QWERTY の - , . キー")
    check('title: "ABC"' in symbols_sec and 'title: "ABC"' in numeric_sec, "SYMBOLS / NUMERIC の ABC（return_modes）")
    check('title: "記号"' in numeric_sec and 'title: "．"' in numeric_sec, "NUMERIC の 記号 / ． キー")
    check('command: .insert(".")' in numeric_sec, "NUMERIC の ． キーは半角 . を出力")

    # SYMBOLS の記号（Android KeyboardLayout.kt の 3 行）
    for sym in ("@", "#", "$", "%", "&", "*", "-", "+", "(", ")",
                "!", "?", ":", ";", "'", "/", "_", "=",
                "[", "]", "{", "}", "<", ">", "|", "~"):
        check(f'"{sym}"' in symbols_sec, f"SYMBOLS 記号: {sym}")
    check('"\\""' in symbols_sec, 'SYMBOLS 記号: "')
    check('"\\\\"' in symbols_sec, "SYMBOLS 記号: バックスラッシュ")

    # 旧 Gate 3 の 12 キーかな配列・ABC モードの名残がないこと
    for old in ('title: "あ"', 'title: "か"', 'title: "さ"', 'title: "た"', 'title: "な"', 'title: "は"',
                'title: "ま"', 'title: "や"', 'title: "ら"', 'title: "わ"',
                'title: "ひ"', 'title: "み"', 'title: "り"', "switchMode(.abc)"):
        check(old not in raw_merged, f"旧 Gate 3 のかな 12 キー要素が残っていない ({old})")

    # Gate 2 のテストキー（短文/長文/連続10）は関門3で実キーボードへ置き換えた
    for old_test_key in ("短文", "長文", "連続10"):
        check(old_test_key not in raw_merged, f"関門2のテストキー「{old_test_key}」が残っていない")

    # v0.5.0-exp1: 音声入力（WKWebView の getUserMedia で集音し、オンデバイス音声認識へ流す実験）
    dict_source = (ext_sources_path / "DictationManager.swift").read_text(encoding="utf-8")
    dict_stripped = strip_c_like(dict_source)
    cap_source = (ROOT / "Shared/Sources/DictationCapability.swift").read_text(encoding="utf-8")
    cap_stripped = strip_c_like(cap_source)
    app_source = (ROOT / "MokoKeyboardApp/Sources/ContentView.swift").read_text(encoding="utf-8")
    kvc_source = (ext_sources_path / "KeyboardViewController.swift").read_text(encoding="utf-8")
    check("import WebKit" in dict_source and "import Speech" in dict_source and "import AVFoundation" in dict_source,
          "音声入力: DictationManager は WebKit / Speech / AVFoundation を import")
    check("final class DictationManager" in dict_stripped, "音声入力: DictationManager クラス")
    check("final class WeakScriptMessageHandler" in dict_stripped and "WKScriptMessageHandler" in dict_stripped,
          "音声入力: WKScriptMessageHandler 経由で JS から受け取る")
    check("request.requiresOnDeviceRecognition = true" in dict_stripped,
          "音声入力: requiresOnDeviceRecognition = true（オンデバイス固定）")
    check("supportsOnDeviceRecognition" in dict_stripped and "supportsOnDeviceRecognition" in cap_stripped,
          "音声入力: supportsOnDeviceRecognition を事前確認")
    check("supportsOnDeviceRecognition" in app_source, "本体アプリ: supportsOnDeviceRecognition を表示")
    check('static let localeIdentifier = "ja-JP"' in cap_source, "音声入力: ロケールは ja-JP")
    check("SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))" in cap_stripped,
          "音声入力: SFSpeechRecognizer(locale:) で ja-JP 認識器を作れるか確認")
    check("requestMediaCapturePermissionFor" in dict_stripped, "音声入力: WKUIDelegate でマイク許可を返す")
    check("loadHTMLString(Self.page, baseURL: Self.baseURL)" in dict_stripped,
          "音声入力: loadHTMLString で HTML を読み込む")
    check('"https://moko.invalid/"' in dict_source, "音声入力: secure context は未到達の moko.invalid ドメイン")
    check("getUserMedia" in dict_source, "音声入力: JS で getUserMedia を使う")
    check("window.__mokoPing" in dict_source and "window.__mokoStop" in dict_source,
          "音声入力: native→JS のハートビート ping と stop")
    check("heartbeatInterval: TimeInterval = 1.0" in dict_stripped, "音声入力: ping は 1 秒ごと")
    check("startTimeout: TimeInterval = 5.0" in dict_stripped, "v0.6.0: 起動タイムアウトは 5 秒")
    check("webViewWebContentProcessDidTerminate" in dict_stripped, "音声入力: WebContent プロセス終了を検知")
    check("sampleRate: Double = 16_000" in dict_stripped and "chunkSamples = 1600" in dict_stripped,
          "音声入力: 16kHz モノラル Int16・100ms（1600 サンプル）チャンク")
    check("context.close()" in dict_source and "getTracks().forEach" in dict_source,
          "音声入力: JS 側で ping 途絶時に track.stop と AudioContext.close を実行")
    check("createScriptProcessor" in dict_source and "btoa(" in dict_source,
          "音声入力: JS で PCM を base64 にして送る")
    check("WKWebView" not in kvc_source and "WKWebView" not in app_source,
          "音声入力: WKWebView は DictationManager 内だけ（キーボード起動時には作らない）")
    check("func start(in view: UIView)" in dict_stripped and "private func createWebView(in view: UIView)" in dict_stripped,
          "音声入力: WKWebView はマイク押下（start）時に遅延生成")
    check("removeFromSuperview()" in dict_stripped and "self.webView = nil" in dict_stripped,
          "音声入力: 破棄時（cancel・画面非表示・メモリ警告・エラー）は WKWebView を即座に破棄")
    check("webView.stopLoading()" in dict_stripped and "removeScriptMessageHandler" in dict_stripped,
          "音声入力: WebView の停止とメッセージハンドラの解除")
    check("func cancel()" in dict_stripped and "dictation.cancel()" in kvc_source,
          "音声入力: 画面非表示・割り込みで即停止する cancel()")
    check("private func applyDictationText(_ text: String)" in kvc_source,
          "音声入力: 部分認識の差分確定（重複挿入を防ぐ）")
    check("AVAudioSession.sharedInstance().requestRecordPermission" in app_source
          and "SFSpeechRecognizer.requestAuthorization" in app_source,
          "本体アプリ: マイクと音声認識の許可ボタン")
    check("マイクと音声認識を許可する" in app_source, "本体アプリ: 許可ボタンの表示")
    check('"ja-JP recognizer"' in app_source and '"supportsOnDeviceRecognition"' in app_source,
          "本体アプリ: ja-JP recognizer と supportsOnDeviceRecognition の表示")
    check("DictationCapability" in kvc_source and "DictationCapability" in app_source,
          "音声入力: 本体と拡張で同じ判定（DictationCapability）を表示")

    # v0.6.0 ①: 準備中の短縮（待機 WKWebView の再利用・停止時はマイクだけ即オフ・audioFormat は init で 1 度生成）
    check("silenceStopDelay: TimeInterval = 2.0" in dict_stripped,
          "v0.6.0: 無音自動停止は 2.0 秒（silenceStopDelay）")
    check("noSpeechTimeout: TimeInterval = 5.0" in dict_stripped,
          "v0.6.0: 無発話の自動停止は 5.0 秒（noSpeechTimeout）")
    check("isPageLoaded" in dict_stripped and "if let webView = webView, isPageLoaded" in dict_stripped,
          "v0.6.0: 読み込み済みの待機 WKWebView を再利用")
    check("stopCaptureKeepingWebView()" in dict_stripped and "private func stopCaptureKeepingWebView()" in dict_stripped,
          "v0.6.0: 録音停止時は JS の __mokoStop でマイクを即オフし WebView を残す")
    check("finishRecognition(teardown: Bool = false)" in dict_stripped,
          "v0.6.0: 確定は WebView を残し、録音中の認識エラーは teardown")
    check("private let audioFormat: AVAudioFormat?" in dict_stripped and "override init()" in dict_stripped,
          "v0.6.0: audioFormat は init() で 1 度だけ生成")
    check("scheduleSilenceStopTimer()" in dict_stripped and "scheduleNoSpeechTimeout()" in dict_stripped,
          "v0.6.0: 無音・無発話の自動停止タイマーを張る")
    check("didReceiveMemoryWarning()" in kvc_source and "dictation.cancel()" in kvc_source,
          "v0.6.0: didReceiveMemoryWarning で音声用 WebView を完全破棄")
    check("override func didReceiveMemoryWarning()" in kvc_source,
          "v0.6.0: KeyboardViewController が didReceiveMemoryWarning を override")
    check("音声: 録音中（話し終えると自動停止）" in kvc_source,
          "v0.6.0: 録音中ラベルに自動停止の案内")
    check("音声: 待機（オンデバイス対応）" in cap_source,
          "v0.6.0: 待機時の案内は「音声: 待機（オンデバイス対応）」")
    check("result.isFinal" in dict_stripped and "finishRecognition()" in dict_stripped,
          "v0.6.0: result.isFinal で即座に確定・idle へ戻す")
    check("v0.6.1" in app_source and "v0.6.1" in cap_source and "v0.6.1" in kvc_source,
          "v0.6.1: 本体・共有・拡張の表記が v0.6.1")

    # v0.6.1 ①: PC(QWERTY) 上段の数字キー 1〜9・0 を .insert で直接挿入
    check("return digitTitles.map { KeySpec(title: $0, command: .insert($0), style: .text, titleSize: size) }" in layout_source,
          "v0.6.1: digitSpecs は .insert($0)（QWERTY 上段 1〜0 も変換中は確定してから直接挿入）")
    check("command: .type($0)" not in layout_source, "v0.6.1: 数字キーに .type($0) が残っていない")
    check("KeySpec(title: $0, command: .insert($0)" in layout_source, "v0.6.1: digitTitles の .insert 経路")

    # v0.6.1 ②: ツールバー 4 ボタン（日時 / 貼付 / 定型文 / 絵文字・顔文字・記号）
    phrase_store = (ROOT / "Shared/Sources/QuickPhraseStore.swift").read_text(encoding="utf-8")
    phrase_stripped = strip_c_like(phrase_store)
    check("enum QuickPhraseStore" in phrase_stripped, "v0.6.1: QuickPhraseStore（定型文の App Group 共有）")
    check('static let defaultsKey = "quickPhrases.v1"' in phrase_store, "v0.6.1: 定型文の保存キー quickPhrases.v1")
    check("static let maxPhraseCount = 30" in phrase_store and "static let maxPhraseLength = 200" in phrase_store,
          "v0.6.1: 定型文の上限 30 件・200 文字")
    check("UserDefaults(suiteName: resolution.identifier)" in phrase_store
          and "JSONEncoder" in phrase_store and "JSONDecoder" in phrase_store,
          "v0.6.1: 定型文は App Group の UserDefaults に JSON で保存")
    check("static func sanitize(" in phrase_stripped, "v0.6.1: 定型文の空行除去・上限の sanitize")
    check("QuickPhraseStore.load(resolution: agResolution)" in kvc_source,
          "v0.6.1: キーボード側は開いたときに定型文を読み込む")
    check("QuickPhraseStore.load(resolution: resolution)" in app_source
          and "QuickPhraseStore.save(quickPhrases, resolution: resolution)" in app_source,
          "v0.6.1: 本体アプリで定型文を読み書き")
    check("TextField(" in app_source and "addQuickPhrase()" in app_source and "removeQuickPhrase(at:" in app_source,
          "v0.6.1: 本体アプリで定型文の登録・編集・削除")
    for title in ("📅 日時", "📋 貼付", "📝 定型文", "😊 絵文字"):
        check(f'"{title}"' in kvc_source, f"v0.6.1: ツールバーボタン {title}")
    check("configureToolbar()" in kvc_source and "toolbarStack" in kvc_source and "tapToolbarButton" in kvc_source,
          "v0.6.1: ツールバーは 1 行の toolbarStack（configureToolbar）")
    check("view.heightAnchor.constraint(equalToConstant: 330)" in kvc_source,
          "v0.6.1: キーボードの高さ 330（ツールバー 1 行分を追加）")
    check("toolbarStack.topAnchor.constraint(equalTo: candidateBar.bottomAnchor, constant: 3)" in kvc_source
          and "toolbarStack.heightAnchor.constraint(equalToConstant: 26)" in kvc_source
          and "keyGridView.topAnchor.constraint(equalTo: toolbarStack.bottomAnchor, constant: 3)" in kvc_source,
          "v0.6.1: ツールバーは候補バーの下・キーグリッドの上に高さ 26")

    # ① 日付・時刻（YYYY/MM/DD・HH:mm・YYYY/MM/DD HH:mm）
    for fmt in ('dateFormatter.dateFormat = "yyyy/MM/dd"', 'timeFormatter.dateFormat = "HH:mm"',
                'dateTimeFormatter.dateFormat = "yyyy/MM/dd HH:mm"', 'Locale(identifier: "en_US_POSIX")'):
        check(fmt in kvc_source, f"v0.6.1: 日時フォーマット {fmt}")
    check("buildDateTimeBody" in kvc_source, "v0.6.1: 日付・時刻パネル（buildDateTimeBody）")

    # ② 貼り付け（UIPasteboard.general.string の 1 件を直接挿入・空なら案内）
    check("UIPasteboard.general.string" in kvc_source, "v0.6.1: 貼り付けは UIPasteboard.general.string")
    check("クリップボードに文字がありません" in kvc_source, "v0.6.1: 貼り付け先が空のときの案内表示")
    check("showToast(" in kvc_source and "hideToast()" in kvc_source,
          "v0.6.1: 小さな案内表示（toast）は自動で破棄")

    # ④ 絵文字・顔文字・記号（タブ切替・外部フォント/画像不使用）
    check("kaomojiList" in kvc_source and "emojiList" in kvc_source and "symbolList" in kvc_source,
          "v0.6.1: 顔文字・絵文字・記号の定番リスト")
    check('["顔文字", "絵文字", "記号"].enumerated()' in kvc_source and "tapCharacterTab" in kvc_source,
          "v0.6.1: 顔文字 / 絵文字 / 記号 のタブ切替")
    check("addGrid(items:" in kvc_source and "makeItemButton(" in kvc_source,
          "v0.6.1: パネルの軽量グリッド（コード生成）")

    # 遅延生成・破棄（メモリ対策）＋既存機能の維持
    check("private func openPanel(_ kind: ToolbarPanelKind)" in kvc_source
          and "private func closePanel()" in kvc_source
          and "panelView?.removeFromSuperview()" in kvc_source and "panelView = nil" in kvc_source,
          "v0.6.1: パネルは押下時のみ生成し、閉じたら removeFromSuperview で破棄")
    check("private var panelView: UIView?" in kvc_source, "v0.6.1: パネルは 1 つだけ保持（optional）")
    check(kvc_source.count("closePanel()") >= 4, "v0.6.1: closePanel を画面非表示・メモリ警告・入力後にも呼ぶ")
    check("private func insertFromToolbar(_ text: String)" in kvc_source and "handle(.insert(text))" in kvc_source,
          "v0.6.1: ツールバー入力は .insert 経路（変換中は確定してから挿入）")
    for sym in ("toolbarBackground", "toolbarBorder", "toolbarButtonFace", "panelBackground", "toastBorder"):
        check(sym in raw_merged, f"v0.6.1: さくらピンクのテーマ色 {sym}")

    # v0.5.0-exp1: 非公開 API・危険な延長技は拡張側に入れない（UIApplication.shared 等は拡張のコードに含めない）
    ext_raw = "\n".join(p.read_text(encoding="utf-8") for p in sorted(ext_sources_path.glob("*.swift")))
    ext_raw += "\n" + cap_source
    for banned in ("UIApplication.shared", "isIdleTimerDisabled", "idleTimerDisabled",
                   "LSApplicationWorkspace", "NSClassFromString", "<video", "createElement"):
        check(banned not in ext_raw, f"音声入力: 拡張に禁止 API なし ({banned})")
    # 通信 API なし
    for token in ("URLSession", "NSURLConnection", "NSURLSession", "NWConnection",
                  "SFSafariViewController", "XMLHttpRequest", "WebSocket", "fetch("):
        check(token not in raw_merged, f"音声入力: 通信 API なし ({token})")
    url_hits = re.findall(r"https?://[^\s\"')]+", raw_merged)
    bad_urls = sorted({u for u in url_hits if not u.startswith("https://moko.invalid/")})
    check(not bad_urls, f"音声入力: 外部実URLなし {bad_urls if bad_urls else ''}")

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
                   "moko_mozc_commit_ex", "moko_mozc_input", "moko_mozc_backspace"):
        check(symbol in h_text, f"MozcBridge.h: {symbol} 宣言")
        check(symbol in cc_text, f"MozcBridge.cc: {symbol} 定義")
    check("SendSpecialKey(mozc::commands::KeyEvent::BACKSPACE" in cc_text,
          "MozcBridge.cc: BACKSPACE 特殊キーを Mozc へ送る")
    check("FillFromCommand" in cc_text and "handle->last_candidate_ids = *out_ids" in cc_text,
          "MozcBridge.cc: キー入出力を最後の変換結果として commit 系へ引き継ぐ")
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
    # ネットワーク API（Gate 2 は通信ゼロが前提。v0.5.0-exp1 の音声入力はローカルのみ）
    network_tokens = [
        "URLSession", "NSURLConnection", "NSURLSession", "CFStream",
        "CFSocketCreate", "NWConnection", "Network.framework",
        "SFSafariViewController", "getaddrinfo(", "socket(",
        "XMLHttpRequest", "WebSocket", "fetch(",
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
