# Folio Google Drive 同期仕様書（macOS / Android / Windows 共通）

- **Spec Version**: `1`
- **Google Drive Scope**: `https://www.googleapis.com/auth/drive.file`

このドキュメントは、Folio のライブラリを Google Drive 上のユーザーから見えるフォルダ（`マイドライブ/Folio/`）を使って **macOS / Android / Windows** 間で双方向同期するための共通仕様です。

---

## 1. Google Cloud プロジェクトと OAuth 運用ルール

* macOS・Android・Windows の各クライアントは **同一の Google Cloud プロジェクト** 配下にそれぞれの OAuth 2.0 Client ID を作成します。
  * **macOS / Windows**: デスクトップアプリ（Desktop app）OAuth Client（PKCE + `http://127.0.0.1:<port>/callback` ループバックリダイレクト）
  * **Android**: Android 用 OAuth Client（Credential Manager / AppAuth / Google Identity Services）
* 同一 GCP プロジェクトに紐づくクライアント同士であれば、`drive.file` スコープのまま他プラットフォームの Folio が作成した `Folio/` フォルダと配下ファイルを相互に読み書きできます。

---

## 2. Google Drive フォルダ構造

```text
マイドライブ/
└── Folio/                              # appProperties: folioKind=root, folioSchema=1
    ├── sync-manifest.json              # appProperties: folioKind=manifest, folioSchema=1
    ├── Artworks/                       # appProperties: folioKind=artworksRoot
    │   └── <artwork-UUID>/             # フォルダ名は作品UUID（大文字標準形式推奨）
    │       ├── artwork.json            # PortableArtwork (UTF-8 JSON)
    │       ├── <page-UUID-1>.<ext>     # ページ画像ファイル
    │       └── <page-UUID-2>.<ext>
    └── Tombstones/                     # appProperties: folioKind=tombstonesRoot
        └── <artwork-UUID>.json         # ArtworkTombstone (UTF-8 JSON)
```

### 命名・パス規約
* UUID 文字列は大文字（例: `550E8400-E29B-41D4-A716-446655440000`）で統一し、比較時は大文字・小文字を区別しない（小文字正規化または `UUID` パースで比較）。
* `ArtworkPage.relativePath` は OS 非依存のため必ず `/` 区切りで `"Artworks/<artwork-UUID>/<page-UUID>.<ext>"` とします（Windows の `\` は使用しない）。
* 日時はすべて **ISO 8601 UTC**（例: `2026-11-28T04:40:00Z`、小数秒あり/なし両対応でデコード推奨）を使用します。

---

## 3. JSON スキーマ

### `sync-manifest.json`
```json
{
  "schemaVersion": 1,
  "createdAt": "2026-11-28T04:40:00Z",
  "updatedAt": "2026-11-28T04:40:00Z",
  "lastDevicePlatform": "macos"
}
```

### `Artworks/<artwork-UUID>/artwork.json`（`PortableArtwork`）
Apple Vision の `featurePrintData` など **プラットフォーム固有キャッシュは含めません**。

```json
{
  "schemaVersion": 1,
  "id": "550E8400-E29B-41D4-A716-446655440000",
  "title": "作品タイトル",
  "artist": "@example_artist",
  "workKind": "original",
  "sourceSeries": "",
  "characters": ["キャラA"],
  "tags": ["青", "風景"],
  "sourceLinks": [
    {
      "id": "11111111-1111-1111-1111-111111111111",
      "urlString": "https://x.com/example_artist/status/123",
      "label": "X"
    }
  ],
  "pages": [
    {
      "id": "22222222-2222-2222-2222-222222222222",
      "relativePath": "Artworks/550E8400-E29B-41D4-A716-446655440000/22222222-2222-2222-2222-222222222222.png",
      "originalFileName": "image1.png",
      "pixelWidth": 1920,
      "pixelHeight": 1080,
      "fileSizeBytes": 2450120
    }
  ],
  "note": "",
  "isFavorite": false,
  "createdAt": "2026-11-28T04:40:00Z",
  "updatedAt": "2026-11-28T04:40:00Z"
}
```

* `workKind`: `"original"` または `"derivative"`
* 未知のフィールドはデコード時に無視し、将来の拡張に耐えられるようにします。

### `Tombstones/<artwork-UUID>.json`（`ArtworkTombstone`）
```json
{
  "schemaVersion": 1,
  "artworkId": "550E8400-E29B-41D4-A716-446655440000",
  "deletedAt": "2026-11-28T05:00:00Z",
  "deletedByDeviceId": "mac-uuid"
}
```

---

## 4. `appProperties` による高速差分スキャン

Drive API v3 の `files.list` 1 回のリスト取得だけで全作品の状態を把握できるよう、各ファイル・フォルダに `appProperties` を設定します。

| 種別 | `folioKind` | 追加 `appProperties` |
| --- | --- | --- |
| `Folio/` | `root` | `folioSchema: "1"` |
| `sync-manifest.json` | `manifest` | `folioSchema: "1"` |
| `Artworks/` | `artworksRoot` | `folioSchema: "1"` |
| `Artworks/<artworkId>/` | `artworkFolder` | `artworkId: "<UUID>"` |
| `artwork.json` | `artworkMeta` | `artworkId: "<UUID>"`, `updatedAt: "<ISO8601>"`, `folioSchema: "1"` |
| `<pageId>.<ext>` | `artworkPage` | `artworkId: "<UUID>"`, `pageId: "<UUID>"` |
| `Tombstones/` | `tombstonesRoot` | `folioSchema: "1"` |
| `<artworkId>.json` | `tombstone` | `artworkId: "<UUID>"`, `deletedAt: "<ISO8601>"` |

---

## 5. 3-way 同期・競合解決アルゴリズム

各クライアントはローカルに `sync-state.json` を保持し、以下を記録します。
* `lastSyncedUpdatedAt[artworkId]`: 前回同期時点の `updatedAt`
* `pendingDeletions[artworkId]`: ローカルで削除済みだがまだ Drive へ未反映の `deletedAt`

同期時の判定ルール（作品 UUID 単位）:
1. **Tombstone の評価**:
   * リモート Tombstone が存在し、`deletedAt >= local.updatedAt`（かつ `local` が存在）→ ローカルを削除。
   * ローカル Tombstone（未送信削除）が存在し、リモートが存在しない or `deletedAt >= remote.updatedAt` → リモート `Artworks/<artworkId>` フォルダを **Drive のゴミ箱（`trashed = true`）へ移動** し、Tombstone JSON をアップロード。
   * 削除時刻より後に別端末で編集されていた場合（`updatedAt > deletedAt`）は編集側を優先して復元。
2. **更新・新規作成の評価**:
   * ローカルのみ存在（初回同期または新規追加）→ 画像アップロード後に `artwork.json` をアップロード。
   * リモートのみ存在（かつローカル削除履歴なし）→ `artwork.json` とページ画像をダウンロード。
   * 両方に存在 → `lastSyncedUpdatedAt` と比較：
     * ローカルのみ変更 → アップロード（追加ページアップロード、不要ページはゴミ箱移動、`artwork.json` 更新）。
     * リモートのみ変更 → ダウンロード（不足ページ取得、ローカルから消えたページ削除）。
     * 両方変更（競合）→ **Last-Write-Wins**: `updatedAt` が新しい方を採用（同値はリモート優先）。
3. **画像アップロード順序**:
   * 必ず **ページ画像ファイルをすべてアップロードした後に `artwork.json` を作成/更新** します。これにより、別端末が途中状態で同期しても参照先画像が欠損しません。
