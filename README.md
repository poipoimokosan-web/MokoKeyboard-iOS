# MokoKeyboard iOS 試作・関門3（12 キーフリック日本語キーボード）

MokoKeyboard の iPhone 版・最小試作のうち、**関門3（最小 UI と変換品質）** を実装したリポジトリです。
関門2でリンクした Mozc（`libMozcEngine.a` + `mozc.data`）を使い、日常的に打てる **12 キーフリック日本語キーボード** にしています。
自分用の試作で、対象は iPhone SE2 / SE3（iOS 16.0 以上、iPhone 向け縦画面のみ）。

> このリポジトリは当面 **公開（public）** で運用します（GitHub Actions の macOS ランナーを無料枠で回すため）。
> 個人データ・辞書データ・学習データ・秘密値は一切コミットしていません。
> 辞書 `mozc.data` は CI が固定コミットの `google/mozc` から生成し、ビルド成果物にだけ同梱します（リポジトリには入れません）。
> 試作が一段落したら **非公開（private）へ切り替える前提** です。

## 関門3の範囲（できたこと）

### かな 12 キー・フリック（既定レイアウト）

5 列 × 4 行（左操作列 / 中央 3 列の 12 キー / 右操作列）。

- 中央 3 列（フリックは 左=い段 / 上=う段 / 右=え段 / 下=お段）
  - `あ`(い う え お) `か`(き く け こ) `さ`(し す せ そ)
  - `た`(ち つ て と) `な`(に ぬ ね の) `は`(ひ ふ へ ほ)
  - `ま`(み む め も) `や`(「 ゆ 」 よ) `ら`(り る れ ろ)
  - `小゛゜` `わ`(を ん ー 〜) `、`(？ 。 ！ ・)
- 左列: `←`（かな入力中は直前の 1 文字を取り消し / 待機中はカーソル左）/ `あ→A`（かな → ABC → 123 → かな）/ `🌐`（次のキーボード）/ `記号`（123 モードへ）
- 右列: `⌫`（押しっぱなしで連続削除）/ `→`（かな入力中は確定 / 待機中はカーソル右）/ `空白`（かな入力中は先頭候補で確定＝変換 / 待機中は全角スペース）/ `改行`・`確定`（かな入力中は「確定」表示で、プリエディットをそのまま確定 / 待機中は改行）

操作の仕方:

- **タップ**: 中央の文字。**フリック**: 指を 10pt 以上動かすと方向が決まり、キーの上に浮かぶプレビューに文字が出る（方向が変わると軽いハプティクス）。
- **`小゛゜`（修飾キー）**: 直前の 1 文字を巡回させる。
  - 例: `か`→`が`→`か`、`は`→`ば`→`ぱ`→`は`、`つ`→`っ`→`づ`→`つ`、`あ`→`ぁ`→`あ`、`う`→`ぅ`→`ゔ`→`う`
- **`←`**: かな入力中は直前の 1 文字を取り消して変換し直す（入力のやり直し）。待機中はカーソルを左へ。
- **`→`**: かな入力中はプリエディットをそのまま確定。待機中はカーソルを右へ。
- 連打での文字巡回（トグル入力）は入れず、**タップ＝中央 1 文字 / フリック＝各方向 1 文字** に絞って誤入力が出にくいようにしています。

### ABC / 123 モード

- `あ→A`（かなモード左列）で かな → ABC → 123 → かな を巡回。`記号` で 123 へ直行、`かな` / `ABC` / `123` で各モードへ直接移動。
- **ABC**: コンパクトな QWERTY（`qwertyuiop` / `asdfghjkl` / `⇧` + `zxcvbnm` + `⌫` / `かな` `123` `🌐` `空白` `改行`）。シフトは 1 文字入力すると自動で解除。
- **123**: `1`〜`0`、和文・欧文の記号（`、。・ー〜！？（）「」＠：／．−＋`）、`かな` `ABC` `⌫` `空白` `改行`。
- かな入力中にモードを切り替えると、プリエディットはそのまま確定されてから切り替わります。

### Mozc 変換・候補バー・複数文節

