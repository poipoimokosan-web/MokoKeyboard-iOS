# MokoKeyboard iOS 試作・関門3b + v0.4.1 + v0.5.0-exp1（Android 版と同じ QWERTY 配列・さくらテーマ・音声入力実験）

MokoKeyboard の iPhone 版・最小試作のうち、**関門3b（Android 版 MokoKeyboard v0.9.30 と同じ配列・操作）** を実装したリポジトリです。
関門2でリンクした Mozc（`libMozcEngine.a` + `mozc.data`）を使い、Android 版と同じ **QWERTY / SYMBOLS / NUMERIC の 3 モード** の日本語キーボードにしています。
自分用の試作で、対象は iPhone SE2 / SE3（iOS 16.0 以上、iPhone 向け縦画面のみ）。

## v0.5.0-exp1: 音声入力の実験（オンデバイス音声認識のみ・WKWebView 方式）

> **実験版**です。通常のキー入力・変換・見た目は v0.4.1 のままで、音声ボタン（キーボード上部・候補バーの右端の小さなマイク）を足しただけです。
> 元に戻すときはローカルタグ `v0.4.1-stable`（`a29e2b8`）へ戻すか、`DictationManager.swift` と `DictationCapability.swift` を外してこの節以外の差分を戻せば v0.4.1 へ戻せます。

- **しくみ**: キーボード拡張の中で `WKWebView` の `getUserMedia` を使い、WebKit 側のプロセスでマイク音声を取ります。音声は JS で 16kHz モノラル Int16 PCM にされ、100ms（1600 サンプル）ごとの base64 チャンクで native へ届きます。native は `SFSpeechAudioBufferRecognitionRequest`（`requiresOnDeviceRecognition = true` 固定）へ流し込み、部分認識を差分で本文へ入れます。
- **通常タイピングを巻き込まない**: 音声用の Web ビューはキーボード起動時には作らず、マイクボタンを押したときだけ遅延生成し、停止・終了・エラー・画面非表示で即座に破棄します。
- **通信ゼロ・サーバー送信ゼロ**: HTML は `loadHTMLString(..., baseURL: https://moko.invalid/)` で読み込み、外部へは一切通信しません。`supportsOnDeviceRecognition` が false の端末・`ja-JP` の recognizer が作れない・許可がない、のいずれかならサーバーへフォールバックせず失敗させます。
- **劣化設計**: マイク押下から 2 秒以内に録音が始まらなければタイムアウトして Web ビューを破棄し、上部の案内に「利用不可（理由）／標準キーボードの地球儀→マイクを使ってください」を出します。native→JS へ 1 秒ごとに ping を送り、途絶えたら JS 側でマイクの `track.stop()` と `AudioContext.close()` を自動実行します。WebContent プロセスが終了したら `WKNavigationDelegate` で検知して即破棄します。
- **公開 API のみ**: スリープ抑止（`UIApplication.shared` 等）や隠し無音動画ループは入れていません。
- **表示**: キーボード上部右側の小さな 2 行案内に、待機／準備中／録音中（タップで停止）／確定中／利用不可（理由）と、判定材料（`ja-JP` recognizer 作成可否・`supportsOnDeviceRecognition`・音声認識とマイクの許可状態）を出します。本体アプリには「マイクと音声認識を許可する」ボタンと、マイク許可状態／音声認識許可状態／`ja-JP` recognizer／`supportsOnDeviceRecognition: YES/NO`／キーボード側の最終状態を表示します。
- **Info.plist / リンク**: 本体アプリとキーボード拡張の両方に `NSMicrophoneUsageDescription`・`NSSpeechRecognitionUsageDescription` を追加し、`WebKit.framework`・`Speech.framework`・`AVFoundation.framework` をリンクします。
- **バージョン表記**: `MARKETING_VERSION = 0.5.0`、両 Info.plist の `MokoVersionLabel = v0.5.0-exp1`。

## v0.4: テンポ改善（爆速化）と見た目磨き

