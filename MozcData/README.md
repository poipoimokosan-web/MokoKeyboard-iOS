# MozcData（CI で配置する作業ディレクトリ）

このディレクトリの `mozc.data` は git には入れません（公開リポジトリに辞書データを置かないため、`.gitignore` の `*.data` で除外）。

- GitHub Actions の Gate 2 ワークフローが、固定コミットの `google/mozc` を取得して
  `//data_manager/oss:mozc_dataset_for_oss` をビルドし、生成物 `mozc.data` をこのディレクトリへコピーします。
- その後 `xcodegen generate` が `mozc.data` をキーボード拡張のバンドルリソースとして取り込みます。
- 拡張はこの `mozc.data` を読み取り専用で mmap します。学習辞書や個人データは含みません。
