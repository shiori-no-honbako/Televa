import UIKit

/// 再生画面のパネルの Twitter タブの中身 (録画・生放送で共用)。
///
/// 本家の Twitter パネルと同じく、ツイート検索とタイムラインの
/// 切り替え、投稿の欄 (ハッシュタグ＋本文＋キャプチャの添付)、
/// 連携アカウントの選択でできている。通信はすべてサーバー側の
/// 連携の受け口 (/api/twitter/... と /api/bluesky/...) 経由で、
/// アカウントの連携状態はサーバー側が保つ (アプリは連携の操作を
/// 持たない)。
///
/// アカウントの選択肢は本家と同じ単位: Twitter と Bluesky を
/// 紐付けた組は同時投稿のできる1つの選択肢になり、単独の
/// Twitter / Bluesky と並ぶ。紐付けの組では送信先 (両方 /
/// Twitter のみ / Bluesky のみ) を切り替えられる。検索と
/// タイムラインは、選んだアカウントに含まれるサービスの結果を
/// 混ぜて1本の流れにする。
///
/// 並びと出し分けは本家に合わせている: 中身 (小タブの内容) →
/// 小タブの行 → 投稿フォームの順に置き、未連携でもフォームや
/// 小タブは全部見せて、アカウントの行に「連携されていません」
/// と出す (本家も、連携していないときはアカウントのボタンが
/// その表示になるだけで、パネル自体は隠さない)。パネル全体の
/// 案内を出すのは、サーバーが連携の仕組み自体を持っていない
/// ときだけ。
///
/// 本家との主な違い:
/// - 投稿は、ツイートボタンを押したあと確認のダイアログを挟んで
///   から送る (本家は即送信)。内容を見直せるようにするための違い。
///   同時投稿の結果の知らせの文は本家と同じ形にまとめる。
/// - ツイート本文のリンク化はせず、そのままの文字で出す。
/// - 検索の設定 (リツイートを表示する) とタイムラインの
///   絞り込み欄は持っていない (本家は検索・タイムラインの頭に
///   ある)。今回は並びと出し分けの合わせに留め、機能は足して
///   いない。
final class TwitterPanelView: UIView {

    /// ホスト (プレイヤー) から渡される文脈。
    struct Context {
        /// 生放送の局名。局のハッシュタグ (本家の局タグ表) の
        /// 初期値を決めるのに使う。録画では nil。
        var channelName: String? = nil
    }

    var context: Context = Context() {
        didSet { applyChannelHashtagIfNeeded() }
    }

    /// お知らせの出し先 (ホスト側のメッセージ表示へつなぐ)。
    var onNotice: ((String) -> Void)?

    // MARK: 状態

    /// パネルで選べるアカウント (本家の ISelectableAccount と
    /// 同じ単位)。紐付け済みの組は1つの選択肢になり、選ぶと
    /// 送信先の切り替えで同時投稿もできる。
    private enum PanelAccount {
        case twitter(TwitterAccountInfo)
        case bluesky(BlueskyAccountInfo)
        case linked(linkID: Int, twitter: TwitterAccountInfo, bluesky: BlueskyAccountInfo)

        /// 端末の控えに使う識別子 (本家の保存形と同じく種別と ID)。
        var key: String {
            switch self {
            case .twitter(let account): return "Twitter-\(account.id)"
            case .bluesky(let account): return "Bluesky-\(account.id)"
            case .linked(let linkID, _, _): return "Linked-\(linkID)"
            }
        }

        /// アカウントの行の表示。本家の selectedAccountDisplayId
        /// と同じく、@付きの ID だけを出す。紐付けのときは代表
        /// として Twitter 側を出す。
        var displayID: String {
            switch self {
            case .twitter(let account): return "@\(account.screen_name)"
            case .bluesky(let account): return "@\(account.handle)"
            case .linked(_, let twitter, _): return "@\(twitter.screen_name)"
            }
        }

        /// アカウントの行に出すアイコンの URL。紐付けのときは
        /// 本家と同じく Twitter 側のアイコンを出す。
        var iconURL: String {
            switch self {
            case .twitter(let account): return account.icon_url
            case .bluesky(let account): return account.icon_url
            case .linked(_, let twitter, _): return twitter.icon_url
            }
        }

        /// 選択肢の一覧での表示。紐付けのときは両方のアカウントが
        /// 分かるように並べる。
        var menuTitle: String {
            switch self {
            case .twitter(let account):
                return "\(account.name) @\(account.screen_name) (Twitter)"
            case .bluesky(let account):
                return "\(account.name) @\(account.handle) (Bluesky)"
            case .linked(_, let twitter, let bluesky):
                return "\(twitter.name) @\(twitter.screen_name) + \(bluesky.name) @\(bluesky.handle)"
            }
        }

        /// この選択肢で Twitter 側を扱うときのスクリーンネーム。
        /// Bluesky 単独では nil。
        var twitterScreenName: String? {
            switch self {
            case .twitter(let account): return account.screen_name
            case .bluesky: return nil
            case .linked(_, let twitter, _): return twitter.screen_name
            }
        }

        /// この選択肢で Bluesky 側を扱うときの handle。
        /// Twitter 単独では nil。
        var blueskyHandle: String? {
            switch self {
            case .twitter: return nil
            case .bluesky(let account): return account.handle
            case .linked(_, _, let bluesky): return bluesky.handle
            }
        }
    }

    /// 紐付けアカウントの送信先 (本家の送り分けと同じ)。
    /// rawValue は端末の控えの値。
    private enum PostTarget: String {
        case both
        case twitter
        case bluesky
    }

    /// アカウント読み込みの状態。案内の文を出し分けるために持つ。
    private enum AccountsState {
        case idle
        case loading
        case ready
        /// ログインしていない (連携以前の問題)。
        case notLoggedIn
        /// 連携済みアカウントが無い。
        case noAccount
        /// サーバーの応答に連携の項目自体が無い (古いサーバー等)。
        case unsupported
        case failed
    }
    private var accountsState: AccountsState = .idle
    private var selectableAccounts: [PanelAccount] = []
    private var selectedAccount: PanelAccount?

    /// 中の切り替え (本家の内部タブと同じ3つ)。
    private enum Mode {
        case search
        case timeline
        case captures
    }
    private var mode: Mode = .search

    private var searchTweets: [Tweet] = []
    private var timelineTweets: [Tweet] = []
    // 目印はサービスごとに持つ。Twitter は更新用 (newer) と続き用
    // (older) があり、Bluesky は続き用だけ (更新は目印なしで
    // 先頭から取り直す)。
    private var searchTwitterNewerCursor: String?
    private var searchTwitterOlderCursor: String?
    private var searchBlueskyOlderCursor: String?
    private var timelineTwitterNewerCursor: String?
    private var timelineTwitterOlderCursor: String?
    private var timelineBlueskyOlderCursor: String?
    private var timelineLoaded = false
    private var isFetchingTweets = false

    /// 添付に選んだキャプチャ (本家と同じく最大4枚)。
    private var selectedCaptures: [CaptureRecord] = []
    /// キャプチャの選択肢 (端末内の控え、新しい順)。
    private var captureChoices: [CaptureRecord] = []

    private var isActive = false
    private var keepAliveTimer: Timer?
    private var didApplyChannelHashtag = false

    /// ハッシュタグの保存リストの行 (本家の IHashtag と同じ形:
    /// 仮の番号・文・編集中かどうか)。設定側の控えは文字列だけの
    /// 配列なので、開くときに組み立て直し、変更の都度、文だけを
    /// 取り出して書き戻す (本家の watch と同じ)。
    private struct HashtagListItem {
        var id: Int
        var text: String
        var editing: Bool = false
    }
    private var hashtagListItems: [HashtagListItem] = []
    private var hashtagListItemSequence = 0
    private var isHashtagListShown = false
    /// ハッシュタグ行の並べ替え中だけ使う控え (写し絵と、掴んでいる
    /// 行の位置、触れた場所と行の上端のずれ)。
    private var hashtagReorderSnapshot: UIView?
    private var hashtagReorderIndexPath: IndexPath?
    private var hashtagReorderCell: UITableViewCell?
    private var hashtagReorderTouchOffsetY: CGFloat = 0

    // MARK: 部品

    private let guidanceLabel = UILabel()
    private var guidanceCenterOnContent: NSLayoutConstraint?
    private var guidanceCenterOnPanel: NSLayoutConstraint?
    private let contentStack = UIStackView()
    private let contentAreaStack = UIStackView()
    private let searchModeButton = UIButton(type: .custom)
    private let timelineModeButton = UIButton(type: .custom)
    private let capturesModeButton = UIButton(type: .custom)
    private let headerContainer = UIView()
    private let headerRow = UIStackView()
    private let searchWrapper = UIView()
    private let searchField = UITextField()
    private let refreshButton = UIButton(type: .custom)
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let tableAnnounceView = UIView()
    private let tableAnnounceHeading = UILabel()
    private let tableAnnounceText = UILabel()
    private let captureGrid: UICollectionView
    private let captureEmptyView = UIView()
    private let captureEmptyHeading = UILabel()
    private let captureEmptyText = UILabel()
    private let loadMoreButton = UIButton(type: .system)
    private let formCard = UIView()
    private let formStack = UIStackView()
    private let hashtagField = UITextField()
    private let hashtagListButton = UIButton(type: .system)
    private let hashtagListContainer = UIView()
    private let hashtagListTableView = UITableView(frame: .zero, style: .plain)
    private var hashtagListTableHeight: NSLayoutConstraint?
    private let meterCountIcon = UIImageView()
    private let letterCountLabel = UILabel()
    private let meterAttachItem = UIView()
    private let meterAttachIcon = UIImageView()
    private let attachCountLabel = UILabel()
    private let tweetTextView = UITextView()
    private let tweetPlaceholderLabel = UILabel()
    private let accountButton = UIButton(type: .custom)
    private let accountIconView = UIImageView()
    private let accountNameLabel = UILabel()
    private let accountMenuIconView = UIImageView()
    private let postTargetButton = UIButton(type: .custom)
    private let postTargetTwitterIcon = UIImageView()
    private let postTargetBlueskyIcon = UIImageView()
    private var postTargetTwitterSize: NSLayoutConstraint?
    private var postTargetBlueskySize: NSLayoutConstraint?
    private let postButton = PostButton()
    private var isPosting = false