- **入力の即時化**: 通常の文字・機能キーは `touchesBegan`（指が触れた瞬間）で実行。フリックの 3 キー（NUMERIC の `@` `0` `．`）だけは離した瞬間。
- **候補バーの軽量化**: 候補チップのボタンを使い回し（毎打鍵で作り直さない）、候補・プリエディットが変わったときだけ描画。候補の取得は 16 件まで。`delaysContentTouches = false` で候補タップの遅延なし。
- **メモリ計測のオフメイン化**: `task_info` と App Group への記録はバックグラウンドの直列キュー。画面の 2 秒更新はそのままに、App Group への実書き込みは 10 秒ごと（起動直後・終了時は即時）に間引く。
- **見た目（Android SAKURA テーマ）**: 淡いパステルピンクのグラデーション背景、ミルキーホワイトの角丸キー＋ローズピンクの枠線とリップ、深みのあるプラム色の文字、コード描画のピンクアイコン（⌫ ← → ↵ ␣ 🌐 ⇧）、`あA` の 2 色表示。外部画像・外部フォント・SF Symbols は使わない。
- **押し心地**: 押し下げは即座に淡いローズピンクへ沈み、`UIImpactFeedbackGenerator`（light）で軽く触覚を返す。
- **候補バー**: 半透明のミルキーピンク帯に丸みのある候補チップ（先頭候補はピンク強調）。最上部のメモリ表示は 8.5pt の淡い 1 行。

## v0.4.1: 取りこぼし解消とメモリ軽量化

- **取りこぼし解消（`KeyGridView.hitTest`）**: キー間の 4pt 隙間・行端・画面端の余白（左右・下 4pt、上 2pt）をタップしても、最寄りのキーへ吸いつけて必ず反応する。候補バーなどグリッド外のタッチは `point(inside:)` で奪わない。
- **タッチ処理の堅牢化（`FlickKeyView`）**: `isMultipleTouchEnabled = false` / `isExclusiveTouch = false` を明示。新しいタッチが来たら前の `activeTouch` が残っていても必ず受け付け、`touchesEnded` / `touchesCancelled` で確実にクリアする。触覚（`UIImpactFeedbackGenerator`）は入力コマンドの実行後に返す。
- **キーあたりのメモリ削減**: フローティングプレビュー＋影はフリックを持つ NUMERIC の 3 キーだけに遅延生成（影は `shadowPath` 固定でオフスクリーン計算なし）。選択ハプティクスは static 共有 1 個。中央ラベル・コード描画アイコンも必要な面だけ生成。リップの角丸は通常円弧に。
- **モード切替時の瞬間ピーク対策**: 再構築は次の RunLoop ターンへ回し、旧キーを先に解放してから新キーを作る。複数文節の残り候補も 16 件に制限し、候補チップのプールを増やさない。
- **App Group 記録の簡素化（`FootprintLogStore`）**: `UserDefaults(suiteName:)` と App Group 解決をプロセス内でキャッシュし、拡張側の解決済み識別子で書き込む。


> このリポジトリは当面 **公開（public）** で運用します（GitHub Actions の macOS ランナーを無料枠で回すため）。
> 個人データ・辞書データ・学習データ・秘密値は一切コミットしていません。
> 辞書 `mozc.data` は CI が固定コミットの `google/mozc` から生成し、ビルド成果物にだけ同梱します（リポジトリには入れません）。
> 試作が一段落したら **非公開（private）へ切り替える前提** です。

## 関門3bの範囲（できたこと）

### Android 版と同じ 3 モード（QWERTY / SYMBOLS / NUMERIC）

配列は Android 版 `KeyboardLayout.kt`（v0.9.30 通常版）と同じ並び・ラベル・幅の重み（weight）にしています。

#### QWERTY（既定・日本語ローマ字）

