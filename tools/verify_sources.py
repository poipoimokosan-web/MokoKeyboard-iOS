#!/usr/bin/env python3
"""関門1のソース静的チェック（Linux / macOS どちらでも動く。標準ライブラリのみ）。

- XcodeGen 定義、Info.plist、Entitlements、App Group 数=1 の確認
- 公開リポジトリに入れてはいけない種類のファイル・秘密値マーカーの確認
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
    check(attrs.get("RequestsOpenAccess") is False, "拡張 RequestsOpenAccess = false")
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


def check_swift() -> None:
    swift_files = sorted((ROOT).glob("**/*.swift"))
    check(len(swift_files) >= 5, f"Swift ファイル数 = {len(swift_files)}")

    def strip_strings_and_comments(source: str) -> str:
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

    stripped_sources: list[str] = []
    for path in swift_files:
        source = path.read_text(encoding="utf-8")
        stripped = strip_strings_and_comments(source)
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

    # 禁止表現（外部素材・音声入力など）を含まないこと
    lower = merged.lower()
    check("speech" not in lower and "microphone" not in lower, "音声入力関連 API なし")
    check("mozc" not in lower, "関門1では Mozc をリンクしない")

    # ワークフローの最低条件
    workflow = (ROOT / ".github/workflows/build-gate1-ipa.yml").read_text(encoding="utf-8")
    check("runs-on: macos-15" in workflow, "workflow: macos-15 ランナー")
    check("timeout-minutes: 15" in workflow, "workflow: タイムアウト15分")
    check("workflow_dispatch:" in workflow, "workflow: workflow_dispatch")
    check("branches:" in workflow and "- main" in workflow, "workflow: push(main)")
    check("CODE_SIGNING_ALLOWED=NO" in workflow, "workflow: 未署名ビルド")
    check("brew install xcodegen" in workflow, "workflow: XcodeGen を Homebrew で導入")
    check("MokoKeyboard-Gate1-unsigned.ipa" in workflow, "workflow: 未署名 IPA を Artifact アップロード")
    check("permissions:" in workflow and "contents: read" in workflow, "workflow: permissions は contents: read のみ")


def check_public_safety() -> None:
    """公開リポジトリに入れてはいけないファイル・秘密値マーカーがないこと。"""
    forbidden_suffixes = {
        ".data", ".ipa", ".p12", ".mobileprovision", ".provisionprofile",
        ".cer", ".key", ".jks", ".keystore", ".sqlite", ".db", ".pem", ".zip", ".xcarchive",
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
    scanned = 0
    for path in sorted(ROOT.rglob("*")):
        if not path.is_file() or ".git" in path.parts:
            continue
        rel = path.relative_to(ROOT)
        check(path.suffix.lower() not in forbidden_suffixes, f"{rel}: 禁止拡張子でない")
        check(path.stat().st_size <= 1_000_000, f"{rel}: 1MB 以下")
        if path.suffix.lower() in {".swift", ".yml", ".yaml", ".md", ".plist", ".entitlements", ".py", ".sh", ".txt"} or path.name == ".gitignore":
            scanned += 1
            text = path.read_text(encoding="utf-8", errors="ignore")
            hits = [marker for marker in secret_markers if marker in text]
            check(not hits, f"{rel}: 秘密値マーカーなし")
    notes.append(f"OK: 秘密値マーカー走査 {scanned} ファイル")


def main() -> int:
    check_plists()
    check_project_yml()
    check_swift()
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