    /// 画像の控え (利用者のアイコンとツイートの画像で共用)。
    private static let imageCache = NSCache<NSString, UIImage>()

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 6
        captureGrid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        buildLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        keepAliveTimer?.invalidate()
    }

    // MARK: 組み立て

    /// 小タブのボタン1つを、本家の形 (絵＋文字、地色つきの
    /// 丸いボタン) に組み立てる。絵と文字は中身として載せ、
    /// 触れるのはボタン側だけにする。
    private func configureModeButton(
        _ button: UIButton, title: String, iconName: String,
        fallbackSystemName: String, action: Selector
    ) {
        button.backgroundColor = AppPalette.pressed
        button.layer.cornerRadius = 13
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
        let iconView = UIImageView()
        iconView.image = UIImage.bundledTemplateIcon(
            named: iconName, pointSize: 18, fallbackSystemName: fallbackSystemName)
        iconView.tintColor = AppPalette.text
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .scaledSystemFont(ofSize: 11)
        titleLabel.textColor = AppPalette.text
        titleLabel.isUserInteractionEnabled = false
        let inner = UIStackView(arrangedSubviews: [iconView, titleLabel])
        inner.axis = .horizontal
        inner.alignment = .center
        inner.spacing = 4
        inner.isUserInteractionEnabled = false
        inner.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            inner.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
        ])
        button.accessibilityLabel = title
    }

    private func buildLayout() {
        backgroundColor = AppPalette.background

        // 案内の文字 (読み込み中・取得の失敗・未対応)。中身の上に
        // 重ねて中央に出す。未対応のときだけ中身を全部隠して、
        // パネル全体の中央に出す。
        guidanceLabel.font = .scaledSystemFont(ofSize: 13)
        guidanceLabel.textColor = AppPalette.metaText
        guidanceLabel.textAlignment = .center
        guidanceLabel.numberOfLines = 0
        guidanceLabel.isHidden = true
        guidanceLabel.translatesAutoresizingMaskIntoConstraints = false

        // 全体の並びは本家と同じ: 中身 → 小タブの行 → 投稿フォーム。
        contentStack.axis = .vertical
        contentStack.spacing = 0
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)
        // 案内は中身の上に重ねて出すので、中身より後に載せる。
        addSubview(guidanceLabel)

        // 中身の領域 (頭の行・一覧・キャプチャ・続きの読み込み)。
        contentAreaStack.axis = .vertical
        contentAreaStack.spacing = 0
        contentStack.addArrangedSubview(contentAreaStack)

        // 頭の行 (本家の検索・タイムラインの頭と同じ: 上下の
        // 罫線の間に、検索の欄と更新ボタン)。タイムラインでは
        // 検索の欄を隠し、更新ボタンだけ残す。キャプチャでは
        // 行ごと隠す (本家のキャプチャには頭の行が無い)。
        headerContainer.heightAnchor.constraint(equalToConstant: 45).isActive = true
        let headerTopLine = UIView()
        headerTopLine.backgroundColor = AppPalette.text.withAlphaComponent(0.12)
        headerTopLine.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(headerTopLine)
        let headerBottomLine = UIView()
        headerBottomLine.backgroundColor = AppPalette.text.withAlphaComponent(0.12)
        headerBottomLine.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(headerBottomLine)
        searchWrapper.backgroundColor = AppPalette.pressed
        searchWrapper.layer.cornerRadius = 8
        searchWrapper.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let searchIconView = UIImageView()
        searchIconView.image = UIImage.bundledTemplateIcon(
            named: "ic_fluent_search_16_filled", pointSize: 18,
            fallbackSystemName: "magnifyingglass")
        searchIconView.tintColor = AppPalette.metaText
        searchIconView.contentMode = .scaleAspectFit
        searchField.attributedPlaceholder = NSAttributedString(
            string: "検索キーワードを入力",
            attributes: [.foregroundColor: AppPalette.secondaryText])
        searchField.font = .scaledSystemFont(ofSize: 13)
        searchField.textColor = AppPalette.text
        searchField.returnKeyType = .search
        searchField.delegate = self
        let searchInner = UIStackView(arrangedSubviews: [searchIconView, searchField])
        searchInner.axis = .horizontal
        searchInner.alignment = .center
        searchInner.spacing = 6
        searchInner.isLayoutMarginsRelativeArrangement = true
        searchInner.layoutMargins = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        searchInner.translatesAutoresizingMaskIntoConstraints = false
        searchWrapper.addSubview(searchInner)
        refreshButton.setImage(
            UIImage.bundledTemplateIcon(
                named: "ic_round_refresh", pointSize: 20,
                fallbackSystemName: "arrow.clockwise"),
            for: .normal)
        refreshButton.tintColor = AppPalette.twitterLighten1
        refreshButton.accessibilityLabel = "更新"
        refreshButton.widthAnchor.constraint(equalToConstant: 32).isActive = true
        refreshButton.heightAnchor.constraint(equalToConstant: 32).isActive = true
        refreshButton.addTarget(self, action: #selector(refreshTapped), for: .touchUpInside)
        headerRow.addArrangedSubview(searchWrapper)
        headerRow.addArrangedSubview(refreshButton)
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 6
        headerRow.isLayoutMarginsRelativeArrangement = true
        headerRow.layoutMargins = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(headerRow)
        NSLayoutConstraint.activate([
            headerTopLine.topAnchor.constraint(equalTo: headerContainer.topAnchor),
            headerTopLine.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
            headerTopLine.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
            headerTopLine.heightAnchor.constraint(equalToConstant: 1),
            headerBottomLine.bottomAnchor.constraint(
                equalTo: headerContainer.bottomAnchor),
            headerBottomLine.leadingAnchor.constraint(
                equalTo: headerContainer.leadingAnchor),
            headerBottomLine.trailingAnchor.constraint(
                equalTo: headerContainer.trailingAnchor),
            headerBottomLine.heightAnchor.constraint(equalToConstant: 1),
            headerRow.topAnchor.constraint(equalTo: headerContainer.topAnchor),
            headerRow.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
            headerRow.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
            headerRow.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            searchInner.topAnchor.constraint(equalTo: searchWrapper.topAnchor),
            searchInner.leadingAnchor.constraint(equalTo: searchWrapper.leadingAnchor),
            searchInner.trailingAnchor.constraint(equalTo: searchWrapper.trailingAnchor),
            searchInner.bottomAnchor.constraint(equalTo: searchWrapper.bottomAnchor),
            searchIconView.widthAnchor.constraint(equalToConstant: 18),
            searchIconView.heightAnchor.constraint(equalToConstant: 18),
        ])
        contentAreaStack.addArrangedSubview(headerContainer)

        // ツイートの一覧。
        tableView.backgroundColor = AppPalette.background
        tableView.separatorColor = AppPalette.pressed
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 96
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(TweetCell.self, forCellReuseIdentifier: TweetCell.reuseIdentifier)
        contentAreaStack.addArrangedSubview(tableView)
        // 一覧が空のときの知らせ (本家の announce と同じ形:
        // 見出し＋説明を中央に置く)。
        tableAnnounceHeading.font = .scaledSystemFont(ofSize: 17, weight: .bold)
        tableAnnounceHeading.textColor = AppPalette.text
        tableAnnounceHeading.textAlignment = .center
        tableAnnounceText.font = .scaledSystemFont(ofSize: 12)
        tableAnnounceText.textColor = AppPalette.metaText
        tableAnnounceText.textAlignment = .center
        tableAnnounceText.numberOfLines = 0
        let tableAnnounceStack = UIStackView(arrangedSubviews: [
            tableAnnounceHeading, tableAnnounceText])
        tableAnnounceStack.axis = .vertical
        tableAnnounceStack.alignment = .center
        tableAnnounceStack.spacing = 8
        tableAnnounceStack.translatesAutoresizingMaskIntoConstraints = false
        tableAnnounceView.addSubview(tableAnnounceStack)
        NSLayoutConstraint.activate([
            tableAnnounceStack.centerYAnchor.constraint(
                equalTo: tableAnnounceView.centerYAnchor),
            tableAnnounceStack.leadingAnchor.constraint(
                equalTo: tableAnnounceView.leadingAnchor, constant: 32),
            tableAnnounceStack.trailingAnchor.constraint(
                equalTo: tableAnnounceView.trailingAnchor, constant: -32),
        ])

        // キャプチャの選択肢 (添付用)。
        captureGrid.backgroundColor = AppPalette.background
        captureGrid.dataSource = self
        captureGrid.delegate = self
        captureGrid.register(
            CapturePickCell.self, forCellWithReuseIdentifier: CapturePickCell.reuseIdentifier)
        captureGrid.contentInset = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        captureGrid.isHidden = true
        contentAreaStack.addArrangedSubview(captureGrid)
        // キャプチャが無いときの知らせ (本家の Captures の
        // announce と文面まで同じ)。
        captureEmptyHeading.text = "まだキャプチャがありません。"
        captureEmptyHeading.font = .scaledSystemFont(ofSize: 17, weight: .bold)
        captureEmptyHeading.textColor = AppPalette.text
        captureEmptyHeading.textAlignment = .center
        captureEmptyText.text = "プレイヤーのキャプチャボタンやショートカットキーで"
            + "キャプチャを撮ると、ここに表示されます。\n\n"
            + "表示されたキャプチャを選択してからツイートすると、"
            + "キャプチャを付けてツイートできます。"
        captureEmptyText.font = .scaledSystemFont(ofSize: 12)
        captureEmptyText.textColor = AppPalette.metaText
        captureEmptyText.textAlignment = .center
        captureEmptyText.numberOfLines = 0
        let captureEmptyStack = UIStackView(arrangedSubviews: [
            captureEmptyHeading, captureEmptyText])
        captureEmptyStack.axis = .vertical
        captureEmptyStack.alignment = .center
        captureEmptyStack.spacing = 8
        captureEmptyStack.translatesAutoresizingMaskIntoConstraints = false
        captureEmptyView.addSubview(captureEmptyStack)
        NSLayoutConstraint.activate([
            captureEmptyStack.centerYAnchor.constraint(
                equalTo: captureEmptyView.centerYAnchor),
            captureEmptyStack.leadingAnchor.constraint(
                equalTo: captureEmptyView.leadingAnchor, constant: 32),
            captureEmptyStack.trailingAnchor.constraint(
                equalTo: captureEmptyView.trailingAnchor, constant: -32),
        ])
        captureEmptyView.isHidden = true
        contentAreaStack.addArrangedSubview(captureEmptyView)

        // 続きの読み込み (本家と同じく、更新の絵＋文)。
        loadMoreButton.setImage(
            UIImage.bundledTemplateIcon(
                named: "ic_round_refresh", pointSize: 18,
                fallbackSystemName: "arrow.clockwise"),
            for: .normal)
        loadMoreButton.setTitle(" ツイートをさらに表示", for: .normal)
        loadMoreButton.titleLabel?.font = .scaledSystemFont(ofSize: 13)
        loadMoreButton.setTitleColor(AppPalette.text, for: .normal)
        loadMoreButton.tintColor = AppPalette.text
        loadMoreButton.heightAnchor.constraint(equalToConstant: 36).isActive = true
        loadMoreButton.addTarget(self, action: #selector(loadMoreTapped), for: .touchUpInside)
        loadMoreButton.isHidden = true
        contentAreaStack.addArrangedSubview(loadMoreButton)

        // 小タブの行 (本家と同じく、中身の下に置く。3つのボタンが
        // 横幅いっぱいに均等に並び、選ばれているものは Twitter の
        // 青い地になる)。
        let modeRow = UIStackView(arrangedSubviews: [
            searchModeButton, timelineModeButton, capturesModeButton])
        modeRow.axis = .horizontal
        modeRow.distribution = .fillEqually
        modeRow.spacing = 7
        modeRow.isLayoutMarginsRelativeArrangement = true
        modeRow.layoutMargins = UIEdgeInsets(top: 8, left: 12, bottom: 6, right: 12)
        configureModeButton(
            searchModeButton, title: "ツイート検索",
            iconName: "ic_fluent_search_16_filled",
            fallbackSystemName: "magnifyingglass", action: #selector(selectSearchMode))
        configureModeButton(
            timelineModeButton, title: "タイムライン",
            iconName: "ic_fluent_home_16_regular",
            fallbackSystemName: "house", action: #selector(selectTimelineMode))
        configureModeButton(
            capturesModeButton, title: "キャプチャ",
            iconName: "ic_fluent_image_copy_20_regular",
            fallbackSystemName: "photo.on.rectangle", action: #selector(selectCapturesMode))
        contentStack.addArrangedSubview(modeRow)

        // 投稿の欄 (本家と同じく一番下。明るい面のカードの中に、
        // ハッシュタグの行・本文・操作の行を置く)。
        let formContainer = UIView()
        formCard.backgroundColor = AppPalette.panel
        formCard.layer.cornerRadius = 12
        formCard.translatesAutoresizingMaskIntoConstraints = false
        formContainer.addSubview(formCard)
        NSLayoutConstraint.activate([
            formCard.topAnchor.constraint(equalTo: formContainer.topAnchor),
            formCard.leadingAnchor.constraint(
                equalTo: formContainer.leadingAnchor, constant: 12),
            formCard.trailingAnchor.constraint(
                equalTo: formContainer.trailingAnchor, constant: -12),
            formCard.bottomAnchor.constraint(
                equalTo: formContainer.bottomAnchor, constant: -8),
        ])
        contentStack.addArrangedSubview(formContainer)

        let hashtagRow = UIStackView(arrangedSubviews: [
            hashtagField, hashtagListButton])
        hashtagRow.axis = .horizontal
        hashtagRow.alignment = .center
        hashtagRow.spacing = 6
        hashtagField.attributedPlaceholder = NSAttributedString(
            string: "#ハッシュタグ",
            attributes: [
                .foregroundColor: AppPalette.twitterLighten2.withAlphaComponent(0.6)])
        hashtagField.font = .scaledSystemFont(ofSize: 12.5)
        hashtagField.textColor = AppPalette.twitterLighten2
        hashtagField.autocorrectionType = .no
        hashtagField.returnKeyType = .done
        hashtagField.delegate = self
        hashtagField.addTarget(self, action: #selector(formTextChanged), for: .editingChanged)
        // ハッシュタグ欄の右端のボタンで、保存リストの面を開閉する
        // (本家と同じ位置と絵)。
        hashtagListButton.setImage(
            UIImage.bundledTemplateIcon(
                named: "ic_fluent_clipboard_text_ltr_32_regular", pointSize: 22,
                fallbackSystemName: "list.bullet.clipboard"),
            for: .normal)
        hashtagListButton.tintColor = AppPalette.twitterLighten2
        hashtagListButton.accessibilityLabel = "ハッシュタグリスト"
        hashtagListButton.widthAnchor.constraint(equalToConstant: 34).isActive = true
        hashtagListButton.heightAnchor.constraint(equalToConstant: 34).isActive = true
        hashtagListButton.addTarget(
            self, action: #selector(toggleHashtagList), for: .touchUpInside)
        formStack.addArrangedSubview(hashtagRow)

        // ハッシュタグの保存リストの面。本家と同じく、投稿フォームの
        // 上に浮く面として出す。見出しの「追加」で行が増え、各行は
        // 入力・編集・削除と並べ替えの取っ手を持ち、行を押すと
        // その内容がハッシュタグ欄へ入って閉じる。
        hashtagListContainer.backgroundColor = AppPalette.pressed
        hashtagListContainer.layer.cornerRadius = 8
        hashtagListContainer.layer.shadowColor = UIColor.black.cgColor
        hashtagListContainer.layer.shadowOpacity = 0.53
        hashtagListContainer.layer.shadowRadius = 4
        hashtagListContainer.layer.shadowOffset = CGSize(width: 0, height: 3)
        hashtagListContainer.translatesAutoresizingMaskIntoConstraints = false
        let listHashIcon = UIImageView()
        listHashIcon.image = UIImage.bundledTemplateIcon(
            named: "ic_charm_hash", pointSize: 17, fallbackSystemName: "number")
        listHashIcon.tintColor = AppPalette.text
        listHashIcon.contentMode = .scaleAspectFit
        listHashIcon.widthAnchor.constraint(equalToConstant: 17).isActive = true
        listHashIcon.heightAnchor.constraint(equalToConstant: 17).isActive = true
        let listTitleLabel = UILabel()
        listTitleLabel.text = "ハッシュタグリスト"
        listTitleLabel.font = .scaledSystemFont(ofSize: 14, weight: .bold)
        listTitleLabel.textColor = AppPalette.text
        let addHashtagButton = UIButton(type: .system)
        addHashtagButton.setImage(
            UIImage(systemName: "plus",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13)),
            for: .normal)
        addHashtagButton.setTitle(" 追加", for: .normal)
        addHashtagButton.titleLabel?.font = .scaledSystemFont(ofSize: 13)
        addHashtagButton.setTitleColor(AppPalette.text, for: .normal)
        addHashtagButton.tintColor = AppPalette.text
        addHashtagButton.addTarget(
            self, action: #selector(addHashtagListItem), for: .touchUpInside)
        let listHeadingRow = UIStackView(arrangedSubviews: [
            listHashIcon, listTitleLabel, UIView(), addHashtagButton])
        listHeadingRow.axis = .horizontal
        listHeadingRow.alignment = .center
        listHeadingRow.spacing = 4
        listHeadingRow.isLayoutMarginsRelativeArrangement = true
        listHeadingRow.layoutMargins = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 4)
        listHeadingRow.heightAnchor.constraint(equalToConstant: 32).isActive = true
        hashtagListTableView.backgroundColor = AppPalette.pressed
        hashtagListTableView.separatorStyle = .none
        hashtagListTableView.rowHeight = 44
        hashtagListTableView.dataSource = self
        hashtagListTableView.delegate = self
        hashtagListTableView.register(
            HashtagRowCell.self, forCellReuseIdentifier: HashtagRowCell.reuseIdentifier)
        let hashtagLongPress = UILongPressGestureRecognizer(
            target: self, action: #selector(hashtagRowLongPressed(_:)))
        hashtagListTableView.addGestureRecognizer(hashtagLongPress)
        hashtagListTableHeight = hashtagListTableView.heightAnchor
            .constraint(equalToConstant: 0)
        hashtagListTableHeight?.isActive = true
        let listStack = UIStackView(arrangedSubviews: [
            listHeadingRow, hashtagListTableView])
        listStack.axis = .vertical
        listStack.spacing = 0
        listStack.isLayoutMarginsRelativeArrangement = true
        listStack.layoutMargins = UIEdgeInsets(top: 12, left: 4, bottom: 10, right: 4)
        listStack.translatesAutoresizingMaskIntoConstraints = false
        hashtagListContainer.addSubview(listStack)
        addSubview(hashtagListContainer)
        NSLayoutConstraint.activate([
            listStack.topAnchor.constraint(equalTo: hashtagListContainer.topAnchor),
            listStack.leadingAnchor.constraint(equalTo: hashtagListContainer.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: hashtagListContainer.trailingAnchor),
            listStack.bottomAnchor.constraint(equalTo: hashtagListContainer.bottomAnchor),
            hashtagListContainer.leadingAnchor.constraint(
                equalTo: leadingAnchor, constant: 12),
            hashtagListContainer.trailingAnchor.constraint(
                equalTo: trailingAnchor, constant: -12),
            hashtagListContainer.bottomAnchor.constraint(
                equalTo: formCard.topAnchor, constant: -6),
        ])
        hashtagListContainer.isHidden = true

        // 本文の欄 (本家と同じく、枠も地も無い素の入力)。
        tweetTextView.font = .scaledSystemFont(ofSize: 12.5)
        tweetTextView.textColor = AppPalette.text
        tweetTextView.backgroundColor = .clear
        tweetTextView.textContainerInset = .zero
        tweetTextView.textContainer.lineFragmentPadding = 0
        tweetTextView.delegate = self
        tweetTextView.heightAnchor.constraint(equalToConstant: 36).isActive = true
        tweetPlaceholderLabel.text = "ツイート"
        tweetPlaceholderLabel.font = .scaledSystemFont(ofSize: 12.5)
        tweetPlaceholderLabel.textColor = AppPalette.secondaryText
        tweetPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
        tweetTextView.addSubview(tweetPlaceholderLabel)
        NSLayoutConstraint.activate([
            tweetPlaceholderLabel.topAnchor.constraint(
                equalTo: tweetTextView.topAnchor),
            tweetPlaceholderLabel.leadingAnchor.constraint(
                equalTo: tweetTextView.leadingAnchor),
        ])
        formStack.addArrangedSubview(tweetTextView)

        // 操作の行 (本家と同じ並び: アカウント・送信先・残り文字数と
        // 添付数・投稿ボタン)。送信先のボタンは紐付けアカウントの
        // ときだけ出す。
        accountButton.backgroundColor = AppPalette.pressed
        accountButton.layer.cornerRadius = 8
        accountButton.heightAnchor.constraint(equalToConstant: 30).isActive = true
        accountButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        accountIconView.contentMode = .scaleAspectFill
        accountIconView.clipsToBounds = true
        accountIconView.layer.cornerRadius = 8
        accountIconView.backgroundColor = AppPalette.placeholder
        accountIconView.isUserInteractionEnabled = false
        accountIconView.translatesAutoresizingMaskIntoConstraints = false
        accountButton.addSubview(accountIconView)
        accountNameLabel.textAlignment = .center
        accountNameLabel.lineBreakMode = .byTruncatingTail
        accountNameLabel.isUserInteractionEnabled = false
        accountNameLabel.translatesAutoresizingMaskIntoConstraints = false
        accountButton.addSubview(accountNameLabel)
        accountMenuIconView.image = UIImage.bundledTemplateIcon(
            named: "ic_fluent_more_circle_20_regular", pointSize: 18,
            fallbackSystemName: "ellipsis.circle")
        accountMenuIconView.tintColor = AppPalette.text
        accountMenuIconView.contentMode = .scaleAspectFit
        accountMenuIconView.isUserInteractionEnabled = false
        accountMenuIconView.translatesAutoresizingMaskIntoConstraints = false
        accountButton.addSubview(accountMenuIconView)
        NSLayoutConstraint.activate([
            accountIconView.leadingAnchor.constraint(
                equalTo: accountButton.leadingAnchor),
            accountIconView.topAnchor.constraint(equalTo: accountButton.topAnchor),
            accountIconView.bottomAnchor.constraint(
                equalTo: accountButton.bottomAnchor),
            accountIconView.widthAnchor.constraint(equalToConstant: 28),
            accountMenuIconView.trailingAnchor.constraint(
                equalTo: accountButton.trailingAnchor, constant: -4),
            accountMenuIconView.centerYAnchor.constraint(
                equalTo: accountButton.centerYAnchor),
            accountMenuIconView.widthAnchor.constraint(equalToConstant: 18),
            accountMenuIconView.heightAnchor.constraint(equalToConstant: 18),
            accountNameLabel.leadingAnchor.constraint(
                equalTo: accountIconView.trailingAnchor, constant: 3),
            accountNameLabel.trailingAnchor.constraint(
                equalTo: accountMenuIconView.leadingAnchor, constant: -3),
            accountNameLabel.centerYAnchor.constraint(
                equalTo: accountButton.centerYAnchor),
        ])
        postTargetButton.backgroundColor = AppPalette.pressed
        postTargetButton.layer.cornerRadius = 8
        postTargetButton.widthAnchor.constraint(equalToConstant: 30).isActive = true
        postTargetButton.heightAnchor.constraint(equalToConstant: 30).isActive = true
        postTargetButton.isHidden = true
        postTargetButton.addTarget(
            self, action: #selector(cyclePostTarget), for: .touchUpInside)
        postTargetTwitterIcon.image = UIImage.bundledTemplateIcon(
            named: "ic_fa_twitter", pointSize: 14, fallbackSystemName: "paperplane")
        postTargetTwitterIcon.tintColor = AppPalette.text
        postTargetTwitterIcon.contentMode = .scaleAspectFit
        postTargetTwitterIcon.isUserInteractionEnabled = false
        postTargetBlueskyIcon.image = UIImage.bundledTemplateIcon(
            named: "ic_si_bluesky", pointSize: 14, fallbackSystemName: "globe")
        postTargetBlueskyIcon.tintColor = AppPalette.text
        postTargetBlueskyIcon.contentMode = .scaleAspectFit
        postTargetBlueskyIcon.isUserInteractionEnabled = false
        let postTargetStack = UIStackView(arrangedSubviews: [
            postTargetTwitterIcon, postTargetBlueskyIcon])
        postTargetStack.axis = .vertical
        postTargetStack.alignment = .center
        postTargetStack.spacing = 1
        postTargetStack.isUserInteractionEnabled = false
        postTargetStack.translatesAutoresizingMaskIntoConstraints = false
        postTargetButton.addSubview(postTargetStack)
        postTargetTwitterSize = postTargetTwitterIcon.widthAnchor
            .constraint(equalToConstant: 11)
        postTargetBlueskySize = postTargetBlueskyIcon.widthAnchor
            .constraint(equalToConstant: 11)
        NSLayoutConstraint.activate([
            postTargetStack.centerXAnchor.constraint(
                equalTo: postTargetButton.centerXAnchor),
            postTargetStack.centerYAnchor.constraint(
                equalTo: postTargetButton.centerYAnchor),
            postTargetTwitterSize!,
            postTargetTwitterIcon.heightAnchor.constraint(
                equalTo: postTargetTwitterIcon.widthAnchor),
            postTargetBlueskySize!,
            postTargetBlueskyIcon.heightAnchor.constraint(
                equalTo: postTargetBlueskyIcon.widthAnchor),
        ])
        // 残り文字数と添付数の目盛り (本家の limit-meter と同じ:
        // 鳥の絵＋残り、画像の絵＋ n/4)。添付数の方は押すと
        // キャプチャの小タブへ移る (従来の添付ボタンと同じ働き)。
        meterCountIcon.image = UIImage.bundledTemplateIcon(
            named: "ic_fa_twitter", pointSize: 12, fallbackSystemName: "paperplane")
        meterCountIcon.tintColor = AppPalette.metaText
        meterCountIcon.contentMode = .scaleAspectFit
        meterCountIcon.widthAnchor.constraint(equalToConstant: 12).isActive = true
        meterCountIcon.heightAnchor.constraint(equalToConstant: 12).isActive = true
        letterCountLabel.font = .scaledSystemFont(ofSize: 10, weight: .bold)
        letterCountLabel.textColor = AppPalette.metaText
        let meterCountItem = UIStackView(arrangedSubviews: [
            meterCountIcon, letterCountLabel])
        meterCountItem.axis = .horizontal
        meterCountItem.alignment = .center
        meterCountItem.spacing = 4
        meterAttachIcon.image = UIImage.bundledTemplateIcon(
            named: "ic_fluent_image_16_filled", pointSize: 14,
            fallbackSystemName: "photo")
        meterAttachIcon.tintColor = AppPalette.metaText
        meterAttachIcon.contentMode = .scaleAspectFit
        meterAttachIcon.widthAnchor.constraint(equalToConstant: 14).isActive = true
        meterAttachIcon.heightAnchor.constraint(equalToConstant: 14).isActive = true
        attachCountLabel.font = .scaledSystemFont(ofSize: 10, weight: .bold)
        attachCountLabel.textColor = AppPalette.metaText
        let meterAttachStack = UIStackView(arrangedSubviews: [
            meterAttachIcon, attachCountLabel])
        meterAttachStack.axis = .horizontal
        meterAttachStack.alignment = .center
        meterAttachStack.spacing = 4
        meterAttachStack.isUserInteractionEnabled = false
        meterAttachStack.translatesAutoresizingMaskIntoConstraints = false
        meterAttachItem.addSubview(meterAttachStack)
        NSLayoutConstraint.activate([
            meterAttachStack.topAnchor.constraint(equalTo: meterAttachItem.topAnchor),
            meterAttachStack.leadingAnchor.constraint(
                equalTo: meterAttachItem.leadingAnchor),
            meterAttachStack.trailingAnchor.constraint(
                equalTo: meterAttachItem.trailingAnchor),
            meterAttachStack.bottomAnchor.constraint(
                equalTo: meterAttachItem.bottomAnchor),
        ])
        meterAttachItem.isAccessibilityElement = true
        meterAttachItem.accessibilityLabel = "キャプチャを選ぶ"
        meterAttachItem.accessibilityTraits = .button
        meterAttachItem.addGestureRecognizer(UITapGestureRecognizer(
            target: self, action: #selector(selectCapturesMode)))
        let meterStack = UIStackView(arrangedSubviews: [
            meterCountItem, meterAttachItem])
        meterStack.axis = .horizontal
        meterStack.alignment = .center
        meterStack.spacing = 6
        postButton.widthAnchor.constraint(equalToConstant: 100).isActive = true
        postButton.heightAnchor.constraint(equalToConstant: 30).isActive = true
        postButton.addTarget(self, action: #selector(postTapped), for: .touchUpInside)
        let actionRow = UIStackView(arrangedSubviews: [
            accountButton, postTargetButton, meterStack, postButton,
        ])
        actionRow.axis = .horizontal
        actionRow.alignment = .center
        actionRow.spacing = 6
        formStack.addArrangedSubview(actionRow)

        formStack.axis = .vertical
        formStack.spacing = 6
        formStack.isLayoutMarginsRelativeArrangement = true
        formStack.layoutMargins = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        formStack.translatesAutoresizingMaskIntoConstraints = false
        formCard.addSubview(formStack)
        NSLayoutConstraint.activate([
            formStack.topAnchor.constraint(equalTo: formCard.topAnchor),
            formStack.leadingAnchor.constraint(equalTo: formCard.leadingAnchor),
            formStack.trailingAnchor.constraint(equalTo: formCard.trailingAnchor),
            formStack.bottomAnchor.constraint(equalTo: formCard.bottomAnchor),
        ])

        guidanceCenterOnContent = guidanceLabel.centerYAnchor.constraint(
            equalTo: contentAreaStack.centerYAnchor)
        guidanceCenterOnPanel = guidanceLabel.centerYAnchor.constraint(
            equalTo: centerYAnchor)
        guidanceCenterOnContent?.isActive = true
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            guidanceLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            guidanceLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: leadingAnchor, constant: 32),
            guidanceLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: trailingAnchor, constant: -32),
        ])
        updateModeUI()
        updateFormState()
        updateGuidance()
    }

    // MARK: 出入りとアカウント

    /// タブが選ばれた・外れたことをホストから受ける。選ばれたら
    /// アカウントの読み込みを始め、連携の保ち (keep-alive) を回す。
    func setActive(_ active: Bool) {
        isActive = active
        if active {
            reloadHashtagListItems()
            if accountsState == .idle {
                loadAccounts()
            }
            if mode == .captures {
                reloadCaptureChoices()
            }
            restartKeepAlive()
        } else {
            keepAliveTimer?.invalidate()
            keepAliveTimer = nil
        }
    }

    /// 連携済みアカウントをサーバーから読み直す。
    private func loadAccounts() {
        accountsState = .loading
        updateGuidance()
        Task { [weak self] in
            guard let self else { return }
            do {
                let user = try await APIClient.shared.fetchCurrentUser()
                guard user.twitter_accounts != nil || user.bluesky_accounts != nil
                        || user.account_links != nil else {
                    self.accountsState = .unsupported
                    self.updateGuidance()
                    return
                }
                let selectable = Self.buildSelectableAccounts(
                    twitterAccounts: user.twitter_accounts ?? [],
                    blueskyAccounts: user.bluesky_accounts ?? [],
                    accountLinks: user.account_links ?? [])
                self.selectableAccounts = selectable
                guard !selectable.isEmpty else {
                    self.accountsState = .noAccount
                    self.updateGuidance()
                    return
                }
                self.selectedAccount = Self.resolveSelectedAccount(from: selectable)
                self.accountsState = .ready
                self.updateGuidance()
                self.updateAccountButton()
                self.updateFormState()
                self.applyChannelHashtagIfNeeded()
                self.restartKeepAlive()
                if self.mode == .timeline, !self.timelineLoaded {
                    self.fetchTimeline(reset: true)
                }
            } catch let error as APIError {
                if case .badStatus(401) = error {
                    self.accountsState = .notLoggedIn
                } else {
                    self.accountsState = .failed
                }
                self.updateGuidance()
            } catch {
                self.accountsState = .failed
                self.updateGuidance()
            }
        }
    }

    /// 連携の一覧から、パネルで選べるアカウントの並びを作る
    /// (本家の buildSelectableAccounts と同じ: 紐付け済みの組を
    /// 先に置き、紐付けに使われていない単独アカウントを続ける。
    /// 紐付け済みのアカウントを単独でも出すと、同時投稿と単独
    /// 投稿が混ざって分かりにくくなるため出さない)。
    private static func buildSelectableAccounts(
        twitterAccounts: [TwitterAccountInfo],
        blueskyAccounts: [BlueskyAccountInfo],
        accountLinks: [AccountLinkInfo]
    ) -> [PanelAccount] {
        let linkedTwitterIDs = Set(accountLinks.map { $0.twitter_account.id })
        let linkedBlueskyIDs = Set(accountLinks.map { $0.bluesky_account.id })
        return accountLinks.map {
                PanelAccount.linked(
                    linkID: $0.id, twitter: $0.twitter_account,
                    bluesky: $0.bluesky_account)
            }
            + twitterAccounts.filter { !linkedTwitterIDs.contains($0.id) }
                .map { PanelAccount.twitter($0) }
            + blueskyAccounts.filter { !linkedBlueskyIDs.contains($0.id) }
                .map { PanelAccount.bluesky($0) }
    }

    /// 保存済みの選択を復元する。識別子の控えを優先し、無ければ
    /// 旧い控え (Twitter のスクリーンネーム) で Twitter を含む
    /// 選択肢に照合し、どちらも無ければ先頭にする (本家の
    /// resolveSelectedAccount と同じ考え方)。
    private static func resolveSelectedAccount(from selectable: [PanelAccount]) -> PanelAccount? {
        if let key = SettingsStore.shared.twitterPanelAccountKey,
           let match = selectable.first(where: { $0.key == key }) {
            return match
        }
        if let screenName = SettingsStore.shared.twitterPanelScreenName,
           let match = selectable.first(where: { $0.twitterScreenName == screenName }) {
            return match
        }
        return selectable.first
    }

    /// 案内の文と、中身の出し分けを状態に合わせる。本家と同じく、
    /// 未連携・未ログインでもパネルは全部見せて、アカウントの行で
    /// 「連携されていません」と出す。案内が重なるのは読み込み中と
    /// 取得の失敗 (中身の領域への重ね表示) だけで、パネル全体の
    /// 案内になるのは、サーバーが連携の仕組み自体を持っていない
    /// ときだけ。
    private func updateGuidance() {
        switch accountsState {
        case .idle, .loading:
            guidanceLabel.text = "読み込み中…"
            guidanceLabel.isHidden = false
            contentStack.isHidden = false
            guidanceCenterOnPanel?.isActive = false
            guidanceCenterOnContent?.isActive = true
        case .failed:
            guidanceLabel.text = "SNS 連携の情報を取得できませんでした。\n"
                + "通信状態を確かめて、タブを開き直してください。"
            guidanceLabel.isHidden = false
            contentStack.isHidden = false
            guidanceCenterOnPanel?.isActive = false
            guidanceCenterOnContent?.isActive = true
        case .unsupported:
            guidanceLabel.text = "このサーバーでは Twitter / Bluesky 連携が利用できません。"
            guidanceLabel.isHidden = false
            contentStack.isHidden = true
            hashtagListContainer.isHidden = true
            guidanceCenterOnContent?.isActive = false
            guidanceCenterOnPanel?.isActive = true
        case .ready, .notLoggedIn, .noAccount:
            guidanceLabel.text = nil
            guidanceLabel.isHidden = true
            contentStack.isHidden = false
            guidanceCenterOnPanel?.isActive = false
            guidanceCenterOnContent?.isActive = true
        }
        updateAccountButton()
    }

    /// 生放送の局タグを、ハッシュタグ欄と検索欄の初期値に入れる
    /// (本家の「視聴中のチャンネルのハッシュタグを自動で追加」の
    /// 既定の動き)。一度入れたら、利用者の入力を上書きしない。
    private func applyChannelHashtagIfNeeded() {
        guard !didApplyChannelHashtag, accountsState == .ready,
              let channelName = context.channelName,
              let hashtag = ChannelHashtags.hashtag(forChannelName: channelName) else { return }
        didApplyChannelHashtag = true
        if (hashtagField.text ?? "").isEmpty {
            hashtagField.text = hashtag
        }
        if (searchField.text ?? "").isEmpty {
            searchField.text = hashtag
        }
        updateFormState()
    }

    // MARK: 内部タブの切り替え

    @objc private func selectSearchMode() {
        mode = .search
        updateModeUI()
    }

    @objc private func selectTimelineMode() {
        mode = .timeline
        updateModeUI()
        if accountsState == .ready, !timelineLoaded {
            fetchTimeline(reset: true)
        }
    }

    @objc private func selectCapturesMode() {
        mode = .captures
        reloadCaptureChoices()
        updateModeUI()
    }

    private func updateModeUI() {
        for (button, target) in [
            (searchModeButton, Mode.search),
            (timelineModeButton, Mode.timeline),
            (capturesModeButton, Mode.captures),
        ] {
            // 選ばれている小タブは本家と同じく Twitter の青い地。
            // 絵と文字の色はどちらでも同じ。
            button.backgroundColor = mode == target
                ? AppPalette.twitter : AppPalette.pressed
        }
        headerContainer.isHidden = mode == .captures
        searchWrapper.isHidden = mode != .search
        tableView.isHidden = mode == .captures
        updateCaptureVisibility()
        updateLoadMoreVisibility()
        updateTableEmptyState()
    }

    /// キャプチャの小タブの中身の出し分け。キャプチャがあれば
    /// 並びを、無ければ本家と同じ知らせを出す。
    private func updateCaptureVisibility() {
        captureGrid.isHidden = mode != .captures || captureChoices.isEmpty
        captureEmptyView.isHidden = mode != .captures || !captureChoices.isEmpty
    }

    // MARK: 検索とタイムライン

    @objc private func refreshTapped() {
        guard accountsState == .ready, selectedAccount != nil else { return }
        switch mode {
        case .search:
            runSearch(reset: true)
        case .timeline:
            fetchTimeline(reset: true)
        case .captures:
            reloadCaptureChoices()
        }
    }

    /// 検索を実行する。検索の言葉が空なら何もしない (本家と同じ)。
    /// 選んでいるアカウントに含まれるサービスへ並行して問い合わせ、
    /// 結果を混ぜて出す (紐付けアカウントでは両方)。
    private func runSearch(reset: Bool) {
        guard let account = selectedAccount, !isFetchingTweets else { return }
        let query = (searchField.text ?? "").trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        isFetchingTweets = true
        let twitterCursor = reset ? searchTwitterNewerCursor : searchTwitterOlderCursor
        let blueskyCursor = reset ? nil : searchBlueskyOlderCursor
        Task { [weak self] in
            guard let self else { return }
            async let twitterPage = self.searchTwitterPage(
                screenName: account.twitterScreenName, query: query,
                cursorID: twitterCursor, cursorType: reset ? "Top" : "Older")
            async let blueskyPage = self.searchBlueskyPage(
                handle: account.blueskyHandle, query: query,
                cursorID: blueskyCursor)
            let twitterResult = await twitterPage
            let blueskyResult = await blueskyPage
            self.isFetchingTweets = false
            self.applyFeedResults(
                twitter: twitterResult, bluesky: blueskyResult, reset: reset,
                tweets: &self.searchTweets,
                twitterNewerCursor: &self.searchTwitterNewerCursor,
                twitterOlderCursor: &self.searchTwitterOlderCursor,
                blueskyOlderCursor: &self.searchBlueskyOlderCursor,
                clearOnResetFailure: true)
        }
    }

    /// ホームタイムラインを取る。検索と同じく、含まれるサービス
    /// すべてから並行して取る。
    private func fetchTimeline(reset: Bool) {
        guard let account = selectedAccount, !isFetchingTweets else { return }
        isFetchingTweets = true
        let twitterCursor = reset ? timelineTwitterNewerCursor : timelineTwitterOlderCursor
        let blueskyCursor = reset ? nil : timelineBlueskyOlderCursor
        Task { [weak self] in
            guard let self else { return }
            async let twitterPage = self.timelineTwitterPage(
                screenName: account.twitterScreenName,
                cursorID: twitterCursor, cursorType: reset ? "Top" : "Older")
            async let blueskyPage = self.timelineBlueskyPage(
                handle: account.blueskyHandle, cursorID: blueskyCursor)
            let twitterResult = await twitterPage
            let blueskyResult = await blueskyPage
            self.isFetchingTweets = false
            let succeeded = self.applyFeedResults(
                twitter: twitterResult, bluesky: blueskyResult, reset: reset,
                tweets: &self.timelineTweets,
                twitterNewerCursor: &self.timelineTwitterNewerCursor,
                twitterOlderCursor: &self.timelineTwitterOlderCursor,
                blueskyOlderCursor: &self.timelineBlueskyOlderCursor,
                clearOnResetFailure: false)
            if succeeded {
                self.timelineLoaded = true
            }
        }
    }

    /// 検索の1ページ分を Twitter から取る。アカウントに Twitter が
    /// 含まれなければ nil。通信の失敗も nil に丸める (もう片方の
    /// サービスの結果は出せるようにするため。本家の取得も片方の
    /// 失敗を全体の失敗にしない)。
    private func searchTwitterPage(screenName: String?, query: String,
                                   cursorID: String?, cursorType: String) async -> TimelineTweetsResult? {
        guard let screenName else { return nil }
        return try? await APIClient.shared.searchTweets(
            screenName: screenName, query: query,
            cursorID: cursorID, cursorType: cursorType)
    }

    /// 検索の1ページ分を Bluesky から取る。
    private func searchBlueskyPage(handle: String?, query: String,
                                   cursorID: String?) async -> TimelineTweetsResult? {
        guard let handle else { return nil }
        return try? await APIClient.shared.searchBlueskyPosts(
            handle: handle, query: query, cursorID: cursorID)
    }

    /// タイムラインの1ページ分を Twitter から取る。
    private func timelineTwitterPage(screenName: String?,
                                     cursorID: String?, cursorType: String) async -> TimelineTweetsResult? {
        guard let screenName else { return nil }
        return try? await APIClient.shared.fetchTwitterTimeline(
            screenName: screenName, cursorID: cursorID, cursorType: cursorType)
    }

    /// タイムラインの1ページ分を Bluesky から取る。
    private func timelineBlueskyPage(handle: String?,
                                     cursorID: String?) async -> TimelineTweetsResult? {
        guard let handle else { return nil }
        return try? await APIClient.shared.fetchBlueskyTimeline(
            handle: handle, cursorID: cursorID)
    }

    /// 取得結果を一覧へ反映する。両サービス分を合わせて、重なりを
    /// 除いて投稿日時の新しい順に並べる。reset のときは新しく
    /// 取れたものを先に置き、続きのときは後ろに足す (並びは全体で
    /// 保つ)。片方のサービスだけ失敗しても、取れた方の結果は出す。
    /// 1つでも取れたら true を返す。
    @discardableResult
    private func applyFeedResults(
        twitter: TimelineTweetsResult?, bluesky: TimelineTweetsResult?,
        reset: Bool,
        tweets: inout [Tweet],
        twitterNewerCursor: inout String?, twitterOlderCursor: inout String?,
        blueskyOlderCursor: inout String?,
        clearOnResetFailure: Bool
    ) -> Bool {
        var fetched: [Tweet] = []
        var anySuccess = false
        var failureDetail: String?
        if let twitter {
            if twitter.is_success ?? false {
                anySuccess = true
                fetched += twitter.tweets
                if let newer = twitter.newer_cursor_id {
                    twitterNewerCursor = newer
                }
                twitterOlderCursor = twitter.load_more_cursors?
                    .first { $0.cursor_type == "Older" }?.cursor_id
            } else if let detail = twitter.detail, !detail.isEmpty {
                failureDetail = detail
            }
        }
        if let bluesky {
            if bluesky.is_success ?? false {
                anySuccess = true
                fetched += bluesky.tweets
                blueskyOlderCursor = bluesky.load_more_cursors?
                    .first { $0.cursor_type == "Older" }?.cursor_id
            } else if let detail = bluesky.detail, !detail.isEmpty,
                      failureDetail == nil {
                failureDetail = detail
            }
        }
        guard anySuccess else {
            if reset, clearOnResetFailure {
                tweets = []
                tableView.reloadData()
                updateTableEmptyState()
            }
            if let failureDetail {
                onNotice?(failureDetail)
            }
            return false
        }
        // 重なりの判定は、投稿元のサービスと ID の組で行う
        // (サービスが違えば同じ ID でも別の投稿として扱う)。
        func feedKey(of tweet: Tweet) -> String { "\(tweet.source ?? "")|\(tweet.id)" }
        if reset {
            let fetchedKeys = Set(fetched.map(feedKey(of:)))
            tweets = fetched + tweets.filter { !fetchedKeys.contains(feedKey(of: $0)) }
        } else {
            let existingKeys = Set(tweets.map(feedKey(of:)))
            tweets += fetched.filter { !existingKeys.contains(feedKey(of: $0)) }
        }
        // 両サービスの結果を混ぜるため、全体を投稿日時の新しい順に
        // 並べ直す。並びは安定するので、単独サービスのときの見え方
        // もサーバーの返す順序とほぼ変わらない。
        tweets.sort {
            ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast)
        }
        tableView.reloadData()
        updateLoadMoreVisibility()
        updateTableEmptyState()
        return true
    }

    @objc private func loadMoreTapped() {
        switch mode {
        case .search: runSearch(reset: false)
        case .timeline: fetchTimeline(reset: false)
        case .captures: break
        }
    }

    private func updateLoadMoreVisibility() {
        let hasOlder: Bool
        switch mode {
        case .search:
            hasOlder = searchTwitterOlderCursor != nil || searchBlueskyOlderCursor != nil
        case .timeline:
            hasOlder = timelineTwitterOlderCursor != nil || timelineBlueskyOlderCursor != nil
        case .captures: hasOlder = false
        }
        loadMoreButton.isHidden = !hasOlder || mode == .captures
    }

    private func updateTableEmptyState() {
        let tweets = mode == .timeline ? timelineTweets : searchTweets
        if mode == .captures || !tweets.isEmpty {
            tableView.backgroundView = nil
            return
        }
        // 文面は本家の announce と同じ。
        tableAnnounceHeading.text = "まだツイートがありません。"
        tableAnnounceText.text = mode == .timeline
            ? "右上の更新ボタンを押すと、最新の\nホームタイムラインを時系列で表示できます。"
            : "右上の更新ボタンを押すと、最新の\nツイート検索結果を時系列で表示できます。"
        tableView.backgroundView = tableAnnounceView
    }

    // MARK: キャプチャの選択

    private func reloadCaptureChoices() {
        captureChoices = CaptureLibraryStore.shared.allRecords()
            .sorted { $0.capturedAt > $1.capturedAt }
        // 残っていない控えは選択から外す。
        let available = Set(captureChoices.map { $0.id })
        selectedCaptures.removeAll { !available.contains($0.id) }
        captureGrid.reloadData()
        updateCaptureVisibility()
        updateAttachMeter()
    }

    /// 添付数の目盛り (n/4) を今の選択に合わせる。
    private func updateAttachMeter() {
        attachCountLabel.text = "\(selectedCaptures.count)/4"
    }

    // MARK: 投稿の欄

    /// 紐付けアカウントの送信先 (控えが無ければ両方。本家の
    /// linkedPostTarget の既定と同じ)。
    private var linkedPostTarget: PostTarget {
        guard case .linked(let linkID, _, _) = selectedAccount else { return .both }
        let rawValue = SettingsStore.shared.twitterPanelPostTargets["Linked-\(linkID)"]
        return PostTarget(rawValue: rawValue ?? "") ?? .both
    }

    /// 今の選択と送信先で、Twitter へ送るかどうか
    /// (本家の shouldPostToTwitter)。
    private var shouldPostToTwitter: Bool {
        guard let account = selectedAccount else { return false }
        switch account {
        case .twitter: return true
        case .bluesky: return false
        case .linked: return linkedPostTarget != .bluesky
        }
    }

    /// 今の選択と送信先で、Bluesky へ送るかどうか
    /// (本家の shouldPostToBluesky)。
    private var shouldPostToBluesky: Bool {
        guard let account = selectedAccount else { return false }
        switch account {
        case .twitter: return false
        case .bluesky: return true
        case .linked: return linkedPostTarget != .twitter
        }
    }

    /// アカウントの行を、今の状態と選択で作り直す。本家と同じく、
    /// 未連携のときは既定のアイコンと「連携されていません」を出し、
    /// メニューの絵は隠す。連携済みのときはアイコンと @ID だけを
    /// 出す (本家の selectedAccountDisplayId と同じ)。
    private func updateAccountButton() {
        guard let account = selectedAccount else {
            // 読み込みの途中に出ていた前のアイコンが、あとから
            // 割り込んで上書きしないように印を外す。
            accountIconView.accessibilityIdentifier = "default"
            accountIconView.image = UIImage(named: "account_icon_default")
            accountNameLabel.text = accountsState == .idle || accountsState == .loading
                ? "" : "連携されていません"
            accountNameLabel.font = .scaledSystemFont(ofSize: 11.5, weight: .medium)
            accountNameLabel.textColor = AppPalette.text
            accountMenuIconView.isHidden = true
            accountButton.menu = nil
            accountButton.showsMenuAsPrimaryAction = false
            postTargetButton.isHidden = true
            return
        }
        TwitterPanelView.loadExternalImage(
            urlString: account.iconURL, into: accountIconView)
        accountNameLabel.text = account.displayID
        accountNameLabel.font = .scaledSystemFont(ofSize: 11.5, weight: .bold)
        accountNameLabel.textColor = AppPalette.text
        accountMenuIconView.isHidden = false
        accountButton.showsMenuAsPrimaryAction = true
        accountButton.menu = UIMenu(children: selectableAccounts.map { candidate in
            UIAction(
                title: candidate.menuTitle,
                state: candidate.key == account.key ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.selectedAccount = candidate
                SettingsStore.shared.twitterPanelAccountKey = candidate.key
                SettingsStore.shared.twitterPanelScreenName = candidate.twitterScreenName
                self.updateAccountButton()
                self.updateFormState()
                self.restartKeepAlive()
                // アカウントが替わったら、一覧は取り直す。
                self.resetFeeds()
                if self.mode == .timeline {
                    self.fetchTimeline(reset: true)
                }
            }
        })
        updatePostTargetButton()
    }

    /// 検索とタイムラインの内容と目印を空に戻す (アカウントの
    /// 切り替え時)。
    private func resetFeeds() {
        searchTweets = []
        timelineTweets = []
        searchTwitterNewerCursor = nil
        searchTwitterOlderCursor = nil
        searchBlueskyOlderCursor = nil
        timelineTwitterNewerCursor = nil
        timelineTwitterOlderCursor = nil
        timelineBlueskyOlderCursor = nil
        timelineLoaded = false
        tableView.reloadData()
        updateLoadMoreVisibility()
        updateTableEmptyState()
    }

    /// 送信先のボタンを、今の選択と送信先で作り直す。紐付け
    /// アカウントのときだけ出す。本家と同じく絵だけのボタンで、
    /// 両方のときは2つの絵を重ねて出す。
    private func updatePostTargetButton() {
        guard case .linked = selectedAccount else {
            postTargetButton.isHidden = true
            return
        }
        postTargetButton.isHidden = false
        switch linkedPostTarget {
        case .both:
            postTargetTwitterIcon.isHidden = false
            postTargetBlueskyIcon.isHidden = false
            postTargetTwitterSize?.constant = 11
            postTargetBlueskySize?.constant = 11
            postTargetButton.accessibilityLabel = "送信先: 両方"
        case .twitter:
            postTargetTwitterIcon.isHidden = false
            postTargetBlueskyIcon.isHidden = true
            postTargetTwitterSize?.constant = 14
            postTargetButton.accessibilityLabel = "送信先: Twitter"
        case .bluesky:
            postTargetTwitterIcon.isHidden = true
            postTargetBlueskyIcon.isHidden = false
            postTargetBlueskySize?.constant = 14
            postTargetButton.accessibilityLabel = "送信先: Bluesky"
        }
    }

    /// 送信先を、両方 → Twitter のみ → Bluesky のみ → 両方 の順で
    /// 回す (本家の cycleLinkedPostTarget と同じ。送信先が空の
    /// 状態は作らない)。
    @objc private func cyclePostTarget() {
        guard case .linked(let linkID, _, _) = selectedAccount else { return }
        let next: PostTarget
        switch linkedPostTarget {
        case .both: next = .twitter
        case .twitter: next = .bluesky
        case .bluesky: next = .both
        }
        var targets = SettingsStore.shared.twitterPanelPostTargets
        targets["Linked-\(linkID)"] = next.rawValue
        SettingsStore.shared.twitterPanelPostTargets = targets
        updatePostTargetButton()
        updateFormState()
    }

    /// ハッシュタグの欄の内容を、本家の整え方 (♯・＃を # に直し、
    /// 空白で区切って # を付ける) で整える。
    static func formatHashtag(_ raw: String) -> String {
        var text = raw
        for variant in ["♯", "＃"] {
            text = text.replacingOccurrences(of: variant, with: "#")
        }
        text = text.replacingOccurrences(of: "　", with: " ")
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "#" })
            .map(String.init)
            .filter { !$0.isEmpty }
        return tokens.map { "#\($0)" }.joined(separator: " ")
    }

    /// 送信する本文一式。本文とハッシュタグを、利用者設定の位置
    /// 指定 (tweet_hashtag_position) どおりに半角スペースまたは
    /// 改行でつなぐ。合成は送信の直前にここで1回だけ行い、確認の
    /// 文面も送信もこの結果を使うため、Twitter / Bluesky のどちら
    /// へ送るときも同じ本文になる (本家と同じ)。
    private func composedTweetText() -> String {
        let body = (tweetTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hashtag = Self.formatHashtag(hashtagField.text ?? "")
        if body.isEmpty { return hashtag }
        if hashtag.isEmpty { return body }
        let position = SyncedSettingsStore.shared.current.tweetHashtagPosition
        if position.isPrepend {
            return hashtag + position.separator + body
        }
        return body + position.separator + hashtag
    }

    /// 文字数の残りを出し、送信できるかどうかを更新する
    /// (本家と同じく 140 字から引く単純な数え方)。
    private func updateFormState() {
        let hashtag = Self.formatHashtag(hashtagField.text ?? "")
        let body = (tweetTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var count = body.count + hashtag.count
        if !body.isEmpty && !hashtag.isEmpty { count += 1 }
        let remaining = 140 - count
        letterCountLabel.text = "\(remaining)"
        // 残りの色は本家と同じ: 20以下で黄、0以下で赤。
        letterCountLabel.textColor = remaining <= 0 ? AppPalette.error
            : remaining <= 20 ? AppPalette.warning : AppPalette.metaText
        tweetPlaceholderLabel.isHidden = !(tweetTextView.text ?? "").isEmpty
        let hasContent = !body.isEmpty || !hashtag.isEmpty || !selectedCaptures.isEmpty
        postButton.isEnabled = accountsState == .ready && !isPosting
            && remaining >= 0 && hasContent
        // 投稿ボタンの地と文言は本家と同じ: Bluesky だけへ送るときは
        // Bluesky の青で「ポスト」、Twitter を含むときは Twitter の
        // 青で「ツイート」、同時投稿は2色の段々。
        if shouldPostToTwitter && shouldPostToBluesky {
            postButton.style = .both
        } else if shouldPostToBluesky {
            postButton.style = .bluesky
        } else {
            postButton.style = .twitter
        }
        updatePostTargetButton()
        updateAttachMeter()
    }

    @objc private func formTextChanged() {
        updateFormState()
    }

    // MARK: ハッシュタグの保存リスト

    /// 保存リストの控えから行を組み立て直す。編集中の行がある
    /// ときは、入力中の文を壊さないよう組み立て直さない。
    private func reloadHashtagListItems() {
        guard !hashtagListItems.contains(where: { $0.editing }) else { return }
        var items: [HashtagListItem] = []
        for text in SyncedSettingsStore.shared.current.savedTwitterHashtags {
            hashtagListItemSequence += 1
            items.append(HashtagListItem(id: hashtagListItemSequence, text: text))
        }
        hashtagListItems = items
        hashtagListTableView.reloadData()
        updateHashtagListTableHeight()
    }

    /// 行の変更を、設定の保存リストへ書き戻す (本家と同じく、
    /// 変更の都度、文だけを取り出して保存する)。
    private func saveHashtagListItems() {
        var settings = SyncedSettingsStore.shared.current
        settings.savedTwitterHashtags = hashtagListItems.map { $0.text }
        SyncedSettingsStore.shared.update(settings)
    }

    /// リストの表の高さを行数に合わせる (5行を超えたら中をスクロール)。
    private func updateHashtagListTableHeight() {
        hashtagListTableHeight?.constant =
            CGFloat(min(hashtagListItems.count, 5)) * 44
    }

    /// ハッシュタグ欄の右端のボタン。面を開閉する。開くときは、
    /// 他の端末や Web 版で変わった分も取り込めるよう、控えから
    /// 組み立て直してから出す。
    @objc private func toggleHashtagList() {
        if !isHashtagListShown {
            reloadHashtagListItems()
        }
        isHashtagListShown.toggle()
        hashtagListContainer.isHidden = !isHashtagListShown
        hashtagListButton.tintColor = isHashtagListShown
            ? AppPalette.accent : AppPalette.metaText
    }

    private func closeHashtagList() {
        isHashtagListShown = false
        hashtagListContainer.isHidden = true
        hashtagListButton.tintColor = AppPalette.metaText
    }

    /// 見出しの「追加」。本家と同じ文面の行を末尾に足し、その場で
    /// 保存する (文の編集は鉛筆のボタンから入る)。
    @objc private func addHashtagListItem() {
        hashtagListItemSequence += 1
        hashtagListItems.append(HashtagListItem(
            id: hashtagListItemSequence, text: "#ここにハッシュタグを入力"))
        saveHashtagListItems()
        hashtagListTableView.reloadData()
        updateHashtagListTableHeight()
    }

    /// 行の編集ボタンの切り替え。編集を終えるときは、本家と同じく
    /// 文を整えてから保存する。
    private func toggleHashtagItemEditing(id: Int) {
        guard let index = hashtagListItems.firstIndex(where: { $0.id == id })
        else { return }
        if hashtagListItems[index].editing {
            hashtagListItems[index].text =
                Self.formatHashtag(hashtagListItems[index].text)
            hashtagListItems[index].editing = false
            saveHashtagListItems()
        } else {
            hashtagListItems[index].editing = true
        }
        let indexPath = IndexPath(row: index, section: 0)
        hashtagListTableView.reloadRows(at: [indexPath], with: .none)
        if hashtagListItems[index].editing,
           let cell = hashtagListTableView.cellForRow(at: indexPath)
               as? HashtagRowCell {
            cell.focusTextField()
        }
    }

    private func deleteHashtagItem(id: Int) {
        hashtagListItems.removeAll { $0.id == id }
        saveHashtagListItems()
        hashtagListTableView.reloadData()
        updateHashtagListTableHeight()
    }

    /// 編集中の文の変更。行の保持分へ写し、その都度書き戻す
    /// (本家の v-model と watch の組み合わせと同じ)。
    private func hashtagItemTextChanged(id: Int, text: String) {
        guard let index = hashtagListItems.firstIndex(where: { $0.id == id })
        else { return }
        hashtagListItems[index].text = text
        saveHashtagListItems()
    }

    /// 行の右端の取っ手の長押しで、行の並べ替えを始める (本家の
    /// ドラッグの取っ手に合わせ、出発点を取っ手の範囲に絞る)。
    /// UITableView には対話的な移動の仕組みが無いため、行の写し絵を
    /// 指に付いてこさせ、越えた行と入れ替える形で並べ替える。
    @objc private func hashtagRowLongPressed(
        _ recognizer: UILongPressGestureRecognizer
    ) {
        let location = recognizer.location(in: hashtagListTableView)
        switch recognizer.state {
        case .began:
            guard location.x >= hashtagListTableView.bounds.width - 52,
                  let indexPath = hashtagListTableView.indexPathForRow(at: location),
                  let cell = hashtagListTableView.cellForRow(at: indexPath),
                  let snapshot = cell.snapshotView(afterScreenUpdates: true)
            else { return }
            hashtagReorderIndexPath = indexPath
            hashtagReorderCell = cell
            hashtagReorderTouchOffsetY = location.y - cell.frame.minY
            snapshot.frame = cell.frame
            snapshot.alpha = 0.85
            hashtagListTableView.addSubview(snapshot)
            hashtagReorderSnapshot = snapshot
            cell.alpha = 0
        case .changed:
            guard let snapshot = hashtagReorderSnapshot,
                  let current = hashtagReorderIndexPath
            else { return }
            snapshot.frame.origin.y = location.y - hashtagReorderTouchOffsetY
            if let target = hashtagListTableView.indexPathForRow(at: location),
               target != current,
               hashtagListItems.indices.contains(target.row) {
                let item = hashtagListItems.remove(at: current.row)
                hashtagListItems.insert(item, at: target.row)
                hashtagListTableView.moveRow(at: current, to: target)
                hashtagReorderIndexPath = target
            }
        case .ended:
            finishHashtagReorder(save: true)
        default:
            finishHashtagReorder(save: true)
        }
    }

    /// 並べ替えの後片付け。写し絵を元の行の位置へ戻して消し、行の
    /// 見た目を戻す。並びはその都度控えへも書き戻す。
    private func finishHashtagReorder(save: Bool) {
        guard let snapshot = hashtagReorderSnapshot,
              let indexPath = hashtagReorderIndexPath
        else { return }
        hashtagReorderSnapshot = nil
        hashtagReorderIndexPath = nil
        let cell = hashtagReorderCell
        hashtagReorderCell = nil
        let targetFrame = hashtagListTableView.rectForRow(at: indexPath)
        UIView.animate(withDuration: 0.2, animations: {
            snapshot.frame = targetFrame
        }, completion: { _ in
            snapshot.removeFromSuperview()
            cell?.alpha = 1
        })
        if save { saveHashtagListItems() }
    }

    /// 投稿ボタン。送る前に、内容を確認するダイアログを挟む
    /// (本家は即送信だが、アプリでは見直せる形にする)。送信先は
    /// 押した時点で固定し、送信中に切り替えても、この送信の
    /// 宛先と知らせは変えない (本家と同じ考え方)。
    @objc private func postTapped() {
        guard let account = selectedAccount, !isPosting else { return }
        let text = composedTweetText()
        guard !text.isEmpty || !selectedCaptures.isEmpty else { return }
        let toTwitter = shouldPostToTwitter
        let toBluesky = shouldPostToBluesky
        guard toTwitter || toBluesky else { return }
        var message = text
        if !selectedCaptures.isEmpty {
            message += "\n(キャプチャ \(selectedCaptures.count) 枚を添付します)"
        }
        let title: String
        let actionTitle: String
        if toTwitter, toBluesky {
            title = "この内容で Twitter と Bluesky に投稿しますか？"
            actionTitle = "投稿する"
        } else if toBluesky {
            title = "この内容でポストしますか？"
            actionTitle = "ポストする"
        } else {
            title = "この内容でツイートしますか？"
            actionTitle = "ツイートする"
        }
        let alert = UIAlertController(
            title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: actionTitle, style: .default) { [weak self] _ in
            self?.sendPosts(
                account: account, text: text,
                toTwitter: toTwitter, toBluesky: toBluesky)
        })
        owningViewController?.present(alert, animated: true)
    }

    /// 1サービス分の送信結果。同時投稿の知らせを作るための材料で、
    /// detail は失敗のときに理由として出す文。
    private struct PostOutcome {
        let isSuccess: Bool
        let detail: String
    }

    /// 同時投稿の結果1件分 (サービス名つき)。
    private struct ServiceOutcome {
        let service: String
        let outcome: PostOutcome
    }

    /// 確認を終えた投稿を、固定した送信先へ送る。
    private func sendPosts(account: PanelAccount, text: String,
                           toTwitter: Bool, toBluesky: Bool) {
        isPosting = true
        updateFormState()
        let imageDatas: [Data] = selectedCaptures.compactMap { record in
            guard let url = CaptureLibraryStore.shared.fileURL(for: record) else { return nil }
            return try? Data(contentsOf: url)
        }
        Task { [weak self] in
            guard let self else { return }
            if toTwitter, toBluesky,
               let screenName = account.twitterScreenName,
               let handle = account.blueskyHandle {
                await self.sendToBothServices(
                    screenName: screenName, handle: handle,
                    text: text, imageDatas: imageDatas)
            } else if toTwitter, let screenName = account.twitterScreenName {
                await self.sendToTwitterOnly(
                    screenName: screenName, text: text, imageDatas: imageDatas)
            } else if toBluesky, let handle = account.blueskyHandle {
                await self.sendToBlueskyOnly(
                    handle: handle, text: text, imageDatas: imageDatas)
            }
            self.isPosting = false
            self.updateFormState()
        }
    }

    /// Twitter だけへ送る。作法は従来どおり (実れば知らせ、失敗は
    /// 理由のダイアログ)。
    private func sendToTwitterOnly(screenName: String, text: String,
                                   imageDatas: [Data]) async {
        do {
            let result = try await APIClient.shared.postTweet(
                screenName: screenName, text: text, imageDatas: imageDatas)
            if result.is_success {
                finishSuccessfulPost(
                    detail: result.detail, fallback: "ツイートしました。")
            } else {
                showErrorAlert(
                    result.detail.isEmpty ? "ツイートできませんでした。" : result.detail)
            }
        } catch {
            showErrorAlert("ツイートできませんでした。通信状態を確かめてください。")
        }
    }

    /// Bluesky だけへ送る (Twitter だけのときと同じ作法)。
    private func sendToBlueskyOnly(handle: String, text: String,
                                   imageDatas: [Data]) async {
        do {
            let result = try await APIClient.shared.postBlueskyPost(
                handle: handle, text: text, imageDatas: imageDatas)
            if result.is_success {
                finishSuccessfulPost(
                    detail: result.detail, fallback: "ポストしました。")
            } else {
                showErrorAlert(
                    result.detail.isEmpty ? "ポストできませんでした。" : result.detail)
            }
        } catch {
            showErrorAlert("ポストできませんでした。通信状態を確かめてください。")
        }
    }

    /// 送信が実ったときの後片付け (本文と添付を空にし、タイムラインを
    /// 開いていれば取り直す)。
    private func finishSuccessfulPost(detail: String, fallback: String) {
        tweetTextView.text = ""
        selectedCaptures = []
        captureGrid.reloadData()
        onNotice?(detail.isEmpty ? fallback : detail)
        if mode == .timeline {
            fetchTimeline(reset: true)
        }
    }

    /// Twitter と Bluesky へ同時投稿する。各サービスへ独立して
    /// 送るため、片方が失敗してももう片方の結果は残る (本家と同じ)。
    /// 知らせは、両方の結果が短時間 (2秒) のうちに揃えば1つに
    /// まとめ、片方が遅ければ先に返った方から知らせる (本家の
    /// 待ち合わせと同じ考え方)。
    private func sendToBothServices(screenName: String, handle: String,
                                    text: String, imageDatas: [Data]) async {
        var outcomes: [ServiceOutcome] = []
        await withTaskGroup(of: ServiceOutcome?.self) { group in
            group.addTask { [weak self] in
                guard let self else { return nil }
                return ServiceOutcome(
                    service: "Twitter",
                    outcome: await self.postOutcomeToTwitter(
                        screenName: screenName, text: text,
                        imageDatas: imageDatas))
            }
            group.addTask { [weak self] in
                guard let self else { return nil }
                return ServiceOutcome(
                    service: "Bluesky",
                    outcome: await self.postOutcomeToBluesky(
                        handle: handle, text: text, imageDatas: imageDatas))
            }
            guard let firstWrapped = await group.next(),
                  let first = firstWrapped else { return }
            outcomes.append(first)
            // 待ち合わせの打ち切り (2秒)。先に nil が返れば、
            // もう片方は待たずに知らせる。
            group.addTask {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                return nil
            }
            if let secondWrapped = await group.next(),
               let second = secondWrapped {
                outcomes.append(second)
                group.cancelAll()
                notifyMergedPostResults(outcomes)
            } else {
                notifySinglePostResult(first)
                if let lastWrapped = await group.next(),
                   let last = lastWrapped {
                    outcomes.append(last)
                    notifySinglePostResult(last)
                }
            }
        }
        // 実った分が1つでもあれば、本文と添付を空にする
        // (両方とも失敗したときは、直せるように残す)。
        if outcomes.contains(where: { $0.outcome.isSuccess }) {
            tweetTextView.text = ""
            selectedCaptures = []
            captureGrid.reloadData()
            if mode == .timeline {
                fetchTimeline(reset: true)
            }
        }
    }

    /// Twitter へ送り、結果を PostOutcome に整える。
    private func postOutcomeToTwitter(screenName: String, text: String,
                                      imageDatas: [Data]) async -> PostOutcome {
        do {
            let result = try await APIClient.shared.postTweet(
                screenName: screenName, text: text, imageDatas: imageDatas)
            if result.is_success {
                return PostOutcome(isSuccess: true, detail: "")
            }
            return PostOutcome(
                isSuccess: false,
                detail: result.detail.isEmpty
                    ? "Twitter へのツイートに失敗しました。" : result.detail)
        } catch {
            return PostOutcome(
                isSuccess: false,
                detail: "Twitter へのツイートに失敗しました。")
        }
    }

    /// Bluesky へ送り、結果を PostOutcome に整える。
    private func postOutcomeToBluesky(handle: String, text: String,
                                      imageDatas: [Data]) async -> PostOutcome {
        do {
            let result = try await APIClient.shared.postBlueskyPost(
                handle: handle, text: text, imageDatas: imageDatas)
            if result.is_success {
                return PostOutcome(isSuccess: true, detail: "")
            }
            return PostOutcome(
                isSuccess: false,
                detail: result.detail.isEmpty
                    ? "Bluesky へのポストに失敗しました。" : result.detail)
        } catch {
            return PostOutcome(
                isSuccess: false,
                detail: "Bluesky へのポストに失敗しました。")
        }
    }

    /// 同時投稿の片方だけの結果を知らせる (本家の単体の知らせと
    /// 同じ文: 成功は統一文、失敗は理由の文)。
    private func notifySinglePostResult(_ item: ServiceOutcome) {
        if item.outcome.isSuccess {
            onNotice?(item.service == "Twitter"
                ? "Twitter にツイートしました。" : "Bluesky にポストしました。")
        } else {
            onNotice?(item.outcome.detail)
        }
    }

    /// 同時投稿の両方の結果を、1つの知らせにまとめて出す
    /// (本家の formatMergedTweetPostNotification と同じ文)。
    private func notifyMergedPostResults(_ outcomes: [ServiceOutcome]) {
        let twitter = outcomes.first { $0.service == "Twitter" }?.outcome
        let bluesky = outcomes.first { $0.service == "Bluesky" }?.outcome
        guard let twitter, let bluesky else { return }
        if twitter.isSuccess, bluesky.isSuccess {
            onNotice?("Twitter と Bluesky に同時ツイートしました。")
        } else if bluesky.isSuccess {
            onNotice?("Bluesky にポストしました。Twitter へのツイートは失敗しました。(\(twitter.detail))")
        } else if twitter.isSuccess {
            onNotice?("Twitter にツイートしました。Bluesky へのポストは失敗しました。(\(bluesky.detail))")
        } else {
            onNotice?("Twitter と Bluesky へのツイートに失敗しました。(\(twitter.detail) / \(bluesky.detail))")
        }
    }

    private func showErrorAlert(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        owningViewController?.present(alert, animated: true)
    }

    /// この部品を持っている画面 (ダイアログの出し先)。
    private var owningViewController: UIViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let viewController = current as? UIViewController {
                return viewController
            }
            responder = current.next
        }
        return nil
    }

    // MARK: 連携の保ち

    /// 本家と同じく、連携の保ち (keep-alive) を数分おきに送る。
    /// パネルが開いている間だけ回す。保ちは Twitter 側だけの
    /// 仕組みなので、Bluesky のみの選択のときは回さない (本家も、
    /// Twitter のアカウントが無い選択では保ちを送らない)。
    private func restartKeepAlive() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        guard isActive, accountsState == .ready,
              selectedAccount?.twitterScreenName != nil else { return }
        keepAliveTimer = Timer.scheduledTimer(
            withTimeInterval: 240, repeats: true) { [weak self] _ in
            guard let self,
                  let screenName = self.selectedAccount?.twitterScreenName else { return }
            Task { await APIClient.shared.keepAliveTwitter(screenName: screenName) }
        }
    }

    // MARK: 画像の読み込み

    /// 外部の画像 (利用者のアイコン・ツイートの画像) を取る。
    /// 取れたら渡された場所へ出す。失敗したら何もしない。
    static func loadExternalImage(urlString: String, into imageView: UIImageView) {
        // 使い回しのセルで、前の行の画像が遅れて出ないよう、
        // 受け先に今の URL を控えて照合する。
        imageView.accessibilityIdentifier = urlString
        if let cached = imageCache.object(forKey: urlString as NSString) {
            imageView.image = cached
            return
        }
        guard let url = URL(string: urlString) else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data, let image = UIImage(data: data) else { return }
            imageCache.setObject(image, forKey: urlString as NSString)
            DispatchQueue.main.async {
                if imageView.accessibilityIdentifier == urlString {
                    imageView.image = image
                }
            }
        }.resume()
    }
}