| 行 | キー |
| --- | --- |
| 1 | `1` `2` `3` `4` `5` `6` `7` `8` `9` `0` |
| 2 | `q` `w` `e` `r` `t` `y` `u` `i` `o` `p` |
| 3 | `a` `s` `d` `f` `g` `h` `j` `k` `l` `ー` |
| 4 | `123`（幅 1.3・NUMERIC へ）/ `z` `x` `c` `v` `b` `n` `m` / `⌫`（幅 1.3） |
| 5 | `あA`（1.3）/ `🌐` / `、` / `␣`（1.7・空白）/ `。` / `←` / `→` / `↵`（1.3） |

- 英語（`あA` で切替）では、行 3 末尾が `-`、行 5 の 2 番目が `⇧`、`、` `。` が `,` `.` になり、行 2〜4 の英字が Shift で大文字表示に変わります。
- **`⇧`**（英語のみ）: タップで 1 文字シフト。シフト中に 0.32 秒以内の 2 回タップ、または 0.5 秒の長押しで大文字固定（Caps Lock。もう一度 `⇧` で解除）。英字を 1 文字打つとシフト解除（固定時は解除しない）。
- **`あA`**: 日本語 ⇄ 英語を切り替えて QWERTY に戻ります（変換中はそのまま確定してから切り替え）。
- 行 5 の 2 番目は、Android では日本語時に `貼付`（クリップボード）ですが、iOS ではクリップボード未実装のため、iOS で必須の地球儀キー `🌐` を置いています。

#### SYMBOLS

| 行 | キー |
| --- | --- |
| 1 | `1` `2` `3` `4` `5` `6` `7` `8` `9` `0` |
| 2 | `@` `#` `$` `%` `&` `*` `-` `+` `(` `)` |
| 3 | `!` `?` `:` `;` `'` `"` `/` `_` `=` `⌫` |
| 4 | `[` `]` `{` `}` `<` `>` `\` `|` `~` `↵` |
| 5 | `ABC`（1.3）/ `123` / `,` / `␣`（1.7）/ `.` / `←` / `→` / `🌐`（1.3） |

- **`ABC`**（return_modes）: キーの**上側をタップすると英語 QWERTY**、**下側をタップすると日本語 QWERTY** に戻ります（Android と同じ）。
- 行 5 右端は、Android では `⋯`（ツールメニュー）ですが、メニュー未実装のため `🌐` を置いています。
- 記号は変換中があれば確定してから、その文字をそのまま直接挿入します（Android の commitLiteral と同じ）。

#### NUMERIC（数字キーパッド）

4 行 × 5 列。4 行が同じ高さに入るので、1 行の高さは QWERTY の 1.25 倍になります（Android と同じ）。

| 行 | キー |
| --- | --- |
| 1 | `記号`（SYMBOLS へ）/ `1` / `2` / `3` / `⌫` |
| 2 | `:` / `4` / `5` / `6` / `-` |
| 3 | `ABC`（上=英語 / 下=日本語で QWERTY へ）/ `7` / `8` / `9` / `␣` |
| 4 | `あA`（今の言語のまま QWERTY へ）/ `@` / `0` / `．`（出力は半角 `.`）/ `↵` |

- **フリックはこの NUMERIC の 3 キーだけ**（Android と同じ）。QWERTY・SYMBOLS の文字キーにはフリックはありません。
  - `@`: 上 `~` / 左 `&` / 右 `…` / 下 `_`
  - `0`: 上 `=` / 左 `+` / 右 `%` / 下 `/`
  - `．`: 上 `^` / 左 `,` / 右 `#` / 下 `?`
- フリック中はキーの上にフローティングのプレビューが出て、方向が変わると軽いハプティクス。離すとその記号が入ります（キー面にも 4 方向の記号を小さく表示）。
- `␣` は半角スペース、`⌫` は変換中なら Mozc の削除、未変換なら本文の前の 1 文字を削除。長押しで連続削除。

### 入力と変換（Mozc・Android 版と同じ経路）

