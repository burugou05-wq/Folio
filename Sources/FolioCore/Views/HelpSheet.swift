import AppKit
import SwiftUI

public enum HelpCategory: String, CaseIterable, Identifiable, Sendable {
    case importing
    case viewer
    case search
    case sync
    case shortcuts
    case faq

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .importing: return "取り込み・X / pixiv"
        case .viewer: return "ビューア操作"
        case .search: return "検索・AI検索"
        case .sync: return "Google Drive 同期"
        case .shortcuts: return "ショートカット"
        case .faq: return "Q&A・アプリ情報"
        }
    }

    public var systemImage: String {
        switch self {
        case .importing: return "square.and.arrow.down"
        case .viewer: return "photo.artframe"
        case .search: return "magnifyingglass"
        case .sync: return "externaldrive.badge.icloud"
        case .shortcuts: return "keyboard"
        case .faq: return "questionmark.circle"
        }
    }
}

public struct HelpSheet: View {
    @Bindable var store: LibraryStore
    @Bindable var updater: AppUpdater
    @Environment(\.dismiss) private var dismiss

    @State private var selectedCategory: HelpCategory = .importing

    public init(store: LibraryStore, updater: AppUpdater) {
        self.store = store
        self.updater = updater
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            HStack(spacing: 0) {
                categorySidebar
                    .frame(width: 196)
                    .background(Color.secondary.opacity(0.05))

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        categoryContent
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Divider()
            footer
        }
        .frame(width: 720, height: 540)
    }