// MARK: - 表 (ツイート一覧)

extension TwitterPanelView: UITableViewDataSource, UITableViewDelegate {

    private var currentTweets: [Tweet] {
        mode == .timeline ? timelineTweets : searchTweets
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if tableView === hashtagListTableView {
            return hashtagListItems.count
        }
        return currentTweets.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if tableView === hashtagListTableView {
            let cell = tableView.dequeueReusableCell(
                withIdentifier: HashtagRowCell.reuseIdentifier, for: indexPath)
                as! HashtagRowCell
            guard hashtagListItems.indices.contains(indexPath.row) else { return cell }
            let item = hashtagListItems[indexPath.row]
            cell.configure(text: item.text, editing: item.editing)
            cell.onEditToggle = { [weak self] in
                self?.toggleHashtagItemEditing(id: item.id)
            }
            cell.onDelete = { [weak self] in
                self?.deleteHashtagItem(id: item.id)
            }
            cell.onTextChanged = { [weak self] text in
                self?.hashtagItemTextChanged(id: item.id, text: text)
            }
            return cell
        }
        guard currentTweets.indices.contains(indexPath.row) else {
            return UITableViewCell()
        }
        let cell = tableView.dequeueReusableCell(
            withIdentifier: TweetCell.reuseIdentifier, for: indexPath) as! TweetCell
        let tweet = currentTweets[indexPath.row]
        cell.configure(with: tweet)
        cell.onReaction = { [weak self] kind, on in
            guard let self, let account = self.selectedAccount else { return }
            // 反応は、表示している投稿の出どころのサービスへ送る
            // (本家の Tweet.vue と同じ)。選んでいるアカウントが
            // そのサービスを扱えない場合は、警告を出してセルの
            // 表示を戻す。
            let isBlueskyPost = (tweet.displayed.source ?? "Twitter") == "Bluesky"
            if isBlueskyPost, account.blueskyHandle == nil {
                self.onNotice?("Bluesky 投稿を操作するには、Bluesky アカウントまたは紐付けアカウントを選択してください。")
                self.tableView.reloadData()
                return
            }
            if !isBlueskyPost, account.twitterScreenName == nil {
                self.onNotice?("Twitter 投稿を操作するには、Twitter アカウントまたは紐付けアカウントを選択してください。")
                self.tableView.reloadData()
                return
            }
            Task {
                let result: TwitterAPIResult?
                if isBlueskyPost, let handle = account.blueskyHandle {
                    result = try? await APIClient.shared.setBlueskyReaction(
                        handle: handle, postID: tweet.displayed.id,
                        kind: kind, on: on)
                } else if let screenName = account.twitterScreenName {
                    result = try? await APIClient.shared.setTwitterReaction(
                        screenName: screenName, tweetID: tweet.displayed.id,
                        kind: kind, on: on)
                } else {
                    result = nil
                }
                if let result, !result.is_success, !result.detail.isEmpty {
                    self.onNotice?(result.detail)
                }
            }
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard tableView === hashtagListTableView,
              hashtagListItems.indices.contains(indexPath.row) else { return }
        // 編集中でない行を押すと、その内容がハッシュタグ欄へ入り
        // (置き換え)、リストは閉じる (本家と同じ)。別の行を編集中
        // なら、先にその編集を終える。編集中の行自体は、入力欄が
        // 触れるため、ここには来ない。
        if let editingIndex = hashtagListItems.firstIndex(where: { $0.editing }) {
            if editingIndex == indexPath.row { return }
            toggleHashtagItemEditing(id: hashtagListItems[editingIndex].id)
        }
        hashtagField.text = hashtagListItems[indexPath.row].text
        updateFormState()
        closeHashtagList()
    }

    func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        tableView === hashtagListTableView
    }

