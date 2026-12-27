# MokoKeyboard iOS 最小試作・関門1（ビルド・署名経路）

MokoKeyboard の iPhone 版・最小試作のうち、**関門1（ビルド・署名経路）** だけを実装したリポジトリです。
自分用の試作で、対象は iPhone SE2 / SE3（iOS 16.0 以上、iPhone 向け縦画面のみ）。

> このリポジトリは当面 **公開（public）** で運用します（GitHub Actions の macOS ランナーを無料枠で回すため）。
> 個人データ・辞書データ・学習データ・秘密値は一切コミットしていません。
> 試作が一段落したら **非公開（private）へ切り替える前提** です。

## 関門1の範囲（やること・やらないこと）

やること:

- コンテナアプリ `MokoKeyboardApp`（Bundle ID `jp.moko.keyboard.ios`）
  - キーボードの有効化手順の表示
  - App Group（`group.jp.moko.keyboard.ios`）経由で共有された `phys_footprint` 計測ログの表示
    （拡張の起動時／現在／ピーク、更新時刻、計測回数）
  - 「ログ更新」「ログリセット」ボタン
- キーボード拡張 `MokoKeyboardExtension`（Bundle ID `jp.moko.keyboard.ios.keyboard`）
  - `UIInputViewController` ベースの空殻＋最小テスト入力キー（「あ」「A」「削除」「地球儀」）
  - `task_vm_info` の `phys_footprint`（取得できない場合は `mach_task_basic_info` の `resident_size`）を
    App Group の `UserDefaults(suiteName:)` に記録（起動時・最新・ピーク・更新時刻・回数）
  - 拡張内にも 1 行で「現在／ピーク（起動時）」の MB 表示
  - `Info.plist`: `NSExtensionPointIdentifier = com.apple.keyboard-service`、
    `RequestsOpenAccess = false`、`PrimaryLanguage = ja-JP`、`IsASCIICapable = false`、`PrefersRightToLeft = false`
- 両ターゲットの Entitlements は App Group **1 つだけ**（`group.jp.moko.keyboard.ios`）
- GitHub Actions（`macos-15` ランナー）で XcodeGen からプロジェクトを生成し、**未署名**でビルドして
  未署名 IPA `MokoKeyboard-Gate1-unsigned.ipa` を作る

やらないこと（関門2・関門3以降、または今回の対象外）:

- Mozc のリンク・辞書（`*.data` 等）・変換
- ローマ字 QWERTY 配列・候補バー・確定・基本キー一式（関門3）
- フルアクセス（`RequestsOpenAccess` は `false` のまま。関門1では使わない）
- 音声入力（iOS のキーボード拡張では不可）
- ツールバー自由配置・テーマ・クリップボード履歴・定型文・学習データの保存

## ディレクトリ構成

```
project.yml                          XcodeGen 定義
.github/workflows/build-gate1-ipa.yml  GitHub Actions ワークフロー
Shared/Sources/
  AppGroup.swift                     App Group の解決（署名の Entitlements を優先）
  MemoryProbe.swift                  phys_footprint / resident_size の取得
  FootprintLogStore.swift            App Group への計測ログ読み書き
  MemoryFormat.swift                 表示フォーマット
MokoKeyboardApp/
  Info.plist / MokoKeyboardApp.entitlements
  Sources/MokoKeyboardApp.swift      SwiftUI エントリ
  Sources/ContentView.swift          最小画面
MokoKeyboardExtension/
  Info.plist / MokoKeyboardExtension.entitlements
  Sources/KeyboardViewController.swift  拡張本体（空殻＋最小テスト入力）
tools/
  verify_sources.py                  ソース静的チェック（Linux でも動く）
  verify_products.sh                 ビルド成果物チェック（macOS 用）
  package_ipa.sh                     未署名 IPA の作成
  make_adhoc_ipa.sh                  SideStore 用 ad-hoc 署名 IPA の作成
```

## ビルド手順

### A. GitHub Actions（本命。Mac なしで回す）

1. リポジトリの `Actions` タブ → `Build Gate1 unsigned IPA` → `Run workflow`（`main` ブランチ）
   ※ `main` への push でも自動で走ります。
2. 実行時間の目安: 3〜6 分（タイムアウト 15 分）。macOS ランナーは公開リポジトリなら無料枠です。
3. 成功すると Artifacts に次の 2 つができます:
   - `MokoKeyboard-Gate1-unsigned.ipa` … **未署名** IPA（`Payload/MokoKeyboardApp.app/PlugIns/MokoKeyboardExtension.appex` 同梱）
   - `MokoKeyboard-Gate1-adhoc-signed.ipa` … 未署名ビルドに **ad-hoc 署名（証明書なし）で Entitlements（App Group）を載せた** IPA。
     SideStore / AltStore が App Group の要求を読み取れるようにするためのものです（後述）。
4. ワークフローが自動で検証する内容: ソース静的チェック、`plutil -lint`、ビルド成果物の Bundle ID／拡張属性、
   App Group 数 = 1、IPA 内の `.appex` 存在、SHA-256 の表示。

### B. ローカルで同じことをする場合（macOS + Xcode + Homebrew）

