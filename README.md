# MokoKeyboard iOS 最小試作・関門2（Mozc リンク・メモリ計測）

MokoKeyboard の iPhone 版・最小試作のうち、**関門2（Mozc リンクとメモリ計測）** を実装したリポジトリです。
自分用の試作で、対象は iPhone SE2 / SE3（iOS 16.0 以上、iPhone 向け縦画面のみ）。

> このリポジトリは当面 **公開（public）** で運用します（GitHub Actions の macOS ランナーを無料枠で回すため）。
> 個人データ・辞書データ・学習データ・秘密値は一切コミットしていません。
> 辞書 `mozc.data` は CI が固定コミットの `google/mozc` から生成し、ビルド成果物にだけ同梱します（リポジトリには入れません）。
> 試作が一段落したら **非公開（private）へ切り替える前提** です。

## 関門2の範囲（やること・やらないこと）

やること:

- 変換エンジン: upstream `google/mozc`（固定コミット `ddd9730b068387631e3b4d212314ef0ed93befe0`）の `src/ios/ios_engine` を GitHub Actions 上で Bazel ビルドし、
  薄い C ブリッジ（`MozcBridge/MozcBridge.h` / `.cc`）経由で **単一の arm64 静的ライブラリ** `libMozcEngine.a` にして拡張へリンク
- 辞書: 同じ Mozc コミットの `//data_manager/oss:mozc_dataset_for_oss` をビルドして `MozcData/mozc.data` として拡張バンドルへ同梱。
  エンジンは読み取り専用で mmap する（`DataManager::CreateFromFile` → `Mmap::Map(READ_ONLY)`）
- キーボード拡張 `MokoKeyboardExtension`（Bundle ID `jp.moko.keyboard.ios.keyboard`）
  - `RequestsOpenAccess = true`（App Group 経由の計測ログ共有のため。**ネットワーク通信・個人情報収集は一切なし**）
  - 上部に `phys_footprint` の「現在 / ピーク（起動時）」を表示（Gate 1 と同じ）
  - 拡張側から解決した App Group ID・Entitlements 一致状態・書き込み可否を 1 行で表示
  - Mozc の読み込み状態（`Mozc: OK (xx.x MB)` / `FALLBACK` / `NG`）を表示
  - 最小テストキー: `あ` `A` `削除` `地球儀` / `短文`（`せってい`）`長文`（約90文字の仮名文）`連続10`（短文を10回連続変換）`リセット`
  - 候補バー: Mozc の候補を横スクロール表示し、タップで候補を確定して本文へ挿入
  - 学習・履歴は保存しない設定（`incognito_mode=true` / `NO_HISTORY` / 履歴予想オフ）で動かす
- コンテナアプリ `MokoKeyboardApp`（Bundle ID `jp.moko.keyboard.ios`）
  - 有効化手順（フルアクセスをオンにする理由 = App Group 共有のみ、と明記）
  - App Group 経由の計測ログ表示（起動時 / 現在 / ピーク、更新時刻、回数、拡張側 Mozc 状態）
  - 本体側／拡張側の App Group ID・Entitlements・書き込み可否・一致判定の表示
  - 「ログ更新」「ログリセット」ボタン
- 両ターゲットの Entitlements は App Group **1 つだけ**（`group.jp.moko.keyboard.ios`）
- GitHub Actions（`macos-15` = arm64 ランナー）で Mozc を Bazel ビルド → XcodeGen → 未署名ビルド → 未署名 IPA と SideStore 用 ad-hoc 署名 IPA を作成

やらないこと（関門3以降、または今回の対象外）:

- ローマ字 QWERTY 配列・候補バーの作り込み・実用的な確定操作（関門3）
- フルアクセスを使ったクリップボード履歴・定型文共有
- 音声入力（iOS のキーボード拡張では不可）
- テーマ・学習データの保存・予測インデックスの取り込み

## ディレクトリ構成