- 日本語 QWERTY の文字キー（ローマ字・数字・`ー` `、` `。`）は 1 文字ずつ Mozc の**状態を持ったセッション**へキーイベントとして送ります（`moko_mozc_input`）。Mozc は `QWERTY_JA` の設定（`qwerty_mobile-hiragana` テーブル・HIRAGANA モード）で、ローマ字を自分でひらがなへ変換し、未確定ローマ字（Mozc のプリエディットでは全角表示）も自分で保持します。Android 版が `SendKey` にキーコードを送るのと同じ経路です。
- marked text（下線付き）には Mozc が返したプリエディット（かな＋未確定ローマ字）をそのまま表示し、候補バーの上にも同じ内容を 1 行出します（marked text が使えない入力欄へのフォールバック）。
- 候補バーは横スクロールで最大 30 件。候補をタップすると `moko_mozc_commit_ex()` で確定します。
- **複数文節の文でも途中で消えない**: たとえば `きょうはいいてんき` で候補 `今日` をタップすると、確定するのは先頭の `今日` だけで、残りの `はいいてんき` は Mozc のコンテキストに残ったまま composing（下線付き）として続きます。残りの候補バーもそのまま出るので、続けてタップするか、打ち足す・確定するかを選べます。
- **`⌫`**: 変換中は Mozc 自身に BACKSPACE を送ります（`moko_mozc_backspace`）。未確定ローマ字は 1 文字ずつ（`k` など）、かなは 1 文字ずつ消えます。未変換なら本文の前の 1 文字を削除。長押しで連続削除。
- **`␣`**: 日本語 QWERTY の変換中は先頭候補で確定（候補が無ければプリエディットをそのまま確定）。それ以外（英語・SYMBOLS・NUMERIC・未変換）は半角スペース。
- **`↵`**: 変換中はプリエディットをそのまま確定（改行は入らない）。未変換なら改行。
- **`←` / `→`**: 変換中は `←`＝直前の 1 文字を取り消し（Mozc BACKSPACE）、`→`＝プリエディットをそのまま確定。未変換ならカーソルを左右へ 1 文字移動。
- モード切替（`123` / `記号` / `ABC`）は変換中の composing を保持したまま行います（Android と同じ）。言語切替（`あA`）と地球儀 `🌐` は変換中をそのまま確定してから切り替えます。
- 学習・履歴は保存しない設定（`incognito_mode=true` / `NO_HISTORY` / 履歴予想オフ）のままです。

### メモリ表示・診断ログ

- 最上部に 1 行の控えめな表示: `現在 17.2MB / ピーク 17.5MB`（Mozc が読めない場合は末尾に ` / Mozc NG`）。
- 2 秒ごとに `phys_footprint` を App Group（`group.jp.moko.keyboard.ios`）へ記録し続けるので、本体アプリ側では従来どおり起動時／現在／ピーク・拡張側 Mozc 状態・App Group 状態を確認できます。
- キーボードの高さは 5 行 + 候補バーに合わせて **300pt**（関門3 の 4 行 270pt から変更）。

### Android 版と揃えた点 / iOS 側で置き換えた点 / 後段に回した点

**揃えた点**
- 3 モード（QWERTY / SYMBOLS / NUMERIC）と、行ごとのキー・ラベル・幅の重み（Android `KeyboardLayout.kt` の `weight`）。
- フリックの有無とフリック先（NUMERIC の `@` / `0` / `．` の 3 キーだけ）。
- `あA`（言語切替）、`ABC` の上側＝英語／下側＝日本語（return_modes）、NUMERIC の `あA`（言語を維持して QWERTY へ）。
- 英語 QWERTY のシフト（1 文字シフト・2 回タップ／長押しで大文字固定・英字入力で消費）。
- `⌫` 長押しの連続削除。
- ローマ字 → かな → Mozc 変換の経路（Mozc に ASCII キーコードを HIRAGANA モードで送る）、複数文節の途中確定。

**iOS 側で置き換えた点（必須の地球儀キー）**
- QWERTY 日本語 行 5 の 2 番目: Android の `貼付`（クリップボード）→ `🌐`（次のキーボードへ）。
- SYMBOLS 行 5 右端: Android の `⋯`（ツールメニュー）→ `🌐`。
  ※ iPhone のカスタムキーボードは次のキーボードへ移るために `advanceToNextInputMode()` を呼ぶキーが必要なためです。

