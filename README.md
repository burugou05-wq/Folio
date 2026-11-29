# Folio

[![Folio-Android](https://img.shields.io/badge/Android-Folio--Android-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://github.com/burugou05-wq/Folio-Android)
[![Folio-Windows](https://img.shields.io/badge/Windows-Folio--Windows-0078D4?style=for-the-badge&logo=windows&logoColor=white)](https://github.com/burugou05-wq/Folio-Windows)

macOS 26 向けの軽量なイラスト管理アプリです。Swift / SwiftUI で作成しており、Liquid Glass を取り入れたシンプルな画面構成になっています。

![作品ビュー（2ペイン表示）](docs/screenshots/viewer.png)

## 主な機能

- **複数枚を 1 作品として管理（イラスト / 漫画の区別）**: 差分や漫画形式の連作をひとつの作品にまとめて閲覧できます。作品ごとに「イラスト / 漫画」を設定でき、ツールバーから「すべて / イラスト / 漫画」を切り替えられます。後からページの追加や並べ替えも可能です。
- **X / pixiv リンクからの画像取得**: X（Twitter）の投稿リンクや `pbs.twimg.com` の画像リンク、さらに pixiv の作品リンク（`pixiv.net/artworks/...`・`i.pximg.net`）を貼るだけで、オリジナル画質の画像をダウンロードして登録できます（複数枚投稿・漫画にも対応し、種別を自動判定します）。アプリ内の pixiv ログイン機能を使えば、アカウント設定に応じた閲覧制限作品（R-18等）もそのまま取得できます。
- **作品メタデータ**: タイトル、作者、キャラクター名、種別（イラスト / 漫画）、区分（オリジナル / 二次創作）、二次創作時の元作品、タグ、pixiv や X などの元リンクを記録できます。
- **作品ビュー**: 一覧とは別に、右ペインで情報を見ながら閲覧する「2ペイン表示」と、作品だけの「全画面表示」に対応しています。1ページ表示（トラックパッド横スワイプ・ページドット対応）と連続縦スクロール表示、ダブルクリックズーム・ドラッグ移動も使えます。
- **統合検索（文字 + AI）**: 通常の文字検索（タイトル・作者・タグ等の AND 検索）と、macOS 標準の Vision / NaturalLanguage を使ったオンデバイス AI 検索（色合い・明るさ・雰囲気・被写体での検索、似たイラスト検索）を 1 つの検索バーで統合して利用できます。
- **Google Drive 同期**: ユーザーのマイドライブ上の `Folio` フォルダを使った双方向同期に対応しています（Android / Windows と共通仕様。「イラスト / 漫画」の種別も互換タグで同期されます）。
- **自動アップデート**: GitHub Releases を参照し、起動時の自動確認およびメニュー・ツールバーからの手動確認と SHA-256 検証付きアプリ更新に対応しています。

## クロスプラットフォーム対応・仕様書

- **Android 版**: [burugou05-wq/Folio-Android](https://github.com/burugou05-wq/Folio-Android)（Google Drive 経由で macOS / Windows 版と双方向同期可能）
- **Windows 版**: [burugou05-wq/Folio-Windows](https://github.com/burugou05-wq/Folio-Windows)（Google Drive 経由で macOS / Android 版と双方向同期可能）
- [Google Drive 同期仕様書](docs/google-drive-sync-spec.md)
- [Android アプリ仕様書](docs/android-app-spec.md)

## スクリーンショット

| ライブラリ・検索画面 | X リンクからの作品追加 |
| :---: | :---: |
| ![ライブラリ一覧](docs/screenshots/library.png) | ![Xリンクからの追加](docs/screenshots/x-import.png) |

## 動作環境

- macOS 26.0 以降（Apple Silicon / Intel Mac 両対応の Universal アプリ）

## インストール

[Releases](https://github.com/burugou05-wq/Folio/releases) から最新の DMG をダウンロードして開き、`Folio.app` を `Applications` フォルダにドラッグしてください。

> 個人開発・未署名ビルドのため、初回起動時に確認ダイアログが出た場合は、アプリを右クリックして「開く」を選択してください。

## ビルド方法

```bash
./scripts/build_dmg.sh
```

`dist/` ディレクトリに `.app` と `.dmg` が生成されます。