- かな入力は `composingText`（かなバッファ）に貯め、1 文字ごとに Mozc で変換して候補バー（横スクロール、最大 30 件）へ表示します。
- 変換中の文字は本文に **下線付き（marked text）** で表示し、候補バーの上にも同じ内容を 1 行出します（marked text が使えない入力欄へのフォールバック）。
- 候補をタップすると `moko_mozc_commit_ex()` で確定します。
- **複数文節の文でも途中で消えない**: たとえば `きょうはいいてんき` で候補 `今日` をタップすると、確定するのは先頭の `今日` だけで、残りの `はいいてんき` は Mozc のコンテキストに残ったまま composing（下線付き）として続きます。残りの候補バーもそのまま出るので、続けてタップするか、打ち足す・`確定` するかを選べます。残りが空になったときだけ Mozc のコンテキストをリセットします。
- `空白`: かな入力中は先頭候補で確定（＝変換）。候補が無ければ素の入力のまま確定。待機中は全角スペース。
- `改行`/`確定`: かな入力中はプリエディットをそのまま確定（カナのまま確定）。待機中は改行。
- 学習・履歴は保存しない設定（`incognito_mode=true` / `NO_HISTORY` / 履歴予想オフ）のままです。

### メモリ表示・診断ログ

- 最上部に 1 行の控えめな表示: `現在 17.2MB / ピーク 17.5MB`（Mozc が読めない場合は末尾に ` / Mozc NG`）。
- 2 秒ごとに `phys_footprint` を App Group（`group.jp.moko.keyboard.ios`）へ記録し続けるので、本体アプリ側では従来どおり起動時／現在／ピーク・拡張側 Mozc 状態・App Group 状態を確認できます。

## ディレクトリ構成

```
project.yml                          XcodeGen 定義
.github/workflows/build-gate1-ipa.yml  Gate 1 ワークフロー（参考として残置）
.github/workflows/build-gate2-ipa.yml  Gate 2〜3 ワークフロー（Mozc ビルド・IPA 生成）
MozcBridge/
  MozcBridge.h                       関門2〜3: Mozc IosEngine を呼ぶ純 C ヘッダ（拡張の Bridging Header から include）
  MozcBridge.cc                      関門2〜3: C ブリッジ実装（関門3で moko_mozc_commit_ex を追加）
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
  Sources/KeyboardViewController.swift  拡張本体（モード切替・変換・marked text・候補バー・メモリ表示）
  Sources/KeyLayouts.swift          関門3: 3 モードのキー配列定義（KeySpec / KeyCommand / KeyboardLayouts）
  Sources/FlickKeyView.swift        関門3: フリックキー（タッチ追跡・方向プレビュー・長押し削除）
  Sources/KeyGridView.swift         関門3: 行ごとの重み付きグリッドレイアウト
  Sources/MozcEngine.swift          関門2〜3: C ブリッジの Swift ラッパー（複数文節の CommitOutcome 対応）
  Sources/MokoKeyboardExtension-Bridging-Header.h  MozcBridge.h を Swift から見せる
tools/
  verify_sources.py                  ソース静的チェック（Linux でも動く）
  prepare_mozc_ios.py                固定コミットの Mozc にブリッジと iOS 用修正を適用
  verify_products.sh                 ビルド成果物チェック（macOS 用: Entitlements / mozc.data / シンボル）
  package_ipa.sh                     未署名 IPA の作成
  make_adhoc_ipa.sh                  SideStore 用 ad-hoc 署名 IPA の作成
```

## Mozc ビルドの要点（CI が自動で実施・関門2から継続）

1. `google/mozc` を固定コミット `ddd9730b068387631e3b4d212314ef0ed93befe0` で取得し、必要サブモジュール（abseil-cpp / protobuf / gtest / japanese_usage_dictionary）だけ init
2. `tools/prepare_mozc_ios.py` でチェックアウトへ適用
   - `MozcBridge.{h,cc}` を `src/ios/` へコピー、`src/ios/BUILD.bazel` へ `moko_mozc_bridge`（cc_library）と `MozcEngine`（`apple_static_xcframework`、iOS device arm64 のみ、最低 OS 16.0）を追記
   - `src/base/BUILD.bazel` の `logging` ターゲットの `default` 依存を OSS 用に差し替え
   - zip code データの取得先を固定コミットの GitHub ミラーへ差し替え、protobuf の zlib へ `-fno-define-target-os-macros` を追加、`mozc_version_txt` に ios 分岐を追加
3. Bazel 6.5.0（bazelisk で固定）で:
   - `bazelisk build //data_manager/oss:mozc_dataset_for_oss --config oss_macos` → `MozcData/mozc.data`
   - `bazelisk build //ios:MozcEngine --define TARGET=ios --copt=-DMOZC_BUILD --objccopt=-DMOZC_BUILD -c opt` → `MozcEngine.xcframework.zip`
   - 拡張は `LIBRARY_SEARCH_PATHS=$(SRCROOT)/build/MozcEngine` + `OTHER_LDFLAGS=-lMozcEngine` でリンク
4. `xcodegen generate` → `xcodebuild ... CODE_SIGNING_ALLOWED=NO build` → `tools/verify_products.sh` → 未署名 IPA と ad-hoc 署名 IPA を作成・アップロード
   - `tools/verify_products.sh` は `moko_mozc_create` / `moko_mozc_convert` / `moko_mozc_commit_ex` のシンボルも確認