**後段に回した点（今回未実装）**
- クリップボード（`貼付`・履歴・ピン留め）と `⋯` ツールメニュー（設定・テーマ・片手・音声・絵文字・定型文・日時・Undo・入力方式切替など）。
- `あA` 長押しのローマ字復元。
- 入力欄の種類による NUMERIC／英語の自動切替（Android は数値・電話・日時で NUMERIC、メール・URI で英語開始）。
- 変換中の `←` / `→` による composing 内のカーソル移動（今回も Android の Backspace／確定相当の動作）。
- かな 12 キー・フリック入力・`小゛゜`（Android 版には無いため撤去）。
- テーマ（桜/青紫）・フォント・予測学習・辞書など Android 版のその他の機能。

## ディレクトリ構成

```
project.yml                          XcodeGen 定義
.github/workflows/build-gate1-ipa.yml  Gate 1 ワークフロー（参考として残置）
.github/workflows/build-gate2-ipa.yml  Gate 2〜3b ワークフロー（Mozc ビルド・IPA 生成）
MozcBridge/
  MozcBridge.h                       関門2〜3b: Mozc IosEngine を呼ぶ純 C ヘッダ（拡張の Bridging Header から include）
  MozcBridge.cc                      関門2〜3b: C ブリッジ実装（関門3で moko_mozc_commit_ex、関門3bで moko_mozc_input / moko_mozc_backspace を追加）
  BUILD.bazel.append                 関門2: Mozc の src/ios/BUILD.bazel へ追記するターゲット定義
MozcData/
  README.md                          CI が mozc.data を置くディレクトリ（*.data は git ignore）
Shared/Sources/
  AppGroup.swift                     App Group の解決（署名の Entitlements を優先・一致状態の判定）
  MemoryProbe.swift                  phys_footprint / resident_size の取得
  FootprintLogStore.swift            App Group への計測ログ・拡張側状態の読み書き
  DictationCapability.swift          v0.5.0-exp1: 音声入力の前提（ja-JP recognizer / supportsOnDeviceRecognition / 許可状態）の共有判定
  MemoryFormat.swift                 表示フォーマット
MokoKeyboardApp/
  Info.plist / MokoKeyboardApp.entitlements
  Sources/MokoKeyboardApp.swift      SwiftUI エントリ
  Sources/ContentView.swift          最小画面（手順・メモリ・App Group 状態）
MokoKeyboardExtension/
  Info.plist / MokoKeyboardExtension.entitlements
  Sources/KeyboardViewController.swift  拡張本体（QWERTY/SYMBOLS/NUMERIC・言語切替・Mozc 入力・marked text・候補バー・メモリ表示）
  Sources/KeyLayouts.swift          関門3b: Android 版と同じ 3 モードのキー配列定義（KeySpec / KeyCommand / KeyboardLayouts）
  Sources/FlickKeyView.swift        関門3b: キービュー（タップ・NUMERIC 3 キーのフリック・長押し削除・⇧ 長押し・return_modes の上下判定）
  Sources/KeyGridView.swift         行ごとの重み付きグリッドレイアウト
  Sources/DictationManager.swift    v0.5.0-exp1: 音声入力の実験（WKWebView の getUserMedia → 100ms チャンク → オンデバイス音声認識）
  Sources/MozcEngine.swift          関門2〜3b: C ブリッジの Swift ラッパー（input / backspace / commit_ex の CommitOutcome 対応）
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
   - `tools/verify_products.sh` は `moko_mozc_create` / `moko_mozc_input` / `moko_mozc_backspace` / `moko_mozc_commit_ex` のシンボルも確認（未使用の `moko_mozc_convert` は Release の dead-strip で消えるため対象は使用中のシンボル）

## 実機確認手順（v0.5.0-exp1 音声入力・SE2 / SE3）

前提: SideStore で `MokoKeyboard-v0.5.0-exp1-SideStore用.ipa` を入れ、本体アプリ MokoKeyboard を一度開いて「マイクと音声認識を許可する」を押し、両方のダイアログで許可する。

- [ ] 本体アプリ上部の「音声入力（v0.5.0-exp1 実験）」に、マイク許可状態＝許可済み／音声認識許可状態＝許可済み／ja-JP recognizer＝作成可／supportsOnDeviceRecognition＝YES（または NO）／判定材料が出る
- [ ] `supportsOnDeviceRecognition` が NO の端末では「現在の判定: 利用不可（オンデバイス認識に非対応）」になり、キーボードでも音声ボタンを押すと案内だけ出て録音しない
- [ ] 設定 → 一般 → キーボード → キーボード → MokoKeyboard → **フルアクセスを許可** をオンにする
- [ ] メモアプリ等で MokoKeyboard を開くと、通常の QWERTY キーボードと上部のメモリ行＋右側の 2 行案内（`音声: 待機（オンデバイス認識）` など）が出て、通常のタイピング・変換は v0.4.1 と同じに動く（音声ボタンを押すまで音声用 Web ビューは作られない）
- [ ] 候補バー右端の小さなマイクボタンを押す → `音声: 準備中…` → すぐに `音声: 録音中（タップで停止）` に変わる（2 秒以内に変わらない・利用不可の理由が出る場合は、本体アプリの許可とオンラインデバイス対応を確認）
- [ ] 「こんにちは」と話す → 下線なしの確定テキストとして `こんにちは` が本文へ入る（部分認識で重複しない・言い直すと差分だけ置き換わる）
- [ ] 録音中にもう一度マイクボタンをタップ → `音声: 確定中…` → `音声: 待機…` に戻り、末尾の認識結果が確定する。マイク表示（オレンジの点）が消える
- [ ] 録音中に通常キーを押すか画面を閉じると、音声入力は即座に止まり、Web ビューは破棄される（次の打鍵は通常どおり）
- [ ] 本体アプリの「ログ更新」で、キーボード側の最終状態（例: `待機（オンデバイス対応・許可確認済み）`／`利用不可（理由）`）とメモリ計測が更新される
- [ ] ピーク phys_footprint が 40MB の合格目安に収まるか確認する（音声入力中は WKWebView の分だけ増える）

## 実機確認手順（関門3bチェックリスト・SE2 / SE3）

前提: SideStore で `MokoKeyboard-Gate3b-adhoc-signed.ipa` を入れ、設定 → 一般 → キーボード → キーボード → MokoKeyboard → **フルアクセスを許可** をオンにする。

- [ ] メモアプリ等で MokoKeyboard に切り替えると、上部に `現在 xx.xMB / ピーク xx.xMB` の 1 行と、数字列つきの **QWERTY（5 行）** が出る（関門3 のかな 12 キーではない）
- [ ] キーボードの高さが 300pt 程度に収まり、キーの欠け・重なりがない（数字列 `1`〜`0`、`qwertyuiop`、`asdfghjkl`＋`ー`、`123`＋`zxcvbnm`＋`⌫`、`あA` `🌐` `、` `␣` `。` `←` `→` `↵`）
- [ ] **ローマ字→かな**: `k` `a` → 打鍵ごとに下線付きプリエディット（未確定の `k` は全角 `ｋ`）→ `か` になり、候補バーに候補が出る
- [ ] `konnichiwa` → 下線付き `こんにちは`、候補バーに `こんにちは` / `今日は` など → タップで確定
- [ ] `せってい` → 候補バーの `設定` をタップ → 本文に `設定` が確定する
- [ ] **複数文節**: `きょうはいいてんき` と打つ → 候補の `今日` をタップ → 本文に `今日`、残りの `はいいてんき` が下線付き＋候補バーに残る → 続けて残りの候補をタップするか `↵` で全部確定できる（**残りが消えない**）
- [ ] `⌫`: 未確定ローマ字（`k` など）は 1 文字ずつ、かなは 1 文字ずつ消える。長押しで連続削除。未変換なら本文の前の 1 文字を削除
- [ ] `␣`: 変換中は先頭候補で確定（変換）。未変換なら半角スペースが入る
- [ ] `↵`: 変換中はプリエディットをそのまま確定し、改行は入らない。未変換なら改行
- [ ] `←`: 変換中は直前の 1 文字を取り消して変換し直す。未変換はカーソルが左へ
- [ ] `→`: 変換中はプリエディットをそのまま確定。未変換はカーソルが右へ
- [ ] `、` `。` `ー` キー: 日本語 QWERTY でそれぞれ `、` `。` `ー` が入る
- [ ] `123`: **NUMERIC**（4 行 × 5 列、行が高め）へ。`記号` で SYMBOLS、`ABC` の上側タップで英語 QWERTY、下側タップで日本語 QWERTY に戻る。NUMERIC の `あA` は今の言語のまま QWERTY に戻る
- [ ] **NUMERIC のフリック**: `@` を上 `~` / 左 `&` / 右 `…` / 下 `_`、`0` を上 `=` / 左 `+` / 右 `%` / 下 `/`、`．` を上 `^` / 左 `,` / 右 `#` / 下 `?`。ドラッグ中にキーの上にプレビューが出る（`．` のタップは半角 `.`）
- [ ] **QWERTY / SYMBOLS の文字キーはフリックしない**（指が少し動いても中央の文字が 1 文字入る）
- [ ] **`あA`**: 英語 QWERTY に切替。`-` `,` `.` が出て、行 5 の 2 番目が `⇧` になる
- [ ] 英語 QWERTY: 英字が入る。`⇧` タップ → 大文字 1 文字で元に戻る。`⇧` を 2 回タップ or 長押し → Caps Lock（もう一度 `⇧` で解除）。`あA` で日本語へ戻る
- [ ] **SYMBOLS**: `@ # $ % & * - + ( )` `! ? : ; ' " / _ =` `[ ] { } < > \ | ~` が表示どおり入る。`ABC` 上側＝英語 / 下側＝日本語で QWERTY へ
- [ ] 日本語 QWERTY の `1`〜`0` はそのまま数字入力（変換候補も出る）。SYMBOLS / NUMERIC の数字・記号は直接挿入
- [ ] 変換中にモード切替（`123` / `記号`）しても composing が保持され、記号を押すと確定してから記号が入る。`あA`・`🌐` は変換中を確定してから切り替える
- [ ] `🌐`（QWERTY 日本語の 2 番目・SYMBOLS 右下）で次のキーボードへ移れる
- [ ] 候補が 30 件近くあっても候補バーを横スクロールでき、タップで確定できる
- [ ] 本体アプリに戻り「ログ更新」→ 拡張の起動時／現在／ピーク／拡張側 Mozc 状態が出る（`Mozc: OK (19.x MB)` など）
- [ ] **ピーク phys_footprint ≤ 40MB** ならメモリ合格目安（SE2 の関門3 実測は 20.6MB）。48MB 超や拡張が落ちる場合は不合格
- [ ] SE2 と SE3 の両方で確認する

## 関門2・3から引き継いだ約束（変えていないこと）

- ネットワーク通信は一切なし（通信 API なし）。個人情報の収集・送信なし。
- 学習・履歴は保存しない（`incognito_mode=true` / `NO_HISTORY` / 履歴予想オフ）。ユーザー辞書・外部 IME の資産なし。
- 拡張は `RequestsOpenAccess = true`（App Group 経由の計測ログ共有のため）、`PrimaryLanguage = ja-JP`。
- 両ターゲットの Entitlements は App Group **1 つだけ**（`group.jp.moko.keyboard.ios`）。
- 最上部の 1 行メモリ表示（現在 / ピーク）と、App Group への記録（2 秒ごとに計測・画面更新、書き込みは間引き）。
- 複数文節の途中確定（`moko_mozc_commit_ex`）と marked text・候補バー。