    func tableView(_ tableView: UITableView,
                   moveRowAt sourceIndexPath: IndexPath,
                   to destinationIndexPath: IndexPath) {
        guard tableView === hashtagListTableView,
              hashtagListItems.indices.contains(sourceIndexPath.row) else { return }
        let item = hashtagListItems.remove(at: sourceIndexPath.row)
        hashtagListItems.insert(item, at: destinationIndexPath.row)
        saveHashtagListItems()
    }
}

// MARK: - キャプチャの選択肢

extension TwitterPanelView: UICollectionViewDataSource, UICollectionViewDelegate,
    UICollectionViewDelegateFlowLayout {

    func collectionView(
        _ collectionView: UICollectionView, numberOfItemsInSection section: Int
    ) -> Int {
        captureChoices.count
    }

    func collectionView(
        _ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CapturePickCell.reuseIdentifier, for: indexPath)
            as! CapturePickCell
        guard captureChoices.indices.contains(indexPath.item) else { return cell }
        let record = captureChoices[indexPath.item]
        let order = selectedCaptures.firstIndex { $0.id == record.id }
        cell.configure(record: record, selectionOrder: order.map { $0 + 1 })
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath
    ) {
        guard captureChoices.indices.contains(indexPath.item) else { return }
        let record = captureChoices[indexPath.item]
        if let index = selectedCaptures.firstIndex(where: { $0.id == record.id }) {
            selectedCaptures.remove(at: index)
        } else {
            guard selectedCaptures.count < 4 else {
                onNotice?("キャプチャは4枚まで添付できます。")
                return
            }
            selectedCaptures.append(record)
        }
        captureGrid.reloadData()
        updateFormState()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let width = (collectionView.bounds.width - 24 - 12) / 3
        return CGSize(width: width, height: width * 0.62)
    }
}