## 実機確認手順（関門3チェックリスト・SE2 / SE3）

前提: SideStore で `MokoKeyboard-Gate3-adhoc-signed.ipa`（または Gate2 系の ad-hoc IPA）を入れ、設定 → 一般 → キーボード → キーボード → MokoKeyboard → **フルアクセスを許可** をオンにする。

- [ ] メモアプリ等で MokoKeyboard に切り替えると、上部に `現在 xx.xMB / ピーク xx.xMB` の 1 行と、かな 12 キー（5 列 × 4 行）が出る
- [ ] キーボードの高さが SE2 で 270pt 程度に収まり、キーの欠けや重なりがない
- [ ] `あ` をタップ → 下線付きで `あ` が入り、候補バーに候補が出る（例: `あ` `亜` など）
- [ ] **フリック**: `あ` を左にフリック → `い`、上 → `う`、右 → `え`、下 → `お`。ドラッグ中にキーの上にプレビュー文字が出て、方向を変えると切り替わる
- [ ] `か` の下フリック → `こ`、`や` の左上右 → `「 ゆ 」` 下 → `よ`、`わ` の左 → `を`、上 → `ん`、右 → `ー`、下 → `〜`
- [ ] `、` キー: タップ → `、`、上 → `。`、左 → `？`、右 → `！`、下 → `・`
- [ ] **`小゛゜`**: `か` を打って `小゛゜` → `が`、もう一度 → `か`。`は` → `ば` → `ぱ` → `は`。`つ` → `っ` → `づ` → `つ`。`あ` → `ぁ` → `あ`
- [ ] **変換**: `せってい` と打つ → 候補バーの `設定` をタップ → 本文に `設定` が確定する
- [ ] **複数文節**: `きょうはいいてんき` と打つ → 候補の `今日` をタップ → 本文に `今日`、残りの `はいいてんき` が下線付き＋候補バーに残る → 続けて残りの候補をタップするか `確定` で全部確定できる（**残りが消えない**）
- [ ] `空白`: かな入力中に押すと先頭候補で確定（変換）。何も入力していないときに押すと全角スペースが入る
- [ ] `改行`/`確定`: かな入力中はボタン表示が `確定` になり、押すとプリエディットがそのまま確定（改行は入らない）。待機中は `改行` に戻り、押すと改行が入る
- [ ] `⌫`: 1 タップで 1 文字削除。かな入力中は最後のかな 1 文字が消えて変換し直し。長押しで連続削除。入力が無いときは本文の前の文字を削除
- [ ] `←`: かな入力中に押すと直前の 1 文字を取り消して変換し直す。待機中はカーソルが左へ動く
- [ ] `→`: かな入力中に押すとプリエディットをそのまま確定。待機中はカーソルが右へ動く
- [ ] **モード**: `あ→A` → ABC（`qwertyuiop` 配列）、もう一度 → 123、もう一度 → かな。`記号` で 123 へ直行。`かな` / `ABC` / `123` で直接切替
- [ ] ABC: 英字が入る。`⇧` で大文字になり、1 文字打つと元の小文字表示に戻る。`⌫` `空白` `改行` `🌐` が動く
- [ ] 123: 数字 `0-9`、記号 `、。・ー〜！？（）「」＠：／．−＋` がそのまま入る
- [ ] かな入力中にモードを切り替える / `🌐` で別キーボードへ移ると、プリエディットがそのまま確定されて閉じる
- [ ] 候補が 30 件近くあっても候補バーを横スクロールでき、タップで確定できる
- [ ] 本体アプリに戻り「ログ更新」→ 拡張の起動時／現在／ピーク／拡張側 Mozc 状態が出る（`Mozc: OK (19.x MB)` など）
- [ ] **ピーク phys_footprint ≤ 40MB** なら関門3もメモリ合格（SE2 実測は関門2で 17.0MB）。48MB 超や拡張が落ちる場合は不合格
- [ ] SE2 と SE3 の両方で確認する

## 関門2から引き継いだ約束（変えていないこと）

- ネットワーク通信は一切なし（通信 API なし）。個人情報の収集・送信なし。
- 学習・履歴は保存しない（`incognito_mode=true` / `NO_HISTORY` / 履歴予想オフ）。ユーザー辞書・外部 IME の資産なし。
- 拡張は `RequestsOpenAccess = true`（App Group 経由の計測ログ共有のため）、`PrimaryLanguage = ja-JP`。
- 両ターゲットの Entitlements は App Group **1 つだけ**（`group.jp.moko.keyboard.ios`）。
