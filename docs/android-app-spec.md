# Folio Android アプリ仕様書

- **対象プラットフォーム**: Android 10（API 29）以上（推奨ターゲット: Android 15 / API 35）
- **UI 基盤**: Kotlin / Jetpack Compose / Material Design 3（Material You）
- **同期基盤**: [Google Drive 同期仕様書](google-drive-sync-spec.md) に完全準拠（macOS / Windows と同一フォルダ・同一 JSON スキーマで双方向同期）

---

## 1. 設計コンセプト・デザイン方針

### 「Android 純正のような、静かで洗練されたデザイン」
Google フォト、Google Files、Google Keep など **Pixel / AOSP 純正アプリの質感** を基準とし、以下のルールを徹底します。

1. **AI っぽさ・過剰装飾の排除**
   - グラデーション背景、ネオン発光、意味のないバッジや絵文字、装飾だけの囲み枠、大げさなコピー文言は使いません。
   - アイコンは **Material Symbols（Outlined / Rounded）** で統一し、1 画面あたりの情報密度と視線の流れをシンプルに保ちます。
2. **Material 3（Dynamic Color）の素直な適用**
   - 原則として壁紙連動の **Dynamic Color** を使用し、非対応端末やモノトーン設定時は落ち着いたニュートラルグレー基調（`Surface` / `SurfaceContainerLow` / `SurfaceContainerHigh`）のフォールバックパレットを用います。
   - ダークモード・ライトモードの両方に自動追従し、作品の色味を邪魔しない低彩度なサーフェスを維持します。
3. **Android 標準ナビゲーション・システム統合**
   - **Edge-to-Edge** 表示（ステータスバー・ナビゲーションバー透過と適切な Insets 処理）
   - **Predictive Back（予測型戻るジェスチャー）** 対応
   - ナビゲーション履歴（戻る操作時のスクロール位置・フィルタ状態復元）
   - レスポンシブ対応（スマートフォンでは単一ペイン＋ボトムシート、タブレット・折りたたみ端末の横画面では 2 ペイン表示）

---

## 2. 画面構成と UI 仕様

### 2.1 メイン画面（ライブラリ一覧）
* **Top App Bar（または Docked SearchBar）**:
  * 左: ナビゲーションドロワー（`ModalNavigationDrawer`）を開くメニューボタン
  * 中央: 検索バー（タップで検索モード展開、右端に `文字` / `AI` の `SegmentedButton` または `FilterChip` 切替）
  * 右: **同期ボタン**（`sync` アイコン、同期中は小型インジケータ表示）、表示メニュー（並び替え・列数・同期設定）
* **ナビゲーションドロワー（macOS 版サイドバー相当）**:
  * ライブラリ: `すべての作品` / `お気に入り` / `複数ページ作品`
  * 区分: `オリジナル` / `二次創作`
  * 折りたたみ可能な一覧セクション（件数バッジは控えめな `labelSmall` テキストのみ）: `元作品` / `キャラクター` / `作者` / `タグ`
* **作品グリッド（`LazyVerticalGrid`）**:
  * デフォルト 2 列（スマホ縦）〜 3〜5 列（スマホ横・タブレット）、表示メニューで列数切替可能。
  * サムネイル比率 4:5（`RoundedCornerShape(12.dp)`）、複数枚作品は背面に控えめな重ねカード＋右上にページ数ピル（例: `3`）、お気に入り作品は左上にお気に入りアイコン。
  * 下部タイトル（1行）・作者 / 元作品（1行、控えめな `onSurfaceVariant`）。検索中は一致理由を 1 行添える。
  * 長押しメニュー（ボトムシートまたはコンテキストメニュー）: 開く / お気に入り切替 / 似たイラストを探す / 元リンクを開く / ページ追加 / 削除。
* **追加アクション（FAB）**:
  * 右下に標準的な `FloatingActionButton`（または展開メニュー付き FAB）を配置し、`端末から画像を追加`・`Xのリンクから追加` を選択可能。
* **類似イラスト検索バナー**:
  * 「似たイラストを探す」実行時は検索バー直下にシンプルなインラインバナー（「〇〇に似ている作品を表示中」＋「解除」テキストボタン）を表示。