    private var header: some View {
        HStack {
            Label("Folio ヘルプ・ガイド", systemImage: "questionmark.circle")
                .font(.headline)
            Spacer()
            Text("v\(updater.currentVersion)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    private var categorySidebar: some View {
        List(HelpCategory.allCases, selection: $selectedCategory) { category in
            Label(category.title, systemImage: category.systemImage)
                .font(.callout)
                .tag(category)
                .padding(.vertical, 3)
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private var categoryContent: some View {
        switch selectedCategory {
        case .importing:
            sectionTitle("作品の追加・インポート")
            helpCard(
                icon: "photo.on.rectangle.angled",
                title: "ファイル・フォルダからの取り込み",
                description: "ツールバーの「+」ボタン（⌘N）または一覧画面へのドラッグ＆ドロップで画像やフォルダを追加できます。複数枚を「1つの作品としてまとめる」か「1枚ずつ個別登録」するかを選べます。作品を開いた状態で画像をドロップすると、その作品にページを追加できます。"
            )
            helpCard(
                icon: "link.badge.plus",
                title: "X（Twitter）・pixiv リンクからの画像取得（⌘L）",
                description: "X の投稿 URL（x.com / twitter.com）、画像直リンク（pbs.twimg.com）、pixiv の作品 URL（pixiv.net/artworks/...）、i.pximg.net の URL を貼るだけで、オリジナル画質で取得できます。複数枚投稿や漫画作品も自動で 1 作品にまとまり、タイトル・作者・キャプション・出典リンクが自動入力されます。"
            )
            helpCard(
                icon: "person.crop.circle.badge.checkmark",
                title: "pixiv ログインと年齢制限（R-18）作品",
                description: "X / pixiv リンク追加画面の「pixiv にログイン」から自分のアカウントでサインインすると、アカウント設定で許可されている R-18・ログイン限定作品も取得できます。セッションは Mac 内の pixiv-session.json（0600）にのみ保存され、Google Drive には同期されません。"
            )

        case .viewer:
            sectionTitle("作品ビューアと情報編集")
            helpCard(
                icon: "viewfinder",
                title: "1ページ表示と連続縦スクロール表示",
                description: "画面下部のフローティング HUD から「1ページ表示」と「連続縦スクロール表示」をいつでも切り替えられます（選択した表示形式は自動保存されます）。"
            )
            helpCard(
                icon: "hand.draw",
                title: "ページ送り・ズーム・移動操作",
                description: "・1ページ表示のページ送り: トラックパッド 2 本指横スワイプ、左右矢印キー（← / →）、画面左右端ボタン、下部ページドット\n・ズーム切替: 画像をダブルクリック（100% ↔ 200%）、ピンチ操作、⌘+マウスホイール、⌘+ / ⌘- / ⌘0\n・拡大中の移動: ドラッグ操作またはスクロールで自由に位置を動かせます"
            )
            helpCard(
                icon: "sidebar.right",
                title: "2ペイン編集・ページ並べ替え・全画面",
                description: "右側の情報ペインでタイトル・作者・区分（オリジナル / 二次創作）・元作品・キャラクター・タグ・出典リンク・メモを編集できます。作者・元作品・キャラ・タグは入力中に全ライブラリから動的絞り込みでき、クリックでその条件に絞り込めます。右下の全画面ボタン（Esc で解除）で作品だけの没入表示も可能です。"
            )

        case .search:
            sectionTitle("統合検索（文字 + オンデバイス AI）と種別フィルタ")
            helpCard(
                icon: "magnifyingglass",
                title: "文字検索と AI 検索の統合",
                description: "検索バーに入力するだけで、タイトル・作者・元作品・キャラクター・タグ・メモの文字列一致（スペース区切り AND）と、Apple Vision / NaturalLanguage による意味・色合い・雰囲気検索を自動で組み合わせて表示します。"
            )
            helpCard(
                icon: "sparkles",
                title: "オフライン AI 検索のコツ",
                description: "Mac 内の Apple Vision / NaturalLanguage と色調プロファイルを組み合わせ、完全オフラインで検索します。\n・色や雰囲気の例: 「夜空」「青い」「パステル」「淡い」「透明感」「暗い」「モノクロ」「夕焼け」\n・被写体の例: 「猫」「花」「海」「森」「女の子」「ファンタジー」"
            )
            helpCard(
                icon: "photo.on.rectangle.angled",
                title: "イラスト / 漫画の切り替え",
                description: "ツールバー中央の「すべて / イラスト / 漫画」で表示対象を切り替えられます。複数枚の画像や pixiv 漫画を取り込むと自動で「漫画」にプリセットされ、追加時や詳細インスペクタからいつでも変更できます。"
            )
            helpCard(
                icon: "square.on.square",
                title: "似たイラストを探す＆インデックス再構築",
                description: "作品カードの右クリックメニューや詳細ペインの「似たイラストを探す」で、視覚特徴と色調が近い作品をランキング表示します。AI 検索用のローカルインデックスは WAL モードの SQLite（vision-cache.sqlite）に保存され、表示設定メニューの「AI検索インデックスを再構築」からいつでも再解析できます。"
            )

        case .sync:
            sectionTitle("Google Drive 双方向同期")
            helpCard(
                icon: "externaldrive.badge.icloud",
                title: "Mac・Android・Windows 間の双方向同期",
                description: "マイドライブの「Folio」フォルダを使い、作品画像・メタデータ・削除履歴（Tombstone）を端末間で双方向同期します（同期ボタンまたは ⌘⇧S）。「イラスト / 漫画」の種別も互換タグ（イラスト / 漫画）として同期されるため、Android・Windows 版でもそのまま保持されます。ローカルの AI 解析キャッシュや pixiv ログイン情報は同期対象外です。"
            )
            helpCard(
                icon: "person.badge.key",
                title: "サインアウトとアカウント切り替え",
                description: "同期設定画面の「サインアウト」を実行すると、OAuth トークンを失効（revoke）して同期状態もリセットされるため、別アカウントへ安全に切り替えられます。"
            )

            HStack {
                Button("Google Drive 同期設定を開く...") {
                    dismiss()
                    store.presentSyncSettings()
                }
                .buttonStyle(.glass)
            }

        case .shortcuts:
            sectionTitle("キーボードショートカット一覧")
            VStack(spacing: 8) {
                shortcutRow("作品を追加（ファイル / フォルダ）", keys: "⌘ N")
                shortcutRow("X / pixiv リンクから追加", keys: "⌘ L")
                shortcutRow("検索バーへフォーカス", keys: "⌘ F")
                shortcutRow("前の画面に戻る / 次に進む", keys: "⌘ [  /  ⌘ ]")
                shortcutRow("Google Drive と同期", keys: "⌘ ⇧ S")
                shortcutRow("ビューア: 拡大 / 縮小 / 100%", keys: "⌘ =  /  ⌘ -  /  ⌘ 0")
                shortcutRow("ビューア: 前後ページ（1ページ表示）", keys: "←  /  →")
                shortcutRow("ビューア: 全画面表示を終了", keys: "Esc")
                shortcutRow("ヘルプを開く", keys: "⌘ ?")
            }

        case .faq:
            sectionTitle("よくある質問・クロスプラットフォーム")
            helpCard(
                icon: "exclamationmark.shield",
                title: "pixiv にログインしても R-18 作品が取得できない",
                description: "pixiv アカウント側の年齢制限コンテンツ表示設定が OFF になっている可能性があります。pixiv Web サイトの「設定 ＞ 閲覧と表示」で R-18 / R-18G の表示を許可した上で再度お試しください。"
            )
            helpCard(
                icon: "lock.open.display",
                title: "初回起動時に「開発元を確認できない」と表示された",
                description: "個人開発の未署名ビルドのため初回のみ macOS の確認ダイアログが出ることがあります。Folio.app を右クリック（または Control+クリック）して「開く」を選択してください。"
            )
            helpCard(
                icon: "arrow.down.circle",
                title: "自動アップデートと SHA-256 検証",
                description: "GitHub Releases から最新バージョンを自動確認し、ダウンロードした DMG の SHA-256 ハッシュを検証してから更新・再起動を行います。"
            )

            HStack(spacing: 8) {
                Button("アップデートを確認...") {
                    dismiss()
                    Task {
                        await updater.checkForUpdates(userInitiated: true)
                    }
                }
                .buttonStyle(.glass)

                Spacer()

                linkButton("macOS 版", urlString: "https://github.com/burugou05-wq/Folio")
                linkButton("Android 版", urlString: "https://github.com/burugou05-wq/Folio-Android")
                linkButton("Windows 版", urlString: "https://github.com/burugou05-wq/Folio-Windows")
            }
            .padding(.top, 4)
        }
    }

    private var footer: some View {
        HStack {
            Text("Folio — macOS / Android / Windows イラスト管理")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("閉じる") {
                dismiss()
            }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .padding(.bottom, 2)
    }

    private func helpCard(icon: String, title: String, description: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func shortcutRow(_ label: String, keys: String) -> some View {
        HStack {
            Text(label)
                .font(.callout)
            Spacer()
            Text(keys)
                .font(.caption.monospaced().weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func linkButton(_ title: String, urlString: String) -> some View {
        Button {
            if let url = URL(string: urlString) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            Label(title, systemImage: "arrow.up.right.square")
        }
        .buttonStyle(.glass)
        .controlSize(.small)
    }
}