// MARK: - 入力欄の受け口

extension TwitterPanelView: UITextFieldDelegate, UITextViewDelegate {

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === searchField {
            textField.resignFirstResponder()
            runSearch(reset: true)
            return false
        }
        textField.resignFirstResponder()
        return true
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        // 本家と同じく、投稿フォームに触れたらハッシュタグの
        // リストは閉じる。
        if textField === hashtagField {
            closeHashtagList()
        }
        updateFormFocusRing()
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        updateFormFocusRing()
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        closeHashtagList()
        updateFormFocusRing()
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        updateFormFocusRing()
    }

    func textViewDidChange(_ textView: UITextView) {
        updateFormState()
    }

    /// 本家と同じく、ハッシュタグ欄か本文に触れている間は、
    /// 投稿フォームのカードに青い輪を付ける。
    private func updateFormFocusRing() {
        let focused = hashtagField.isFirstResponder || tweetTextView.isFirstResponder
        formCard.layer.borderWidth = focused ? 2 : 0
        formCard.layer.borderColor = AppPalette.twitter
            .withAlphaComponent(0.6).cgColor
    }
}

/// 投稿ボタン。本家の tweet-button と同じ: 地は Twitter の青、
/// Bluesky だけへ送るときは Bluesky の青で文は「ポスト」、同時
/// 投稿のときは2色の段々。サービスの絵と文を中央に並べる。
/// 無効のときは本家と同じく薄く (不透明度 0.6) する。
private final class PostButton: UIButton {