### 2.2 作品ビューア・詳細画面
* **スマホ縦画面**:
  * 上部: 半透明サーフェスの `TopAppBar`（戻る、お気に入りトグル、レイアウト切替 `連続縦スクロール / 1ページ表示`、情報シートを開く、もっと見る）
  * 中央: 画像ビューア（タップでツールバー類を表示/非表示＝没入フルスクリーン）
  * 下部（情報ボタン押下時）: `ModalBottomSheet` で作品メタデータ（インスペクタ）を表示・編集。
* **タブレット・折りたたみ端末（`WindowWidthSizeClass.Expanded`）**:
  * macOS 版と同様に、左側に画像ビューア・右側に固定幅インスペクタペイン（`340.dp` 程度）の **2ペイン表示** と、フルスクリーン表示を切り替え可能。
* **ビューア操作**:
  * **連続縦スクロール（`LazyColumn`）** と **1ページ表示（`HorizontalPager`）** の切替
  * ピンチズーム（`0.5x`〜`4.0x`）・ダブルタップ拡大/リセット・パン操作（1ページ表示時はズーム等倍時のみ横スワイプでページ送り）
  * 下部フローティングコントロール（Material 3 のコンパクトなピル型サーフェス）: ページ番号、ページジャンプ用サムネイルストリップ、拡大率リセット
* **インスペクタ / 詳細シート機能**:
  * ページ管理: サムネイル一覧からのジャンプ、長押しドラッグで並べ替え、表紙に設定、端末/写真からページ追加、ページ削除（最低 1 ページ維持）
  * メタデータ編集: タイトル、作者、区分（オリジナル / 二次創作）、元作品、キャラクター（`InputChip` 追加・削除＋既存候補チップ）、タグ（`InputChip` 追加・削除＋既存候補チップ）、元リンク（URL 自動判定・ブラウザ起動・削除）、メモ、作品削除（確認ダイアログ）

### 2.3 作品追加フロー
1. **端末から追加（Android Photo Picker）**:
   * `PickMultipleVisualMedia` を使用（Android 13 以降のシステムピッカー＋旧 OS バックポートにより、広範なストレージ権限要求なしに安全に選択）。
   * 複数枚選択時は「1つの作品としてまとめる」「1枚ずつ別の作品として登録」を選択可能。
   * メタデータ入力シートでタイトル・作者（既存候補チップ付き）・区分・元作品・キャラクター・タグ・元リンク・メモを入力して登録。
2. **X（Twitter）リンクから追加**:
   * X の投稿リンク（`x.com` / `twitter.com`）または画像リンク（`pbs.twimg.com`）をペースト（クリップボード貼付ボタン付き）。
   * macOS 版と同じく `fxtwitter` / `vxtwitter` API および `pbs.twimg.com?...&name=orig` によるオリジナル画質取得を行い、`@username` を作者名として自動補完。
   * 「取得後、詳細編集画面を開かずそのままライブラリに追加」スイッチも搭載。
3. **Android 共有シート連携（Share Intent）**:
   * `ACTION_SEND`（テキスト URL または単一画像）および `ACTION_SEND_MULTIPLE`（複数画像）を受け付けるインテントフィルタを用意。
   * X アプリやブラウザから URL を共有すると自動で「X リンクから追加」フローを起動、ギャラリー等から画像を共有すると「作品追加シート」を直接開く。

### 2.4 Google Drive 同期画面
* TopAppBar の同期アイコンから即座に双方向同期を実行（未ログイン時は同期設定シートを開く）。
* 同期設定画面（純正の設定画面に馴染むリスト構成）:
  * **Google アカウント連携**: 「Google でサインイン」ボタン / ログイン済みアカウント表示 / サインアウト
  * **同期ステータス**: 最終同期日時、同期済み作品数、直近の結果サマリー、エラー表示
  * **今すぐ同期** ボタン
  * **自動同期スイッチ**: 起動時・変更後の自動バックグラウンド同期（`WorkManager` によるネットワーク接続時デバウンス実行）
  * **Google Drive で Folio フォルダを開く**: ブラウザまたは Google Drive アプリで `マイドライブ/Folio/` を開く

---

## 3. オンデバイス検索・解析機能（完全オフライン）

macOS 版と同じ検索体験を、外部サーバーへ画像を送信せず **完全オンデバイス** で実現します。