```
project.yml                          XcodeGen 定義
.github/workflows/build-gate1-ipa.yml  Gate 1 ワークフロー（参考として残置）
MozcBridge/
  MozcBridge.h                       関門2: Mozc IosEngine を呼ぶ純 C ヘッダ（拡張の Bridging Header から include）
  MozcBridge.cc                      関門2: C ブリッジ実装（CI で Mozc の src/ios/ へコピーしてビルド）
  BUILD.bazel.append                 関門2: Mozc の src/ios/BUILD.bazel へ追記するターゲット定義
MozcData/
  README.md                          CI が mozc.data を置くディレクトリ（*.data は git ignore）
Shared/Sources/
  AppGroup.swift                     App Group の解決（署名の Entitlements を優先・一致状態の判定）
  MemoryProbe.swift                  phys_footprint / resident_size の取得
  FootprintLogStore.swift            App Group への計測ログ・拡張側状態の読み書き
  MemoryFormat.swift                 表示フォーマット
MokoKeyboardApp/
  Info.plist / MokoKeyboardApp.entitlements
  Sources/MokoKeyboardApp.swift      SwiftUI エントリ
  Sources/ContentView.swift          最小画面（手順・メモリ・App Group 状態）
MokoKeyboardExtension/
  Info.plist / MokoKeyboardExtension.entitlements
  Sources/KeyboardViewController.swift  拡張本体（計測・診断・候補バー・テストキー）
  Sources/MozcEngine.swift          関門2: C ブリッジの Swift ラッパー
  Sources/MokoKeyboardExtension-Bridging-Header.h  MozcBridge.h を Swift から見せる
tools/
  verify_sources.py                  ソース静的チェック（Linux でも動く）
  prepare_mozc_ios.py                固定コミットの Mozc にブリッジと iOS 用修正を適用
  verify_products.sh                 ビルド成果物チェック（macOS 用: Entitlements / mozc.data / シンボル）
  package_ipa.sh                     未署名 IPA の作成
  make_adhoc_ipa.sh                  SideStore 用 ad-hoc 署名 IPA の作成
```

## 関門2の Mozc ビルドの要点（CI が自動で実施）

1. `google/mozc` を固定コミット `ddd9730b068387631e3b4d212314ef0ed93befe0` で取得し、必要サブモジュール（abseil-cpp / protobuf / gtest / japanese_usage_dictionary）だけ init
   - このコミットの `src/ios/ios_engine.*` は Android 版の `vendor/mozc/src/ios/` と完全一致（ローカル差分なし）を確認済み
2. `tools/prepare_mozc_ios.py` でチェックアウトへ適用
   - `MozcBridge.{h,cc}` を `src/ios/` へコピー、`src/ios/BUILD.bazel` へ `moko_mozc_bridge`（cc_library）と `MozcEngine`（`apple_static_xcframework`、iOS device arm64 のみ、最低 OS 16.0）を追記
   - `src/base/BUILD.bazel` の `logging` ターゲットの `default` 依存を OSS 用に差し替え（OSS には `//base:vlog` が無いため）
3. Bazel 6.5.0（bazelisk で固定）で:
   - `bazelisk build //data_manager/oss:mozc_dataset_for_oss --config oss_macos` → `MozcData/mozc.data`
   - `bazelisk build //ios:MozcEngine --define TARGET=ios --copt=-DMOZC_BUILD --objccopt=-DMOZC_BUILD -c opt` → `MozcEngine.xcframework.zip`
   - xcframework 内の `MozcEngine.framework/MozcEngine`（arm64 静的アーカイブ）を `build/MozcEngine/libMozcEngine.a` として取り出し、`lipo -info` / `nm` で検証
   - 拡張は `LIBRARY_SEARCH_PATHS=$(SRCROOT)/build/MozcEngine` + `OTHER_LDFLAGS=-lMozcEngine` でリンク（XcodeGen の dependency に library 型が無いため）
4. `xcodegen generate` → `xcodebuild ... CODE_SIGNING_ALLOWED=NO build` → `tools/verify_products.sh` → 未署名 IPA と ad-hoc 署名 IPA を作成・アップロード

## 実機確認手順（関門2チェックリスト・SE2 / SE3）

- [ ] SideStore で `MokoKeyboard-Gate2-adhoc-signed.ipa` をインストールできる
- [ ] 設定 → 一般 → キーボード → キーボード → MokoKeyboard → **フルアクセスを許可** をオンにする
- [ ] メモアプリ等でキーボードを切り替えると、上部に 3 行表示される
  - `現在 xx.xMB / ピーク xx.xMB（起動時 xx.xMB）`
  - `AG: group... [一致/接頭辞一致/...] 書込:OK`
  - `Mozc: OK (20.x MB)`
- [ ] 「短文」→ 候補バーに「設定」などの候補が出て、タップで本文に確定挿入できる
- [ ] 「長文」→ 候補が返り、ピーク MB が上がるのを確認する
- [ ] 「連続10」→ 10回連続変換しても落ちず、ピーク MB を確認する
- [ ] 「リセット」→ 候補が消える
- [ ] `あ` `A` `削除` `地球儀` が動く
- [ ] 本体アプリに戻り「ログ更新」→ 拡張の起動時／現在／ピーク／拡張側 Mozc 状態が出る
- [ ] 本体アプリの App Group 欄で「本体 ↔ 拡張 の App Group: 一致」、拡張側 書込: OK を確認する
- [ ] **ピーク phys_footprint ≤ 40MB** なら関門2合格。40〜48MB は要注意、48MB 超や拡張が落ちる場合は不合格
- [ ] SE2 と SE3 の両方で確認する