    enum Style {
        case twitter
        case bluesky
        case both
    }

    var style: Style = .twitter {
        didSet { refreshAppearance() }
    }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.6 }
    }

    private let gradientLayer = CAGradientLayer()
    private let twitterIconView = UIImageView()
    private let blueskyIconView = UIImageView()
    private let titleTextLabel = UILabel()
    private var twitterIconSize: NSLayoutConstraint?
    private var blueskyIconSize: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 8
        clipsToBounds = true
        gradientLayer.colors = [
            AppPalette.twitter.cgColor, AppPalette.bluesky.cgColor]
        gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.insertSublayer(gradientLayer, at: 0)
        twitterIconView.image = UIImage.bundledTemplateIcon(
            named: "ic_fa_twitter", pointSize: 14, fallbackSystemName: "paperplane")
        twitterIconView.tintColor = .white
        twitterIconView.contentMode = .scaleAspectFit
        twitterIconView.isUserInteractionEnabled = false
        blueskyIconView.image = UIImage.bundledTemplateIcon(
            named: "ic_si_bluesky", pointSize: 14, fallbackSystemName: "globe")
        blueskyIconView.tintColor = .white
        blueskyIconView.contentMode = .scaleAspectFit
        blueskyIconView.isUserInteractionEnabled = false
        titleTextLabel.font = .scaledSystemFont(ofSize: 12.5, weight: .bold)
        titleTextLabel.textColor = .white
        titleTextLabel.isUserInteractionEnabled = false
        let inner = UIStackView(arrangedSubviews: [
            twitterIconView, blueskyIconView, titleTextLabel])
        inner.axis = .horizontal
        inner.alignment = .center
        inner.spacing = 4
        inner.isUserInteractionEnabled = false
        inner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(inner)
        twitterIconSize = twitterIconView.widthAnchor.constraint(equalToConstant: 16)
        blueskyIconSize = blueskyIconView.widthAnchor.constraint(equalToConstant: 15)
        NSLayoutConstraint.activate([
            inner.centerXAnchor.constraint(equalTo: centerXAnchor),
            inner.centerYAnchor.constraint(equalTo: centerYAnchor),
            twitterIconSize!,
            twitterIconView.heightAnchor.constraint(
                equalTo: twitterIconView.widthAnchor),
            blueskyIconSize!,
            blueskyIconView.heightAnchor.constraint(
                equalTo: blueskyIconView.widthAnchor),
        ])
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradientLayer.frame = bounds
    }

    private func refreshAppearance() {
        switch style {
        case .twitter:
            backgroundColor = AppPalette.twitter
            gradientLayer.isHidden = true
            twitterIconView.isHidden = false
            blueskyIconView.isHidden = true
            twitterIconSize?.constant = 16
            titleTextLabel.text = "ツイート"
        case .bluesky:
            backgroundColor = AppPalette.bluesky
            gradientLayer.isHidden = true
            twitterIconView.isHidden = true
            blueskyIconView.isHidden = false
            blueskyIconSize?.constant = 15
            titleTextLabel.text = "ポスト"
        case .both:
            backgroundColor = .clear
            gradientLayer.isHidden = false
            twitterIconView.isHidden = false
            blueskyIconView.isHidden = false
            twitterIconSize?.constant = 13.5
            blueskyIconSize?.constant = 13.5
            titleTextLabel.text = "ツイート"
        }
        accessibilityLabel = titleTextLabel.text
    }
}