1. **文字検索**:
   * タイトル（重み 3.0）、作者（2.5）、元作品（2.5）、キャラクター（2.4）、タグ（2.2）、元リンク（1.2）、メモ（1.0）に対する AND 部分一致＋完全一致ボーナス。
2. **軽量オンデバイス AI 検索**:
   * **色調・明るさ・彩度プロファイル**:
     * 表紙画像を `24x24` 程度に縮小し、macOS 版 `VisualIndexer.extractColorProfile` と **同一の HSV 色相バケット・しきい値** で日本語色調タグ（`赤` / `橙` / `黄` / `緑` / `水色` / `青` / `紫` / `桃` / `モノクロ` / `暗い` / `夜` / `明るい` / `鮮やか` / `淡い` / `暖色` / `寒色`）を抽出。
   * **画像分類ラベル**:
     * ML Kit Image Labeling（オフラインモデル）または MediaPipe Image Classifier を用いて英語分類ラベルを抽出し、macOS 版 `SemanticSearchEngine.conceptBridge` と同等の日英コンセプト辞書で日本語クエリ（例: `夜空`、`猫`、`花`、`モノクロ`）と橋渡し検索。
3. **視覚的類似検索（「似たイラストを探す」）**:
   * MediaPipe Image Embedder（または TFLite 軽量画像埋め込みモデル）で表紙画像の特徴ベクトル（`FloatArray`）を抽出し、コサイン類似度で近い作品を上位表示。
   * ※ これらの解析データ・特徴ベクトルは Android 端末ローカル専用キャッシュ（`local-analysis-cache`）に保存し、Google Drive の `artwork.json` には含めません（Apple Vision データと干渉させないため）。

---

## 4. ローカルデータ構造と Google Drive 同期

### ローカル保存先（アプリ専用内部ストレージ `context.filesDir/Folio/`）
```text
files/Folio/
├── library.json                    # 互換フォーマット（または Room DB + 同期時の JSON 入出力）
├── local-analysis-cache.json       # Android 専用の画像特徴・ラベル・色プロファイルキャッシュ
├── sync-state.json                 # lastSyncedUpdatedAt / driveFolderId / pendingDeletions
└── Artworks/
    └── <artwork-UUID>/
        └── <page-UUID>.<ext>
```

### 共通仕様との整合性
* Google Drive 上のフォルダ構造（`マイドライブ/Folio/Artworks/<UUID>/artwork.json` ＋ 画像 ＋ `Tombstones/`）および JSON スキーマ（`PortableArtwork`、`ArtworkTombstone`、`appProperties`）は [Google Drive 同期仕様書](google-drive-sync-spec.md) をそのまま使用します。
* **Google OAuth 認証**:
  * macOS 版と **同一の Google Cloud プロジェクト** 配下に作成した **Android 用 OAuth Client ID**（パッケージ名＋SHA-1 署名フィンガープリント登録）を使用。
  * スコープは `https://www.googleapis.com/auth/drive.file` のみ。
  * Token 保存には Android Keystore ベースの暗号化ストレージ（EncryptedSharedPreferences または DataStore + Tink/Keystore）を使用。
* **画像フォーマット互換**:
  * PNG / JPEG / WebP / GIF に加え、macOS から同期された HEIC / HEIF 画像も Android 10+ の `ImageDecoder` / Coil でそのままデコード表示可能（TIFF 等は必要に応じてフォールバックデコード対応）。

---

## 5. 推奨技術スタック（Android 実装時）

| 領域 | 採用技術 |
| --- | --- |
| 言語・非同期 | Kotlin 2.x / Coroutines / Flow |
| UI | Jetpack Compose / Material 3 (`material3`) / Adaptive (`material3-adaptive`) |
| 画像表示・キャッシュ | Coil 3（ダウンサンプリング・メモリ/ディスクキャッシュ） |
| JSON シリアライズ | `kotlinx.serialization`（未知フィールド無視 `ignoreUnknownKeys = true`） |
| 認証 | AppAuth-Android または Google Identity / AuthorizationClient（`drive.file` スコープ） |
| HTTP / Drive / X取得 | OkHttp + Ktor Client（または Retrofit） |
| バックグラウンド処理 | WorkManager（自動同期・ローカル画像解析インデックス作成） |
| オンデバイス画像解析 | ML Kit Image Labeling / MediaPipe Tasks Vision（Image Embedder） |
