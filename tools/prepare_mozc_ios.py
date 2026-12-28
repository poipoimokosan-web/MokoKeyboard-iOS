#!/usr/bin/env python3
"""関門2: 固定コミットの Mozc チェックアウトに MokoKeyboard の iOS 用配線を適用する。

やること:
1. MozcBridge/MozcBridge.{h,cc} を <mozc>/src/ios/ へコピー
2. <mozc>/src/ios/BUILD.bazel の先頭に apple_static_xcframework の load を追加し、
   MozcBridge/BUILD.bazel.append（moko_mozc_bridge + MozcEngine ターゲット）を末尾に追記
3. <mozc>/src/base/BUILD.bazel の logging ターゲットの default 依存を OSS 用に差し替え
   （OSS の Mozc には //base:vlog が無いため、TARGET=ios でも OSS 依存でビルドできるようにする）
4. <mozc>/src/WORKSPACE.bazel の zip_code_ken_all / zip_code_jigyosyo の取得先を、
   上流 Mozc と同じ固定コミットの GitHub ミラー（sha256 付き）に差し替え
   （旧 www.post.japanpost.jp の URL は 404、新 TLS チェーンも Bazel 6.5.0 の JDK 11.0.10 が信頼しない）

何度実行しても同じ結果になる（べき等）。
"""
from __future__ import annotations

import shutil
import sys
from pathlib import Path

EXPECTED_COMMIT_PREFIX = "ddd9730b068387631e3b4d212314ef0ed93befe0"

ROOT = Path(__file__).resolve().parent.parent
BRIDGE_DIR = ROOT / "MozcBridge"
MARK_BEGIN = "# === MOKO_IOS_BRIDGE_BEGIN ==="
MARK_END = "# === MOKO_IOS_BRIDGE_END ==="
LOAD_LINE = 'load("@build_bazel_rules_apple//apple:apple.bzl", "apple_static_xcframework")'

# src/base/BUILD.bazel の logging ターゲット（Mozc ddd9730 時点の完全一致テキスト）
LOGGING_DEFAULT_OLD = '''        default = [
            "@com_google_absl//absl/log",
            "@com_google_absl//absl/log:check",
            "//base:vlog",
        ],
'''
LOGGING_DEFAULT_NEW = '''        default = [
            ":clock",
            ":const",
            ":singleton",
            "@com_google_absl//absl/strings",
            "@com_google_absl//absl/strings:str_format",
        ],
'''

# src/WORKSPACE.bazel の zip code 用 http_archive 2 ルール（Mozc ddd9730 時点の完全一致テキスト）
ZIP_CODE_OLD = '''# Zip code
http_archive(
    name = "zip_code_ken_all",
    build_file_content = "exports_files([\\"KEN_ALL.CSV\\"])",
    url = "https://www.post.japanpost.jp/zipcode/dl/kogaki/zip/ken_all.zip",
)

http_archive(
    name = "zip_code_jigyosyo",
    build_file_content = "exports_files([\\"JIGYOSYO.CSV\\"])",
    url = "https://www.post.japanpost.jp/zipcode/dl/jigyosyo/zip/jigyosyo.zip",
)
'''

# 上流 Mozc が 2025-03 以降使っている固定コミットのミラー（commit 621d059f / sha256 は上流記載値）
ZIP_CODE_NEW = '''# Zip code (Moko iOS patch: upstream Mozc switched to this pinned GitHub mirror in
# 2025-03 because www.post.japanpost.jp moved the old URLs (now 404) and its new
# TLS chain (GlobalSign Root R46) is not trusted by Bazel 6.5.0's embedded JDK 11.0.10.)
http_archive(
    name = "zip_code_ken_all",
    build_file_content = "exports_files([\\"KEN_ALL.CSV\\"])",
    sha256 = "3adc97d8e19e1168a6cdcb2fce759d0e9e613a9a3b630cc180aecfd56ae81eaf",
    url = "https://github.com/hiroyuki-komatsu/japanpost_zipcode/raw/621d059fbcbfae17bfca15b439692bae934268c3/ken_all.zip",
)

http_archive(
    name = "zip_code_jigyosyo",
    build_file_content = "exports_files([\\"JIGYOSYO.CSV\\"])",
    sha256 = "14be1030f607c5f819f2f45a485e89511907bdd1d62e7fb1931b6e48a3431c3a",
    url = "https://github.com/hiroyuki-komatsu/japanpost_zipcode/raw/621d059fbcbfae17bfca15b439692bae934268c3/jigyosyo.zip",
)
'''


def bridge_rules_text() -> str:
    text = (BRIDGE_DIR / "BUILD.bazel.append").read_text(encoding="utf-8")
    if not text.endswith("\n"):
        text += "\n"
    if MARK_BEGIN not in text or MARK_END not in text:
        raise RuntimeError("BUILD.bazel.append missing markers")
    return text


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: prepare_mozc_ios.py <mozc_dir>", file=sys.stderr)
        return 2
    mozc_dir = Path(sys.argv[1]).resolve()
    src = mozc_dir / "src"
    ios_dir = src / "ios"
    if not (ios_dir / "ios_engine.cc").is_file():
        print(f"NG: Mozc checkout not found: {mozc_dir}", file=sys.stderr)
        return 1

    # 1) ブリッジのソースを ios パッケージへコピー
    for name in ("MozcBridge.h", "MozcBridge.cc"):
        shutil.copyfile(BRIDGE_DIR / name, ios_dir / name)

    # 2) ios/BUILD.bazel へ load + ターゲット追記（既存の追記があれば差し替え）
    build_path = ios_dir / "BUILD.bazel"
    text = build_path.read_text(encoding="utf-8")
    rules = bridge_rules_text()
    if MARK_BEGIN in text:
        begin = text.index(MARK_BEGIN)
        text = text[:begin] + rules
    else:
        if LOAD_LINE not in text:
            text = LOAD_LINE + "\n" + text
        if not text.endswith("\n"):
            text += "\n"
        text += "\n" + rules
    build_path.write_text(text, encoding="utf-8")

    # 3) base/BUILD.bazel の logging 依存を OSS 用へ
    base_build = src / "base" / "BUILD.bazel"
    btext = base_build.read_text(encoding="utf-8")
    if LOGGING_DEFAULT_OLD in btext:
        btext = btext.replace(LOGGING_DEFAULT_OLD, LOGGING_DEFAULT_NEW, 1)
        base_build.write_text(btext, encoding="utf-8")
        print("patched base/BUILD.bazel logging default deps")
    elif LOGGING_DEFAULT_NEW in btext:
        print("base/BUILD.bazel logging patch already applied")
    else:
        print("NG: expected logging default block not found in base/BUILD.bazel", file=sys.stderr)
        return 1

    # 4) WORKSPACE.bazel の zip code 取得先を上流ピンの GitHub ミラーへ（既に適用済みなら何もしない）
    ws_path = src / "WORKSPACE.bazel"
    wstext = ws_path.read_text(encoding="utf-8")
    if ZIP_CODE_OLD in wstext:
        ws_path.write_text(wstext.replace(ZIP_CODE_OLD, ZIP_CODE_NEW, 1), encoding="utf-8")
        print("patched WORKSPACE.bazel zip_code_* (post.japanpost.jp -> pinned GitHub mirror)")
    elif ZIP_CODE_NEW in wstext:
        print("WORKSPACE.bazel zip_code patch already applied")
    else:
        print("NG: expected zip_code http_archive block not found in WORKSPACE.bazel", file=sys.stderr)
        return 1

    print("prepare_mozc_ios: OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