/// ハッシュタグの保存リストの行。本家の行の並び (文の入力欄・
/// 編集ボタン (鉛筆⇔チェック)・削除ボタン・並べ替えの取っ手) に
/// 合わせる。編集中でないときは入力欄を触れなくし、行を押す
/// 操作は表側 (didSelectRowAt) へ任せる。
private final class HashtagRowCell: UITableViewCell, UITextFieldDelegate {
    static let reuseIdentifier = "HashtagRowCell"

    var onEditToggle: (() -> Void)?
    var onDelete: (() -> Void)?
    var onTextChanged: ((String) -> Void)?

    private let hashtagTextField = UITextField()
    private let editButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private let handleView = UIImageView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = AppPalette.pressed
        contentView.backgroundColor = AppPalette.pressed
        hashtagTextField.font = .scaledSystemFont(ofSize: 12.5)
        hashtagTextField.textColor = AppPalette.twitterLighten2
        hashtagTextField.layer.cornerRadius = 8
        hashtagTextField.autocorrectionType = .no
        hashtagTextField.returnKeyType = .done
        hashtagTextField.delegate = self
        hashtagTextField.addTarget(
            self, action: #selector(textChanged), for: .editingChanged)
        editButton.addTarget(
            self, action: #selector(editTapped), for: .touchUpInside)
        deleteButton.setImage(
            UIImage(systemName: "trash",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)),
            for: .normal)
        deleteButton.tintColor = AppPalette.metaText
        deleteButton.accessibilityLabel = "削除する"
        deleteButton.addTarget(
            self, action: #selector(deleteTapped), for: .touchUpInside)
        handleView.image = UIImage(
            systemName: "line.3.horizontal",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15))
        handleView.tintColor = AppPalette.metaText
        handleView.contentMode = .center
        for view in [hashtagTextField, editButton, deleteButton, handleView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            hashtagTextField.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor, constant: 4),
            hashtagTextField.centerYAnchor.constraint(
                equalTo: contentView.centerYAnchor),
            editButton.leadingAnchor.constraint(
                equalTo: hashtagTextField.trailingAnchor, constant: 4),
            editButton.centerYAnchor.constraint(
                equalTo: contentView.centerYAnchor),
            editButton.widthAnchor.constraint(equalToConstant: 36),
            editButton.topAnchor.constraint(equalTo: contentView.topAnchor),
            editButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            deleteButton.leadingAnchor.constraint(
                equalTo: editButton.trailingAnchor),
            deleteButton.centerYAnchor.constraint(
                equalTo: contentView.centerYAnchor),
            deleteButton.widthAnchor.constraint(equalToConstant: 36),
            deleteButton.topAnchor.constraint(equalTo: contentView.topAnchor),
            deleteButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            handleView.leadingAnchor.constraint(
                equalTo: deleteButton.trailingAnchor),
            handleView.trailingAnchor.constraint(
                equalTo: contentView.trailingAnchor, constant: -2),
            handleView.centerYAnchor.constraint(
                equalTo: contentView.centerYAnchor),
            handleView.widthAnchor.constraint(equalToConstant: 30),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String, editing: Bool) {
        if hashtagTextField.text != text {
            hashtagTextField.text = text
        }
        hashtagTextField.isEnabled = editing
        // 編集中は本家と同じく、入力欄に青い輪を付ける。
        hashtagTextField.layer.borderWidth = editing ? 2 : 0
        hashtagTextField.layer.borderColor = AppPalette.twitter
            .withAlphaComponent(0.6).cgColor
        editButton.setImage(
            UIImage(systemName: editing ? "checkmark" : "pencil",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)),
            for: .normal)
        editButton.tintColor = editing ? AppPalette.accent : AppPalette.metaText
        editButton.accessibilityLabel = editing ? "編集を終える" : "編集する"
    }

    func focusTextField() {
        hashtagTextField.becomeFirstResponder()
    }

    @objc private func textChanged() {
        onTextChanged?(hashtagTextField.text ?? "")
    }

    @objc private func editTapped() {
        onEditToggle?()
    }

    @objc private func deleteTapped() {
        onDelete?()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        onEditToggle?()
        return false
    }
}

/// ツイート1件の行。本家のツイートの並び (リツイートの出所、
/// アイコンと名前と時刻、本文、画像、引用、リツイートと
/// お気に入りのボタン) に合わせる。
private final class TweetCell: UITableViewCell {
    static let reuseIdentifier = "TweetCell"

    var onReaction: ((_ kind: String, _ on: Bool) -> Void)?

    private let retweetLabel = UILabel()
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let screenNameLabel = UILabel()
    private let timeLabel = UILabel()
    private let bodyLabel = UILabel()
    private let imagesStack = UIStackView()
    private let quoteView = UIView()
    private let quoteLabel = UILabel()
    private let retweetButton = UIButton(type: .system)
    private let favoriteButton = UIButton(type: .system)
    private var tweet: Tweet?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none

        retweetLabel.font = .scaledSystemFont(ofSize: 11)
        retweetLabel.textColor = AppPalette.metaText
        iconView.layer.cornerRadius = 20
        iconView.clipsToBounds = true
        iconView.backgroundColor = AppPalette.placeholder
        iconView.contentMode = .scaleAspectFill
        nameLabel.font = .scaledSystemFont(ofSize: 13, weight: .bold)
        nameLabel.textColor = AppPalette.text
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        screenNameLabel.font = .scaledSystemFont(ofSize: 12)
        screenNameLabel.textColor = AppPalette.metaText
        timeLabel.font = .scaledSystemFont(ofSize: 11)
        timeLabel.textColor = AppPalette.metaText
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        bodyLabel.font = .scaledSystemFont(ofSize: 13.5)
        bodyLabel.textColor = AppPalette.text
        bodyLabel.numberOfLines = 0
        imagesStack.axis = .horizontal
        imagesStack.spacing = 4
        imagesStack.distribution = .fillEqually
        quoteView.backgroundColor = AppPalette.panel
        quoteView.layer.cornerRadius = 8
        quoteView.layer.borderWidth = 1
        quoteView.layer.borderColor = AppPalette.pressed.cgColor
        quoteLabel.font = .scaledSystemFont(ofSize: 12)
        quoteLabel.textColor = AppPalette.metaText
        quoteLabel.numberOfLines = 3
        quoteLabel.translatesAutoresizingMaskIntoConstraints = false
        quoteView.addSubview(quoteLabel)
        NSLayoutConstraint.activate([
            quoteLabel.topAnchor.constraint(equalTo: quoteView.topAnchor, constant: 6),
            quoteLabel.leadingAnchor.constraint(equalTo: quoteView.leadingAnchor, constant: 8),
            quoteLabel.trailingAnchor.constraint(equalTo: quoteView.trailingAnchor, constant: -8),
            quoteLabel.bottomAnchor.constraint(equalTo: quoteView.bottomAnchor, constant: -6),
        ])