```bash
brew install xcodegen
xcodegen generate --spec project.yml
xcodebuild \
  -project MokoKeyboard.xcodeproj \
  -scheme MokoKeyboardApp \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build
bash tools/verify_products.sh
bash tools/package_ipa.sh
bash tools/make_adhoc_ipa.sh   # 任意（SideStore で App Group を効かせたい場合）
```

Linux では `python3 tools/verify_sources.py`（ソース静的チェック）だけ動きます。

## SideStore でのインストールと App Group の確認

1. Actions の Artifacts から IPA をダウンロードし、iPhone の「ファイル」アプリなどに置く。
2. SideStore を開く → 「+」→ IPA を選ぶ → 無料 Apple ID で署名してインストール。
   - 本体アプリと拡張（`.appex`）はまとめて署名されます。
   - **App Group を効かせたい場合は `MokoKeyboard-Gate1-adhoc-signed.ipa` を使ってください。**
     SideStore / AltStore は「すでに署名に入っている Entitlements」を読んで App Group を登録するため、
     完全な未署名バイナリ（`-unsigned.ipa`）では App Group が登録されないことがあります。
   - 初回は iOS の「設定 → プライバシーとセキュリティ → 開発者モード」が必要な場合があります（iOS 16 以降）。
3. インストール後、まず本体アプリ「MokoKeyboard」を一度開く。
4. 本体アプリの「App Group」欄を確認する:
   - `使用中: group.jp.moko.keyboard.ios`（または SideStore が付けた team ID 付きの名前、例 `group.jp.moko.keyboard.ios.XXXXXXXXXX`）
   - `署名の Entitlements:` に実際の App Group が表示されていれば、署名側から検出できています。
   - SideStore は無料署名時に team ID を付けた名前に書き換えることがあります。アプリは実行時に
     **署名の Entitlements から実際の App Group 名を読んで**使うので、名前が変わっても本体アプリと拡張で共有されます。

## 実機確認手順（関門1チェックリスト・SE2 / SE3）

- [ ] SideStore でインストールでき、本体アプリが起動する
- [ ] 設定 → 一般 → キーボード → キーボード → 新しいキーボードを追加 → 「MokoKeyboard」がある
- [ ] メモアプリ等の入力欄で地球儀キーを押し、MokoKeyboard に切り替わる
- [ ] 「あ」「A」を押して 1 文字入力でき、「削除」で消せる
- [ ] 拡張の上部に 1 行で「現在 xx.xMB / ピーク xx.xMB（起動時 xx.xMB）」が出る
- [ ] 本体アプリに戻り「ログ更新」を押すと、拡張の起動時／現在／ピーク／最終更新が表示される
      （＝ App Group 経由で拡張→本体のログ共有ができている）
- [ ] 「ログリセット」で計測ログが消える
- [ ] 「署名の Entitlements」が「未検出（設定値を使用）」になっていない
- [ ] SE2 と SE3 の両方で上記を確認
- [ ] 7 日署名の自動更新（SideStore）が回るか確認

## 失敗時の切り分け（App Group が無料署名で失敗した場合の次手）

1. **本体アプリの「署名の Entitlements」が「未検出（設定値を使用）」になる**
   → 署名に App Group が入っていません。`MokoKeyboard-Gate1-adhoc-signed.ipa` を使って再インストールしてください
   （ad-hoc 署名に Entitlements を載せてあるので、SideStore が読み取って App Group を登録できます）。
2. **SideStore の署名自体が失敗する（App Group が登録できない）**
   - 無料 Apple ID の App Group は 7 日あたりの App ID 消費や、1 アプリにつき 1 グループの制限があります。
     この試作は App Group を **1 つだけ** にしているので、定義上は収まる想定です。
   - 同時に 3 アプリまで、App ID は 7 日で 10 個まで。SideStore 本体や他のアプリで枠を使っていないか確認。
   - 次手1: App Group を一旦諦めて関門1の合格条件（切替＋1文字入力）だけを確認する。
     Entitlements から `com.apple.security.application-groups` を外すと拡張内の 1 行表示と本体の現在値だけになります
     （拡張→本体のログ共有は不可）。
   - 次手2: 経路B（Apple Developer 登録 → TestFlight）へ切り替える。
3. **「新しいキーボードを追加」に MokoKeyboard が出ない**
   - 拡張が本体アプリに同梱されているか（`PlugIns/MokoKeyboardExtension.appex`）を確認。
   - 本体アプリを一度起動してから設定を見直す。
4. **キーボードは切り替わるが、本体アプリに拡張のログが出ない**
   - 本体アプリの App Group 欄を確認（1. の症状）。拡張側の 1 行表示が出ていれば計測自体は動いています。

## 計測の見方（関門2へのつなぎ）

- 拡張は起動直後・表示中 2 秒ごと・キーを押した直後に `phys_footprint` を記録します。
- 本体アプリは App Group から「起動時／現在／ピーク／最終更新／記録回数・起動回数／計測元」を読み出して表示します。
- 関門2では Mozc（IosEngine）をリンクし、この仕組みでピーク 40MB 以下かを実機で判定する予定です（本リポジトリには未搭載）。