        for button in [retweetButton, favoriteButton] {
            button.titleLabel?.font = .scaledSystemFont(ofSize: 12)
            button.setTitleColor(AppPalette.metaText, for: .normal)
        }
        retweetButton.setImage(
            UIImage.bundledTemplateIcon(
                named: "ic_fa_retweet", pointSize: 15, fallbackSystemName: "arrow.2.squarepath"),
            for: .normal)
        favoriteButton.setImage(
            UIImage.bundledTemplateIcon(
                named: "ic_fa_heart", pointSize: 14, fallbackSystemName: "heart"),
            for: .normal)
        retweetButton.addTarget(self, action: #selector(retweetTapped), for: .touchUpInside)
        favoriteButton.addTarget(self, action: #selector(favoriteTapped), for: .touchUpInside)

        let nameRow = UIStackView(arrangedSubviews: [
            nameLabel, screenNameLabel, UIView(), timeLabel,
        ])
        nameRow.axis = .horizontal
        nameRow.alignment = .center
        nameRow.spacing = 6
        let actionRow = UIStackView(arrangedSubviews: [retweetButton, favoriteButton, UIView()])
        actionRow.axis = .horizontal
        actionRow.spacing = 24
        let textStack = UIStackView(arrangedSubviews: [
            retweetLabel, nameRow, bodyLabel, imagesStack, quoteView, actionRow,
        ])
        textStack.axis = .vertical
        textStack.spacing = 4
        let mainRow = UIStackView(arrangedSubviews: [iconView, textStack])
        mainRow.axis = .horizontal
        mainRow.alignment = .top
        mainRow.spacing = 10
        mainRow.isLayoutMarginsRelativeArrangement = true
        mainRow.layoutMargins = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        mainRow.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(mainRow)
        NSLayoutConstraint.activate([
            mainRow.topAnchor.constraint(equalTo: contentView.topAnchor),
            mainRow.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mainRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mainRow.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 40),
            iconView.heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        tweet = nil
        onReaction = nil
        iconView.image = nil
    }

    func configure(with tweet: Tweet) {
        self.tweet = tweet
        let displayed = tweet.displayed
        if tweet.retweeted_tweet != nil {
            retweetLabel.text = "\(tweet.user.name) さんがリツイートしました"
            retweetLabel.isHidden = false
        } else {
            retweetLabel.text = nil
            retweetLabel.isHidden = true
        }
        nameLabel.text = displayed.user.name
        screenNameLabel.text = "@\(displayed.user.screen_name)"
        if let date = displayed.createdDate {
            let formatter = DateFormatter()
            formatter.dateFormat = "MM/dd HH:mm:ss"
            timeLabel.text = formatter.string(from: date)
        } else {
            timeLabel.text = nil
        }
        bodyLabel.text = Self.unescape(displayed.text)
        TwitterPanelView.loadExternalImage(
            urlString: displayed.user.icon_url, into: iconView)
        // 画像は最大4枚まで横に並べる。
        for arranged in imagesStack.arrangedSubviews {
            imagesStack.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        let imageURLs = displayed.image_urls ?? []
        imagesStack.isHidden = imageURLs.isEmpty
        for urlString in imageURLs.prefix(4) {
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = 8
            imageView.backgroundColor = AppPalette.placeholder
            imageView.heightAnchor.constraint(equalToConstant: 72).isActive = true
            TwitterPanelView.loadExternalImage(urlString: urlString, into: imageView)
            imagesStack.addArrangedSubview(imageView)
        }
        if let quoted = displayed.quoted_tweet {
            quoteLabel.text = "\(quoted.user.name) @\(quoted.user.screen_name)\n"
                + Self.unescape(quoted.text)
            quoteView.isHidden = false
        } else {
            quoteView.isHidden = true
        }
        updateReactionButtons()
    }

    private func updateReactionButtons() {
        guard let displayed = tweet?.displayed else { return }
        retweetButton.setTitle(" \(displayed.retweet_count)", for: .normal)
        favoriteButton.setTitle(" \(displayed.favorite_count)", for: .normal)
        retweetButton.tintColor = displayed.retweeted
            ? UIColor(red: 0.09, green: 0.72, blue: 0.38, alpha: 1) : AppPalette.metaText
        retweetButton.setTitleColor(retweetButton.tintColor, for: .normal)
        favoriteButton.tintColor = displayed.favorited
            ? AppPalette.accent : AppPalette.metaText
        favoriteButton.setTitleColor(favoriteButton.tintColor, for: .normal)
    }

    @objc private func retweetTapped() {
        guard let tweet else { return }
        let on = !tweet.displayed.retweeted
        // 表示は先に切り替え、失敗の文は呼び出し側のお知らせに任せる
        // (本家も押した時点で見た目を切り替える)。
        self.tweet = tweet.withReaction(retweeted: on)
        updateReactionButtons()
        onReaction?("retweet", on)
    }

    @objc private func favoriteTapped() {
        guard let tweet else { return }
        let on = !tweet.displayed.favorited
        self.tweet = tweet.withReaction(favorited: on)
        updateReactionButtons()
        onReaction?("favorite", on)
    }

    /// HTML の実体参照を戻す (サーバーの返す本文に含まれる分)。
    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

/// キャプチャの選択肢1つの絵。選ばれているものには順番の数を出す。
private final class CapturePickCell: UICollectionViewCell {
    static let reuseIdentifier = "CapturePickCell"

    private let imageView = UIImageView()
    private let orderBadge = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 8
        imageView.backgroundColor = AppPalette.placeholder
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)
        orderBadge.font = .scaledSystemFont(ofSize: 12, weight: .bold)
        orderBadge.textColor = .white
        orderBadge.textAlignment = .center
        orderBadge.backgroundColor = AppPalette.accent
        orderBadge.layer.cornerRadius = 10
        orderBadge.clipsToBounds = true
        orderBadge.isHidden = true
        orderBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(orderBadge)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            orderBadge.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            orderBadge.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            orderBadge.widthAnchor.constraint(equalToConstant: 20),
            orderBadge.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageView.image = nil
        orderBadge.isHidden = true
    }

    func configure(record: CaptureRecord, selectionOrder: Int?) {
        if let url = CaptureLibraryStore.shared.fileURL(for: record),
           let data = try? Data(contentsOf: url) {
            imageView.image = UIImage(data: data)
        }
        if let selectionOrder {
            orderBadge.text = "\(selectionOrder)"
            orderBadge.isHidden = false
            contentView.layer.borderWidth = 2
            contentView.layer.borderColor = AppPalette.accent.cgColor
            contentView.layer.cornerRadius = 8
        } else {
            orderBadge.isHidden = true
            contentView.layer.borderWidth = 0
        }
    }
}

/// 局名から局のハッシュタグを引く表。本家の
/// ChannelUtils.getChannelHashtag の表と引き方 (前方一致で
/// 先に合ったもの) をそのまま写した。
enum ChannelHashtags {

    static func hashtag(forChannelName channelName: String) -> String? {
        for (name, tag) in entries where channelName.hasPrefix(name) {
            return tag
        }
        return nil
    }

    private static let entries: [(String, String)] = [
        ("NHK総合", "#nhk"),
        ("NHKEテレ", "#etv"),
        ("HBC", "#hbc"),
        ("札幌テレビ", "#stv"),
        ("HTB", "#htb"),
        ("TVh", "#tvh"),
        ("北海道文化放送", "#uhb"),
        ("RAB青森放送", "#rab"),
        ("青森朝日放送", "#aba"),
        ("ATV青森テレビ", "#atv"),
        ("テレビ岩手", "#tvi"),
        ("岩手朝日テレビ", "#iat"),
        ("IBCテレビ", "#ibc"),
        ("めんこいテレビ", "#mit"),
        ("TBCテレビ", "#tbc"),
        ("ミヤギテレビ", "#mmt"),
        ("東日本放送", "#khb"),
        ("仙台放送", "#oxtv"),
        ("ABS秋田放送", "#abs"),
        ("秋田朝日放送", "#aab"),
        ("AKT秋田テレビ", "#akt"),
        ("山形放送", "#ybc"),
        ("山形テレビ", "#yts"),
        ("TUY", "#tuy"),
        ("さくらんぼテレビ", "#say"),
        ("福島中央テレビ", "#fct"),
        ("KFB福島放送", "#kfb"),
        ("テレビユー福島", "#tuf"),
        ("FTV福島テレビ", "#ftv"),
        ("TeNY", "#TeNY"),
        ("新潟テレビ21", "#uxtv"),
        ("BSN", "#bsn"),
        ("NST", "#nst"),
        ("KNBテレビ", "#knb"),
        ("チューリップテレビ", "#tut"),
        ("富山テレビ放送", "#toyamatv"),
        ("テレビ金沢", "#tv_kanazawa"),
        ("HAB", "#hab"),
        ("MRO", "#mro"),
        ("石川テレビ", "#ishikawatv"),
        ("福井放送", "#fbc"),
        ("福井テレビ", "#fukuitv"),
        ("山梨放送", "#ybs"),
        ("UTYテレビ山梨", "#uty"),
        ("テレビ信州", "#tsb"),
        ("長野朝日放送", "#abn"),
        ("SBC信越放送", "#sbc"),
        ("長野放送", "#nbs"),
        ("Daiichi-TV", "#sdt"),
        ("静岡朝日テレビ", "#satv"),
        ("SBS", "#sbs"),
        ("テレビ静岡", "#sut"),
        ("三重テレビ", "#mietv"),
        ("ぎふチャン", "#gifuchan"),
        ("BBCびわ湖放送", "#BBC_biwako"),
        ("奈良テレビ", "#tvn"),
        ("WTV", "#telewaka"),
        ("RNC西日本テレビ", "#rnc"),
        ("瀬戸内海放送", "#ksb"),
        ("RSKテレビ", "#rsk"),
        ("TSCテレビせとうち", "#tvsetouchi"),
        ("OHK", "#ohk"),
        ("RCCテレビ", "#rcc"),
        ("広島テレビ", "#htv"),
        ("広島ホームテレビ", "#hometv"),
        ("テレビ新広島", "#tss"),
        ("日本海テレビ", "#nkt"),
        ("BSSテレビ", "#bss"),
        ("さんいん中央テレビ", "#tsk"),
        ("tysテレビ山口", "#tys"),
        ("山口放送", "#kry"),
        ("yab山口朝日", "#yab"),
        ("四国放送", "#jrt"),
        ("高知放送", "#rkc"),
        ("テレビ高知", "#kutv"),
        ("高知さんさんテレビ", "#kss"),
        ("南海放送", "#rnb"),
        ("愛媛朝日テレビ", "#eat"),
        ("あいテレビ", "#itv"),
        ("テレビ愛媛", "#ebc"),
        ("KBCテレビ", "#kbc"),
        ("RKB毎日放送", "#rkb"),
        ("FBS福岡放送", "#fbs"),
        ("TVQ九州放送", "#tvq"),
        ("テレビ西日本", "#tnc"),
        ("STSサガテレビ", "#sagatv"),
        ("NBC長崎放送", "#nbc"),
        ("長崎国際テレビ", "#nib"),
        ("NCC長崎文化放送", "#ncc"),
        ("テレビ長崎", "#ktn"),
        ("RKK熊本放送", "#rkk"),
        ("くまもと県民", "#kkt"),
        ("KAB熊本朝日放送", "#kab"),
        ("テレビ熊本", "#tku"),
        ("OBS大分放送", "#obs"),
        ("TOSテレビ大分", "#tos"),
        ("OAB大分朝日放送", "#oab"),
        ("MRT宮崎放送", "#mrt"),
        ("テレビ宮崎", "#umk"),
        ("MBC南日本放送", "#mbc"),
        ("鹿児島讀賣テレビ", "#kyt"),
        ("KKB鹿児島放送", "#kkb"),
        ("鹿児島テレビ放送", "#kts"),
        ("RBCテレビ", "#rbc"),
        ("琉球朝日放送", "#qab"),
        ("沖縄テレビ", "#otv"),
        ("日テレ", "#ntv"),
        ("読売テレビ", "#ytv"),
        ("中京テレビ", "#chukyotv"),
        ("テレビ朝日", "#tvasahi"),
        ("ABCテレビ", "#abc"),
        ("メ~テレ", "#nagoyatv"),
        ("メ〜テレ", "#nagoyatv"),
        ("TBS", "#tbs"),
        ("MBS", "#mbs"),
        ("CBC", "#cbc"),
        ("テレビ東京", "#tvtokyo"),
        ("テレ東", "#tvtokyo"),
        ("テレビ大阪", "#tvo"),
        ("テレビ愛知", "#tva"),
        ("フジテレビ", "#fujitv"),
        ("関西テレビ", "#kantele"),
        ("東海テレビ", "#tokaitv"),
        ("TOKYO MX", "#tokyomx"),
        ("tvk", "#tvk"),
        ("チバテレ", "#chibatv"),
        ("テレ玉", "#teletama"),
        ("群馬テレビ", "#gtv"),
        ("とちぎテレビ", "#tochitere"),
        ("とちテレ", "#tochitere"),
        ("サンテレビ", "#suntv"),
        ("KBS京都", "#kbs"),
        ("NHKBS1", "#nhkbs1"),
        ("NHKBSプレミアム", "#nhkbsp"),
        ("NHKBS", "#nhkbs"),
        ("BS日テレ", "#bsntv"),
        ("BS朝日", "#bsasahi"),
        ("BS-TBS", "#bstbs"),
        ("BSテレ東", "#bstvtokyo"),
        ("BSフジ", "#bsfuji"),
        ("BS10スターチャンネル", "#bs10スターチャンネル"),
        ("BS10", "#bs10"),
        ("BS11", "#bs11"),
        ("BS12", "#bs12"),
        ("BS松竹東急", "#bs260ch"),
        ("BSJapanext", "#bsjapanext"),
        ("BSよしもと", "#bsyoshimoto"),
        ("AT-X", "#at_x"),
    ]
}
