import UIKit

/// 録画一覧と下部タブバーで使う配色。Web 版 KonomiTV のテーマ定義
/// (client の vuetify.ts) の実値そのまま。
enum AppPalette {
    // [AltDesign B+YouTube hybrid] iOS system colors (light/dark follow the device setting).
    static let background = UIColor.systemGroupedBackground
    static let panel = UIColor.secondarySystemGroupedBackground
    static let pressed = UIColor.tertiarySystemFill
    static let text = UIColor.label
    static let metaText = UIColor.secondaryLabel
    static let secondaryText = UIColor.tertiaryLabel
    /// 差し色は YouTube と同じ赤 (#FF0000 系)。暗い画面でも
    /// 読めるよう、ダークモードでは少し明るい赤にする。
    /// 意味を持った標準色 (スイッチの緑など) は差し色とは別で、
    /// ここでは変えない。
    static let accent = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.27, blue: 0.22, alpha: 1)
            : UIColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1)
    }
    static let progress = accent
    static let secondary = UIColor.systemRed
    static let warning = UIColor.systemOrange
    static let recordingDot = UIColor.systemRed
    static let error = UIColor.systemRed
    static let placeholder = UIColor.systemGray5
    static let fieldBorder = UIColor.separator
    static let surfaceVariant = UIColor.systemGray
    static let twitter = UIColor(red: 0x4F / 255, green: 0x82 / 255, blue: 0xE6 / 255, alpha: 1)
    static let twitterLighten1 = UIColor(red: 0x79 / 255, green: 0x9F / 255, blue: 0xEC / 255, alpha: 1)
    static let twitterLighten2 = UIColor(red: 0x41 / 255, green: 0xA5 / 255, blue: 0xF1 / 255, alpha: 1)
    static let bluesky = UIColor(red: 0x0F / 255, green: 0x73 / 255, blue: 0xFF / 255, alpha: 1)
    static let outlineBorder = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.38)
            : UIColor.black.withAlphaComponent(0.24)
    }
    static let outlineBorderSoft = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.26)
            : UIColor.black.withAlphaComponent(0.16)
    }
    static let panelTabSelection = UIColor.tertiarySystemFill
    /// セグメント切り替えの地 (標準の UISegmentedControl の溝)。
    static let segmentedTrack = UIColor.tertiarySystemFill
    /// セグメント切り替えで選ばれている分節の地 (標準の
    /// UISegmentedControl のつまみ: 明るい側は白、濃い側はグレー)。
    static let segmentedThumb = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.39, green: 0.39, blue: 0.40, alpha: 1)
            : UIColor.white
    }
}

/// 録画番組の一覧。サーバーからは30件ずつの刻みで取り、末尾近くまで
/// スクロールしたら次の刻みを自動で読み足す (番号のページ送りは無い)。
/// 並びは Web 版と同じく、1枚の面の中に平らな行が並び、
/// 行と行の間は内側の下線で区切る形。
/// フィルタと並び替えは Web 版のスマホ縦の形に合わせ、「フィルタ」
/// ボタンから開くメニューで切り替える。ボタンは見出し行の直下の
/// 専用の行に、「選択する」のピルと並べて置く。ゴミ箱・録画結果・容量の入口は
/// この画面の上からは外し、マイページと録画予約タブへ移した。
/// 検索は Web 版のヘッダーと同じく、ロゴ帯の右端の虫眼鏡から開く欄で
/// 題名とシリーズ名をその場で絞り込む (絞り込みの扱いはフィルタと同じ)。
final class VideoListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate {
    /// 1回の取得の刻み。サーバー側の固定値 (PAGE_SIZE = 30) に合わせる。
    private static let pageSize = 30
    /// 表示状態 (並び順・両フィルタ・スクロール位置) の保存先のキー。
    /// Web 版の端末ローカル保存と同じキー名にしてある。
    private static let viewStateKey = "KonomiTV-RecordedProgramsViewState"

    private let headerView = SPHeaderView()
    /// 先頭まわり一式 (ロゴ帯・見出し行・ボタンの行) を
    /// まとめる枠。テーブルの先頭に付けて、一覧と一緒にスクロールして
    /// 流れる形にする (Web 版のスマホ縦でページ全体がスクロールする
    /// のと同じ)。グリッド表示ではコレクションの先頭に載せ替える
    /// (共用の入れ物なので、両表示で同じ並びになる)。
    private let headContainerView = UIView()
    /// 見出し行 (「録画番組一覧 ○件」だけ。ボタン類は下の行へ分けた)。
    private let listHeaderView = UIView()
    /// ボタンの行 (見出し行の直下)。左にフィルタと選択、右端に
    /// 一覧／グリッドの切り替えを置く。高さは 38 (buttonRowHeight)。
    private let buttonRowView = UIView()
    private let listTitleLabel = UILabel()
    private let countLabel = UILabel()
    /// 録画ホームから押し込まれたときだけ見出し行の左端に出す戻る印。
    /// 先頭画面として開かれたときは出さない。
    private let listBackButton = RippleButton()
    /// 見出しの左端の制約。戻る印を出すときは、その分だけ右へずらす。
    private var listTitleLeadingConstraint: NSLayoutConstraint?
    /// 録画ホームから入った画面かどうか。ホームから入ったときは、
    /// 保存しておいたスクロール位置を持ち込まず先頭
    /// から始め、見出し行に戻る印を出す。タブの先頭画面として
    /// 開かれたとき (従来の入口) は、表示状態の復元は従来どおり。
    private let startsAtFirstPage: Bool
    /// 録画ホームの検索から入ったかどうか。開いた直後に検索欄を
    /// 開いた状態にする (一度開いたら false に戻す)。
    private var opensSearchOnAppear: Bool
    private let filterButton = RippleButton()
    /// フィルタボタン右上の、ON になっているフィルタの件数の印。
    private let filterBadgeLabel = UILabel()
    /// フィルタのボタンの置き場所の制約 (見出し行の右端)。
    private var filterInButtonRowConstraints: [NSLayoutConstraint] = []
    /// フィルタの印の制約。ボタンと一緒に付けるため、組にして持つ。
    private var filterBadgeConstraints: [NSLayoutConstraint] = []
    /// 検索の入り口 (虫眼鏡のボタン)。Web 版のヘッダーと同じく、ロゴ帯の
    /// 右端に置く。この画面だけの部品なので、共通のロゴ帯 (SPHeaderView)
    /// には足さず、先頭まわり一式の上に重ねる。
    private let searchButton = RippleButton()
    /// 開いた検索欄。ロゴ帯の行全体を覆う形で出す (Web 版のヘッダーが
    /// 検索中は欄だけの姿になるのと同じ)。中身は虫眼鏡の印・入力欄・
    /// 閉じる印 (×)。
    private let searchBarView = UIView()
    private let searchIconView = UIImageView()
    private let searchField = UITextField()
    private let searchCloseButton = RippleButton()
    /// 検索欄が開いているか。
    private var isSearchBarOpen = false
    /// 検索中に画面左端から右へなぞると検索を閉じるための受け口。
    /// 一覧の縦スクロールとはぶつからない形 (画面端からの横の動き)。
    private let searchEdgePanGesture = UIScreenEdgePanGestureRecognizer()
    /// ログイン中の利用者が管理者かどうか。カードの
    /// 「⋮」ボタンのメニューの「ゴミ箱に移動する」の出し分けに使う
    /// (Web 版と同じく、ゴミ箱まわりは管理者だけに出す)。
    private var isAdminUser = false
    /// 見出し行の高さ。Web 版の見出し (文字 22px、上の余白 8px・下の
    /// 余白 16px) の合計に合わせた値。
    private static let listHeaderHeight: CGFloat = 54
    /// ボタンの行の高さ。ボタンの高さ 28 に上下 5 ずつの空きを足した
    /// 値。ゴミ箱の選択の行は、ピルの上の空き 2 で上の開き (見出しの
    /// 文字からピルまで) をこちらにそろえ、下の空きはスクロールした
    /// ときの開きを上の開きとそろえるため 19 にしてあり、行の高さは
    /// 49 (ゴミ箱側の buildSelectRow の注記を参照)。
    private static let buttonRowHeight: CGFloat = 38
    /// 複数選択の入り口のピル (ボタンの行で、フィルタの右隣。
    /// ゴミ箱の「選択する」のピルと同じ見た目)。
    private let selectButton = RippleButton()
    /// 「選択する」のピルを出すかどうか。複数選択で使える操作が
    /// 1つでもあるとき (保護のトグルがオン、またはゴミ箱のトグルが
    /// オンで管理者) に、一覧が空でないときだけ出す。選択中は
    /// この判定では出す側に倒し、ピルは「選択を終える」の題名で
    /// そのまま出す (スクロールした先では、下の操作帯のピルが
    /// 終える入り口になる)。
    private var showsSelectButton: Bool {
        isSelectionMode
            || ((AppEdition.protectionEnabled || (AppEdition.trashEnabled && isAdminUser))
                && !programs.isEmpty)
    }
    /// ロゴ帯の下の余白 (Web 版の入れ物の padding-top、スマホ縦は 8px)。
    private static let headTopPadding: CGFloat = 8
    /// 末尾の読み足し表示の高さ。読み足している間だけ出し、
    /// それ以外は高さ 0 で場所を取らない。
    private static let loadMoreFooterHeight: CGFloat = 44
    /// 選択中の下部に固定で出す操作帯とその中身 (ゴミ箱と同じ作り)。
    private let bulkBar = UIView()
    private let bulkCountLabel = UILabel()
    private let bulkSelectAllButton = RippleButton()
    private let bulkClearButton = RippleButton()
    private let bulkProtectButton = RippleButton()
    private let bulkUnprotectButton = RippleButton()
    private let bulkTrashButton = RippleButton()
    /// 操作帯の一番上の段に置く「選択を終える」のピル。先頭まわり
    /// (ロゴ帯・見出し行・ボタンの行) は一覧と一緒にスクロールして
    /// 流れる作りのため、ボタンの行のピルだけでは、スクロールした
    /// 先で選択を終える入り口が画面から消えてしまう。操作帯は
    /// 選択中ずっと画面の下に固定で出ているため、ここに置けば
    /// どれだけスクロールしても常に出ている。画面の上の並び
    /// (ロゴ帯が一番上) には一切触らない。
    private let bulkEndButton = RippleButton()
    /// 操作帯の高さ (3段組み: 終えるピルの段・件数の段・操作の段)。
    private static let bulkBarHeight: CGFloat = 138
    /// 複数選択の状態 (この画面の中だけに持ち、保存はしない)。
    /// 読み足した分をまたいで選べるよう、選んだ録画そのものを ID で
    /// 引ける形で持つ。
    private var isSelectionMode = false
    private var selectedProgramsByID: [Int: RecordedProgram] = [:]
    /// なぞって選択の途中経過。選択中にカードへ触れたまま指を動かした
    /// とき、触れた行を起点に範囲で選択を付け外しするための控え。
    /// なぞれるのは読み込み済みの範囲の中だけ (なぞっている最中は
    /// 読み足さないため、まだ読み込んでいない分はなぞれない。
    /// その分はタップと「すべて選択」で行う)。
    private var dragAnchorRow: Int?
    /// なぞり始めた行が未選択なら選択に、選択済みなら解除にそろえる。
    private var dragSelecting = true
    /// いま指の範囲に入っている項目 (番組 id)。
    private var dragRangeIDs: Set<Int> = []
    /// なぞり始める前に各項目が選択されていたかどうか。範囲から
    /// 外れたときに、なぞる前の状態へ戻すために持つ。
    private var dragBaseline: [Int: Bool] = [:]
    /// なぞり選択専用の指の動きの受け口。選択中だけ有効にし、
    /// 選択中でないときは一覧のスクロールに一切触れない (有効なまま
    /// だと、選択中でないときでも受け口が指の動きを横取りして、
    /// 普通のスクロールができなくなった)。
    /// スクロールか なぞり選択かの判定は受け口の中で済ませる
    /// (DragSelectionPanGestureRecognizer を参照)。選択中は項目の
    /// 上からのドラッグを なぞり選択として優先して取り込み、
    /// ここに来たものは そのまま なぞり選択になる。一覧の
    /// スクロールは、受け口が失敗するまで始めないよう頼んであるが、
    /// 判定は指が少し動いた時点で出るので、決まった瞬間に
    /// 一覧の位置が跳ぶこともない。行でない場所からのタッチは
    /// 受け口に渡さない (shouldReceive) (ゴミ箱と同じ)。
    private let dragSelectionGesture = DragSelectionPanGestureRecognizer()
    /// グリッド表示側のなぞり選択の受け口。判定は一覧側と共用
    /// (止まってから動かす形のため、列をまたぐ横のなぞりも
    /// 同じに始まる)。受け口以外は一覧側と共用し、処理は
    /// handleDragSelection で出し分ける。
    private let gridDragSelectionGesture = DragSelectionPanGestureRecognizer()
    /// いま なぞり選択を受けている受け口 (一覧側かグリッド側か)。
    /// 端での自動スクロールが、指の位置を取り直すときに使う。
    private weak var dragGestureInProgress: DragSelectionPanGestureRecognizer?
    /// この指の動きをなぞり選択として取り込んだかどうか。
    private var dragCommitted = false
    /// 指の位置 (画面全体での座標)。端に近いかの判定に使う。
    private var dragFingerPoint: CGPoint?
    /// 端での自動スクロールが、いま効いている向き (-1 = 上へ、
    /// 1 = 下へ、0 = 止まっている)。端の境目から少し外れるまで
    /// 向きを保ち、境目での入ったり止まったりの繰り返しで
    /// 小刻みに跳ねて見えないようにする。
    private var dragAutoScrollDirection = 0
    /// 端の境目から、向きを保つ幅。
    private static let dragEdgeHysteresis: CGFloat = 16
    /// 端での自動スクロールを進めるための、表示の刻み。
    private var dragScrollLink: CADisplayLink?
    private var dragScrollLastTime: CFTimeInterval = 0
    /// 自動スクロールが効く端の幅と、端に指があるときの速さの
    /// 上限 (1秒あたり)。指が端を超えて外側にあるときは、上限の
    /// 1.5倍までもう一段速くなる (dragScrollSpeed(forDepth:))。
    private static let dragEdgeLength: CGFloat = 72
    private static let dragMaxScrollSpeed: CGFloat = 420
    /// なぞり選択の最中かどうか。
    private var isDragSelecting: Bool { dragAnchorRow != nil }
    /// まとめて操作の実行中かどうか (二重実行の防止)。
    private var isBulkRunning = false
    /// 横滑りでゴミ箱へ移すための部品 (一覧側とグリッド側)。
    /// 選択モード中は isEnabled で止める (ドラッグ選択と取り合わない)。
    private let tableSwipeDelete = SwipeDeleteController()
    private let gridSwipeDelete = SwipeDeleteController()
    /// 横滑りでゴミ箱へ移したあとの、下端の短い知らせ。
    private let noticeView = BottomNoticeView()
    private let tableView = UITableView(frame: .zero, style: .plain)
    /// 末尾の読み足しの表示 (読み込み中の印)。一覧ではテーブルの
    /// 末尾に付け、グリッドでは最後の区切りの末尾の入れ物に載せる
    /// (共用の部品1つを使い回す。先頭まわりと同じ扱い)。
    /// 読み足していないときは高さ 0 で、場所は取らない。
    private let loadMoreFooterView = UIView()
    private let loadMoreIndicator = UIActivityIndicatorView(style: .medium)
    /// グリッド表示 (2列) の一覧。テーブルとデータ・選択を
    /// 共用し、表示の切り替えで出し替える。
    private let gridLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(
        frame: .zero, collectionViewLayout: gridLayout)
    /// 表示の形式 (カードの一覧・2列グリッド・細い行)。
    /// 表示状態 (並び順・フィルタ) と一緒に端末へ保存する
    /// (saveViewState)。
    enum DisplayMode: String {
        case cards
        case grid
        case compact
    }
    private var displayMode: DisplayMode = .cards
    /// グリッド表示かどうか。表示の出し分けの多くは
    /// 「グリッドか、それ以外 (テーブル) か」で足りるため、
    /// 判定はこの形で残す。
    private var isGridMode: Bool { displayMode == .grid }
    /// 細い行の表示かどうか (テーブルを使う点はカードと同じ)。
    private var isCompactMode: Bool { displayMode == .compact }
    /// グリッドの組み直しに使ったコレクションの幅。幅が変わったら
    /// (回転など) 列幅を決め直すために持つ。
    private var lastGridLayoutWidth: CGFloat = 0
    /// 表示切り替えのボタン (ボタンの行の右端)。
    private let displayToggleButton = RippleButton()
    /// オフライン表示のときにグリッド表示の先頭へ出す知らせ
    /// (テーブルの区切り見出しと同じ文面)。グリッドでのみ使う。
    private lazy var offlineNoticeView: UIView = {
        let container = UIView()
        container.backgroundColor = AppPalette.background
        let label = UILabel()
        label.text = "オフラインのため、ダウンロード済みのみ表示しています"
        label.font = .scaledSystemFont(ofSize: 12.5)
        label.textColor = AppPalette.metaText
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -16),
        ])
        return container
    }()

    /// いま表示している一覧 (テーブルかグリッドか)。
    private var activeScrollView: UIScrollView {
        isGridMode ? collectionView : tableView
    }
    private let refreshControl = UIRefreshControl()
    /// グリッド表示用の引っ張って更新の部品。1つの部品を一覧と
    /// グリッドの間で付け替えると、グリッド側では引っ張っても
    /// 更新が始まらなくなることを、自動テストでの切り分けで
    /// 確認した。そのため表示ごとに専用の部品を付けっぱなしに
    /// する (1つの一覧に付けっぱなしの録画予約一覧は正常)。
    private let gridRefreshControl = UIRefreshControl()
    private let statusLabel = UILabel()

    /// 読み込み済みの番組 (先頭から、読み足した分まで)。
    private var programs: [RecordedProgram] = []
    /// 表示上の全件数 (フィルタ中は絞り込み後の件数。Web 版と同じ)。
    private var total = 0
    /// サーバーから取り済みの刻みの数 (サーバー側の刻みで読む
    /// 経路だけが使う)。
    private var loadedChunkCount = 0
    private var isLoading = false
    /// 末尾への読み足しが進んでいるか。
    private var isLoadingMore = false
    /// 読み足しの世代。読み直し (条件の変更など) のたびに進め、
    /// 古い読み足しの結果を捨てるために使う。
    private var loadMoreSequence = 0
    /// いまの表示が、端末側で絞り込んだ結果 (filteredPrograms) を
    /// 刻んで出し分ける形かどうか。そうでないときは、サーバー側の
    /// 刻みで取る。
    private var usesFilteredReveal = false
    private var loadedBaseURLString: String?
    /// オフライン表示 (一覧の取得に失敗し、端末内のダウンロード
    /// 済みだけで組み立てた一覧) になっているか。
    private var isOfflineFallback = false
    /// ダウンロードの進み具合と端末内の控えの変化で、カードの印を
    /// 出し直すための観測。
    private let offlineChangeObserver = OfflineChangeObserver()
    /// 「未視聴のみ」フィルタが有効か。
    private var unwatchedOnly = false
    /// 「保護中のみ」フィルタが有効か。
    private var protectedOnly = false
    /// 並び順。サーバー側の指定で、"desc" が新しい順、"asc" が古い順 (既定は新しい順)。
    private var sortOrder = "desc"

    // MARK: スクロール位置の保存と復元

    /// スクロール位置の目印: 画面の上端付近に見えている録画の ID と、
    /// その録画の上端から画面の上端までの距離 (Web 版と同じ持ち方)。
    private var scrollMarkerProgramID: Int?
    private var scrollMarkerOffset: CGFloat = 0
    /// 目印が使えないときのための、ピクセルの控え。
    private var scrollFallbackTop: CGFloat = 0
    /// 起動時に読み戻した復元待ちのスクロール位置と、その保存時点の
    /// 表示条件 (並び順・両フィルタ)。最初の読み込みの後に
    /// 条件が一致するときだけ戻す。
    private var pendingScrollRestore: (programID: Int, offset: CGFloat, fallbackTop: CGFloat,
                                       order: String,
                                       unwatchedOnly: Bool, protectedOnly: Bool)?
    /// スクロール位置の保存が有効か。最初の読み込みと復元が終わるまで
    /// 無効にしておき、読み込み中の先頭への移動で保存済みの位置を
    /// 潰さないようにする。
    private var scrollSaveEnabled = false
    /// 復元の合わせ直しが動いているか (その間は保存しない)。
    private var isScrollRestoring = false
    private var scrollRestoreTimer: Timer?
    private var scrollRestoreTicks = 0
    /// スクロール中の保存の間引き用。
    private var lastScrollSaveAt: TimeInterval = 0
    /// フィルタか検索が1つでも有効か。
    private var isFilterActive: Bool { unwatchedOnly || protectedOnly || !searchText.isEmpty }
    /// 端末側の絞り込み (未視聴のみ・保護中のみ) が有効か。有効な
    /// ときは全件取得して端末側で絞り込む。検索の言葉だけのときは、
    /// サーバー側の検索で刻みごとに取るため、こちらには入らない。
    private var hasLocalFilters: Bool { unwatchedOnly || protectedOnly }
    /// フィルタ中に全件取得して絞り込んだ結果。表示はここから刻んで切り出す。
    private var filteredPrograms: [RecordedProgram] = []
    /// 検索の言葉 (前後の空白を除いたもの)。空なら検索していない。
    /// 画面の中だけに持ち、保存はしない (Web 版の一覧の検索欄と同じ)。
    private var searchText = ""
    /// 絞り込み用に取得した全件の控え。検索の言葉が変わるたびに
    /// 通信し直さず、この控えから絞り直すために持つ。
    private var allCollectedPrograms: [RecordedProgram] = []
    /// 全件の控えが今の並び順で使えるか。並び替えや読み直しでは
    /// 並びが変わるため、そのたびに false に戻す。
    private var hasCollectedAllPrograms = false
    /// 全件の控えが、サーバー検索の結果を集めたものかどうか。
    /// 検索の言葉が入っていれば、その言葉での検索結果の控え。
    /// 検索結果の控えは、言葉が変わったときの手元での絞り直しには
    /// 使えない (対象そのものが言葉で変わるため)。
    private var collectedSearchQuery: String?
    /// 読み込み中に検索の言葉が変わったときの控え。読み込みが終わって
    /// から絞り直す。
    private var pendingSearchReload = false
    /// 検索の言葉の反映を間引くための予約。入力のたびに取り消して
    /// 入れ直し、最後の言葉でだけ反映する。
    private var searchDebounceWorkItem: DispatchWorkItem?
    /// 検索と並行して取ったシリーズの検索結果 (最初のページだけ)。
    /// 結果があるときだけ、録画の結果の上にシリーズの区切りを出す。
    private var searchSeriesResults: [SeriesInfo] = []
    /// シリーズの検索結果が、どの言葉で取ったものか。言葉が変わった
    /// あとの遅れて着いた結果を捨てるために持つ。
    private var searchSeriesQuery: String?
    /// シリーズの区切りを出しているかどうか。
    private var showsSearchSeriesSection: Bool { !searchSeriesResults.isEmpty }
    /// 録画の並びが入っている区切りの番号。シリーズの区切りが
    /// あるときは1、無いときは0。
    private var programsSection: Int { showsSearchSeriesSection ? 1 : 0 }
    /// 読み込み中に番組への操作が終わったときの控え。読み込みが
    /// 終わってから読み直す (操作後の読み直しは、読み込み中に呼ぶと
    /// 捨てられてしまい、操作の結果が一覧に反映されないため)。
    private var pendingOperationReload = false

    private let thumbnailCache = NSCache<NSNumber, UIImage>()
    /// サムネイルを取得中の番組 ID と、失敗して取り直し待ちの番組 ID。
    /// 同じ番組への取得を重ねないことと、失敗したままにしないために使う。
    private var thumbnailLoadingIDs: Set<Int> = []
    private var thumbnailRetryingIDs: Set<Int> = []

    /// 局ロゴのキャッシュと、ロゴが無かった局の控え (再取得を避ける)。
    /// 生放送一覧と同じ方式。
    private let logoCache = NSCache<NSString, UIImage>()
    private var failedLogoIDs: Set<String> = []
    /// ロゴを取得中の局。控えに入るまでの間、同じロゴを何度も
    /// 取りに行かないための重ね防ぎ (サムネイルと同じ)。
    private var logoLoadingIDs: Set<String> = []

    /// startsAtFirstPage は録画ホームから入った画面の指定 (先頭
    /// から始め、戻る印を出す)。opensSearch は、開いた直後に検索欄を
    /// 開いた状態にする指定 (録画ホームの検索の入り口から使う)。
    /// タブの先頭画面として開くときは、どちらも指定しない。
    init(startsAtFirstPage: Bool = false, opensSearch: Bool = false) {
        self.startsAtFirstPage = startsAtFirstPage
        self.opensSearchOnAppear = opensSearch
        super.init(nibName: nil, bundle: nil)
        // この画面ではナビゲーションバーを隠すため見出しには出ない。
        // 押し込んだ先の画面の戻るボタンの文字としてだけ残してある。
        title = "録画番組"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background

        // 先頭まわり (ロゴ帯・見出し行・ボタンの行) は、
        // Web 版のスマホ縦と同じくページの先頭にあるだけで固定はされず、
        // 一覧と一緒にスクロールして流れていく。そのため一式をテーブルの
        // 先頭に付ける (下の installHeadContainer)。並びは
        // ロゴ帯 → 見出し行 → ボタンの行 → 一覧。
        // ロゴのタップでは Web 版のリンク先 (/tv/) に合わせて生放送タブへ移る。
        headerView.onLogoTap = { [weak self] in
            self?.mainTabBarController?.selectedIndex = 0
        }

        // 見出し行は「録画番組一覧」と全件数、それに右端のフィルタの
        // ボタン。見出しの横に Web 版にある戻る印 (＜) は、たつやさんの
        // 判断で付けない (録画ホームから入ったときだけ出す戻る印は別にある)。
        // 選択・表示切り替えのボタンは、見出し行の直下に専用の行を作って
        // そちらへ分ける (フィルタは 2026-11-29 のユーザー指示で見出し行の
        // 右端へ移した)。
        headContainerView.addSubview(listHeaderView)
        headContainerView.addSubview(buttonRowView)
        listTitleLabel.text = "録画番組一覧"
        listTitleLabel.font = .scaledSystemFont(ofSize: 22, weight: .bold)
        listTitleLabel.textColor = AppPalette.text
        // 見出し行は幅が足りないときに見出し文字の側を縮める
        // (切り替えボタンが幅 0 に潰れた実害があったため。
        // ボタンの側は下の制約で幅を固定する)。
        listTitleLabel.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)
        listTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        listHeaderView.addSubview(listTitleLabel)
        countLabel.font = .scaledSystemFont(ofSize: 14)
        countLabel.textColor = AppPalette.metaText
        // 幅が足りないときは、フィルタのボタンを潰さず件数の側が縮む。
        countLabel.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        listHeaderView.addSubview(countLabel)
        // フィルタのボタンは Web 版のスマホ縦と同じく、漏斗の印＋「フィルタ」の
        // 文字＋ON 件数の印で、押すとメニューが開く丸いボタン。
        // フィルタが1つでも ON のときは Web 版と同じくアクセント色で塗る。
        filterButton.setTitle("フィルタ", for: .normal)
        filterButton.titleLabel?.font = .scaledSystemFont(ofSize: 13)
        let filterSymbol = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        filterButton.setImage(
            UIImage(systemName: "line.3.horizontal.decrease.circle.fill", withConfiguration: filterSymbol),
            for: .normal)
        filterButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 12, bottom: 5, right: 12)
        filterButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        filterButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 3, bottom: 0, right: -3)
        filterButton.layer.cornerRadius = 14
        filterButton.layer.borderWidth = 1
        filterButton.showsMenuAsPrimaryAction = true
        filterButton.translatesAutoresizingMaskIntoConstraints = false
        listHeaderView.addSubview(filterButton)
        // ON 件数の印はボタンの右上に重ねる小さな丸。0件のときは出さない。
        filterBadgeLabel.font = .scaledSystemFont(ofSize: 10, weight: .bold)
        filterBadgeLabel.textAlignment = .center
        filterBadgeLabel.backgroundColor = .white
        filterBadgeLabel.textColor = AppPalette.accent
        filterBadgeLabel.layer.cornerRadius = 8
        filterBadgeLabel.clipsToBounds = true
        filterBadgeLabel.isHidden = true
        filterBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        listHeaderView.addSubview(filterBadgeLabel)
        // 戻る印。録画ホームから押し込まれたときだけ、見出し行の左端に
        // 出す (視聴履歴・マイリストの見出し帯の戻るボタンと同じ印)。
        // 先頭画面として開かれたときは出さない。
        listBackButton.setImage(
            UIImage(systemName: "chevron.left")?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        listBackButton.accessibilityLabel = "録画ホームに戻る"
        listBackButton.addTarget(self, action: #selector(goBackToHome), for: .touchUpInside)
        listBackButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        listBackButton.translatesAutoresizingMaskIntoConstraints = false
        listBackButton.isHidden = !startsAtFirstPage
        listHeaderView.addSubview(listBackButton)
        // 複数選択の入り口。ゴミ箱の「選択する」のピルと同じ見た目で、
        // ボタンの行の左側 (フィルタの右隣) に置く (並びの制約は下の
        // NSLayoutConstraint.activate、出し分けは refreshHeadContainer)。
        selectButton.setTitle("選択する", for: .normal)
        selectButton.setTitleColor(AppPalette.text, for: .normal)
        selectButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        selectButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 14, bottom: 5, right: 14)
        selectButton.layer.cornerRadius = 14
        selectButton.layer.borderWidth = 1
        selectButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        selectButton.addTarget(self, action: #selector(toggleSelectionMode), for: .touchUpInside)
        selectButton.translatesAutoresizingMaskIntoConstraints = false
        selectButton.isHidden = true
        buttonRowView.addSubview(selectButton)
        // 表示切り替えのボタン (一覧⇔グリッド)。フィルタと同じ
        // 形のピルで、ボタンの行の右端に置く。
        // 絵はいまの表示の形を出す (updateDisplayToggleButton)。
        // 高さはフィルタ・選択と同じ 28 にそろえ、同じ行で
        // 上下の空きが違って見えないようにする。
        displayToggleButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 12, bottom: 5, right: 12)
        displayToggleButton.layer.cornerRadius = 14
        displayToggleButton.layer.borderWidth = 1
        displayToggleButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        displayToggleButton.addTarget(self, action: #selector(toggleDisplayMode), for: .touchUpInside)
        // 自動テストから確実に探せるよう、固定の識別子を付ける
        // (絵だけのボタンは説明文での検索が不安定なため)。
        displayToggleButton.accessibilityIdentifier = "displayToggleButton"
        displayToggleButton.translatesAutoresizingMaskIntoConstraints = false
        buttonRowView.addSubview(displayToggleButton)
        // 前回保存した表示状態 (並び順・両フィルタ) を復元する。
        restoreViewState()
        if startsAtFirstPage {
            // 録画ホームから入ったときは、保存しておいたスクロール
            // 位置は持ち込まず、先頭から始める
            // (並び順とフィルタは従来どおり復元する)。
            pendingScrollRestore = nil
        }
        updateFilterButtonAppearance()

        // 末尾の読み足しの表示。読み込み中だけ印を回し、それ以外は
        // 高さ 0 で場所を取らない。一覧ではテーブルの末尾に付け、
        // グリッドでは末尾の入れ物に載せ替える (applyDisplayMode と
        // グリッドの末尾の入れ物の側で扱う)。
        loadMoreIndicator.color = AppPalette.metaText
        loadMoreIndicator.hidesWhenStopped = true
        loadMoreIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadMoreFooterView.addSubview(loadMoreIndicator)
        NSLayoutConstraint.activate([
            loadMoreIndicator.centerXAnchor.constraint(equalTo: loadMoreFooterView.centerXAnchor),
            loadMoreIndicator.centerYAnchor.constraint(equalTo: loadMoreFooterView.centerYAnchor),
        ])
        tableView.tableFooterView = loadMoreFooterView

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(VideoCell.self, forCellReuseIdentifier: VideoCell.reuseID)
        tableView.register(CompactVideoCell.self, forCellReuseIdentifier: CompactVideoCell.reuseID)
        tableView.register(SeriesRowCell.self, forCellReuseIdentifier: SeriesRowCell.reuseID)
        // 行の高さは行の中身 (題名の行数) に合わせて自動で決める。
        // 推定値は、大きいサムネイル (幅なりの 16:9) + 題名・局と
        // 日時の行 + 上の間隔の概算。
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 300
        tableView.backgroundColor = AppPalette.background
        tableView.separatorStyle = .none
        // セクション見出しの上の余白 (iOS 15 以降の既定は 22pt) は
        // 使わない。見出しの高さが 0 のときでもこの余白だけは効く
        // ため、先頭まわりと最初のカードの間が、カード同士の
        // 間 (12pt) より 22pt 広く空いて見えていた (実機で確認)。
        tableView.sectionHeaderTopPadding = 0
        // 一覧の下端にもカード間隔と同じ余白を置く。
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.tintColor = AppPalette.accent
        refreshControl.addTarget(self, action: #selector(refresh), for: .valueChanged)
        tableView.refreshControl = refreshControl
        // 選択中になぞって連続で選べるよう、なぞり選択専用の
        // 指の動きの受け口を付ける。選択中だけ有効にし、それ以外
        // では一覧のスクロールに触れない。スクロールか なぞり
        // 選択かの判定は受け口の中で済ませ、一覧のスクロールは
        // 受け口が失敗するまで始めない (判定が出るまで一覧は
        // 動かない。handleDragSelection を参照)。
        dragSelectionGesture.addTarget(
            self, action: #selector(handleDragSelection(_:)))
        dragSelectionGesture.delegate = self
        dragSelectionGesture.isEnabled = false
        tableView.addGestureRecognizer(dragSelectionGesture)
        tableView.panGestureRecognizer.require(toFail: dragSelectionGesture)
        view.addSubview(tableView)
        // グリッド表示 (2列) の一覧。テーブルと同じ場所に重ね、
        // 表示の切り替えで出し替える (applyDisplayMode)。
        // 先頭まわりと末尾の読み足し表示は、区切りの見出し・末尾の
        // 入れ物 (CollectionHostView) に載せてテーブルと共用する。
        gridLayout.minimumInteritemSpacing = 12
        gridLayout.minimumLineSpacing = 12
        // 左右の余白 (8) と行の間隔 (12) は、一覧表示のカードと
        // そろえる (切り替えてもカードの左右端と間隔が動かない)。
        gridLayout.sectionInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(VideoGridCell.self, forCellWithReuseIdentifier: VideoGridCell.reuseID)
        collectionView.register(SeriesGridCell.self, forCellWithReuseIdentifier: SeriesGridCell.reuseID)
        collectionView.register(SectionLabelCell.self, forCellWithReuseIdentifier: SectionLabelCell.reuseID)
        collectionView.register(
            CollectionHostView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: CollectionHostView.reuseID)
        collectionView.register(
            CollectionHostView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: CollectionHostView.reuseID)
        collectionView.backgroundColor = AppPalette.background
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        // 引っ張って更新の部品は、グリッド専用のものを最初から
        // 付けっぱなしにする (付け替えると更新が始まらなくなる
        // ため。宣言側の注記を参照)。
        gridRefreshControl.tintColor = AppPalette.accent
        gridRefreshControl.addTarget(self, action: #selector(refresh), for: .valueChanged)
        collectionView.refreshControl = gridRefreshControl
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.isHidden = true
        view.addSubview(collectionView)
        setupSwipeDelete()
        noticeView.install(in: view)
        // グリッド表示でも なぞって連続で選べるよう、グリッド側にも
        // なぞり選択の受け口を付ける (一覧側と同じ作り)。判定は
        // 一覧側と共用 (止まってから動かす形のため、2列をまたぐ
        // 横の動きでも同じに始まる)。選択中だけ有効にし、それ以外
        // ではグリッドのスクロールに触れない。グリッドのスクロール
        // は、受け口が失敗するまで始めない (一覧側と同じ)。
        gridDragSelectionGesture.addTarget(
            self, action: #selector(handleDragSelection(_:)))
        gridDragSelectionGesture.delegate = self
        gridDragSelectionGesture.isEnabled = false
        collectionView.addGestureRecognizer(gridDragSelectionGesture)
        collectionView.panGestureRecognizer.require(
            toFail: gridDragSelectionGesture)
        // フィルタのボタンの置き場所の制約を用意する。有効化は
        // refreshHeadContainer で行う (installHeadContainer から呼ばれる
        // ため、呼ばれる前に用意しておく)。置き場所は見出し行の右端
        // (2026-11-29 のユーザー指示で、ボタンの行から見出し行へ移した)。
        // 高さ・角丸はボタンの行のボタンと同じ 28 / 14、右端の空きは
        // 見出しの左端・切り替えボタンの右端と同じ 16。
        filterInButtonRowConstraints = [
            filterButton.trailingAnchor.constraint(equalTo: listHeaderView.trailingAnchor, constant: -16),
            filterButton.centerYAnchor.constraint(equalTo: listHeaderView.centerYAnchor),
            filterButton.heightAnchor.constraint(equalToConstant: 28),
        ]
        filterBadgeConstraints = [
            filterBadgeLabel.widthAnchor.constraint(equalToConstant: 16),
            filterBadgeLabel.heightAnchor.constraint(equalToConstant: 16),
            filterBadgeLabel.centerXAnchor.constraint(equalTo: filterButton.trailingAnchor, constant: -2),
            filterBadgeLabel.centerYAnchor.constraint(equalTo: filterButton.topAnchor, constant: 2),
        ]
        installHeadContainer()
        buildSearchBar()

        statusLabel.textAlignment = .center
        statusLabel.textColor = AppPalette.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        buildBulkBar()

        // 見出しの左端は、戻る印を出すときはその分だけ右へずらす。
        listTitleLeadingConstraint = listTitleLabel.leadingAnchor.constraint(
            equalTo: listHeaderView.leadingAnchor, constant: startsAtFirstPage ? 48 : 16)
        NSLayoutConstraint.activate([
            listTitleLeadingConstraint!,
            listBackButton.leadingAnchor.constraint(equalTo: listHeaderView.leadingAnchor, constant: 8),
            listBackButton.centerYAnchor.constraint(equalTo: listHeaderView.centerYAnchor),
            listBackButton.widthAnchor.constraint(equalToConstant: 36),
            listBackButton.heightAnchor.constraint(equalToConstant: 36),
            listTitleLabel.centerYAnchor.constraint(equalTo: listHeaderView.centerYAnchor),
            countLabel.leadingAnchor.constraint(equalTo: listTitleLabel.trailingAnchor, constant: 12),
            countLabel.centerYAnchor.constraint(equalTo: listHeaderView.centerYAnchor),
            // 件数は、見出し行の右端に移したフィルタのボタンと
            // 重ならないようにする (幅が足りないときは件数・見出しの
            // 文字の側が縮む)。
            countLabel.trailingAnchor.constraint(lessThanOrEqualTo: filterButton.leadingAnchor, constant: -8),
            selectButton.leadingAnchor.constraint(equalTo: buttonRowView.leadingAnchor, constant: 16),
            selectButton.centerYAnchor.constraint(equalTo: buttonRowView.centerYAnchor),
            selectButton.heightAnchor.constraint(equalToConstant: 28),
            displayToggleButton.trailingAnchor.constraint(equalTo: buttonRowView.trailingAnchor, constant: -16),
            displayToggleButton.centerYAnchor.constraint(equalTo: buttonRowView.centerYAnchor),
            displayToggleButton.heightAnchor.constraint(equalToConstant: 28),
            // 幅は固定する。絵だけのボタンを中身の大きさ任せに
            // すると、幅が足りないときにボタンが幅 0 に潰れて
            // 消えてしまう (見出し行に置いていたときに実害があった)。
            displayToggleButton.widthAnchor.constraint(equalToConstant: 44),
            // 左のボタン群と重ならないための下限。幅が足りないときは
            // 文字のボタンの側が縮む。
            displayToggleButton.leadingAnchor.constraint(greaterThanOrEqualTo: selectButton.trailingAnchor, constant: 8),
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            collectionView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
        applyDisplayMode()
        startOfflineObservers()
    }

    /// 選択中の操作帯を作る (画面の下部に固定、タブバーの上。ゴミ箱と同じ作り)。
    /// 並びは3段: 一番上に「選択を終える」のピル (先頭まわりのピルと
    /// 同じ見た目・同じ切り替え処理)、その下に選んだ件数・すべて
    /// 選択・選択を解除、下の段に操作のボタン。操作のボタンは、
    /// 使える機能のものだけを出す (出し分けは updateBulkBar)。
    private func buildBulkBar() {
        bulkBar.backgroundColor = AppPalette.panel
        bulkBar.translatesAutoresizingMaskIntoConstraints = false
        bulkBar.isHidden = true
        let topBorder = UIView()
        topBorder.backgroundColor = AppPalette.pressed
        topBorder.translatesAutoresizingMaskIntoConstraints = false
        bulkBar.addSubview(topBorder)

        bulkCountLabel.font = .scaledSystemFont(ofSize: 13.5, weight: .semibold)
        bulkCountLabel.textColor = AppPalette.text
        bulkSelectAllButton.setTitle("すべて選択", for: .normal)
        bulkClearButton.setTitle("選択を解除", for: .normal)
        for button in [bulkSelectAllButton, bulkClearButton] {
            button.setTitleColor(AppPalette.text, for: .normal)
            button.titleLabel?.font = .scaledSystemFont(ofSize: 13)
            button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        }
        bulkSelectAllButton.addTarget(self, action: #selector(selectAllItems), for: .touchUpInside)
        bulkClearButton.addTarget(self, action: #selector(clearSelection), for: .touchUpInside)
        // 「選択を終える」のピルは、先頭まわりのピルと同じ見た目に
        // そろえる (高さ 28・角丸 14・枠線つき)。
        bulkEndButton.setTitle("選択を終える", for: .normal)
        bulkEndButton.setTitleColor(AppPalette.text, for: .normal)
        bulkEndButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        bulkEndButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 14, bottom: 5, right: 14)
        bulkEndButton.layer.cornerRadius = 14
        bulkEndButton.layer.borderWidth = 1
        bulkEndButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        bulkEndButton.addTarget(self, action: #selector(toggleSelectionMode), for: .touchUpInside)
        bulkEndButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bulkEndButton.heightAnchor.constraint(equalToConstant: 28),
        ])
        // 操作のボタンの見た目は、ゴミ箱の操作帯のボタンと揃える。
        bulkProtectButton.setTitle("保護する", for: .normal)
        bulkUnprotectButton.setTitle("保護を外す", for: .normal)
        bulkTrashButton.setTitle("ゴミ箱に移動する", for: .normal)
        for button in [bulkProtectButton, bulkUnprotectButton, bulkTrashButton] {
            button.setTitleColor(AppPalette.text, for: .normal)
            button.titleLabel?.font = .scaledSystemFont(ofSize: 13.5, weight: .semibold)
            button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
            button.layer.cornerRadius = 4
            button.layer.borderWidth = 1
            button.layer.borderColor = AppPalette.fieldBorder.cgColor
        }
        bulkProtectButton.addTarget(self, action: #selector(bulkProtect), for: .touchUpInside)
        bulkUnprotectButton.addTarget(self, action: #selector(bulkUnprotect), for: .touchUpInside)
        bulkTrashButton.addTarget(self, action: #selector(bulkMoveToTrash), for: .touchUpInside)

        let endRow = UIStackView(arrangedSubviews: [
            bulkEndButton, UIView(),
        ])
        endRow.axis = .horizontal
        endRow.alignment = .center
        endRow.spacing = 4
        let topRow = UIStackView(arrangedSubviews: [
            bulkCountLabel, UIView(), bulkSelectAllButton, bulkClearButton,
        ])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 4
        let bottomRow = UIStackView(arrangedSubviews: [
            UIView(), bulkProtectButton, bulkUnprotectButton, bulkTrashButton,
        ])
        bottomRow.axis = .horizontal
        bottomRow.alignment = .center
        bottomRow.spacing = 8
        let stack = UIStackView(arrangedSubviews: [endRow, topRow, bottomRow])
        stack.axis = .vertical
        stack.spacing = 6
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 8, left: 16, bottom: 10, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        bulkBar.addSubview(stack)
        view.addSubview(bulkBar)
        NSLayoutConstraint.activate([
            bulkBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bulkBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bulkBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            bulkBar.heightAnchor.constraint(equalToConstant: Self.bulkBarHeight),
            topBorder.topAnchor.constraint(equalTo: bulkBar.topAnchor),
            topBorder.leadingAnchor.constraint(equalTo: bulkBar.leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: bulkBar.trailingAnchor),
            topBorder.heightAnchor.constraint(equalToConstant: 1),
            stack.topAnchor.constraint(equalTo: bulkBar.topAnchor),
            stack.bottomAnchor.constraint(equalTo: bulkBar.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: bulkBar.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bulkBar.trailingAnchor),
        ])
    }

    /// 検索の入り口と検索欄を作る。入り口 (虫眼鏡) はロゴ帯の右端に重ね、
    /// 検索欄はロゴ帯の行全体を覆う形で重ねる (並びは
    /// refreshHeadContainer で決める)。検索欄の中身は Web 版のヘッダーと
    /// 同じ並び: 左に虫眼鏡の印、入力欄、右端に閉じる印 (×)。
    private func buildSearchBar() {
        searchButton.setImage(
            UIImage(systemName: "magnifyingglass",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 24))?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        searchButton.accessibilityLabel = "検索"
        searchButton.addTarget(self, action: #selector(openSearch), for: .touchUpInside)
        headContainerView.addSubview(searchButton)

        searchBarView.backgroundColor = AppPalette.background
        searchBarView.isHidden = true
        searchIconView.image = UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 20))?
            .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal)
        searchIconView.contentMode = .scaleAspectFit
        searchBarView.addSubview(searchIconView)
        // 案内文は Web 版と同じ「録画番組やシリーズを検索...」。
        searchField.attributedPlaceholder = NSAttributedString(
            string: "録画番組やシリーズを検索...",
            attributes: [.foregroundColor: AppPalette.secondaryText])
        searchField.font = .scaledSystemFont(ofSize: 15)
        searchField.textColor = AppPalette.text
        searchField.tintColor = AppPalette.accent
        searchField.returnKeyType = .search
        searchField.autocorrectionType = .no
        searchField.addTarget(self, action: #selector(searchFieldChanged), for: .editingChanged)
        searchBarView.addSubview(searchField)
        searchCloseButton.setImage(
            UIImage(systemName: "xmark",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 22))?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        searchCloseButton.accessibilityLabel = "検索を閉じる"
        searchCloseButton.addTarget(self, action: #selector(closeSearch), for: .touchUpInside)
        searchBarView.addSubview(searchCloseButton)
        headContainerView.addSubview(searchBarView)

        // 検索中は、画面左端からの右へのなぞりでも検索を閉じられる
        // ようにする (「×」と同じ動き)。検索欄が開いている間だけ有効。
        searchEdgePanGesture.edges = .left
        searchEdgePanGesture.addTarget(self, action: #selector(searchEdgePanned(_:)))
        searchEdgePanGesture.isEnabled = false
        tableView.addGestureRecognizer(searchEdgePanGesture)
    }

    /// 先頭まわり一式の高さ。ロゴ帯の下に 8px の余白、その下に
    /// 見出し行 (listHeaderHeight)、ボタンの行 (buttonRowHeight) の順。
    private var headContainerHeight: CGFloat {
        SPHeaderView.height + Self.headTopPadding
            + Self.listHeaderHeight
            + Self.buttonRowHeight
    }

    // MARK: - 表示の切り替え (カード⇔グリッド⇔細い行)

    /// 表示切り替えのボタンの絵と説明を、いまの表示に合わせる。
    /// 絵はいまの表示の形を出す (グリッド表示中はグリッドの絵、
    /// 一覧表示中は一覧の絵)。切り替え先の絵を出すと、画面に
    /// 出ている表示と逆に見えてしまうため。説明文は操作の
    /// 案内として、切り替え先を指す文のままにする。
    private func updateDisplayToggleButton() {
        // 絵はいまの表示の形を出す (切り替え先の絵を出すと、画面に
        // 出ている表示と逆に見えてしまうため)。割り当ては
        // 2026-11-30 のユーザーの決定: カードの一覧は
        // rectangle.grid.1x2、グリッドは square.grid.2x2、
        // 細い行は list.bullet。
        let symbol: String
        let nextLabel: String
        switch displayMode {
        case .cards:
            symbol = "rectangle.grid.1x2"
            nextLabel = "グリッド表示に切り替える"
        case .grid:
            symbol = "square.grid.2x2"
            nextLabel = "細い行に切り替える"
        case .compact:
            symbol = "list.bullet"
            nextLabel = "カード表示に切り替える"
        }
        displayToggleButton.setImage(
            UIImage(systemName: symbol,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        // 説明文は操作の案内として、切り替え先 (次の形式) を指す。
        displayToggleButton.accessibilityLabel = nextLabel
    }

    /// 切り替えはタップで順送り (カード → グリッド → 細い行 →
    /// カード)。他の画面の切り替え (ゴミ箱を除く) と同じく、
    /// 押すたびに1つ進む形にする。
    @objc private func toggleDisplayMode() {
        switch displayMode {
        case .cards: displayMode = .grid
        case .grid: displayMode = .compact
        case .compact: displayMode = .cards
        }
        applyDisplayMode()
        saveViewState()
    }

    /// いまの表示 (一覧かグリッドか) を画面へ反映する。
    /// 表示中の一覧だけを出し、引っ張って更新と検索を閉じる
    /// 端からのなぞりは表示中の一覧へ付け替える。先頭まわりと
    /// 末尾の読み足し表示は、表示中の一覧の側へ載せ替える。
    /// 切り替えた先では、先頭から見せる。
    private func applyDisplayMode() {
        tableView.isHidden = isGridMode
        collectionView.isHidden = !isGridMode
        if isGridMode {
            tableView.removeGestureRecognizer(searchEdgePanGesture)
            collectionView.addGestureRecognizer(searchEdgePanGesture)
            tableView.tableFooterView = nil
        } else {
            collectionView.removeGestureRecognizer(searchEdgePanGesture)
            tableView.addGestureRecognizer(searchEdgePanGesture)
            tableView.tableFooterView = loadMoreFooterView
        }
        updateDisplayToggleButton()
        refreshHeadContainer()
        reloadContent()
        activeScrollView.setContentOffset(.zero, animated: false)
    }

    /// テーブルとグリッドの両方を組み直す。待機中の一覧も
    /// 組み直しておき、切り替えた先で古い中身が残らないようにする。
    private func reloadContent() {
        tableView.reloadData()
        collectionView.reloadData()
    }

    /// 先頭まわり一式をテーブルの先頭に付ける。テーブルの先頭に付けたビューは
    /// 一覧と一緒にスクロールする (tableHeaderView の仕組み) ため、Web 版の
    /// スマホ縦と同じく先頭まわりがスクロールで流れていく形になる。
    private func installHeadContainer() {
        headContainerView.addSubview(headerView)
        refreshHeadContainer()
    }

    /// 先頭まわり一式の並びと大きさを決め直して、表示中の一覧へ
    /// 付け直す。並びは、ロゴ帯 → 8px の余白 → 見出し行 →
    /// ボタンの行。
    private func refreshHeadContainer() {
        layoutHeadContainer(width: max(tableView.bounds.width, collectionView.bounds.width))
        if isGridMode {
            // グリッド表示では、先頭まわりはコレクション先頭の
            // 区切りの見出しに載せる (そちらで並び直すため、ここでは
            // テーブルから外して、コレクションの組み直しを促すだけ)。
            tableView.tableHeaderView = nil
            gridLayout.invalidateLayout()
        } else {
            tableView.tableHeaderView = headContainerView
        }
    }

    /// 先頭まわり一式の中身の並びと大きさだけを決める (載せる先は
    /// refreshHeadContainer と、グリッド表示の見出しの入れ物が決める)。
    private func layoutHeadContainer(width: CGFloat) {
        headerView.frame = CGRect(x: 0, y: 0, width: width, height: SPHeaderView.height)
        // フィルタのボタンは見出し行の右端。ON 件数の印も一緒に付ける。
        NSLayoutConstraint.deactivate(
            filterInButtonRowConstraints + filterBadgeConstraints)
        NSLayoutConstraint.activate(filterBadgeConstraints)
        NSLayoutConstraint.activate(filterInButtonRowConstraints)
        let listHeaderY = SPHeaderView.height + Self.headTopPadding
        listHeaderView.frame = CGRect(x: 0, y: listHeaderY, width: width, height: Self.listHeaderHeight)
        buttonRowView.frame = CGRect(
            x: 0, y: listHeaderY + Self.listHeaderHeight,
            width: width, height: Self.buttonRowHeight)
        // 選択中も、先頭まわりのピルは「選択を終える」の題名で
        // そのまま出す (スクロールした先では、下の操作帯のピルが
        // 終える入り口になる)。
        selectButton.isHidden = !showsSelectButton
        // 検索の入り口はロゴ帯の右端 (Web 版のヘッダーと同じ位置)。
        // 縦位置はロゴの中央 (SPHeaderView.logoCenterY) に合わせる。
        let logoCenterY = SPHeaderView.logoCenterY
        searchButton.frame = CGRect(x: width - 16 - 44, y: logoCenterY - 22, width: 44, height: 44)
        searchButton.isHidden = isSearchBarOpen
        // 検索欄はロゴ帯の行全体を覆う。左の虫眼鏡の印 (20px)、
        // 右端の閉じる印、その間が入力欄。
        searchBarView.frame = CGRect(x: 0, y: 0, width: width, height: SPHeaderView.height)
        searchBarView.isHidden = !isSearchBarOpen
        searchIconView.frame = CGRect(x: 18, y: logoCenterY - 10, width: 20, height: 20)
        searchCloseButton.frame = CGRect(x: width - 16 - 44, y: logoCenterY - 22, width: 44, height: 44)
        searchField.frame = CGRect(
            x: 46, y: logoCenterY - 18, width: max(0, width - 16 - 44 - 46 - 4), height: 36)
        // 端からのなぞりで閉じる受け口は、検索欄が開いている間だけ。
        searchEdgePanGesture.isEnabled = isSearchBarOpen
        headContainerView.frame = CGRect(x: 0, y: 0, width: width, height: headContainerHeight)
    }

    /// 管理者かどうかを取り直す。ゴミ箱まわり (改造サーバー前提の機能) の
    /// 出し分けに使うため、ゴミ箱のトグルがオンでログインしているとき
    /// だけ通信する。
    /// 変わっていたら先頭まわりを組み直して、入口の行の出し隠しを反映する。
    private func refreshAdminState() {
        guard AppEdition.trashEnabled, SettingsStore.shared.isLoggedIn else {
            if isAdminUser {
                isAdminUser = false
                refreshHeadContainer()
            }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let user = try? await APIClient.shared.fetchCurrentUser()
            let isAdmin = user?.is_admin ?? false
            if isAdmin != self.isAdminUser {
                self.isAdminUser = isAdmin
                self.refreshHeadContainer()
            }
        }
    }

    /// バイト数を人が読みやすい単位にする (Web 版の formatBytes と同じ:
    /// 1TB 以上は TB、1GB 以上は GB、1MB 以上は MB、いずれも小数1桁)。
    /// マイページの容量の行でも使うため、クラス外から呼べる形にする。
    static func formatBytes(_ bytes: Int64) -> String {
        let value = Double(bytes)
        let tb = 1024.0 * 1024 * 1024 * 1024
        let gb = 1024.0 * 1024 * 1024
        let mb = 1024.0 * 1024
        if value >= tb { return String(format: "%.1f TB", value / tb) }
        if value >= gb { return String(format: "%.1f GB", value / gb) }
        if value >= mb { return String(format: "%.1f MB", value / mb) }
        return "\(bytes) B"
    }

    /// ダウンロードの進み具合・端末内の控えが変わったら、見えている
    /// カードの印を出し直す観測を始める (viewDidLoad の末尾から呼ぶ)。
    private func startOfflineObservers() {
        offlineChangeObserver.handler = { [weak self] in
            guard let self, !self.programs.isEmpty else { return }
            if self.isGridMode {
                let visible = self.collectionView.indexPathsForVisibleItems
                    .filter { $0.section == self.programsSection }
                self.collectionView.reloadItems(at: visible)
            } else if let visible = self.tableView.indexPathsForVisibleRows {
                self.tableView.reloadRows(at: visible, with: .none)
            }
        }
    }

    /// オフライン表示へ切り替える。一覧の取得に失敗したときに、
    /// 端末内にダウンロード済みがあれば、その情報だけで一覧を
    /// 組み立てる。切り替えられたら true。
    /// 既に通常の一覧が出ている途中 (読み足しの失敗など) では
    /// 切り替えない。
    @discardableResult
    private func enterOfflineFallbackIfAvailable() -> Bool {
        guard programs.isEmpty || isOfflineFallback else { return false }
        let records = OfflineVideoLibrary.shared.allRecords()
        guard !records.isEmpty else {
            isOfflineFallback = false
            return false
        }
        isOfflineFallback = true
        // 並びは録画日時の新しい順 (ダウンロード日時の順ではない)。
        let sorted = records.sorted {
            ($0.recordingStartTime ?? $0.startTime) > ($1.recordingStartTime ?? $1.startTime)
        }
        programs = sorted.map { $0.makeProgram() }
        total = programs.count
        usesFilteredReveal = false
        loadedChunkCount = 0
        statusLabel.text = ""
        refreshHeadContainer()
        reloadContent()
        return true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // グリッドの列幅はコレクションの幅から決まるため、幅が
        // 変わったら (回転など) 組み直す。
        if collectionView.bounds.width != lastGridLayoutWidth {
            lastGridLayoutWidth = collectionView.bounds.width
            gridLayout.invalidateLayout()
        }
        // 先頭まわり一式は、幅と高さを表示中の一覧の幅に合わせ直す
        // (テーブルの先頭・グリッドの見出しのどちらに載せても、
        // 枠の大きさで幅と高さが決まるため)。
        let headSize = CGSize(width: activeScrollView.bounds.width, height: headContainerHeight)
        if headContainerView.frame.size != headSize {
            refreshHeadContainer()
        }
        // グリッド表示では、末尾の読み足し表示の大きさはコレクションの
        // 末尾の入れ物が決めるため、ここでは触らない。
        guard !isGridMode else { return }
        // テーブルの末尾に付けた読み足し表示は、幅と高さをテーブル幅に
        // 合わせ直す (tableFooterView は枠の大きさで高さが決まるため)。
        layoutLoadMoreFooter()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // Web 版のスマホ縦と同じく、画面幅 380 以下では「フィルタ」の文字を
        // 隠して印と ON 件数だけにする。
        let title = view.bounds.width <= 380 ? nil : "フィルタ"
        if filterButton.title(for: .normal) != title {
            filterButton.setTitle(title, for: .normal)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 先頭画面ではシステムのナビゲーションバー (ページ名の見出し) を隠し、
        // Web 版のスマホ縦と同じく自前のヘッダーだけを出す。
        // 押し込んだ先の再生画面では戻るボタンが要るため、隠すのはこの画面の間だけ。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        if startsAtFirstPage {
            // 録画ホームから押し込まれた画面なので、端からのスワイプ
            // でも戻れるようにする (視聴履歴・マイリストと同じ扱い)。
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }
        // 接続先が変わっていたら読み直す。初回は必ず読む。
        let current = SettingsStore.shared.baseURL?.absoluteString
        if programs.isEmpty || current != loadedBaseURLString {
            refresh()
        }
        // 進捗バーの元になる視聴履歴の控えも、開くたびに取り直す
        // (他の端末や Web 版で見た分に追いつく)。
        WatchedHistoryProgressStore.shared.refreshIfNeeded()
        // ゴミ箱まわりの出し分けのため、管理者かどうかも開くたびに取り直す。
        refreshAdminState()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 録画ホームの検索の入り口から入ったときは、検索欄を開いた
        // 状態で始める (一度開いたら、この控えは落とす)。
        if opensSearchOnAppear {
            opensSearchOnAppear = false
            openSearch()
        }
    }

    /// 録画ホームへ戻る (見出し行の戻る印)。
    @objc private func goBackToHome() {
        navigationController?.popViewController(animated: true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 再生画面など、押し込んだ先ではナビゲーションバーを元に戻す。
        navigationController?.setNavigationBarHidden(false, animated: animated)
        // 検索欄を開いたまま離れたら、キーボードだけは閉じる
        // (検索欄と絞り込みは戻ってきたときのために残す)。
        searchField.resignFirstResponder()
        // なぞり選択中の自動スクロールの刻みが残らないよう、離れるときに
        // 止める (指を離さずに画面遷移が重なった場合の守り)。
        if dragScrollLink != nil {
            finishDragSelection()
        }
        // 離れる前に、いまのスクロール位置を目印として保存する
        // (Web 版の画面を離れるときの保存と同じ)。
        scrollRestoreTimer?.invalidate()
        scrollRestoreTimer = nil
        isScrollRestoring = false
        if scrollSaveEnabled {
            captureScrollMarker()
            saveViewState()
        }
    }

    /// 引っ張って更新の表示を止める。部品は一覧とグリッドで別々に
    /// 持っているため、両方とも止める (どちらで引っ張られたかは
    /// 問わない)。
    private func endRefreshingAll() {
        refreshControl.endRefreshing()
        gridRefreshControl.endRefreshing()
    }

    @objc private func refresh() {
        // なぞり選択の最中は読み直さない (並びが入れ替わると
        // 選択の範囲が崩れるため)。更新の表示だけ止めて戻る。
        guard !isDragSelecting else {
            endRefreshingAll()
            return
        }
        // まとめて操作の実行中も読み直さない (実行中の処理が使って
        // いる一覧の中身が入れ替わり、表示や件数が食い違うため)。
        guard !isBulkRunning else {
            endRefreshingAll()
            return
        }
        // 読み込み中なら二重に始めない (更新中の表示だけ止めて戻る)。
        guard !isLoading else {
            endRefreshingAll()
            return
        }
        // 読み直しでは選択中を終える (選んでいた録画が残っているとは
        // 限らないため)。
        if isSelectionMode { exitSelectionMode() }
        // 接続先が変わっていたら、前の接続先のロゴは使い回さない (生放送一覧と同じ)。
        if SettingsStore.shared.baseURL?.absoluteString != loadedBaseURLString {
            logoCache.removeAllObjects()
        }
        // 一度失敗した局のロゴも、読み直しのたびに試し直す。
        failedLogoIDs.removeAll()
        // 進捗バーの元になる視聴履歴の控えも取り直す。
        WatchedHistoryProgressStore.shared.refreshIfNeeded()
        // 最初の読み込みだけは、保存しておいたスクロール位置を
        // 復元する (復元先の録画まで先に読み込む。loadInitial を参照)。
        // それ以外 (引っ張って更新など) は、フィルタと並び順の状態を
        // 保ったまま先頭から読み直す。
        loadInitial()
    }

    /// 先頭から読み直す (端末側の絞り込み中は全件取得して絞り込んで
    /// から先頭の刻みを出す。それ以外は、検索の言葉があれば
    /// サーバー側の検索で、無ければ通常の一覧で、先頭の刻みを取る)。
    /// スクロール位置の復元待ちがあるときは、目印の録画が見つかる
    /// まで必要な刻みを先に読み込んでから反映する。
    private func loadInitial() {
        guard !isLoading else { return }
        guard SettingsStore.shared.isConfigured else {
            statusLabel.text = "設定タブで接続先 URL を設定してください。"
            // 引っ張って更新から来た場合に、更新中の表示が止まらなく
            // ならないよう、この経路でも止める。
            endRefreshingAll()
            return
        }
        // 読み直しが始まったら、進んでいた読み足しは無効にする
        // (古い結果が新しい一覧へ混ざらないため)。
        loadMoreSequence += 1
        setLoadingMore(false)
        isLoading = true
        // 読み込みを始めた時点の接続先を控える。終わった時点の接続先で
        // 記録すると、読み込み中に接続先が変わった場合に、前の接続先の
        // 一覧が新しい接続先のものとして扱われてしまうため。
        let baseURLAtStart = SettingsStore.shared.baseURL?.absoluteString
        if hasLocalFilters {
            loadAllForFilter(baseURLAtStart: baseURLAtStart)
        } else {
            Task { [weak self] in
                guard let self else { return }
                do {
                    let response = try await APIClient.shared.fetchVideos(page: 1, order: self.sortOrder, searchQuery: self.searchText)
                    self.loadedBaseURLString = baseURLAtStart
                    self.total = response.total
                    self.programs = response.recorded_programs
                    self.loadedChunkCount = 1
                    self.isOfflineFallback = false
                    self.usesFilteredReveal = false
                    // サーバー側の刻みで読んだので、全件の控えは使えない。
                    self.hasCollectedAllPrograms = false
                    self.allCollectedPrograms = []
                    self.collectedSearchQuery = nil
                    // スクロール位置の復元先がまだ読み込めていない
                    // ときは、見つかるまで刻みを先に読み込む。
                    await self.preloadChunksForScrollRestore()
                    self.applyLoadedContent()
                    self.saveViewState()
                    self.restoreScrollPositionIfNeeded()
                    self.probeOfflineAPI()
                } catch {
                    // 一覧が取れなければ、端末内のダウンロード済みだけで
                    // 組み立てた一覧へ切り替える (切り替えられたときは
                    // 失敗の文は出さない)。
                    if !self.enterOfflineFallbackIfAvailable(), self.programs.isEmpty {
                        self.statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。\n(\(error.localizedDescription))"
                    }
                }
                self.isLoading = false
                self.endRefreshingAll()
                self.applyPendingSearchReloadIfNeeded()
                self.applyPendingOperationReloadIfNeeded()
                // 読み込み中に接続先が変わっていたら、今の一覧は前の
                // 接続先のものなので、新しい接続先で取り直す。
                if SettingsStore.shared.baseURL?.absoluteString != baseURLAtStart {
                    self.refresh()
                }
                // 画面を埋め切れていないときは、続きを読み足す。
                DispatchQueue.main.async { [weak self] in
                    self?.loadMoreIfNeeded()
                }
            }
        }
    }

    /// スクロール位置の復元先の録画が見つかるまで、サーバー側の
    /// 刻みを先に読み込む。復元待ちが無いとき・条件が保存時点と
    /// 違うとき・見つかったとき・全部読み終わったときは何もしない。
    /// 途中の刻みが取れなかったときも、取れた分までで止める
    /// (復元はピクセルの控えで代替する)。
    private func preloadChunksForScrollRestore() async {
        guard let pending = pendingScrollRestore,
              pending.order == sortOrder,
              pending.unwatchedOnly == unwatchedOnly,
              pending.protectedOnly == protectedOnly else { return }
        while !programs.contains(where: { $0.id == pending.programID }),
              programs.count < total, loadedChunkCount < 50 {
            let nextPage = loadedChunkCount + 1
            guard let response = try? await APIClient.shared.fetchVideos(
                page: nextPage, order: sortOrder, searchQuery: searchText)
            else { break }
            total = response.total
            loadedChunkCount = nextPage
            if response.recorded_programs.isEmpty { break }
            let existing = Set(programs.map { $0.id })
            programs += response.recorded_programs.filter { !existing.contains($0.id) }
        }
    }

    /// 続きがあるかどうか。端末側の絞り込みの経路では手元の結果の
    /// 残り、サーバー側の経路では全件数との差で決める。
    private var hasMoreToLoad: Bool {
        if isOfflineFallback { return false }
        if usesFilteredReveal { return programs.count < filteredPrograms.count }
        return programs.count < total
    }

    /// 末尾近くまでスクロールしていたら、次の刻みを読み足す。
    /// 画面を埋め切れていない (スクロールできない) ときにも続きを
    /// 読み足して埋めるため、読み込みの完了側からも呼ばれる。
    private func loadMoreIfNeeded() {
        guard hasMoreToLoad, !isLoading, !isLoadingMore,
              !isDragSelecting, !isScrollRestoring else { return }
        let scrollView = activeScrollView
        let distanceToBottom = scrollView.contentSize.height
            - scrollView.bounds.height - scrollView.contentOffset.y
        guard distanceToBottom < max(scrollView.bounds.height, 480) else { return }
        loadMore()
    }

    /// 次の刻みを読み足す。サーバー側の刻みで読む経路は通信し、
    /// その間だけ末尾に読み込み中の印を出す。端末側の絞り込みの
    /// 経路は、手元の結果から出すだけなので通信も印も無い。
    private func loadMore() {
        if usesFilteredReveal {
            let start = programs.count
            let end = min(start + Self.pageSize, filteredPrograms.count)
            guard start < end else { return }
            programs += filteredPrograms[start ..< end]
            appendContent(from: start)
            // まだ画面を埋めていないときは、続けて出す。
            DispatchQueue.main.async { [weak self] in
                self?.loadMoreIfNeeded()
            }
            return
        }
        loadMoreSequence += 1
        let sequence = loadMoreSequence
        let nextPage = loadedChunkCount + 1
        let baseURLAtStart = loadedBaseURLString
        setLoadingMore(true)
        Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await APIClient.shared.fetchVideos(
                    page: nextPage, order: self.sortOrder, searchQuery: self.searchText)
                // 読み足しの間に読み直しが始まっていたら、この結果は
                // 捨てる (読み直し側が末尾の表示も戻している)。
                guard sequence == self.loadMoreSequence else { return }
                // 接続先が変わっていたら捨てる (読み直し側が新しい
                // 接続先で取り直す)。
                guard SettingsStore.shared.baseURL?.absoluteString == baseURLAtStart else {
                    self.setLoadingMore(false)
                    return
                }
                self.loadedChunkCount = nextPage
                self.total = response.total
                // 返ってきた刻みが空なら、サーバーの件数と中身が
                // 合っていない (件数にだけ数えられる録画がある等)
                // ため、ここで打ち切る。打ち切らないと「まだある」
                // 判定のままになり、末尾で通信が止まらなくなる。
                if response.recorded_programs.isEmpty {
                    self.total = self.programs.count
                }
                // 読み足しの間に先頭へ新しい録画が増えていると、刻みの
                // 境目がずれて同じ録画が重なることがあるため、ID で重なりを除く。
                let existing = Set(self.programs.map { $0.id })
                let fresh = response.recorded_programs.filter { !existing.contains($0.id) }
                let start = self.programs.count
                self.programs += fresh
                self.countLabel.text = self.total > 0 ? "\(self.total)件" : nil
                self.setLoadingMore(false)
                if !fresh.isEmpty {
                    self.appendContent(from: start)
                }
                // まだ画面を埋めていないときは、続けて読み足す。
                DispatchQueue.main.async { [weak self] in
                    self?.loadMoreIfNeeded()
                }
            } catch {
                // 読み足しの失敗は静かに諦める。次に末尾へ来たときに
                // また試す (一覧そのものの失敗の表示は、先頭の
                // 読み込みが担う)。
                guard sequence == self.loadMoreSequence else { return }
                self.setLoadingMore(false)
            }
        }
    }

    /// 読み足した分だけ、行と項目を差し込む (先頭からの読み直しでは
    /// 使わない)。直前まで末尾だった行は、まとまりの位置 (角丸の
    /// 付き方) が変わるため、合わせて出し直す。
    private func appendContent(from start: Int) {
        let end = programs.count
        guard start < end else { return }
        let section = programsSection
        tableView.performBatchUpdates {
            tableView.insertRows(
                at: (start ..< end).map { IndexPath(row: $0, section: section) },
                with: .none)
            if start > 0 {
                tableView.reloadRows(
                    at: [IndexPath(row: start - 1, section: section)], with: .none)
            }
        }
        collectionView.performBatchUpdates {
            collectionView.insertItems(
                at: (start ..< end).map { IndexPath(item: $0, section: section) })
            if start > 0 {
                collectionView.reloadItems(
                    at: [IndexPath(item: start - 1, section: section)])
            }
        }
    }

    /// 読み足しの状態を、末尾の表示へ反映する。グリッドでは末尾の
    /// 入れ物の大きさが変わるため、組み直しを促す。
    private func setLoadingMore(_ loading: Bool) {
        guard isLoadingMore != loading else { return }
        isLoadingMore = loading
        if loading {
            loadMoreIndicator.startAnimating()
        } else {
            loadMoreIndicator.stopAnimating()
        }
        if isGridMode {
            gridLayout.invalidateLayout()
        } else {
            layoutLoadMoreFooter()
        }
    }

    /// 一覧表示のときの、末尾の読み足し表示の大きさを合わせる
    /// (テーブルの末尾は枠の大きさで高さが決まるため)。
    private func layoutLoadMoreFooter() {
        let size = CGSize(
            width: tableView.bounds.width,
            height: isLoadingMore ? Self.loadMoreFooterHeight : 0)
        if loadMoreFooterView.frame.size != size {
            loadMoreFooterView.frame = CGRect(origin: .zero, size: size)
            tableView.tableFooterView = loadMoreFooterView
        }
    }

    /// フィルタ用に全刻み (Web 版と同じ最大50刻み) を、サーバーの並び順の
    /// まま取得して絞り込み、先頭の刻みを表示する。
    /// 絞り込みは端末側で、並びはサーバーの並びをそのまま保つ (Web 版と同じ)。
    /// 検索の言葉があるときは、集める元をサーバー側の検索結果にし、
    /// 端末側では絞り込みの判定だけを重ねる。
    private func loadAllForFilter(baseURLAtStart: String?) {
        // 集める元は、開始時点の検索の言葉で決める。途中で言葉が
        // 変わっていたら、完了後に控えの仕組みで読み直される。
        let query = searchText
        let useServerSearch = !query.isEmpty
        Task { [weak self] in
            guard let self else { return }
            do {
                var collected: [RecordedProgram] = []
                var page = 1
                var allTotal = Int.max
                while collected.count < allTotal, page <= 50 {
                    let response = try await APIClient.shared.fetchVideos(page: page, order: self.sortOrder, searchQuery: query)
                    allTotal = response.total
                    collected += response.recorded_programs
                    if response.recorded_programs.isEmpty { break }
                    page += 1
                }
                self.loadedBaseURLString = baseURLAtStart
                // 取得した全件は控えておき、検索の言葉が変わったときは
                // 通信し直さず手元で絞り直せるようにする。
                // ただし検索結果を集めた控えは、言葉が変わったときの
                // 絞り直しには使えない (対象が言葉で変わるため)。
                self.allCollectedPrograms = collected
                self.hasCollectedAllPrograms = true
                self.collectedSearchQuery = useServerSearch ? query : nil
                self.filteredPrograms = collected.filter {
                    // 検索の言葉があるときは、集めた時点でサーバー側の
                    // 検索が済んでいるため、端末側の題名一致は重ねない。
                    self.matchesFilters($0) && (useServerSearch || self.matchesSearch($0))
                }
                // Web 版と同じく、件数表示は絞り込み後の件数にする。
                self.total = self.filteredPrograms.count
                self.isOfflineFallback = false
                self.usesFilteredReveal = true
                self.loadedChunkCount = 0
                // 先頭の刻みだけをまず出す。続きは末尾近くで読み足す。
                self.programs = Array(self.filteredPrograms.prefix(Self.pageSize))
                // スクロール位置の復元先が先頭の刻みに無ければ、
                // 見つかるまで手元の結果から出し広げる。
                if let pending = self.pendingScrollRestore,
                   pending.order == self.sortOrder,
                   pending.unwatchedOnly == self.unwatchedOnly,
                   pending.protectedOnly == self.protectedOnly,
                   !self.programs.contains(where: { $0.id == pending.programID }),
                   let index = self.filteredPrograms.firstIndex(where: { $0.id == pending.programID }) {
                    let end = min(
                        (index / Self.pageSize + 1) * Self.pageSize,
                        self.filteredPrograms.count)
                    self.programs = Array(self.filteredPrograms.prefix(end))
                }
                self.applyLoadedContent()
                self.saveViewState()
                self.restoreScrollPositionIfNeeded()
                self.probeOfflineAPI()
            } catch {
                if !self.enterOfflineFallbackIfAvailable(), self.programs.isEmpty {
                    self.statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。\n(\(error.localizedDescription))"
                }
            }
            self.isLoading = false
            self.endRefreshingAll()
            self.applyPendingSearchReloadIfNeeded()
            self.applyPendingOperationReloadIfNeeded()
            // 読み込み中に接続先が変わっていたら、今の一覧は前の
            // 接続先のものなので、新しい接続先で取り直す。
            if SettingsStore.shared.baseURL?.absoluteString != baseURLAtStart {
                self.refresh()
            }
            // 画面を埋め切れていないときは、続きを読み足す。
            DispatchQueue.main.async { [weak self] in
                self?.loadMoreIfNeeded()
            }
        }
    }

    /// 読み込み後の共通の反映。一覧を先頭に戻し、件数表示を更新する。
    private func applyLoadedContent() {
        if programs.isEmpty {
            // 検索中で1件も無いときは、Web 版の検索結果と同じ文面にする。
            statusLabel.text = searchText.isEmpty
                ? "録画番組がありません。"
                : "「\(searchText)」に一致する録画番組は見つかりませんでした。"
        } else {
            statusLabel.text = nil
        }
        countLabel.text = total > 0 ? "\(total)件" : nil
        // 一覧の中身が変わると「選択する」のピルの出し分けも変わるため、
        // 先頭まわりを組み直す。
        refreshHeadContainer()
        reloadContent()
        // 先頭からの読み直しでは一覧の先頭に戻る。
        activeScrollView.setContentOffset(.zero, animated: false)
    }

    // MARK: - フィルタと並び替え

    /// フィルタボタンのメニューを、いまの状態に合わせて作り直す。
    /// 中身は Web 版のスマホ縦のメニューと同じ並び:
    /// 未視聴のみ／保護中のみ (トグル) → 区切り → 新しい順／古い順 (並び替え)。
    /// 拡張版ではさらに区切りの下に「今日のハイライト」を足す
    /// (Web 版では録画一覧の見出し横のチップボタンだが、アプリでは
    /// このメニューに寄せる。絞り込みではなく別の画面が開く)。
    private func makeFilterMenu() -> UIMenu {
        let unwatchedAction = UIAction(
            title: "未視聴のみ",
            state: unwatchedOnly ? .on : .off
        ) { [weak self] _ in
            self?.toggleUnwatchedOnly()
        }
        // トグルは押してもメニューを閉じない (Web 版のメニューと同じ)。
        unwatchedAction.attributes.insert(.keepsMenuPresented)
        let protectedAction = UIAction(
            title: "保護中のみ",
            state: protectedOnly ? .on : .off
        ) { [weak self] _ in
            self?.toggleProtectedOnly()
        }
        protectedAction.attributes.insert(.keepsMenuPresented)
        let newestAction = UIAction(
            title: "新しい順",
            state: sortOrder == "desc" ? .on : .off
        ) { [weak self] _ in
            self?.changeSortOrder("desc")
        }
        let oldestAction = UIAction(
            title: "古い順",
            state: sortOrder == "asc" ? .on : .off
        ) { [weak self] _ in
            self?.changeSortOrder("asc")
        }
        // まとまりごとに区切りを入れるため、内側のメニューで分ける。
        // 「保護中のみ」は録画の保護のトグルがオンのときだけ
        // (オフでは保護の機能自体を出さない)。
        let filterActions: [UIAction] = AppEdition.protectionEnabled
            ? [unwatchedAction, protectedAction]
            : [unwatchedAction]
        var groups: [UIMenuElement] = [
            UIMenu(options: .displayInline, children: filterActions),
            UIMenu(options: .displayInline, children: [newestAction, oldestAction]),
        ]
        // 「今日のハイライト」はアプリだけで完結するため常時出す
        // (拡張オプションのトグルからは外した)。
        let highlightsAction = UIAction(
            title: "今日のハイライト",
            image: UIImage(systemName: "flame")
        ) { [weak self] _ in
            self?.showHighlights()
        }
        groups.append(UIMenu(options: .displayInline, children: [highlightsAction]))
        return UIMenu(children: groups)
    }

    /// 「今日のハイライト」の画面を開く。再生が始まったら、
    /// 最初の区間の録画の再生画面へ移る (続きの区間は再生画面側が
    /// 順に進める)。
    private func showHighlights() {
        let highlights = HighlightsViewController()
        highlights.onStartPlayback = { [weak self] program in
            self?.openRecordedPlayer(PlayerViewController(program: program))
        }
        present(highlights, animated: true)
    }

    /// 「未視聴のみ」フィルタの切り替え。変えたら先頭から読み直す。
    private func toggleUnwatchedOnly() {
        guard !isLoading else { return }
        unwatchedOnly.toggle()
        reloadFromFirstPage()
    }

    /// 「保護中のみ」フィルタの切り替え。変えたら先頭から読み直す。
    private func toggleProtectedOnly() {
        guard !isLoading else { return }
        protectedOnly.toggle()
        reloadFromFirstPage()
    }

    /// 並び替えの切り替え。変えたら先頭から読み直す (Web 版と同じ)。
    private func changeSortOrder(_ order: String) {
        guard !isLoading, order != sortOrder else { return }
        sortOrder = order
        reloadFromFirstPage()
    }

    /// フィルタや並び順を変えたあとの共通の手続き。
    /// ボタンの見た目とメニューを作り直し、状態を保存して、先頭から読み直す。
    private func reloadFromFirstPage() {
        if isSelectionMode { exitSelectionMode() }
        updateFilterButtonAppearance()
        filteredPrograms = []
        // 並び順が変わると全件の控えの並びも合わなくなるため、捨てる。
        allCollectedPrograms = []
        hasCollectedAllPrograms = false
        collectedSearchQuery = nil
        total = 0
        saveViewState()
        loadInitial()
    }

    /// フィルタボタンの見た目とメニューを、いまの状態に合わせる。
    /// ON のフィルタがあるときは、べた塗りにはせず、アクセント色の
    /// 薄い地と文字で示し、右上に ON の件数の印を出す (標準の
    /// フィルタボタンの示し方)。
    private func updateFilterButtonAppearance() {
        let onCount = (unwatchedOnly ? 1 : 0) + (protectedOnly ? 1 : 0)
        if onCount > 0 {
            filterButton.backgroundColor = AppPalette.accent.withAlphaComponent(0.15)
            filterButton.layer.borderColor = AppPalette.accent.withAlphaComponent(0.45).cgColor
            filterButton.setTitleColor(AppPalette.accent, for: .normal)
            filterButton.tintColor = AppPalette.accent
            filterBadgeLabel.text = "\(onCount)"
            filterBadgeLabel.isHidden = false
        } else {
            filterButton.backgroundColor = .clear
            filterButton.layer.borderColor = AppPalette.fieldBorder.cgColor
            filterButton.setTitleColor(AppPalette.text, for: .normal)
            filterButton.tintColor = AppPalette.text
            filterBadgeLabel.isHidden = true
        }
        filterButton.menu = makeFilterMenu()
    }

    // MARK: - 検索

    /// 検索欄を開く。開いたらそのまま入力に移る (Web 版と同じ)。
    @objc private func openSearch() {
        guard !isSearchBarOpen else { return }
        isSearchBarOpen = true
        refreshHeadContainer()
        searchField.becomeFirstResponder()
    }

    /// 検索欄を閉じる。Web 版の「×」と同じく、入れた言葉を消して
    /// 欄を閉じる。アプリでは言葉そのものが絞り込みなので、
    /// 絞り込みも解けて全件に戻る。
    @objc private func closeSearch() {
        guard isSearchBarOpen else { return }
        isSearchBarOpen = false
        searchField.text = ""
        searchField.resignFirstResponder()
        refreshHeadContainer()
        if !searchText.isEmpty {
            searchText = ""
            applySearchChange()
        }
    }

    /// 画面左端からの右へのなぞり。検索を閉じる (「×」と同じ)。
    @objc private func searchEdgePanned(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard gesture.state == .began else { return }
        closeSearch()
    }

    /// 入力のたびに呼ばれる。今の言葉で絞り直す。
    /// 日本語の変換中は、確定してから反映する。
    /// 打つたびに反映すると、その都度サーバーへ検索に行くことに
    /// なるため、短く待ってから反映する (間引き)。待つ間にまた
    /// 打たれたら、先の予約は取り消して、最後の言葉でだけ反映する。
    @objc private func searchFieldChanged() {
        guard searchField.markedTextRange == nil else { return }
        let newText = (searchField.text ?? "").trimmingCharacters(in: .whitespaces)
        guard newText != searchText else { return }
        searchText = newText
        searchDebounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.applySearchChange()
        }
        searchDebounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: workItem)
    }

    /// 検索の言葉が変わったあとの共通の手続き。読み直しやフィルタの
    /// 変更と同じく、選択中なら終える。全件の控え (通常の一覧の
    /// 全件) が使えるときは通信せず手元で絞り直し、無いときは
    /// 先頭から読み直す。
    private func applySearchChange() {
        // 間引きの予約が残っていたら取り消す (閉じる操作などから
        // 直接呼ばれたときに、あとから二重に反映しないため)。
        searchDebounceWorkItem?.cancel()
        searchDebounceWorkItem = nil
        // シリーズの検索は、録画の検索と並行して行う。
        updateSearchSeries()
        if isSelectionMode { exitSelectionMode() }
        guard !isLoading else {
            pendingSearchReload = true
            return
        }
        if hasCollectedAllPrograms, collectedSearchQuery == nil, isFilterActive {
            filteredPrograms = allCollectedPrograms.filter {
                matchesFilters($0) && matchesSearch($0)
            }
            total = filteredPrograms.count
            usesFilteredReveal = true
            // 先頭の刻みだけをまず出す。続きは末尾近くで読み足す。
            programs = Array(filteredPrograms.prefix(Self.pageSize))
            applyLoadedContent()
        } else {
            hasCollectedAllPrograms = false
            allCollectedPrograms = []
            collectedSearchQuery = nil
            loadInitial()
        }
    }

    /// 読み込みが終わった時点で、読み込み中に変わった検索が残って
    /// いたら絞り直す (読み込みの完了側から呼ばれる)。
    private func applyPendingSearchReloadIfNeeded() {
        guard pendingSearchReload else { return }
        pendingSearchReload = false
        applySearchChange()
    }

    /// 検索の言葉に合わせて、シリーズの検索を取り直す。結果は
    /// 最初のページだけを使い、録画の結果の上に区切りとして出す。
    /// 該当が無いとき・取得できないとき (受け口の無いサーバーを
    /// 含む) は区切りごと出さない。録画の検索の成否には影響しない。
    private func updateSearchSeries() {
        let query = searchText
        guard !query.isEmpty else {
            searchSeriesQuery = nil
            if !searchSeriesResults.isEmpty {
                searchSeriesResults = []
                reloadContent()
            }
            return
        }
        guard searchSeriesQuery != query else { return }
        searchSeriesQuery = query
        Task { [weak self] in
            guard let self else { return }
            let response = await APIClient.shared.searchSeries(query: query, page: 1)
            // 言葉が変わっていたら、遅れて着いた結果は使わない。
            guard self.searchText == query, self.searchSeriesQuery == query else { return }
            self.searchSeriesResults = response?.series_list ?? []
            self.reloadContent()
        }
    }

    /// 番組への操作 (視聴済み・保護・ゴミ箱など) の完了後に一覧を
    /// 読み直す。読み込み中なら、終わったあとに読み直すよう控えて
    /// おく。通常の読み直しは読み込み中に呼ぶと捨てられてしまうため、
    /// 操作後の読み直しはこの受け口を通す。
    private func reloadAfterOperation() {
        guard !isLoading else {
            pendingOperationReload = true
            return
        }
        refresh()
    }

    /// 読み込みが終わった時点で、読み込み中に終わった操作が残って
    /// いたら読み直す (読み込みの完了側から呼ばれる)。この時点で
    /// 別の読み込みが始まっていたら、控えを立て直してその完了時に
    /// 回す。
    private func applyPendingOperationReloadIfNeeded() {
        guard pendingOperationReload else { return }
        pendingOperationReload = false
        reloadAfterOperation()
    }

    /// 検索の判定。題名とシリーズ名への部分一致 (大文字と小文字は
    /// 区別しない)。シリーズ名は、題名とは別に持っている番組だけ。
    private func matchesSearch(_ program: RecordedProgram) -> Bool {
        guard !searchText.isEmpty else { return true }
        if program.title.localizedCaseInsensitiveContains(searchText) { return true }
        if let seriesTitle = program.series_title,
           seriesTitle.localizedCaseInsensitiveContains(searchText) { return true }
        return false
    }

    // MARK: - 表示状態の保存と復元

    /// 表示状態 (並び順・両フィルタ・表示の切り替え) とスクロール
    /// 位置を端末ローカルに保存する。
    /// Web 版も端末ローカル保存で、開くたびに復元する。
    private func saveViewState() {
        var state: [String: Any] = [
            "order": sortOrder,
            "unwatched_only": unwatchedOnly,
            "protected_only": protectedOnly,
            "display_mode": displayMode.rawValue,
        ]
        // スクロール位置は、目印が取れているときだけ一緒に保存する。
        if let markerID = scrollMarkerProgramID {
            state["scroll_program_id"] = markerID
            state["scroll_offset"] = Double(scrollMarkerOffset)
            state["scroll_top"] = Double(scrollFallbackTop)
        }
        UserDefaults.standard.set(state, forKey: Self.viewStateKey)
    }

    /// 保存しておいた表示状態を読み戻す。
    /// スクロール位置 (目印の録画とずれ、ピクセルの控え) も読み戻し、
    /// 最初の読み込みの後に条件が一致すれば戻す (Web 版と同じ)。
    /// アプリは再生画面から戻っても一覧を作り直さないため、戻す場面は
    /// 起動し直したときと読み直したときになる。
    private func restoreViewState() {
        guard let state = UserDefaults.standard.dictionary(forKey: Self.viewStateKey) else { return }
        if let order = state["order"] as? String, order == "desc" || order == "asc" {
            sortOrder = order
        }
        unwatchedOnly = state["unwatched_only"] as? Bool ?? false
        // 録画の保護がオフでは、保護中のみフィルタは無いものとして扱う。
        protectedOnly = AppEdition.protectionEnabled && (state["protected_only"] as? Bool ?? false)
        // 表示の形式は3値で保存する。3値化より前の2値の控え
        // (display_grid) しか無いときは、true をグリッド、
        // false をカードの一覧として読み替える。
        if let raw = state["display_mode"] as? String,
           let mode = DisplayMode(rawValue: raw) {
            displayMode = mode
        } else if let wasGrid = state["display_grid"] as? Bool {
            displayMode = wasGrid ? .grid : .cards
        }
        if let markerID = state["scroll_program_id"] as? Int {
            pendingScrollRestore = (
                programID: markerID,
                offset: CGFloat((state["scroll_offset"] as? NSNumber)?.doubleValue ?? 0),
                fallbackTop: CGFloat((state["scroll_top"] as? NSNumber)?.doubleValue ?? 0),
                order: sortOrder,
                unwatchedOnly: unwatchedOnly,
                protectedOnly: protectedOnly)
        }
    }

    // MARK: - スクロール位置の保存と復元

    /// いまのスクロール位置を目印として取り込む (画面の上端付近に
    /// 見えている先頭の録画と、その上端からのずれ)。
    private func captureScrollMarker() {
        if isGridMode {
            guard let first = collectionView.indexPathsForVisibleItems
                    .filter({ $0.section == programsSection })
                    .min(by: { $0.item < $1.item }),
                  programs.indices.contains(first.item) else { return }
            let rowTop = gridLayout.layoutAttributesForItem(at: first)?.frame.origin.y
                ?? collectionView.contentOffset.y
            scrollMarkerProgramID = programs[first.item].id
            scrollMarkerOffset = collectionView.contentOffset.y - rowTop
            scrollFallbackTop = collectionView.contentOffset.y
            return
        }
        guard let first = tableView.indexPathsForVisibleRows?.first,
              first.section == programsSection,
              programs.indices.contains(first.row) else { return }
        let rowTop = tableView.rectForRow(at: first).origin.y
        scrollMarkerProgramID = programs[first.row].id
        scrollMarkerOffset = tableView.contentOffset.y - rowTop
        scrollFallbackTop = tableView.contentOffset.y
    }

    /// スクロールに合わせて目印を取り直して保存する (間引きつき)。
    /// 読み込み中と復元の合わせ直し中は保存しない。
    /// 末尾近くまで来たら、次の刻みの読み足しも判定する (保存の
    /// 間引きとは別に、毎回判定する)。
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // 横滑りで開いたままの帯は、スクロールが始まったら閉じる
        // (横滑りの最中はスクロール自体が止まるため、ここに来るのは
        // 帯を開いたあとのスクロールだけ)。
        tableSwipeDelete.reset()
        gridSwipeDelete.reset()
        if scrollView === activeScrollView {
            loadMoreIfNeeded()
        }
        guard scrollView === tableView || scrollView === collectionView,
              scrollSaveEnabled, !isScrollRestoring else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastScrollSaveAt >= 0.25 else { return }
        lastScrollSaveAt = now
        captureScrollMarker()
        saveViewState()
    }

    /// 利用者がスクロールを始めたら、復元の合わせ直しは取り消す。
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === tableView || scrollView === collectionView,
              isScrollRestoring else { return }
        scrollRestoreTimer?.invalidate()
        scrollRestoreTimer = nil
        isScrollRestoring = false
    }

    /// 最初の読み込みの後、保存しておいたスクロール位置へ戻す。
    /// 並び順・絞り込みが保存時点と一致するときだけ戻し、
    /// サムネイルの高さが落ち着くまで約1.5秒の間、少しずつ
    /// 合わせ直す (Web 版と同じ)。目印の録画が見つからなければ
    /// ピクセルの控えで戻す。
    private func restoreScrollPositionIfNeeded() {
        scrollSaveEnabled = true
        guard let pending = pendingScrollRestore else { return }
        pendingScrollRestore = nil
        guard pending.order == sortOrder,
              pending.unwatchedOnly == unwatchedOnly,
              pending.protectedOnly == protectedOnly else { return }
        isScrollRestoring = true
        applyScrollRestore(pending)
        scrollRestoreTicks = 0
        scrollRestoreTimer?.invalidate()
        scrollRestoreTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            self.scrollRestoreTicks += 1
            self.applyScrollRestore(pending)
            if self.scrollRestoreTicks >= 15 {
                timer.invalidate()
                self.scrollRestoreTimer = nil
                self.isScrollRestoring = false
            }
        }
    }

    /// 復元先の位置へ実際に送る (目印の録画の上端 + ずれ、
    /// 無ければピクセルの控え。どちらも収まる範囲に丸める)。
    private func applyScrollRestore(
        _ pending: (programID: Int, offset: CGFloat, fallbackTop: CGFloat,
                    order: String, unwatchedOnly: Bool, protectedOnly: Bool)
    ) {
        var target: CGFloat?
        if let row = programs.firstIndex(where: { $0.id == pending.programID }) {
            if isGridMode {
                if let attributes = gridLayout.layoutAttributesForItem(
                    at: IndexPath(item: row, section: programsSection)) {
                    target = attributes.frame.origin.y + pending.offset
                }
            } else {
                target = tableView.rectForRow(at: IndexPath(row: row, section: programsSection)).origin.y + pending.offset
            }
        } else if pending.fallbackTop > 0 {
            target = pending.fallbackTop
        }
        guard let target else { return }
        let scrollView = activeScrollView
        let maxY = max(scrollView.contentSize.height - scrollView.bounds.height, 0)
        scrollView.setContentOffset(
            CGPoint(x: 0, y: min(max(target, 0), maxY)), animated: false)
    }

    /// フィルタの判定 (Web 版の物差し)。ON の条件はすべて満たすものだけ残す (AND)。
    /// 未視聴: 見た割合が取れない (null) ものと、0.9 未満のもの。
    /// 保護中: 保護の状態が「保護中」(true) のものだけ。状態不明 (null) は含めない。
    private func matchesFilters(_ program: RecordedProgram) -> Bool {
        if unwatchedOnly {
            if let ratio = program.watched_ratio, ratio >= 0.9 { return false }
        }
        if protectedOnly, program.is_protected != true { return false }
        return true
    }

    // MARK: - UITableViewDataSource

    func numberOfSections(in tableView: UITableView) -> Int {
        // 検索でシリーズが見つかったときだけ、先頭にシリーズの
        // 区切りを足す。
        showsSearchSeriesSection ? 2 : 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if showsSearchSeriesSection, section == 0 { return searchSeriesResults.count }
        return programs.count
    }

    /// 検索のシリーズの区切りには「シリーズ」の見出しを出す。
    /// オフライン表示のときは、録画の区切りの頭にその旨の行を出す。
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        if showsSearchSeriesSection, section == 0 {
            return SeriesSectionHeader.makeView(text: "シリーズ")
        }
        guard isOfflineFallback else { return nil }
        let container = UIView()
        container.backgroundColor = AppPalette.background
        let label = UILabel()
        label.text = "オフラインのため、ダウンロード済みのみ表示しています"
        label.font = .scaledSystemFont(ofSize: 12.5)
        label.textColor = AppPalette.metaText
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -16),
        ])
        return container
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if showsSearchSeriesSection, section == 0 { return SeriesSectionHeader.height }
        return isOfflineFallback ? 34 : 0
    }

    /// 変換の口の有無を、一覧の先頭の録画で確かめる (入口の
    /// 出し分けの材料。結果はダウンロードの担当が控える)。
    private func probeOfflineAPI() {
        guard let first = programs.first else { return }
        Task {
            await OfflineDownloadManager.shared.probeAPIAvailability(videoID: first.id)
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        // 検索のシリーズの区切りの行は、シリーズの行で出す。
        if showsSearchSeriesSection, indexPath.section == 0 {
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: SeriesRowCell.reuseID, for: indexPath) as? SeriesRowCell,
                searchSeriesResults.indices.contains(indexPath.row) else {
                return UITableViewCell()
            }
            cell.configure(with: searchSeriesResults[indexPath.row])
            cell.configureGroupPosition(VideoCell.groupPosition(
                row: indexPath.row, count: searchSeriesResults.count))
            return cell
        }
        // 細い行の形式では、マイリスト等と同じ細い行のセルで出す。
        // 印・進み具合・長さ・ダウンロードの印・選択の印は、
        // 細い行のセルの側にカードと同じ出し方がそろっている。
        if isCompactMode {
            let cell = tableView.dequeueReusableCell(withIdentifier: CompactVideoCell.reuseID, for: indexPath) as! CompactVideoCell
            let program = programs[indexPath.row]
            cell.configure(with: program)
            cell.configureOfflineBadge(
                downloaded: OfflineVideoLibrary.shared.contains(videoID: program.id),
                phase: OfflineDownloadManager.shared.phase(for: program.id))
            cell.configureSelection(
                active: isSelectionMode,
                selected: selectedProgramsByID[program.id] != nil)
            cell.configureCardMenu(isSelectionMode ? nil : { [weak self] in
                self?.cardMenu(for: program)
            })
            cell.configureMylistButton(style: nil)
            loadThumbnail(for: program, intoCompactCell: cell)
            if let channelID = program.channel?.id {
                if let cached = logoCache.object(forKey: channelID as NSString) {
                    cell.setLogo(cached)
                } else {
                    loadLogo(channelID: channelID, at: indexPath)
                }
            }
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: VideoCell.reuseID, for: indexPath) as! VideoCell
        let program = programs[indexPath.row]
        // 録画一覧の行は YouTube 式に簡素化し、説明文は出さない。
        cell.configure(with: program, showsDescription: false)
        // 一覧全体で1枚の面にする (Web 版の録画一覧の組み方)。
        cell.configureGroupPosition(
            VideoCell.groupPosition(row: indexPath.row, count: programs.count))
        cell.configureOfflineBadge(
            downloaded: OfflineVideoLibrary.shared.contains(videoID: program.id),
            phase: OfflineDownloadManager.shared.phase(for: program.id))
        cell.configureSelection(
            active: isSelectionMode,
            selected: selectedProgramsByID[program.id] != nil)
        // 「⋮」ボタン。選択中は出さない (以前の長押しメニューと
        // 同じく、選択中はタップでの付け外しに一本化する)。
        cell.configureCardMenu(isSelectionMode ? nil : { [weak self] in
            self?.cardMenu(for: program)
        })
        // マイリストの操作は「⋮」メニューの中へ移したため、
        // セル上の独立したボタンは出さない (選択中も同じ)。
        cell.configureMylistButton(style: nil)
        loadThumbnail(for: program, into: cell)
        // 局ロゴはキャッシュにあればその場で出し、無ければ行ごとに後から読み込む
        // (一覧の表示をロゴの取得で待たせない)。
        if let channelID = program.channel?.id {
            if let cached = logoCache.object(forKey: channelID as NSString) {
                cell.setLogo(cached)
            } else {
                loadLogo(channelID: channelID, at: indexPath)
            }
        }
        return cell
    }

    /// 局ロゴを取ってきて、表示中の行がまだ同じ番組ならその場で反映する。
    /// 取れなかった局 (ロゴ無しなど) は文字だけのままにし、再取得もしない。
    private func loadLogo(channelID: String, at indexPath: IndexPath) {
        guard !failedLogoIDs.contains(channelID),
              !logoLoadingIDs.contains(channelID) else { return }
        logoLoadingIDs.insert(channelID)
        Task { [weak self] in
            guard let self else { return }
            defer { self.logoLoadingIDs.remove(channelID) }
            guard let data = try? await APIClient.shared.fetchChannelLogo(channelID: channelID),
                  let image = UIImage(data: data) else {
                self.failedLogoIDs.insert(channelID)
                return
            }
            self.logoCache.setObject(image, forKey: channelID as NSString)
            if let cell = self.tableView.cellForRow(at: indexPath) as? VideoCell,
               self.programs.indices.contains(indexPath.row),
               self.programs[indexPath.row].channel?.id == channelID {
                cell.setLogo(image)
            }
            if let cell = self.tableView.cellForRow(at: indexPath) as? CompactVideoCell,
               self.programs.indices.contains(indexPath.row),
               self.programs[indexPath.row].channel?.id == channelID {
                cell.setLogo(image)
            }
            // グリッドのセルはロゴを出さない (局名の文字だけ) ため、
            // 反映は行のセルだけにする。
        }
    }

    /// すぐに出せるサムネイル。端末に控えがあればそれを、
    /// ダウンロード済みの録画は端末内のサムネイルを先に使う
    /// (オフライン表示でも絵が出るようにするため)。どちらも
    /// 無いときは nil (サーバーへ取りに行く)。
    private func localThumbnail(for program: RecordedProgram) -> UIImage? {
        if let cached = thumbnailCache.object(forKey: NSNumber(value: program.id)) {
            return cached
        }
        if let record = OfflineVideoLibrary.shared.record(videoID: program.id),
           let url = OfflineVideoLibrary.shared.thumbnailURL(for: record),
           let data = try? Data(contentsOf: url),
           let image = UIImage(data: data) {
            thumbnailCache.setObject(image, forKey: NSNumber(value: program.id))
            return image
        }
        return nil
    }

    /// サムネイルをセルへ出す。端末に控えがあれば、その場でこのセルへ
    /// 即座に出す。選択モードに入るなどでセルが作り直されても、控えの
    /// ある番組は仮の絵のままにならない。控えが無いときだけサーバーへ
    /// 取りに行く。
    private func loadThumbnail(for program: RecordedProgram, into cell: VideoCell) {
        if let image = localThumbnail(for: program) {
            cell.setThumbnail(image)
            return
        }
        fetchThumbnail(videoID: program.id, isRetry: false)
    }

    /// 細い行のセルへサムネイルを出す (決め方は行のセルと同じ)。
    private func loadThumbnail(for program: RecordedProgram, intoCompactCell cell: CompactVideoCell) {
        if let image = localThumbnail(for: program) {
            cell.setThumbnail(image)
            return
        }
        fetchThumbnail(videoID: program.id, isRetry: false)
    }

    /// グリッドのセルへサムネイルを出す (決め方は行のセルと同じ)。
    private func loadThumbnail(for program: RecordedProgram, intoGridCell cell: VideoGridCell) {
        if let image = localThumbnail(for: program) {
            cell.setThumbnail(image)
            return
        }
        fetchThumbnail(videoID: program.id, isRetry: false)
    }

    /// サムネイルをサーバーから取る。同じ番組への取得は重ねない。
    /// 取れたら控えに入れ、いまその番組を表示しているセルへ出す
    /// (行の位置は取得が終わった時点で探し直すので、途中で一覧が
    /// 作り直されたり並びが変わったりしても取りこぼさない)。
    /// 失敗したら、少し置いて1回だけ取り直す。
    private func fetchThumbnail(videoID: Int, isRetry: Bool) {
        guard !thumbnailLoadingIDs.contains(videoID) else { return }
        thumbnailLoadingIDs.insert(videoID)
        Task { [weak self] in
            guard let self else { return }
            var image: UIImage?
            if let data = try? await APIClient.shared.fetchThumbnail(videoID: videoID) {
                image = UIImage(data: data)
            }
            self.thumbnailLoadingIDs.remove(videoID)
            if let image {
                self.thumbnailCache.setObject(image, forKey: NSNumber(value: videoID))
                self.applyThumbnail(image, videoID: videoID)
            } else if !isRetry {
                self.scheduleThumbnailRetry(videoID: videoID)
            }
        }
    }

    /// 失敗したサムネイルの取り直しを、少し置いて1回だけ行う。
    /// その番組がもう画面に出ていないときは取り直さない。
    private func scheduleThumbnailRetry(videoID: Int) {
        guard !thumbnailRetryingIDs.contains(videoID),
              thumbnailRow(videoID: videoID) != nil else { return }
        thumbnailRetryingIDs.insert(videoID)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self else { return }
            self.thumbnailRetryingIDs.remove(videoID)
            guard self.thumbnailCache.object(forKey: NSNumber(value: videoID)) == nil,
                  self.thumbnailRow(videoID: videoID) != nil else { return }
            self.fetchThumbnail(videoID: videoID, isRetry: true)
        }
    }

    /// 取れたサムネイルを、いまその番組を表示しているセルへ出す。
    /// セルが使い回されて別の番組に変わっていたら出さない。
    /// 一覧とグリッドの両方へ反映する。
    private func applyThumbnail(_ image: UIImage, videoID: Int) {
        guard let row = thumbnailRow(videoID: videoID) else { return }
        let indexPath = IndexPath(row: row, section: programsSection)
        if let cell = tableView.cellForRow(at: indexPath) as? VideoCell,
           cell.thumbnailProgramID == videoID {
            cell.setThumbnail(image)
        }
        if let cell = tableView.cellForRow(at: indexPath) as? CompactVideoCell,
           cell.thumbnailProgramID == videoID {
            cell.setThumbnail(image)
        }
        if let cell = collectionView.cellForItem(at: indexPath) as? VideoGridCell,
           cell.thumbnailProgramID == videoID {
            cell.setThumbnail(image)
        }
    }

    /// いま表示しているデータの中で、その番組の行を探す。
    private func thumbnailRow(videoID: Int) -> Int? {
        programs.firstIndex { $0.id == videoID }
    }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        // 検索のシリーズの区切りの行は、シリーズの詳細へ進む。
        if showsSearchSeriesSection, indexPath.section == 0 {
            handleSeriesTap(row: indexPath.row)
            return
        }
        handleProgramTap(row: indexPath.row)
    }

    /// シリーズの行を選んだときの動き (一覧・グリッド共用)。
    private func handleSeriesTap(row: Int) {
        guard searchSeriesResults.indices.contains(row) else { return }
        navigationController?.pushViewController(
            SeriesDetailViewController(seriesID: searchSeriesResults[row].id),
            animated: true)
    }

    /// 録画のカードを選んだときの動き (一覧・グリッド共用)。
    /// 選択中は選択の付け外し、それ以外は再生画面へ進む。
    private func handleProgramTap(row: Int) {
        guard programs.indices.contains(row) else { return }
        let program = programs[row]
        if isSelectionMode {
            // 選択中は、カードを選ぶと選択の付け外しになる (ゴミ箱と同じ)。
            if selectedProgramsByID[program.id] != nil {
                selectedProgramsByID[program.id] = nil
            } else {
                selectedProgramsByID[program.id] = program
            }
            let indexPath = IndexPath(row: row, section: programsSection)
            if let cell = tableView.cellForRow(at: indexPath) as? VideoCell {
                cell.configureSelection(
                    active: true, selected: selectedProgramsByID[program.id] != nil)
            }
            if let cell = tableView.cellForRow(at: indexPath) as? CompactVideoCell {
                cell.configureSelection(
                    active: true, selected: selectedProgramsByID[program.id] != nil)
            }
            if let cell = collectionView.cellForItem(at: indexPath) as? VideoGridCell {
                cell.configureSelection(
                    active: true, selected: selectedProgramsByID[program.id] != nil)
            }
            updateBulkBar()
            return
        }
        // ダウンロード済みの録画は、オンライン・オフラインを問わず
        // 端末内の物を再生する (同じカード・同じ再生画面の入口)。
        if let record = OfflineVideoLibrary.shared.record(videoID: program.id) {
            let player = PlayerViewController(
                program: record.makeProgram(), offlineRecord: record)
            openRecordedPlayer(player)
            return
        }
        let player = PlayerViewController(program: program)
        openRecordedPlayer(player)
    }

    /// 選択中に、カードの上から指を滑らせたときの処理
    /// (なぞって選択。ゴミ箱と同じ作り)。指の下にある行と、
    /// なぞり始めの行の間の範囲をまとめて選択／解除する。逆向きに
    /// 戻れば、範囲から外れた分はなぞる前の状態へ戻る。
    /// 範囲は読み込み済みの分の中だけ。
    ///
    /// なぞっている間、一覧自体のスクロール (指に付いて動く動き) は
    /// 止める。以前は一覧のスクロールに相乗りしていたため、指を動かすと
    /// 一覧も一緒に動いて指の下の項目が変わらず、範囲が広げられな
    /// かったうえ、指の下の行が境目で小刻みに切り替わって、表示が
    /// 震えて見えた。今は指が項目の上を移動した分だけで範囲を広げ、
    /// 画面の端に指を持っていったときだけ、端からの近さに応じた
    /// 速さで一覧が少しずつ流れる (stepDragAutoScroll)。
    ///
    /// スクロールか なぞり選択かの判定は、受け口が始まる前に
    /// 受け口の中で済ませる (DragSelectionPanGestureRecognizer)。
    /// 選択中は項目の上からのドラッグが優先して受け口に取り込まれる
    /// ので、ここに来たものは そのまま なぞり選択として扱える。
    /// 選択中に眺めるためのスクロールは、行でない場所からの
    /// ドラッグと、この端での自動スクロールで行う。
    ///
    /// 一覧とグリッドの両方の受け口がこの処理を使う。グリッドでは
    /// 「行」は番組の並び順の番号として扱い、指が通った範囲の
    /// カードをまとめて付け外しする (dragGridItem を参照)。
    @objc private func handleDragSelection(_ gesture: DragSelectionPanGestureRecognizer) {
        // 受け口が付いている側 (一覧かグリッドか) で処理を出し分ける。
        guard let scrollView = gesture.view as? UIScrollView else { return }
        switch gesture.state {
        case .began:
            guard isSelectionMode, !isBulkRunning, !isLoading else { return }
            // 起点は、指が触れた位置の行 (判定の間に指は少し動いて
            // いるため、受け口に残してある触れた位置を使う)。
            guard let row = dragIndex(at: gesture.startLocation, in: scrollView) else { return }
            dragCommitted = true
            dragGestureInProgress = gesture
            dragAnchorRow = row
            dragSelecting = selectedProgramsByID[programs[row].id] == nil
            dragRangeIDs = []
            dragBaseline = [:]
            dragAutoScrollDirection = 0
            dragFingerPoint = gesture.location(in: view)
            // 一覧が指に付いて動かないようにする (この指については
            // 一覧のスクロール側が既に外れているが、別の指で
            // 流れたりしないための用心)。引っ張って更新と、
            // スクロール位置の復元の合わせ直しも、最中は止める。
            scrollView.isScrollEnabled = false
            refreshControl.isEnabled = false
            gridRefreshControl.isEnabled = false
            scrollRestoreTimer?.invalidate()
            scrollRestoreTimer = nil
            isScrollRestoring = false
            // なぞっている間は、操作帯のボタンが指の動きに割り込ま
            // ないよう、操作帯へのタッチを止める。指が操作帯の上に
            // 行っても、端での流れが止まらないようにするため。
            bulkBar.isUserInteractionEnabled = false
            applyDragSelection(toRow: row)
            startDragAutoScroll()
        case .changed:
            guard isSelectionMode, dragCommitted, dragAnchorRow != nil else { return }
            dragFingerPoint = gesture.location(in: view)
            // 端での自動スクロールの刻みが何かの都合で止まって
            // いたら、指の動きに合わせて再開する (同じドラッグの
            // 間は、端に入るたびに流れが始まるように)。
            if dragScrollLink == nil { startDragAutoScroll() }
            if let row = dragIndex(at: gesture.location(in: scrollView), in: scrollView) {
                applyDragSelection(toRow: row)
            }
        default:
            finishDragSelection()
        }
    }

    /// なぞり選択を終える。一覧とグリッドのスクロールと、引っ張って
    /// 更新を元に戻し、途中の控えを片付ける。
    private func finishDragSelection() {
        dragScrollLink?.invalidate()
        dragScrollLink = nil
        dragAnchorRow = nil
        dragCommitted = false
        dragGestureInProgress = nil
        dragRangeIDs = []
        dragBaseline = [:]
        dragFingerPoint = nil
        dragAutoScrollDirection = 0
        tableView.isScrollEnabled = true
        collectionView.isScrollEnabled = true
        refreshControl.isEnabled = true
        gridRefreshControl.isEnabled = true
        bulkBar.isUserInteractionEnabled = true
    }

    /// なぞり選択の受け口とは同時に動かさない。一覧のスクロールは、
    /// なぞり選択の受け口が失敗するまで始めないよう頼んである
    /// (require(toFail:))。同時に動くことを許すと、その頼みが
    /// 効かなくなってしまう。
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    /// なぞり選択の受け口に渡すのは、録画の行 (グリッドではカード)
    /// の上から始めたタッチだけにする。先頭まわりなど項目でない
    /// 場所から始めたタッチは受け口に渡さないので、選択中でも
    /// そちらはそのままスクロールになる。検索のシリーズの区切りも
    /// 対象にしない。
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        if gestureRecognizer === dragSelectionGesture {
            guard let indexPath = tableView.indexPathForRow(
                at: touch.location(in: tableView)) else { return false }
            return indexPath.section == programsSection
        }
        if gestureRecognizer === gridDragSelectionGesture {
            guard let indexPath = collectionView.indexPathForItem(
                at: touch.location(in: collectionView)) else { return false }
            return indexPath.section == programsSection
        }
        return true
    }

    /// 画面が破棄されるときも、自動スクロールの刻みを止め残さない。
    deinit {
        dragScrollLink?.invalidate()
    }

    /// 端での自動スクロールの刻みを始める。
    private func startDragAutoScroll() {
        dragScrollLink?.invalidate()
        dragScrollLastTime = 0
        let link = CADisplayLink(
            target: self, selector: #selector(stepDragAutoScroll(_:)))
        link.add(to: .main, forMode: .common)
        dragScrollLink = link
    }

    /// 端の領域に指が入っている深さから、自動スクロールの速さ
    /// (1秒あたり) を決める。深さは、端の領域の内側の境目から
    /// 指までの距離。領域の中では近さの二乗で効かせるので、入口では
    /// ごくゆっくり、端そのもので上限の速さになる。指が端を超えて
    /// 一覧の外側にあるときは、超えた分でもう一段速くなり、超えた分が
    /// 端の幅の半分 (36pt) 以上で上限の1.5倍に頭打ちする。
    private static func dragScrollSpeed(forDepth depth: CGFloat) -> CGFloat {
        let ratio = max(0, depth) / dragEdgeLength
        if ratio <= 1 {
            return dragMaxScrollSpeed * ratio * ratio
        }
        return dragMaxScrollSpeed * (1 + min(ratio - 1, 0.5))
    }

    /// 表示の刻みごとに、指が画面の端にあれば一覧を少し流す。
    /// 端に近いほど速くなり、端から離れれば止まる。速さの決め方は
    /// dragScrollSpeed(forDepth:) のとおりで、端そのものでは1秒に
    /// 420pt、指が端の外側まで出ればその1.5倍まで速くなる。
    @objc private func stepDragAutoScroll(_ link: CADisplayLink) {
        guard dragAnchorRow != nil else { return }
        // 流す先は、なぞっている側 (一覧かグリッドか)。
        guard let gesture = dragGestureInProgress,
              let scrollView = gesture.view as? UIScrollView else { return }
        // 指の位置は、刻みのたびに受け口から取り直す。指の動きの
        // 通知だけを頼りにすると、通知が止まったときに最後の位置で
        // 固まって、同じドラッグの間は流れが再開しなくなるため。
        if gesture.state == .began || gesture.state == .changed {
            dragFingerPoint = gesture.location(in: view)
        }
        guard let finger = dragFingerPoint else { return }
        defer { dragScrollLastTime = link.timestamp }
        guard dragScrollLastTime > 0 else { return }
        let dt = min(link.timestamp - dragScrollLastTime, 0.05)
        // 一覧の見えている範囲 (画面全体での座標)。下の端は操作帯の
        // 上端に置く。指が操作帯の上にあるときは「一番下の端に
        // いる」扱いで、深さが端の幅を超えた分だけ速くなり、
        // 流れは止まらない。
        let visibleTop = scrollView.frame.minY
        let visibleBottom = scrollView.frame.maxY
            - (isSelectionMode ? Self.bulkBarHeight : 0)
        // 端に入った向きは、境目から少し (16pt) 外れるまで保つ。
        // 境目ぎりぎりで指がわずかに揺れるたび、流れが入ったり
        // 止まったりを繰り返して、小刻みに跳ねて見えるのを防ぐ。
        // 向きを保っている間も、端の領域の外では深さが無いので
        // 実際には流れない。
        let topEdge = visibleTop + Self.dragEdgeLength
        let bottomEdge = visibleBottom - Self.dragEdgeLength
        var depth: CGFloat = 0
        if finger.y < topEdge {
            dragAutoScrollDirection = -1
            depth = topEdge - finger.y
        } else if finger.y > bottomEdge {
            dragAutoScrollDirection = 1
            depth = finger.y - bottomEdge
        } else if dragAutoScrollDirection < 0,
                  finger.y < topEdge + Self.dragEdgeHysteresis {
            depth = 0
        } else if dragAutoScrollDirection > 0,
                  finger.y > bottomEdge - Self.dragEdgeHysteresis {
            depth = 0
        } else {
            dragAutoScrollDirection = 0
        }
        let delta = CGFloat(dragAutoScrollDirection)
            * Self.dragScrollSpeed(forDepth: depth) * CGFloat(dt)
        guard delta != 0 else { return }
        let minOffset = -scrollView.contentInset.top
        let maxOffset = max(minOffset,
            scrollView.contentSize.height + scrollView.contentInset.bottom
                - scrollView.bounds.height)
        let newY = min(maxOffset, max(minOffset, scrollView.contentOffset.y + delta))
        guard newY != scrollView.contentOffset.y else { return }
        scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: newY)
        // 流れた分、止まっている指の下の行が変わるので、範囲を取り直す。
        if let row = dragIndex(at: scrollView.convert(finger, from: view), in: scrollView) {
            applyDragSelection(toRow: row)
        }
    }

    /// 指の位置にある行。行の外 (上下の端の外側) にあるときは一番近い
    /// 行に寄せる (端までなぞったときに範囲が端まで届くように)。
    private func dragRow(at point: CGPoint) -> Int? {
        guard !programs.isEmpty else { return nil }
        if let indexPath = tableView.indexPathForRow(at: point) {
            // 検索のシリーズの区切りの上では、録画の行としては扱わない。
            guard indexPath.section == programsSection else { return nil }
            return indexPath.row
        }
        let firstRect = tableView.rectForRow(at: IndexPath(row: 0, section: programsSection))
        return point.y < firstRect.minY ? 0 : programs.count - 1
    }

    /// 指の位置にある項目の番号 (番組の並び順)。受け口が付いている
    /// 側に合わせて、一覧は dragRow、グリッドは dragGridItem で出す。
    /// 座標は、それぞれのスクロール側の座標で渡す。
    private func dragIndex(at point: CGPoint, in scrollView: UIScrollView) -> Int? {
        if scrollView === collectionView {
            return dragGridItem(at: point)
        }
        return dragRow(at: point)
    }

    /// グリッド表示で、指の位置にある項目の番号。カードの上に
    /// あればそのカード、列の間や行の間の隙間・上下の端の外側に
    /// あるときは一番近いカードに寄せる (端までなぞったときに
    /// 範囲が端まで届くように)。検索のシリーズの区切りの上に
    /// あるときは、録画の項目としては扱わない (一覧と同じ)。
    private func dragGridItem(at point: CGPoint) -> Int? {
        guard !programs.isEmpty else { return nil }
        if let indexPath = collectionView.indexPathForItem(at: point) {
            guard indexPath.section == programsSection else { return nil }
            return indexPath.item
        }
        // 隙間の上では、一番近いカードに寄せる。距離はカードの
        // 枠から外れた分だけで測る (枠の中は 0)。
        var bestItem: Int?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for item in programs.indices {
            guard let attributes = collectionView.layoutAttributesForItem(
                at: IndexPath(item: item, section: programsSection)) else { continue }
            let frame = attributes.frame
            let dx = point.x < frame.minX ? frame.minX - point.x
                : (point.x > frame.maxX ? point.x - frame.maxX : 0)
            let dy = point.y < frame.minY ? frame.minY - point.y
                : (point.y > frame.maxY ? point.y - frame.maxY : 0)
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                bestDistance = distance
                bestItem = item
            }
        }
        return bestItem
    }

    /// なぞった範囲へ選択の状態を反映する。範囲に入った項目はなぞり
    /// 始めに決めた向き (選択／解除) にそろえ、範囲から外れた項目は
    /// なぞる前の状態へ戻す。
    private func applyDragSelection(toRow row: Int) {
        guard let anchor = dragAnchorRow else { return }
        var newRange: Set<Int> = []
        for index in min(anchor, row)...max(anchor, row)
        where programs.indices.contains(index) {
            newRange.insert(programs[index].id)
        }
        for id in dragRangeIDs.union(newRange) {
            if dragBaseline[id] == nil {
                dragBaseline[id] = selectedProgramsByID[id] != nil
            }
            let target = newRange.contains(id)
                ? dragSelecting : (dragBaseline[id] ?? false)
            guard (selectedProgramsByID[id] != nil) != target else { continue }
            if target {
                if let program = programs.first(where: { $0.id == id }) {
                    selectedProgramsByID[id] = program
                }
            } else {
                selectedProgramsByID[id] = nil
            }
            if let index = programs.firstIndex(where: { $0.id == id }) {
                if let cell = tableView.cellForRow(
                    at: IndexPath(row: index, section: programsSection)) as? VideoCell {
                    cell.configureSelection(active: true, selected: target)
                }
                if let cell = tableView.cellForRow(
                    at: IndexPath(row: index, section: programsSection)) as? CompactVideoCell {
                    cell.configureSelection(active: true, selected: target)
                }
                if let cell = collectionView.cellForItem(
                    at: IndexPath(item: index, section: programsSection)) as? VideoGridCell {
                    cell.configureSelection(active: true, selected: target)
                }
            }
        }
        dragRangeIDs = newRange
        updateBulkBar()
    }

    /// カードの「⋮」ボタンのメニュー。並びは Web 版のカードの
    /// メニューに寄せる: 「録画ファイル情報を表示」「マイリストに
    /// 追加する／から削除する」「視聴済みにする」「ダウンロード」
    /// (オフライン再生用)「メタデータを再解析」「保護する／外す」
    /// (拡張版だけ)「ゴミ箱に移動する」(拡張版かつ管理者のときだけ、
    /// 録画中と保護中は押せない)。
    /// マイリストへの追加・削除は、以前はカード上の独立した
    /// ボタンだったが、行の簡素化に合わせてこのメニューへ移した。
    /// 使える状態 (ログイン中かつ同期オン) でないときは出さない。
    /// 中身はボタンが押されるたびに作り直すので、その時点の状態
    /// (管理者かどうか、マイリストに入っているかなど) がそのまま出る。
    private func cardMenu(for program: RecordedProgram) -> UIMenu {
        var actions: [UIMenuElement] = []
        actions.append(UIAction(
            title: "録画ファイル情報を表示",
            image: UIImage.cardMenuIcon(named: "ic_menu_info", fallbackSystemName: "info.circle")
        ) { [weak self] _ in
            self?.presentRecordedFileInfo(program: program)
        })
        // マイリストは、ログイン中かつ同期がオンのときだけ使える。
        // 使えない状態では、選んでから案内を出すのではなく、
        // 項目自体をメニューに出さない。
        if SyncedSettingsStore.isSyncEnabled {
            let inMylist = SyncedSettingsStore.shared.isInMylist(videoID: program.id)
            actions.append(UIAction(
                title: inMylist ? "マイリストから削除する" : "マイリストに追加する",
                image: UIImage.cardMenuIcon(
                    named: inMylist ? "ic_mylist_check" : "ic_mylist_plus",
                    fallbackSystemName: inMylist ? "bookmark.fill" : "bookmark")
            ) { [weak self] _ in
                self?.toggleMylist(program: program)
            })
        }
        if !program.isRecording, (program.watched_ratio ?? 0) < 1 {
            actions.append(UIAction(
                title: "視聴済みにする",
                image: UIImage.cardMenuIcon(named: "ic_fluent_checkmark_circle_24_regular", fallbackSystemName: "checkmark.circle")
            ) { [weak self] _ in
                self?.markWatched(program: program)
            })
        }
        // ダウンロード (オフライン再生用)。サーバーに変換の口が
        // 無いときは項目自体を出さない。
        if let downloadElement = OfflineDownloadUI.menuElement(for: program, presenter: self) {
            actions.append(downloadElement)
        }
        actions.append(UIAction(
            title: "メタデータを再解析",
            image: UIImage.cardMenuIcon(named: "ic_fluent_book_arrow_clockwise_20_regular", fallbackSystemName: "arrow.clockwise")
        ) { [weak self] _ in
            self?.reanalyzeVideo(program: program)
        })
        if AppEdition.protectionEnabled {
            let protected = program.isProtected
            actions.append(UIAction(
                title: protected ? "保護を外す" : "保護する",
                image: UIImage.cardMenuIcon(named: protected ? "ic_fluent_lock_closed_24_regular" : "ic_fluent_lock_open_24_regular", fallbackSystemName: protected ? "lock" : "lock.open")
            ) { [weak self] _ in
                self?.toggleProtection(program: program)
            })
        }
        if AppEdition.trashEnabled, isAdminUser {
            let trashAction = UIAction(
                title: "ゴミ箱に移動する",
                image: UIImage.cardMenuIcon(named: "ic_fluent_archive_24_regular", fallbackSystemName: "archivebox")
            ) { [weak self] _ in
                self?.moveToTrash(program: program)
            }
            // 録画中と保護中は Web 版と同じく押せなくする
            // (サーバー側でも録画中は 409 で拒否される)。
            if program.isRecording || program.isProtected {
                trashAction.attributes.insert(.disabled)
            }
            actions.append(trashAction)
        }
        return UIMenu(children: actions)
    }

    // MARK: - 番組への操作

    private func markWatched(program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.markWatched(videoID: program.id, duration: program.duration)
                self.reloadAfterOperation()
            } catch {
                self.showAlert(title: "視聴済みにできませんでした", message: nil)
            }
        }
    }

    /// マイリストへの追加・削除を切り替える。マイリストは視聴履歴と揃えて、
    /// ログイン中かつ「設定をデバイス間で同期する」がオンのときだけ働く。
    /// その条件を満たさないときは切り替えず、案内を出す。
    /// 切り替えは「⋮」メニューから呼ばれる。メニューの中身は
    /// 開くたびに作り直されるため、切り替えたあとの出し直しは要らない。
    private func toggleMylist(program: RecordedProgram) {
        guard SyncedSettingsStore.isSyncEnabled else {
            let loggedIn = SettingsStore.shared.isLoggedIn
            let alert = UIAlertController(
                title: loggedIn ? "同期をオンにしてください" : "ログインが必要です",
                message: loggedIn
                    ? "マイリストを使うには、アカウントの設定で「設定をデバイス間で同期する」をオンにしてください。"
                    : "マイリストを使うには、ログインして「設定をデバイス間で同期する」をオンにしてください。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
            alert.addAction(UIAlertAction(title: "設定を開く", style: .default) { [weak self] _ in
                self?.mainTabBarController?.selectedIndex = 4
            })
            present(alert, animated: true)
            return
        }
        Task { [weak self] in
            // 他の画面や Web 版での変更に追いついてから切り替える
            // (古い控えで切り替えると、別の登録を巻き戻しかねないため)。
            _ = await SyncedSettingsStore.shared.refreshFromServer()
            SyncedSettingsStore.shared.toggleMylist(videoID: program.id)
        }
    }

    /// メタデータの再解析 (Web 版のカードのメニューと同じ)。
    /// 再解析は数分かかり、終わるまで応答が返らないため、実行中は
    /// 進み具合の表示を出し、終わったら結果を知らせる。
    private func reanalyzeVideo(program: RecordedProgram) {
        let progress = UIAlertController(
            title: "メタデータの再解析を開始します。完了までしばらくお待ちください。",
            message: nil, preferredStyle: .alert)
        present(progress, animated: true)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.reanalyzeVideo(videoID: program.id)
                progress.dismiss(animated: true) { [weak self] in
                    guard let self else { return }
                    self.showAlert(title: "メタデータの再解析が完了しました。", message: nil)
                    self.reloadAfterOperation()
                }
            } catch {
                progress.dismiss(animated: true) { [weak self] in
                    self?.showAlert(title: "メタデータの再解析に失敗しました。", message: nil)
                }
            }
        }
    }

    private func toggleProtection(program: RecordedProgram) {
        guard SettingsStore.shared.isLoggedIn else {
            // 未ログインなら、切り替えはせずログインへ案内する。
            let alert = UIAlertController(
                title: "ログインが必要です",
                message: "保護の切り替えには、設定タブで KonomiTV へのログインが必要です。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
            alert.addAction(UIAlertAction(title: "設定を開く", style: .default) { [weak self] _ in
                self?.mainTabBarController?.selectedIndex = 4
            })
            present(alert, animated: true)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await APIClient.shared.toggleProtection(videoID: program.id)
                self.reloadAfterOperation()
            } catch let error as APIError {
                self.showAlert(title: error.protectionFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "保護を切り替えられませんでした", message: nil)
            }
        }
    }

    /// 録画をゴミ箱へ移動する。Web 版と同じく、実行前に確認を出す。
    /// ファイル自体は削除されず、保持期間内はゴミ箱から復元できる。
    /// 横滑りでゴミ箱へ移す操作の用意 (カード・細い行はテーブル側、
    /// グリッドはコレクション側。3形式すべてで効くように両方へ付ける)。
    /// 出し分けは「⋮」メニューの「ゴミ箱に移動する」と同じ
    /// (拡張オプションのゴミ箱が有効で管理者のときだけ。録画中と
    /// 保護中は不可)。選択モード中は isEnabled で止め、ドラッグ選択
    /// (選択モード中だけの操作) とは取り合わない。
    private func setupSwipeDelete() {
        for controller in [tableSwipeDelete, gridSwipeDelete] {
            controller.isEnabled = { [weak self] in
                guard let self else { return false }
                return !self.isSelectionMode && !self.isBulkRunning
            }
            controller.canDelete = { [weak self] row in
                guard let self, self.programs.indices.contains(row) else { return false }
                let program = self.programs[row]
                return AppEdition.trashEnabled && self.isAdminUser
                    && !program.isRecording && !program.isProtected
            }
            controller.onDelete = { [weak self] row in
                guard let self, self.programs.indices.contains(row) else { return }
                self.performMoveToTrash(program: self.programs[row], fromSwipe: true)
            }
            // 横滑りでも、実行前に「⋮」メニューと同じ確認を出す。
            controller.confirmBeforeDelete = { [weak self] row, respond in
                guard let self, self.programs.indices.contains(row) else {
                    respond(false)
                    return
                }
                self.confirmMoveToTrash(program: self.programs[row], respond: respond)
            }
        }
        tableSwipeDelete.targetProvider = { [weak self] point in
            guard let self,
                  let indexPath = self.tableView.indexPathForRow(at: point),
                  indexPath.section == self.programsSection,
                  self.programs.indices.contains(indexPath.row),
                  let cell = self.tableView.cellForRow(at: indexPath) as? SwipeDeleteBandCell
            else { return nil }
            return (indexPath.row, cell)
        }
        tableSwipeDelete.install(on: tableView)
        gridSwipeDelete.targetProvider = { [weak self] point in
            guard let self,
                  let indexPath = self.collectionView.indexPathForItem(at: point),
                  indexPath.section == self.programsSection,
                  self.programs.indices.contains(indexPath.item),
                  let cell = self.collectionView.cellForItem(at: indexPath) as? SwipeDeleteBandCell
            else { return nil }
            return (indexPath.item, cell)
        }
        gridSwipeDelete.install(on: collectionView)
    }

    private func moveToTrash(program: RecordedProgram) {
        confirmMoveToTrash(program: program) { [weak self] confirmed in
            guard confirmed else { return }
            self?.performMoveToTrash(program: program)
        }
    }

    /// ゴミ箱への移動の確認を出す。選んだ結果は respond で返す
    /// (横滑り削除の確認の受け口とつなぐため、出すところと
    /// 実行するところを分けている)。
    private func confirmMoveToTrash(
        program: RecordedProgram, respond: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(
            title: "ゴミ箱に移動しますか？",
            message: "\(program.title)\n\n"
                + "一覧や検索から隠します。ファイル自体は削除されず、保持期間内はゴミ箱から復元できます。\n"
                + "期間を過ぎると自動的に完全に削除されます。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in
            respond(false)
        })
        alert.addAction(UIAlertAction(title: "ゴミ箱に移動", style: .default) { _ in
            respond(true)
        })
        present(alert, animated: true)
    }

    /// ゴミ箱への移動の実行。中身は従来どおり (API を呼んで一覧を
    /// 読み直す)。横滑りから呼ばれたとき (fromSwipe) は、完了を
    /// 伝えるため、下端へ知らせも出す。
    private func performMoveToTrash(program: RecordedProgram, fromSwipe: Bool = false) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.moveToTrash(videoID: program.id)
                // ゴミ箱へ移した録画は一覧から消えるため、読み直す。
                self.reloadAfterOperation()
                if fromSwipe {
                    self.noticeView.show("ゴミ箱へ移しました")
                }
            } catch let error as APIError {
                self.showAlert(title: error.moveToTrashFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "ゴミ箱に移動できませんでした", message: nil)
            }
        }
    }

    // MARK: - 複数選択とまとめて操作

    /// 「選択する／選択を終える」のピルの切り替え。
    /// まとめて操作の実行中は切り替えない (ゴミ箱と同じ)。
    @objc private func toggleSelectionMode() {
        guard !isBulkRunning else { return }
        if isSelectionMode {
            exitSelectionMode()
        } else {
            isSelectionMode = true
            // なぞり選択の受け口は、選択中だけ有効にする
            // (一覧側とグリッド側の両方。隠れている側はタッチが
            // 来ないため、両方有効でも競合しない)。
            dragSelectionGesture.isEnabled = true
            gridDragSelectionGesture.isEnabled = true
            selectButton.setTitle("選択を終える", for: .normal)
            updateSelectionChrome()
            reloadContent()
        }
    }

    /// 選択中を終える。選んでいた内容は破棄する。
    private func exitSelectionMode() {
        guard isSelectionMode else { return }
        isSelectionMode = false
        dragSelectionGesture.isEnabled = false
        gridDragSelectionGesture.isEnabled = false
        finishDragSelection()
        selectedProgramsByID = [:]
        selectButton.setTitle("選択する", for: .normal)
        updateSelectionChrome()
        reloadContent()
    }

    /// 選択まわりの出し分け (操作帯・一覧の余白) を現在の状態に
    /// 合わせる。先頭まわりのピルの出し分けは先頭まわりの組み直しで
    /// 反映する (選択中は「選択を終える」の題名でそのまま出る)。
    private func updateSelectionChrome() {
        refreshHeadContainer()
        bulkBar.isHidden = !isSelectionMode
        if isSelectionMode {
            // 操作帯は一覧より前面に出す。
            view.bringSubviewToFront(bulkBar)
        }
        // 選択中は、操作帯の分だけ一覧の下に余白を空ける (ゴミ箱と同じ)。
        tableView.contentInset.bottom = isSelectionMode ? Self.bulkBarHeight + 10 : 10
        collectionView.contentInset.bottom = isSelectionMode ? Self.bulkBarHeight + 10 : 10
        updateBulkBar()
    }

    /// 操作帯の表示 (件数・各ボタンの出し分けと有効・無効) を合わせる。
    /// 操作のボタンは、使える機能のものだけを出す: 保護する／保護を
    /// 外すは保護のトグルがオンのとき、ゴミ箱に移動はゴミ箱のトグルが
    /// オンで管理者のとき (1件のときの出し分けと同じ)。
    private func updateBulkBar() {
        bulkCountLabel.text = "\(selectedProgramsByID.count) 件選択中"
        let selected = Array(selectedProgramsByID.values)
        bulkProtectButton.isHidden = !AppEdition.protectionEnabled
        bulkUnprotectButton.isHidden = !AppEdition.protectionEnabled
        bulkTrashButton.isHidden = !(AppEdition.trashEnabled && isAdminUser)
        // 保護するは未保護の録画が、保護を外すは保護中の録画が
        // 選ばれているときだけ押せる。
        bulkProtectButton.isEnabled = !isBulkRunning && selected.contains { !$0.isProtected }
        bulkUnprotectButton.isEnabled = !isBulkRunning && selected.contains { $0.isProtected }
        bulkTrashButton.isEnabled = !isBulkRunning && !selected.isEmpty
        for button in [bulkProtectButton, bulkUnprotectButton, bulkTrashButton] {
            button.alpha = button.isEnabled ? 1 : 0.5
        }
        bulkSelectAllButton.isEnabled = !isBulkRunning
        bulkEndButton.isEnabled = !isBulkRunning
        bulkEndButton.alpha = bulkEndButton.isEnabled ? 1 : 0.5
        bulkClearButton.isEnabled = !selected.isEmpty && !isBulkRunning
        bulkClearButton.alpha = bulkClearButton.isEnabled ? 1 : 0.5
    }

    /// 読み込み済みの録画をすべて選択に加える (まだ読み込んでいない
    /// 分は対象にならない)。
    @objc private func selectAllItems() {
        guard !isBulkRunning else { return }
        for program in programs {
            selectedProgramsByID[program.id] = program
        }
        reloadContent()
        updateBulkBar()
    }

    @objc private func clearSelection() {
        guard !isBulkRunning else { return }
        selectedProgramsByID = [:]
        reloadContent()
        updateBulkBar()
    }

    /// 選んだ録画を、録画が新しい順に整えたもの (結果の表示用)。
    private var selectedProgramsInOrder: [RecordedProgram] {
        selectedProgramsByID.values.sorted {
            ($0.startDate ?? .distantPast) > ($1.startDate ?? .distantPast)
        }
    }

    @objc private func bulkProtect() {
        bulkSetProtection(toProtected: true)
    }

    @objc private func bulkUnprotect() {
        bulkSetProtection(toProtected: false)
    }

    /// 選んだ分をまとめて保護する／保護を外す。1件ずつのときと同じ
    /// 受け口を、目的の状態に合わせて順に使う。すでに目的の状態の
    /// 録画は対象から外す。終わったら選択中を終えて読み直し、
    /// 失敗分は件数と題名入りの警告を出す (ゴミ箱のまとめて操作と同じ)。
    private func bulkSetProtection(toProtected: Bool) {
        guard !isBulkRunning else { return }
        let targets = selectedProgramsInOrder.filter { $0.isProtected != toProtected }
        guard !targets.isEmpty else { return }
        guard SettingsStore.shared.isLoggedIn else {
            // 未ログインなら、実行せずログインへ案内する (1件のときと同じ)。
            let alert = UIAlertController(
                title: "ログインが必要です",
                message: "保護の切り替えには、設定タブで KonomiTV へのログインが必要です。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
            alert.addAction(UIAlertAction(title: "設定を開く", style: .default) { [weak self] _ in
                self?.mainTabBarController?.selectedIndex = 4
            })
            present(alert, animated: true)
            return
        }
        isBulkRunning = true
        updateBulkBar()
        Task { [weak self] in
            guard let self else { return }
            var failed: [RecordedProgram] = []
            for program in targets {
                do {
                    try await APIClient.shared.setProtection(
                        videoID: program.id, protected: toProtected)
                } catch {
                    failed.append(program)
                }
            }
            self.isBulkRunning = false
            self.exitSelectionMode()
            self.reloadAfterOperation()
            if !failed.isEmpty {
                self.showAlert(
                    title: toProtected
                        ? "\(failed.count) 件を保護できませんでした"
                        : "\(failed.count) 件の保護を外せませんでした",
                    message: failed.map { $0.title }.joined(separator: "\n"))
            }
        }
    }

    /// 選んだ分をまとめてゴミ箱へ移動する。まず対象の件数と題名を
    /// 出して確認する (説明文は1件のときと同じ)。録画中と保護中は
    /// 1件のときと同じく移動できないため対象から外し、結果の
    /// 警告で分かるようにする。
    @objc private func bulkMoveToTrash() {
        guard !isBulkRunning, !selectedProgramsByID.isEmpty else { return }
        let targets = selectedProgramsInOrder
        let ineligible = targets.filter { $0.isRecording || $0.isProtected }
        let eligible = targets.filter { !($0.isRecording || $0.isProtected) }
        guard !eligible.isEmpty else {
            showAlert(
                title: "ゴミ箱に移動できません",
                message: "選択した録画はすべて録画中または保護中です。\n"
                    + ineligible.map { $0.title }.joined(separator: "\n"))
            return
        }
        var message = "\(eligible.count) 件の録画をゴミ箱に移動します。\n\n"
            + eligible.map { $0.title }.joined(separator: "\n")
            + "\n\n一覧や検索から隠します。ファイル自体は削除されず、保持期間内はゴミ箱から復元できます。\n"
            + "期間を過ぎると自動的に完全に削除されます。"
        if !ineligible.isEmpty {
            message += "\n\n録画中または保護中の \(ineligible.count) 件は移動できません。"
        }
        let alert = UIAlertController(
            title: "ゴミ箱に移動しますか？", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "ゴミ箱に移動", style: .default) { [weak self] _ in
            self?.performBulkMoveToTrash(eligible: eligible, ineligible: ineligible)
        })
        present(alert, animated: true)
    }

    private func performBulkMoveToTrash(
        eligible: [RecordedProgram], ineligible: [RecordedProgram]
    ) {
        guard !isBulkRunning else { return }
        isBulkRunning = true
        updateBulkBar()
        Task { [weak self] in
            guard let self else { return }
            var failed: [RecordedProgram] = []
            for program in eligible {
                do {
                    try await APIClient.shared.moveToTrash(videoID: program.id)
                } catch {
                    failed.append(program)
                }
            }
            self.isBulkRunning = false
            self.exitSelectionMode()
            self.reloadAfterOperation()
            let notMoved = failed + ineligible
            if !notMoved.isEmpty {
                self.showAlert(
                    title: "\(notMoved.count) 件をゴミ箱に移動できませんでした",
                    message: notMoved.map { $0.title }.joined(separator: "\n"))
            }
        }
    }

    private func showAlert(title: String, message: String?) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

/// グリッド表示で、コレクションの区切りの見出し・末尾に、
/// テーブルと共用する部品 (先頭まわり一式、末尾の読み足し表示、
/// オフラインの知らせ) を載せるための入れ物。載せる部品は
/// 表示の切り替えで載せ替えるため、使い回しのたびに中身を
/// 空にしてから載せ直す。
final class CollectionHostView: UICollectionReusableView {
    static let reuseID = "CollectionHostView"

    /// 部品を上から順に載せる (高さは部品ごとに渡す)。
    func host(_ parts: [(view: UIView, height: CGFloat)], width: CGFloat) {
        for subview in subviews {
            subview.removeFromSuperview()
        }
        var y: CGFloat = 0
        for part in parts {
            part.view.frame = CGRect(x: 0, y: y, width: width, height: part.height)
            addSubview(part.view)
            y += part.height
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        for subview in subviews {
            subview.removeFromSuperview()
        }
    }
}

/// 内側の余白を持つ小さなバッジ用のラベル。余白はバッジごとに変えられる。
final class BadgeLabel: UILabel {
    var textInsets = UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6) {
        didSet { invalidateIntrinsicContentSize() }
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(
            width: size.width + textInsets.left + textInsets.right,
            height: size.height + textInsets.top + textInsets.bottom
        )
    }

    /// sizeToFit / sizeThatFits でも intrinsicContentSize と同じく余白を含める。
    /// UILabel の sizeThatFits は intrinsicContentSize の上書きを見ないため、
    /// これが無いと「余白なしの文字だけの大きさ」が返り、sizeToFit で
    /// 大きさを決める使い方 (題名の印の画像化など) で、描くときに余白の分だけ
    /// 文字の場所が狭くなり、文字が潰れて欠けて見える。
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let fitted = super.sizeThatFits(size)
        return CGSize(
            width: fitted.width + textInsets.left + textInsets.right,
            height: fitted.height + textInsets.top + textInsets.bottom
        )
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: textInsets))
    }
}

/// サムネイル下端に重ねる、見た割合の細いバー。
final class WatchedProgressView: UIView {
    var ratio: Double = 0 {
        didSet { setNeedsDisplay() }
    }

    override func draw(_ rect: CGRect) {
        // Web 版の進み具合バーと同じ (下地は黒の半透明、バーは secondary-lighten-1)。
        UIColor.black.withAlphaComponent(0.6).setFill()
        UIRectFill(rect)
        let clamped = min(max(ratio, 0), 1)
        guard clamped > 0 else { return }
        AppPalette.progress.setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: rect.width * CGFloat(clamped), height: rect.height))
    }
}

/// 録画一覧の1件。Web 版の録画カード (RecordedProgram.vue、スマホ縦) と
/// テレビ一覧のカードの寸法に合わせた、独立した角丸カード。
/// 中身の並びは Web 版カードどおり: サムネイル (120x80) の右に、
/// 題名 → 局ロゴ+「Ch: 番号 局名」→ 時刻 → 説明文。
/// 状態の印はサムネイルへの重ね表示 (右上に状態、右下に長さ、
/// 左下に保護中・未視聴、下端に見た割合バー)。
final class VideoCell: UITableViewCell {
    static let reuseID = "VideoCell"

    /// 面の中での行の位置。Web 版の録画一覧は、1枚の面の中に
    /// 平らな行が並ぶ組み方のため、行ごとに角の丸み・区切り線・
    /// 上の間隔の付け方が変わる。
    enum GroupPosition {
        /// 面にこの行だけ (四つ角を丸くし、区切り線は出さない)
        case single
        /// 面の先頭 (上の角だけ丸くし、区切り線を出す)
        case first
        /// 面の途中 (角丸なし、区切り線を出す)
        case middle
        /// 面の末尾 (下の角だけ丸くし、区切り線は出さない)
        case last
    }

    /// 行番号と全体の件数から、面の中での位置を決める。
    static func groupPosition(row: Int, count: Int) -> GroupPosition {
        if count <= 1 { return .single }
        if row == 0 { return .first }
        if row == count - 1 { return .last }
        return .middle
    }

    private let cardView = UIView()
    /// 行と行の間の区切り線 (Web 版の録画一覧で、面の内側の
    /// 行の下端に引かれる線)。面の中での位置
    /// (configureGroupPosition) により出し分ける。
    private let dividerView = UIView()
    /// 面の上端の制約。面の先頭の行だけ、上の要素との間に
    /// 従来どおりの間隔 (10px) を空けるため、位置により付け替える。
    private var cardTopConstraint: NSLayoutConstraint?
    private let thumbnailView = UIImageView()
    /// このセルがいま表示している番組の ID。サムネイルの読み込みが
    /// 終わったときに、セルが使い回されて別の番組に変わっていたら
    /// 画像を出さないための照合に使う。
    private(set) var thumbnailProgramID: Int?
    private let textStackView = UIStackView()
    private let titleLabel = UILabel()
    private let logoView = UIImageView()
    private let channelLabel = UILabel()
    private let timeLabel = UILabel()
    /// 容量の表示。チャンネル名の行の右端に出す (値が無い番組では隠す)。
    private let fileSizeLabel = UILabel()
    private let descriptionLabel = UILabel()
    private let statusBadge = BadgeLabel()
    private let durationBadge = BadgeLabel()
    /// ダウンロード済みの印 (サムネイル右下)。長さの表示と重なる
    /// ときは、長さの表示を左へ寄せる (durationBadgeTrailingConstraint)。
    private let offlineBadgeView = UIView()
    private let offlineBadgeIcon = UIImageView()
    /// ダウンロード中・変換中の進み具合の重ね表示 (サムネイル中央)。
    /// 黒の半透明の円の上に、進み具合の輪と中央の内容 (下向き矢印・
    /// ％・小さい文字) を重ねる。文字も含めてサムネイルの上に収める。
    private let offlineCenterView = UIView()
    private let offlineCenterRing = CircularProgressView()
    private let offlineCenterStack = UIStackView()
    private let offlineCenterIcon = UIImageView()
    private let offlineCenterTextLabel = UILabel()
    private let offlineCenterSubLabel = UILabel()
    private var durationBadgeTrailingConstraint: NSLayoutConstraint?
    private let protectBadge = BadgeLabel()
    private let unwatchedBadge = BadgeLabel()
    private let progressView = WatchedProgressView()
    /// 進捗バーの割合を出すための、いま表示している番組の長さと、
    /// 履歴から出せないときに使う従来の割合 (watched_ratio)。
    private var progressDuration: Double = 0
    private var progressFallbackRatio: Double?
    /// 視聴履歴の控えが更新されたら、表示中のバーをその場で
    /// 出し直すための観測。セルの破棄時に外す。
    private var historyProgressObserver: NSObjectProtocol?
    private var unwatchedBottomConstraint: NSLayoutConstraint?
    /// ゴミ箱の画面だけで出す追加の行 (「あと○日で完全に削除されます」)。
    /// 通常の一覧では隠したままで、見た目には影響しない。
    private let noticeLabel = UILabel()
    /// ゴミ箱の画面だけで出す操作の行 (復元する／完全に削除のボタン)。
    /// 通常の一覧では隠したままで、見た目には影響しない。
    private let actionRow = UIStackView()
    private let restoreButton = RippleButton()
    private let deleteButton = RippleButton()
    /// ゴミ箱の操作ボタンを押したときの受け先。再利用時に外す。
    private var onTrashRestore: (() -> Void)?
    private var onTrashDelete: (() -> Void)?
    /// 複数選択のときにサムネイルの左上に出す選択の印
    /// (Web 版のチェックボックスに相当)。選択中でないときは隠したまま。
    private let selectionMarkView = UIView()
    private let selectionCheckView = UIImageView()
    /// サムネイルの左端の制約。この作りではサムネイルはカードの
    /// 幅いっぱいで、値は常に 0。選択の丸はサムネイルの左上に
    /// 重ねて出すため、選択中もサムネイルはずらさない
    /// (configureSelection を参照)。
    private var thumbnailLeadingConstraint: NSLayoutConstraint?
    /// カードの右側に出す「⋮」ボタン。タップすると、その番組への
    /// 操作のメニューが滑らかに出る (以前の長押しメニューの代わり。
    /// 長押しは、カードが拡大するアニメーションが付くため廃止した)。
    private let menuButton = UIButton(type: .system)
    /// カードの右側に出すマイリストのボタン (Web 版のカードの
    /// マイリストボタンと同じ位置・働き)。マイリストへの追加・削除を
    /// 切り替える。マイリスト画面と視聴履歴画面では、削除の絵で
    /// それぞれの一覧から外す働きになる。
    private let mylistButton = UIButton(type: .system)
    /// マイリストのボタンが押されたときの知らせ先。画面側がセルの
    /// 設定時に渡す。
    private var onMylistButtonTap: (() -> Void)?
    /// メニューの中身の作り手。画面側がセルの設定時に渡す。
    /// ボタンが押されるたびに作り直すため、その時点の状態
    /// (マイリストに入っているかなど) がそのまま出る。
    /// 渡されていない画面 (ゴミ箱など) ではボタン自体を出さない。
    private var cardMenuProvider: (() -> UIMenu?)?
    /// 本文の右端の制約。「⋮」ボタンを出すときは、本文がボタンの
    /// 下に隠れないよう、右端をボタンの分だけ内側へ寄せる。
    private var textStackTrailingConstraint: NSLayoutConstraint?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        // セル自体は透明にし、カードだけを見せる。押したときはカードの面が
        // 一段明るくなる (Web 版カードの hover = background-lighten-2)。
        backgroundColor = .clear
        selectionStyle = .none

        // 面の色は録画カードと同じ background-lighten-1、角丸は
        // Web 版の一覧の面 (grid) と同じ 8px。どの角を丸くするかは
        // 面の中での位置で付け替える (configureGroupPosition)。
        cardView.backgroundColor = AppPalette.panel
        cardView.layer.cornerRadius = 12
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        // 区切り線は Web 版どおり background-lighten-2
        // (AppPalette.pressed と同値) の 1px。行の内側
        // (左右 9px の余白の内側) の下端に引く。
        dividerView.backgroundColor = AppPalette.pressed
        dividerView.isHidden = true
        dividerView.translatesAutoresizingMaskIntoConstraints = false

        // Web 版 (スマホ縦) の寸法: サムネイルは幅 120px・縦横比 3:2、角丸 4px。
        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        thumbnailView.backgroundColor = AppPalette.placeholder
        thumbnailView.layer.cornerRadius = 0
        thumbnailView.translatesAutoresizingMaskIntoConstraints = false

        // 題名は Web 版 (スマホ縦) に合わせ 13px の太字 (600)、行間 1.4、最大2行。
        titleLabel.font = .scaledSystemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        // 局ロゴは Web 版 (スマホ縦) に合わせ 24x14px、角丸 2px。
        // 取れない局では隠して文字だけにする。
        logoView.contentMode = .scaleAspectFill
        logoView.clipsToBounds = true
        logoView.backgroundColor = AppPalette.placeholder
        logoView.layer.cornerRadius = 4
        logoView.isHidden = true
        logoView.translatesAutoresizingMaskIntoConstraints = false

        // 局名は Web 版 (スマホ縦) に合わせ 11.5px。
        channelLabel.font = .scaledSystemFont(ofSize: 12.5)
        channelLabel.textColor = AppPalette.metaText
        channelLabel.numberOfLines = 1
        channelLabel.lineBreakMode = .byTruncatingTail

        // 時刻は Web 版 (スマホ縦) に合わせ 11px。
        timeLabel.font = .scaledSystemFont(ofSize: 12)
        timeLabel.textColor = AppPalette.metaText
        timeLabel.numberOfLines = 1
        timeLabel.lineBreakMode = .byTruncatingTail

        // 容量はチャンネル名の行の右端に出す。
        // 行が窮屈なときは容量を落とさず、チャンネル名側を末尾で省略する。
        fileSizeLabel.font = .scaledSystemFont(ofSize: 11)
        fileSizeLabel.textColor = AppPalette.metaText
        fileSizeLabel.numberOfLines = 1
        fileSizeLabel.isHidden = true
        fileSizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        fileSizeLabel.setContentHuggingPriority(.required, for: .horizontal)
        channelLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 説明文は Web 版 (スマホ縦) に合わせ 10px、最大2行。
        // 行の高さ 1.45 は設定時に段落の指定で付ける (configure)。
        descriptionLabel.font = .scaledSystemFont(ofSize: 12)
        descriptionLabel.textColor = AppPalette.metaText
        descriptionLabel.numberOfLines = 2
        descriptionLabel.lineBreakMode = .byTruncatingTail

        configureStatusBadge()
        configureDurationBadge()
        configureProtectBadge()
        configureUnwatchedBadge()
        configureOfflineBadge()
        progressView.isHidden = true
        progressView.translatesAutoresizingMaskIntoConstraints = false
        // 視聴履歴の控えが更新されたら (再生から戻ったときなど)、
        // 表示中のバーをその場で出し直す。
        historyProgressObserver = NotificationCenter.default.addObserver(
            forName: .watchedHistoryProgressDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateProgressBar()
        }

        // 「⋮」ボタン。タップでメニューを開く (プルダウンの標準の
        // 出方で、拡大アニメーションは付かない)。中身は押される
        // たびに作り手から取り直す形にしてある。
        menuButton.setImage(Self.verticalEllipsisImage, for: .normal)
        menuButton.tintColor = AppPalette.metaText
        menuButton.accessibilityLabel = "番組の操作"
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.cardMenuProvider?()?.children ?? [])
            },
        ])
        menuButton.isHidden = true
        menuButton.translatesAutoresizingMaskIntoConstraints = false

        // マイリストのボタン。絵と色は状態に合わせて、セルの設定時に
        // 付ける (configureMylistButton)。
        mylistButton.addTarget(self, action: #selector(mylistButtonTapped), for: .touchUpInside)
        mylistButton.isHidden = true
        mylistButton.translatesAutoresizingMaskIntoConstraints = false

        // 局ロゴと局名の間隔は Web 版どおり (アイコン右 4px + 局名左 4px = 8px)。
        // 容量はこの行の右端に置く (局名が伸びて右端まで届く並び)。
        let metaRow = UIStackView(arrangedSubviews: [logoView, channelLabel, fileSizeLabel])
        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 8
        metaRow.translatesAutoresizingMaskIntoConstraints = false

        // 局名行と時刻行の間は Web 版どおり 1px (時刻の margin-top)。
        let metaStack = UIStackView(arrangedSubviews: [metaRow, timeLabel])
        metaStack.axis = .vertical
        metaStack.spacing = 1
        metaStack.translatesAutoresizingMaskIntoConstraints = false

        // ゴミ箱用の追加行 (通常の一覧では両方とも隠したまま)。
        // 日数の行は Web 版のゴミ箱と同じく error 色の文字。
        noticeLabel.font = .scaledSystemFont(ofSize: 11.5)
        noticeLabel.textColor = AppPalette.error
        noticeLabel.numberOfLines = 1
        noticeLabel.lineBreakMode = .byTruncatingTail
        noticeLabel.isHidden = true
        // 操作の行は右寄せで、Web 版のゴミ箱のボタン (小さいボタン2つ) に
        // 合わせる。復元は枠線だけ、完全削除は error 色で塗る。
        restoreButton.setTitle("復元する", for: .normal)
        restoreButton.setTitleColor(AppPalette.text, for: .normal)
        restoreButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        restoreButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        restoreButton.layer.cornerRadius = 4
        restoreButton.layer.borderWidth = 1
        restoreButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        restoreButton.addTarget(self, action: #selector(trashRestoreTapped), for: .touchUpInside)
        deleteButton.setTitle("完全に削除", for: .normal)
        deleteButton.setTitleColor(.white, for: .normal)
        deleteButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        deleteButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        deleteButton.layer.cornerRadius = 4
        deleteButton.backgroundColor = AppPalette.error
        deleteButton.addTarget(self, action: #selector(trashDeleteTapped), for: .touchUpInside)
        let actionSpacer = UIView()
        actionSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actionRow.addArrangedSubview(actionSpacer)
        actionRow.addArrangedSubview(restoreButton)
        actionRow.addArrangedSubview(deleteButton)
        actionRow.axis = .horizontal
        actionRow.alignment = .center
        actionRow.spacing = 8
        actionRow.isHidden = true

        // Web 版の並び: 題名 → 局名行 → 時刻 → 説明文。
        // 間隔は題名の下 4px (meta の margin-top)、説明の上 2.5px。
        // ゴミ箱用の行は説明文の下に続ける (隠れているときは間隔も消える)。
        let textStack = textStackView
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(metaStack)
        textStack.addArrangedSubview(descriptionLabel)
        textStack.addArrangedSubview(noticeLabel)
        textStack.addArrangedSubview(actionRow)
        textStack.axis = .vertical
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setCustomSpacing(4, after: titleLabel)
        textStack.setCustomSpacing(2.5, after: metaStack)
        textStack.setCustomSpacing(4, after: descriptionLabel)
        textStack.setCustomSpacing(8, after: noticeLabel)

        // 選択の印は丸 (26px)。サムネイルの左上に、角から 8px
        // 内側へ置く (グリッドのセルと同じ位置)。選ばれているときは
        // アクセント色で塗って白いチェックを出し、そうでないときは
        // 黒の半透明に白い枠だけにする。
        selectionMarkView.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        selectionMarkView.layer.cornerRadius = 13
        selectionMarkView.layer.borderWidth = 1.5
        selectionMarkView.layer.borderColor = UIColor.white.cgColor
        selectionMarkView.isHidden = true
        selectionMarkView.translatesAutoresizingMaskIntoConstraints = false
        selectionCheckView.image = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        selectionCheckView.contentMode = .center
        selectionCheckView.isHidden = true
        selectionCheckView.translatesAutoresizingMaskIntoConstraints = false
        selectionMarkView.addSubview(selectionCheckView)

        cardView.addSubview(thumbnailView)
        cardView.addSubview(textStack)
        cardView.addSubview(selectionMarkView)
        cardView.addSubview(statusBadge)
        cardView.addSubview(durationBadge)
        cardView.addSubview(progressView)
        cardView.addSubview(unwatchedBadge)
        cardView.addSubview(protectBadge)
        cardView.addSubview(offlineBadgeView)
        cardView.addSubview(offlineCenterView)

        cardView.addSubview(menuButton)
        cardView.addSubview(mylistButton)
        // 区切り線は行の一番下に引くため、他の部品より上に置く。
        cardView.addSubview(dividerView)

        // 面の左右は Web 版の画面の左右パディング 8px。面の先頭の
        // 行だけ、上の要素との間に 10px 空ける (位置により付け替え)。
        // 行内は録画カード (スマホ縦) の寸法: 左右 9px、上下 8px、
        // サムネイルと本文の間 12px。
        // サムネイルの左端の制約は別に持つ (値は常に 0。選択の丸は
        // サムネイルに重ねて出すため、選択中も付け替えない)。
        thumbnailLeadingConstraint = thumbnailView.leadingAnchor.constraint(
            equalTo: cardView.leadingAnchor, constant: 0)
        thumbnailLeadingConstraint?.isActive = true
        // 本文の右端は、「⋮」ボタンを出すときに付け替えるので別に持つ。
        textStackTrailingConstraint = textStack.trailingAnchor.constraint(
            equalTo: cardView.trailingAnchor, constant: -9)
        textStackTrailingConstraint?.isActive = true
        // 長さの表示の右端は、ダウンロードの印が出るときに左へ
        // 寄せるため、付け替えられるよう別に持つ。
        durationBadgeTrailingConstraint = durationBadge.trailingAnchor.constraint(
            equalTo: thumbnailView.trailingAnchor, constant: -4)
        durationBadgeTrailingConstraint?.isActive = true
        // 「⋮」ボタンは、題名の行の右端に置く (YouTube の行と同じ
        // 置き方)。ボタンの中央を、本文の先頭である題名の中央に
        // 合わせる。
        NSLayoutConstraint.activate([
            menuButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        ])
        // マイリストのボタンの縦位置を決めるための案内。カードの
        // 高さの 38% の位置を案内の下端にし、ボタンの中央をそこへ
        // 合わせる (Web 版のマイリストボタンの top: 38% に相当)。
        let mylistPositionGuide = UILayoutGuide()
        cardView.addLayoutGuide(mylistPositionGuide)
        NSLayoutConstraint.activate([
            mylistPositionGuide.topAnchor.constraint(equalTo: cardView.topAnchor),
            mylistPositionGuide.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            mylistPositionGuide.widthAnchor.constraint(equalToConstant: 0),
            mylistPositionGuide.heightAnchor.constraint(
                equalTo: cardView.heightAnchor, multiplier: 0.74),
            mylistButton.centerYAnchor.constraint(equalTo: mylistPositionGuide.bottomAnchor),
            // マイリストのボタンは Web 版 (スマホ縦) と同じく 28x28、
            // 右 4px。
            mylistButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -4),
            mylistButton.widthAnchor.constraint(equalToConstant: 28),
            mylistButton.heightAnchor.constraint(equalToConstant: 28),
        ])
        // 面の上端は、面の中での位置により付け替えるため別に持つ。
        cardTopConstraint = cardView.topAnchor.constraint(
            equalTo: contentView.topAnchor, constant: 10)
        cardTopConstraint?.isActive = true
        NSLayoutConstraint.activate([
            dividerView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 9),
            dividerView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -9),
            dividerView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            dividerView.heightAnchor.constraint(equalToConstant: 1),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            thumbnailView.topAnchor.constraint(equalTo: cardView.topAnchor),
            thumbnailView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            thumbnailView.heightAnchor.constraint(equalTo: thumbnailView.widthAnchor, multiplier: 9.0 / 16.0),
            selectionMarkView.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 8),
            selectionMarkView.topAnchor.constraint(equalTo: thumbnailView.topAnchor, constant: 8),
            selectionMarkView.widthAnchor.constraint(equalToConstant: 26),
            selectionMarkView.heightAnchor.constraint(equalToConstant: 26),
            selectionCheckView.centerXAnchor.constraint(equalTo: selectionMarkView.centerXAnchor),
            selectionCheckView.centerYAnchor.constraint(equalTo: selectionMarkView.centerYAnchor),
            selectionCheckView.widthAnchor.constraint(equalToConstant: 16),
            selectionCheckView.heightAnchor.constraint(equalToConstant: 16),
            logoView.widthAnchor.constraint(equalToConstant: 24),
            logoView.heightAnchor.constraint(equalToConstant: 14),
            textStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            textStack.topAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: 10),
            // 「⋮」ボタンは Web 版のメニューボタンと同じく 28x28、
            // 右 4px、高さ位置はカードの 65% (下の案内を参照)。
            menuButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -4),
            menuButton.widthAnchor.constraint(equalToConstant: 28),
            menuButton.heightAnchor.constraint(equalToConstant: 28),
            textStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -8),
            statusBadge.topAnchor.constraint(equalTo: thumbnailView.topAnchor, constant: 4),
            statusBadge.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: -4),
            durationBadge.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -4),
            offlineBadgeView.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -4),
            offlineBadgeView.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: -4),
            offlineBadgeView.widthAnchor.constraint(equalToConstant: 20),
            offlineBadgeView.heightAnchor.constraint(equalToConstant: 20),
            offlineBadgeIcon.centerXAnchor.constraint(equalTo: offlineBadgeView.centerXAnchor),
            offlineBadgeIcon.centerYAnchor.constraint(equalTo: offlineBadgeView.centerYAnchor),
            offlineBadgeIcon.widthAnchor.constraint(equalToConstant: 13),
            offlineBadgeIcon.heightAnchor.constraint(equalToConstant: 13),
            offlineCenterView.centerXAnchor.constraint(equalTo: thumbnailView.centerXAnchor),
            offlineCenterView.centerYAnchor.constraint(equalTo: thumbnailView.centerYAnchor),
            offlineCenterView.widthAnchor.constraint(equalToConstant: 52),
            offlineCenterView.heightAnchor.constraint(equalToConstant: 52),
            offlineCenterRing.leadingAnchor.constraint(equalTo: offlineCenterView.leadingAnchor),
            offlineCenterRing.trailingAnchor.constraint(equalTo: offlineCenterView.trailingAnchor),
            offlineCenterRing.topAnchor.constraint(equalTo: offlineCenterView.topAnchor),
            offlineCenterRing.bottomAnchor.constraint(equalTo: offlineCenterView.bottomAnchor),
            offlineCenterStack.centerXAnchor.constraint(equalTo: offlineCenterView.centerXAnchor),
            offlineCenterStack.centerYAnchor.constraint(equalTo: offlineCenterView.centerYAnchor),
            unwatchedBadge.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 4),
            protectBadge.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -4),
            protectBadge.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 4),
            progressView.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 3),
        ])
        // 未視聴ピルの下端は、保護中ピルと重なるときだけ持ち上がる (Web 版の stacked)。
        unwatchedBottomConstraint = unwatchedBadge.bottomAnchor.constraint(
            equalTo: thumbnailView.bottomAnchor, constant: -8)
        unwatchedBottomConstraint?.isActive = true
    }

    /// 状態ピル (サムネイル右上)。Web 版の thumbnail-status と同じ寸法:
    /// 余白は縦 4px・横 6px、角丸 2px、地は background-lighten-1 の 90%、
    /// 文字は 10.5px 太字・白の 85%。
    private func configureStatusBadge() {
        statusBadge.font = .scaledSystemFont(ofSize: 10.5, weight: .bold)
        statusBadge.textColor = AppPalette.text.withAlphaComponent(0.85)
        statusBadge.backgroundColor = AppPalette.panel.withAlphaComponent(0.9)
        statusBadge.layer.cornerRadius = 4
        statusBadge.clipsToBounds = true
        statusBadge.textInsets = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        statusBadge.textAlignment = .center
        statusBadge.isHidden = true
        statusBadge.translatesAutoresizingMaskIntoConstraints = false
    }

    /// 長さの表示 (サムネイル右下)。Web 版の thumbnail-duration と同じ寸法:
    /// 余白は縦 3px・横 4px、角丸 2px、地は黒の 70%、文字は 10.5px。
    private func configureDurationBadge() {
        durationBadge.font = .scaledSystemFont(ofSize: 10.5)
        durationBadge.textColor = .white
        durationBadge.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        durationBadge.layer.cornerRadius = 4
        durationBadge.clipsToBounds = true
        durationBadge.textInsets = UIEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        durationBadge.textAlignment = .center
        durationBadge.translatesAutoresizingMaskIntoConstraints = false
    }

    /// 保護中ピル (サムネイル左下)。本番 Web 版の protection と同じ寸法:
    /// 余白は縦 3px・横 5px、角丸 3px、地は黒の 82%、
    /// 枠は warning の 45%、文字と鍵は warning 色、11px 太字。
    private func configureProtectBadge() {
        protectBadge.backgroundColor = UIColor.black.withAlphaComponent(0.82)
        protectBadge.layer.cornerRadius = 4
        protectBadge.layer.borderWidth = 1
        protectBadge.layer.borderColor = AppPalette.warning.withAlphaComponent(0.45).cgColor
        protectBadge.clipsToBounds = true
        protectBadge.textInsets = UIEdgeInsets(top: 3, left: 5, bottom: 3, right: 5)
        protectBadge.textAlignment = .center
        protectBadge.isHidden = true
        protectBadge.translatesAutoresizingMaskIntoConstraints = false

        let font = UIFont.scaledSystemFont(ofSize: 11, weight: .bold)
        let attributed = NSMutableAttributedString()
        // Web 版の鍵アイコンは 14px。SF Symbol はポイント指定のため近似値。
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        if let lock = UIImage(systemName: "lock.fill", withConfiguration: symbolConfig)?
            .withTintColor(AppPalette.warning, renderingMode: .alwaysOriginal) {
            let attachment = NSTextAttachment()
            attachment.image = lock
            attachment.bounds = CGRect(x: 0, y: -1.5, width: 11, height: 13)
            attributed.append(NSAttributedString(attachment: attachment))
            attributed.append(NSAttributedString(string: " "))
        }
        attributed.append(NSAttributedString(string: "保護中", attributes: [
            .font: font,
            .foregroundColor: AppPalette.warning,
        ]))
        protectBadge.attributedText = attributed
    }

    /// ダウンロード済みの印 (サムネイル右下) と、ダウンロード中・
    /// 変換中の進み具合の重ね表示 (サムネイル中央) を用意する。
    /// どちらも地は黒の半透明で、印・輪・矢印・文字は白で出す。
    /// 通常は隠しておく。中央の重ね表示は操作を受けない (カードの
    /// タップやボタンの邪魔をしないため)。
    private func configureOfflineBadge() {
        offlineBadgeView.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        offlineBadgeView.layer.cornerRadius = 10
        offlineBadgeView.clipsToBounds = true
        offlineBadgeView.isHidden = true
        offlineBadgeView.translatesAutoresizingMaskIntoConstraints = false
        offlineBadgeIcon.image = UIImage(
            systemName: "arrow.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        offlineBadgeIcon.contentMode = .center
        offlineBadgeIcon.translatesAutoresizingMaskIntoConstraints = false
        offlineBadgeView.addSubview(offlineBadgeIcon)

        offlineCenterView.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        offlineCenterView.layer.cornerRadius = 26
        offlineCenterView.clipsToBounds = true
        offlineCenterView.isHidden = true
        offlineCenterView.isUserInteractionEnabled = false
        offlineCenterView.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterRing.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterView.addSubview(offlineCenterRing)
        offlineCenterIcon.image = UIImage(
            systemName: "arrow.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        offlineCenterIcon.contentMode = .center
        offlineCenterIcon.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterTextLabel.font = .scaledSystemFont(ofSize: 13, weight: .bold)
        offlineCenterTextLabel.textColor = .white
        offlineCenterTextLabel.textAlignment = .center
        offlineCenterTextLabel.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterSubLabel.font = .scaledSystemFont(ofSize: 8.5, weight: .bold)
        offlineCenterSubLabel.textColor = .white
        offlineCenterSubLabel.textAlignment = .center
        offlineCenterSubLabel.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterStack.axis = .vertical
        offlineCenterStack.alignment = .center
        offlineCenterStack.spacing = 1
        offlineCenterStack.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterStack.addArrangedSubview(offlineCenterIcon)
        offlineCenterStack.addArrangedSubview(offlineCenterTextLabel)
        offlineCenterStack.addArrangedSubview(offlineCenterSubLabel)
        offlineCenterView.addSubview(offlineCenterStack)
    }

    /// ダウンロードの印を設定する。ダウンロード済みなら右下に印、
    /// ダウンロード中・変換中・変換待ちなら、サムネイルの中央に
    /// 進み具合の輪を出す (YouTube のオフライン一覧と同じ形)。
    /// 輪の中央は、ダウンロード中と変換待ちは下向き矢印、変換中は
    /// ％ (分からないときは「変換中」) にし、変換中 (％のとき) と
    /// 変換待ちは小さい文字も添える。文字はすべて円の中に収める。
    /// 済みの印が出るときは、長さの表示を左へ寄せて重なりを避ける
    /// (中央の輪は長さの表示と重ならないため、寄せるのは印のとき
    /// だけ)。
    func configureOfflineBadge(downloaded: Bool, phase: OfflineDownloadPhase?) {
        var showsBadge = false
        var showsCenter = false
        offlineCenterIcon.isHidden = true
        offlineCenterTextLabel.isHidden = true
        offlineCenterSubLabel.isHidden = true
        if downloaded {
            showsBadge = true
        } else if let phase {
            switch phase {
            case .downloading(let fraction):
                offlineCenterRing.fraction = fraction
                offlineCenterIcon.isHidden = false
                showsCenter = true
            case .converting(let progress):
                offlineCenterRing.fraction = (progress ?? 0) / 100
                if let progress {
                    offlineCenterTextLabel.font = .scaledSystemFont(ofSize: 13, weight: .bold)
                    offlineCenterTextLabel.text = "\(Int(progress))%"
                    offlineCenterSubLabel.text = "変換中"
                    offlineCenterSubLabel.isHidden = false
                } else {
                    offlineCenterTextLabel.font = .scaledSystemFont(ofSize: 10, weight: .bold)
                    offlineCenterTextLabel.text = "変換中"
                }
                offlineCenterTextLabel.isHidden = false
                showsCenter = true
            case .waitingConversion:
                offlineCenterRing.fraction = 0
                offlineCenterIcon.isHidden = false
                offlineCenterSubLabel.text = "変換待ち"
                offlineCenterSubLabel.isHidden = false
                showsCenter = true
            case .failed:
                break
            }
        }
        offlineBadgeView.isHidden = !showsBadge
        offlineCenterView.isHidden = !showsCenter
        durationBadgeTrailingConstraint?.constant = showsBadge ? -28 : -4
    }

    /// 未視聴ピル (サムネイル左下)。本番 Web 版の unwatched と同じ寸法:
    /// 余白は縦 4px・横 6px、角丸 3px、地は primary、文字は 11px 太字・白。
    private func configureUnwatchedBadge() {
        unwatchedBadge.text = "未視聴"
        unwatchedBadge.font = .scaledSystemFont(ofSize: 11, weight: .bold)
        unwatchedBadge.textColor = .white
        unwatchedBadge.backgroundColor = AppPalette.accent
        unwatchedBadge.layer.cornerRadius = 4
        unwatchedBadge.clipsToBounds = true
        unwatchedBadge.textInsets = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        unwatchedBadge.textAlignment = .center
        unwatchedBadge.isHidden = true
        unwatchedBadge.translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // 押したときの反応は、標準のセルの押し下げに寄せ、カードの地を
    // 薄く変えるだけにする (波紋は使わない)。
    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        cardView.backgroundColor = highlighted ? AppPalette.pressed : AppPalette.panel
    }

    deinit {
        if let historyProgressObserver {
            NotificationCenter.default.removeObserver(historyProgressObserver)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cleanupSwipeDeleteBand()
        thumbnailProgramID = nil
        progressDuration = 0
        progressFallbackRatio = nil
        thumbnailView.image = nil
        logoView.image = nil
        logoView.isHidden = true
        statusBadge.isHidden = true
        durationBadge.text = nil
        offlineBadgeView.isHidden = true
        offlineCenterView.isHidden = true
        durationBadgeTrailingConstraint?.constant = -4
        protectBadge.isHidden = true
        unwatchedBadge.isHidden = true
        progressView.isHidden = true
        fileSizeLabel.text = nil
        fileSizeLabel.isHidden = true
        descriptionLabel.text = nil
        noticeLabel.text = nil
        noticeLabel.isHidden = true
        actionRow.isHidden = true
        onTrashRestore = nil
        onTrashDelete = nil
        configureCardMenu(nil)
        configureMylistButton(style: nil)
        selectionMarkView.isHidden = true
        selectionCheckView.isHidden = true
        thumbnailLeadingConstraint?.constant = 0 // [AltDesign] full-width thumbnail is not shifted
        // 面の中での位置は単独へ戻す (設定し直す画面では
        // セルの設定時に必ず付け直される)。
        configureGroupPosition(.single)
    }

    /// 面の中での行の位置を設定する (録画カードを使う各画面が、
    /// セルの設定時に必ず呼ぶ)。
    /// 先頭と単独のときだけ、上の要素との間に従来どおりの
    /// 間隔 (10px) を空ける。途中の行同士は間を空けずにつなげ、
    /// 末尾以外の行の下端に区切り線を出す。
    func configureGroupPosition(_ position: GroupPosition) {
        // [AltDesign] Every row is its own card: all corners rounded, gap above, no divider.
        _ = position
        cardView.layer.cornerRadius = 12
        cardView.layer.maskedCorners = [
            .layerMinXMinYCorner, .layerMaxXMinYCorner,
            .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
        ]
        cardTopConstraint?.constant = 12
        dividerView.isHidden = true
    }


    /// 複数選択の印を設定する (録画一覧とゴミ箱の両方で使う)。
    /// active が false のときは印自体を出さない。
    /// 丸はサムネイルの左上に重ねて出す (グリッドのセルと同じ
    /// 位置・余白)。サムネイルや本文の寸法は、選択中でも変えない。
    func configureSelection(active: Bool, selected: Bool) {
        selectionMarkView.isHidden = !active
        selectionCheckView.isHidden = !(active && selected)
        selectionMarkView.backgroundColor = selected
            ? AppPalette.accent : UIColor.black.withAlphaComponent(0.45)
        selectionMarkView.layer.borderColor = selected
            ? AppPalette.accent.cgColor : UIColor.white.cgColor
        thumbnailLeadingConstraint?.constant = 0 // [AltDesign] overlay selection mark
    }

    /// 「⋮」ボタンと、そのメニューの中身の作り手を設定する。
    /// 作り手が nil のときはボタンを出さない (ゴミ箱の画面や、
    /// 録画一覧の選択中)。ボタンを出すときは、本文がボタンの下に
    /// 隠れないよう、本文の右端をボタンの分だけ内側へ寄せる。
    func configureCardMenu(_ provider: (() -> UIMenu?)?) {
        cardMenuProvider = provider
        menuButton.isHidden = provider == nil
        textStackTrailingConstraint?.constant = provider == nil ? -9 : -36
    }

    /// マイリストのボタンの出方。
    enum MylistButtonStyle {
        /// ＋／チェックの絵で、マイリストへの追加・削除を切り替える
        /// (録画一覧と、録画ホームの新着の区切り)。
        case toggle
        /// ゴミ箱の絵で、その画面の一覧から外す (マイリスト画面・
        /// 視聴履歴画面と、録画ホームの各区切り)。ボタンの説明文は
        /// 画面ごとに違うため、一緒に渡す。
        case remove(accessibilityLabel: String)
    }

    /// マイリストのボタンを設定する。style が nil のときはボタンを
    /// 出さない (ゴミ箱の画面や、録画一覧の選択中)。
    /// toggle のときは、マイリストに入っていればチェックの絵を
    /// 強調色で、入っていなければ＋の絵を通常の色で出す
    /// (Web 版のカードと同じ)。
    func configureMylistButton(
        style: MylistButtonStyle?,
        inMylist: Bool = false,
        onTap: (() -> Void)? = nil
    ) {
        onMylistButtonTap = onTap
        guard let style else {
            mylistButton.isHidden = true
            return
        }
        mylistButton.isHidden = false
        switch style {
        case .toggle:
            mylistButton.setImage(
                inMylist ? Self.mylistCheckImage : Self.mylistPlusImage, for: .normal)
            mylistButton.tintColor = inMylist ? AppPalette.accent : AppPalette.metaText
            mylistButton.accessibilityLabel = inMylist
                ? "マイリストから削除する" : "マイリストに追加する"
        case .remove(let label):
            mylistButton.setImage(Self.mylistTrashImage, for: .normal)
            mylistButton.tintColor = AppPalette.metaText
            mylistButton.accessibilityLabel = label
        }
    }

    @objc private func mylistButtonTapped() {
        onMylistButtonTap?()
    }

    /// マイリストのボタンの絵 (Web 版のカードに出ている絵と同じ形)。
    /// Web 版の大きさ (18px) に合わせて出し、色はボタン側の色指定に
    /// 付いてくるよう型 (template) で出す。
    private static func mylistIcon(named name: String) -> UIImage? {
        guard let base = UIImage(named: name) else { return nil }
        let target = CGSize(width: 18, height: 18)
        let scaled = UIGraphicsImageRenderer(size: target).image { _ in
            let scale = min(target.width / base.size.width, target.height / base.size.height)
            let size = CGSize(width: base.size.width * scale, height: base.size.height * scale)
            let origin = CGPoint(
                x: (target.width - size.width) / 2, y: (target.height - size.height) / 2)
            base.draw(in: CGRect(origin: origin, size: size))
        }
        return scaled.withRenderingMode(.alwaysTemplate)
    }

    private static let mylistPlusImage = VideoCell.mylistIcon(named: "ic_mylist_plus")
    private static let mylistCheckImage = VideoCell.mylistIcon(named: "ic_mylist_check")
    private static let mylistTrashImage = VideoCell.mylistIcon(named: "ic_mylist_trash")

    /// 縦向きの三点の絵。以前は SF Symbol の「ellipsis」を
    /// 90度回して使っていたが、実機では十字のような形に崩れて
    /// 読めたため、丸を3つ縦に並べて描いた絵に替えた (YouTube の
    /// 「⋮」と同じ、普通の縦の3点)。色はボタン側の色指定に
    /// 付いてくるよう型 (template) で出す。
    static let verticalEllipsisImage: UIImage? = {
        let size = CGSize(width: 20, height: 20)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor.black.setFill()
            let radius: CGFloat = 2.1
            for centerY in [4.5, 10, 15.5] as [CGFloat] {
                let rect = CGRect(
                    x: size.width / 2 - radius, y: centerY - radius,
                    width: radius * 2, height: radius * 2)
                UIBezierPath(ovalIn: rect).fill()
            }
        }.withRenderingMode(.alwaysTemplate)
    }()

    /// ゴミ箱の画面用の追加表示を設定する (通常の一覧では呼ばない)。
    /// notice は「あと○日で完全に削除されます」の文。showsActions が
    /// true のときだけ操作ボタンの行を出す (Web 版と同じく管理者だけ)。
    func configureTrash(
        notice: String?,
        showsActions: Bool,
        onRestore: (() -> Void)?,
        onDelete: (() -> Void)?
    ) {
        noticeLabel.text = notice
        noticeLabel.isHidden = notice == nil
        actionRow.isHidden = !showsActions
        onTrashRestore = onRestore
        onTrashDelete = onDelete
    }

    @objc private func trashRestoreTapped() {
        onTrashRestore?()
    }

    @objc private func trashDeleteTapped() {
        onTrashDelete?()
    }

    /// セルに番組を出す。showsDescription は一覧ごとの出し分けで、
    /// 録画一覧では false にし、説明文を行に出さない (YouTube の
    /// 行と同じく、行にはサムネイル・題名・局と日時の行・「⋮」
    /// メニューだけを出す。説明文は、再生画面の情報欄では
    /// 従来どおり読める)。
    func configure(with program: RecordedProgram, showsDescription: Bool = true) {
        thumbnailProgramID = program.id
        // 題名の [字] [再] などは、Web 版の録画カードと同じくピンク地の印に
        // 描き分ける (再生画面の情報欄と同じ部品を使う)。
        titleLabel.attributedText = decoratedProgramTitle(
            program.title, font: titleLabel.font, textColor: AppPalette.text,
            lineHeightMultiple: 1.4)
        // 局名行は Web 版どおり「Ch: 番号 局名」。番号が無い応答では局名だけにする。
        if let channel = program.channel {
            if let number = channel.channel_number, !number.isEmpty {
                channelLabel.text = "Ch: \(number) \(channel.name)"
            } else {
                channelLabel.text = channel.name
            }
        } else {
            channelLabel.text = "チャンネル情報なし"
        }
        // 時刻行は本番 Web 版どおり、録画期間 (無ければ放送時刻) + 長さ (分)。
        timeLabel.text = TimeFormat.recordingTimeText(
            start: program.recorded_video.recordingStartDate ?? program.startDate,
            end: program.recorded_video.recordingEndDate ?? program.endDate,
            durationSeconds: program.recorded_video.duration
        )
        // 容量はチャンネル名の行の右端に出す (常時表示)。
        // 値が取れない番組では出さない。録画中はその時点の値になる。
        if let fileSizeText = program.recorded_video.fileSizeText {
            fileSizeLabel.text = fileSizeText
            fileSizeLabel.isHidden = false
        } else {
            fileSizeLabel.text = nil
            fileSizeLabel.isHidden = true
        }
        // 説明文。無い番組では行ごと隠す。行の高さは Web 版の
        // line-height 1.45 に合わせる。
        let description = program.description ?? ""
        if description.isEmpty {
            descriptionLabel.text = nil
        } else {
            let paragraph = NSMutableParagraphStyle()
            let lineHeight = descriptionLabel.font.pointSize * 1.45
            paragraph.minimumLineHeight = lineHeight
            paragraph.maximumLineHeight = lineHeight
            paragraph.lineBreakMode = .byTruncatingTail
            descriptionLabel.attributedText = NSAttributedString(
                string: description, attributes: [
                    .font: descriptionLabel.font,
                    .foregroundColor: AppPalette.metaText,
                    .paragraphStyle: paragraph,
                ])
        }
        descriptionLabel.isHidden = !showsDescription || description.isEmpty
        // 状態ピル (右上)。録画中 → 解析失敗 → 一部のみ録画 の優先順は Web 版どおり。
        if program.isRecording {
            statusBadge.attributedText = Self.recordingStatusText
            statusBadge.isHidden = false
        } else if program.recorded_video.status == "AnalysisFailed" {
            statusBadge.attributedText = nil
            statusBadge.text = "メタデータ解析失敗"
            statusBadge.isHidden = false
        } else if program.isPartiallyRecorded {
            statusBadge.attributedText = nil
            statusBadge.text = "⚠️ 一部のみ録画"
            statusBadge.isHidden = false
        } else {
            statusBadge.isHidden = true
        }
        // 長さ (右下) は recorded_video.duration の H:MM:SS (Web 版の getProgramDuration)。
        durationBadge.text = TimeFormat.hms(program.recorded_video.duration)
        // 録画中と解析失敗のときは、Web 版どおりサムネイルと本文を薄くする (opacity .65)。
        // 状態ピルなどの重ね表示は薄くしない。
        let dimmed = program.isRecording || program.recorded_video.status == "AnalysisFailed"
        thumbnailView.alpha = dimmed ? 0.65 : 1
        textStackView.alpha = dimmed ? 0.65 : 1
        // 保護中ピルは録画の保護のトグルがオンのときだけ出す
        // (オフでは保護の機能自体を出さない)。
        let showsProtected = AppEdition.protectionEnabled && program.isProtected
        protectBadge.isHidden = !showsProtected
        unwatchedBadge.isHidden = !program.isUnwatched
        // 未視聴ピルは、保護中ピルがあるときはその上に積む (Web 版: bottom 8px → 30px)。
        unwatchedBottomConstraint?.constant = showsProtected ? -30 : -8
        progressDuration = program.recorded_video.duration
        progressFallbackRatio = program.watched_ratio
        updateProgressBar()
    }

    /// 進捗バーの割合を決めて出す。まず設定同期の視聴履歴
    /// (最後に再生した位置) から出し、出せないとき (同期が
    /// 切れている・履歴に無いなど) は、従来の watched_ratio
    /// (改造版サーバーが渡す、一番奥まで見た位置の割合) へ落とす。
    /// 視聴履歴の控えが更新されたときにも、同じ手順で出し直す。
    private func updateProgressBar() {
        let ratio: Double?
        if let id = thumbnailProgramID,
           let historyRatio = WatchedHistoryProgressStore.shared.ratio(
               videoID: id, duration: progressDuration) {
            ratio = historyRatio
        } else {
            ratio = progressFallbackRatio
        }
        if let ratio, ratio > 0 {
            progressView.ratio = ratio
            progressView.isHidden = false
        } else {
            progressView.isHidden = true
        }
    }

    /// 録画中の状態表示 (赤い丸 7px + 間隔 4px + 「録画中・追いかけ再生」)。
    /// 文言は本番 Web 版のカードに合わせた。
    static let recordingStatusText: NSAttributedString = {
        let font = UIFont.scaledSystemFont(ofSize: 10.5, weight: .bold)
        let attributed = NSMutableAttributedString()
        attributed.append(NSAttributedString(string: "●", attributes: [
            .font: UIFont.scaledSystemFont(ofSize: 7, weight: .bold),
            .foregroundColor: AppPalette.recordingDot,
        ]))
        attributed.append(NSAttributedString(string: " 録画中・追いかけ再生", attributes: [
            .font: font,
            .foregroundColor: AppPalette.text.withAlphaComponent(0.85),
        ]))
        return attributed
    }()

    func setThumbnail(_ image: UIImage) {
        thumbnailView.image = image
    }

    /// 局ロゴを出す。取れなかった局では呼ばれず、文字だけのままになる。
    func setLogo(_ image: UIImage) {
        logoView.image = image
        logoView.isHidden = false
    }
}

/// 録画のグリッド表示 (2列) の1件。録画一覧とゴミ箱で共用する。
/// 行のカード (VideoCell) と同じ組み方を2列の幅にしたもの:
/// 上にサムネイル (16:9)、下に題名・局・日付の要点。
/// 状態の印は行のカードと同じ重ね方 (右上に状態、右下に長さ、
/// 左下に保護中・未視聴、下端に見た割合のバー、ダウンロードの印)。
/// 局ロゴは出さず、局名の文字だけにする。
final class VideoGridCell: UICollectionViewCell {
    static let reuseID = "VideoGridCell"

    /// サムネイルの下の文字の領域の高さ (題名2行 + 局の行 +
    /// 日付の行 + 間隔と上下の余白)。
    private static let textHeight: CGFloat = 102
    /// ゴミ箱の知らせの行を出すときの追加の高さ。
    private static let noticeExtraHeight: CGFloat = 20
    /// ゴミ箱の操作の行を出すときの追加の高さ。
    private static let actionsExtraHeight: CGFloat = 38

    /// セルの高さ (幅から決まる。サムネイルは 16:9)。
    static func height(forWidth width: CGFloat, showsNotice: Bool, showsActions: Bool) -> CGFloat {
        var height = width * 9 / 16 + textHeight
        if showsNotice { height += noticeExtraHeight }
        if showsActions { height += actionsExtraHeight }
        return height
    }

    private let cardView = UIView()
    private let thumbnailView = UIImageView()
    /// このセルがいま表示している番組の ID。サムネイルの読み込みが
    /// 終わったときに、セルが使い回されて別の番組に変わっていたら
    /// 画像を出さないための照合に使う (行のセルと同じ)。
    private(set) var thumbnailProgramID: Int?
    private let titleLabel = UILabel()
    private let channelLabel = UILabel()
    /// 容量の表示。局名の行の右端に出す (値が無い番組では隠す)。
    private let fileSizeLabel = UILabel()
    private let dateLabel = UILabel()
    private let statusBadge = BadgeLabel()
    private let durationBadge = BadgeLabel()
    private let offlineBadgeView = UIView()
    private let offlineBadgeIcon = UIImageView()
    private let offlineCenterView = UIView()
    private let offlineCenterRing = CircularProgressView()
    private let offlineCenterStack = UIStackView()
    private let offlineCenterIcon = UIImageView()
    private let offlineCenterTextLabel = UILabel()
    private let offlineCenterSubLabel = UILabel()
    private var durationBadgeTrailingConstraint: NSLayoutConstraint?
    private let protectBadge = BadgeLabel()
    private let unwatchedBadge = BadgeLabel()
    private var unwatchedBottomConstraint: NSLayoutConstraint?
    private let progressView = WatchedProgressView()
    private var progressDuration: Double = 0
    private var progressFallbackRatio: Double?
    /// 視聴履歴の控えが更新されたら、表示中のバーをその場で
    /// 出し直すための観測。セルの破棄時に外す。
    private var historyProgressObserver: NSObjectProtocol?
    /// 複数選択のときにサムネイルの左上に出す選択の印。
    private let selectionMarkView = UIView()
    private let selectionCheckView = UIImageView()
    /// 題名の右端に出す「⋮」ボタン (行のセルと同じ)。
    private let menuButton = UIButton(type: .system)
    /// メニューの中身の作り手。画面側がセルの設定時に渡す。
    private var cardMenuProvider: (() -> UIMenu?)?
    /// 本文の右端の制約。「⋮」ボタンを出すときは、その分だけ内側へ寄せる。
    private var textStackTrailingConstraint: NSLayoutConstraint?
    /// ゴミ箱だけで出す追加の行 (「あと○日で完全に削除されます」)。
    private let noticeLabel = UILabel()
    /// ゴミ箱だけで出す操作の行 (復元する／完全に削除のボタン)。
    private let actionRow = UIStackView()
    private let restoreButton = RippleButton()
    private let deleteButton = RippleButton()
    private var onTrashRestore: (() -> Void)?
    private var onTrashDelete: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        cardView.backgroundColor = AppPalette.panel
        cardView.layer.cornerRadius = 12
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        thumbnailView.backgroundColor = AppPalette.placeholder
        thumbnailView.translatesAutoresizingMaskIntoConstraints = false

        // 題名は行のカードと同じ (15px の太字、行間 1.4、最大2行)。
        // 高さは2行分に固定し、短い題名でも下の行の位置が
        // セルごとにずれないようにする。
        titleLabel.font = .scaledSystemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        // 局名と日付は行のカードと同じ大きさ。
        channelLabel.font = .scaledSystemFont(ofSize: 12.5)
        channelLabel.textColor = AppPalette.metaText
        channelLabel.numberOfLines = 1
        channelLabel.lineBreakMode = .byTruncatingTail
        channelLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fileSizeLabel.font = .scaledSystemFont(ofSize: 11)
        fileSizeLabel.textColor = AppPalette.metaText
        fileSizeLabel.numberOfLines = 1
        fileSizeLabel.isHidden = true
        fileSizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        fileSizeLabel.setContentHuggingPriority(.required, for: .horizontal)
        dateLabel.font = .scaledSystemFont(ofSize: 12)
        dateLabel.textColor = AppPalette.metaText
        dateLabel.numberOfLines = 1
        dateLabel.lineBreakMode = .byTruncatingTail

        let metaRow = UIStackView(arrangedSubviews: [channelLabel, fileSizeLabel])
        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 8
        metaRow.translatesAutoresizingMaskIntoConstraints = false

        // ゴミ箱用の追加行 (行のセルと同じ見た目)。
        noticeLabel.font = .scaledSystemFont(ofSize: 11.5)
        noticeLabel.textColor = AppPalette.error
        noticeLabel.numberOfLines = 1
        noticeLabel.lineBreakMode = .byTruncatingTail
        noticeLabel.isHidden = true
        restoreButton.setTitle("復元する", for: .normal)
        restoreButton.setTitleColor(AppPalette.text, for: .normal)
        restoreButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        restoreButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        restoreButton.layer.cornerRadius = 4
        restoreButton.layer.borderWidth = 1
        restoreButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        restoreButton.addTarget(self, action: #selector(trashRestoreTapped), for: .touchUpInside)
        deleteButton.setTitle("完全に削除", for: .normal)
        deleteButton.setTitleColor(.white, for: .normal)
        deleteButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        deleteButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        deleteButton.layer.cornerRadius = 4
        deleteButton.backgroundColor = AppPalette.error
        deleteButton.addTarget(self, action: #selector(trashDeleteTapped), for: .touchUpInside)
        let actionSpacer = UIView()
        actionSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actionRow.addArrangedSubview(actionSpacer)
        actionRow.addArrangedSubview(restoreButton)
        actionRow.addArrangedSubview(deleteButton)
        actionRow.axis = .horizontal
        actionRow.alignment = .center
        actionRow.spacing = 8
        actionRow.isHidden = true

        let textStack = UIStackView(
            arrangedSubviews: [titleLabel, metaRow, dateLabel, noticeLabel, actionRow])
        textStack.axis = .vertical
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setCustomSpacing(4, after: titleLabel)
        textStack.setCustomSpacing(2, after: metaRow)
        textStack.setCustomSpacing(4, after: dateLabel)
        textStack.setCustomSpacing(8, after: noticeLabel)

        configureStatusBadge()
        configureDurationBadge()
        configureProtectBadge()
        configureUnwatchedBadge()
        configureOfflineBadge()
        progressView.isHidden = true
        progressView.translatesAutoresizingMaskIntoConstraints = false
        historyProgressObserver = NotificationCenter.default.addObserver(
            forName: .watchedHistoryProgressDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateProgressBar()
        }

        // 「⋮」ボタン (行のセルと同じ作り)。
        menuButton.setImage(VideoCell.verticalEllipsisImage, for: .normal)
        menuButton.tintColor = AppPalette.metaText
        menuButton.accessibilityLabel = "番組の操作"
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.cardMenuProvider?()?.children ?? [])
            },
        ])
        menuButton.isHidden = true
        menuButton.translatesAutoresizingMaskIntoConstraints = false

        // 選択の印は丸 (26px)。行のセルと同じ見た目で、
        // サムネイルの左上に重ねる。
        selectionMarkView.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        selectionMarkView.layer.cornerRadius = 13
        selectionMarkView.layer.borderWidth = 1.5
        selectionMarkView.layer.borderColor = UIColor.white.cgColor
        selectionMarkView.isHidden = true
        selectionMarkView.translatesAutoresizingMaskIntoConstraints = false
        selectionCheckView.image = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        selectionCheckView.contentMode = .center
        selectionCheckView.isHidden = true
        selectionCheckView.translatesAutoresizingMaskIntoConstraints = false
        selectionMarkView.addSubview(selectionCheckView)

        cardView.addSubview(thumbnailView)
        cardView.addSubview(textStack)
        cardView.addSubview(selectionMarkView)
        cardView.addSubview(statusBadge)
        cardView.addSubview(durationBadge)
        cardView.addSubview(progressView)
        cardView.addSubview(unwatchedBadge)
        cardView.addSubview(protectBadge)
        cardView.addSubview(offlineBadgeView)
        cardView.addSubview(offlineCenterView)
        cardView.addSubview(menuButton)

        textStackTrailingConstraint = textStack.trailingAnchor.constraint(
            equalTo: cardView.trailingAnchor, constant: -10)
        textStackTrailingConstraint?.isActive = true
        durationBadgeTrailingConstraint = durationBadge.trailingAnchor.constraint(
            equalTo: thumbnailView.trailingAnchor, constant: -4)
        durationBadgeTrailingConstraint?.isActive = true
        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            thumbnailView.topAnchor.constraint(equalTo: cardView.topAnchor),
            thumbnailView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            thumbnailView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            thumbnailView.heightAnchor.constraint(
                equalTo: thumbnailView.widthAnchor, multiplier: 9.0 / 16.0),
            titleLabel.heightAnchor.constraint(equalToConstant: 50),
            textStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 10),
            textStack.topAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: 8),
            menuButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -4),
            menuButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: 28),
            menuButton.heightAnchor.constraint(equalToConstant: 28),
            selectionMarkView.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 8),
            selectionMarkView.topAnchor.constraint(equalTo: thumbnailView.topAnchor, constant: 8),
            selectionMarkView.widthAnchor.constraint(equalToConstant: 26),
            selectionMarkView.heightAnchor.constraint(equalToConstant: 26),
            selectionCheckView.centerXAnchor.constraint(equalTo: selectionMarkView.centerXAnchor),
            selectionCheckView.centerYAnchor.constraint(equalTo: selectionMarkView.centerYAnchor),
            selectionCheckView.widthAnchor.constraint(equalToConstant: 16),
            selectionCheckView.heightAnchor.constraint(equalToConstant: 16),
            statusBadge.topAnchor.constraint(equalTo: thumbnailView.topAnchor, constant: 4),
            statusBadge.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: -4),
            durationBadge.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -4),
            offlineBadgeView.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -4),
            offlineBadgeView.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: -4),
            offlineBadgeView.widthAnchor.constraint(equalToConstant: 20),
            offlineBadgeView.heightAnchor.constraint(equalToConstant: 20),
            offlineBadgeIcon.centerXAnchor.constraint(equalTo: offlineBadgeView.centerXAnchor),
            offlineBadgeIcon.centerYAnchor.constraint(equalTo: offlineBadgeView.centerYAnchor),
            offlineBadgeIcon.widthAnchor.constraint(equalToConstant: 13),
            offlineBadgeIcon.heightAnchor.constraint(equalToConstant: 13),
            offlineCenterView.centerXAnchor.constraint(equalTo: thumbnailView.centerXAnchor),
            offlineCenterView.centerYAnchor.constraint(equalTo: thumbnailView.centerYAnchor),
            offlineCenterView.widthAnchor.constraint(equalToConstant: 52),
            offlineCenterView.heightAnchor.constraint(equalToConstant: 52),
            offlineCenterRing.leadingAnchor.constraint(equalTo: offlineCenterView.leadingAnchor),
            offlineCenterRing.trailingAnchor.constraint(equalTo: offlineCenterView.trailingAnchor),
            offlineCenterRing.topAnchor.constraint(equalTo: offlineCenterView.topAnchor),
            offlineCenterRing.bottomAnchor.constraint(equalTo: offlineCenterView.bottomAnchor),
            offlineCenterStack.centerXAnchor.constraint(equalTo: offlineCenterView.centerXAnchor),
            offlineCenterStack.centerYAnchor.constraint(equalTo: offlineCenterView.centerYAnchor),
            unwatchedBadge.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 4),
            protectBadge.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -4),
            protectBadge.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 4),
            progressView.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 3),
        ])
        unwatchedBottomConstraint = unwatchedBadge.bottomAnchor.constraint(
            equalTo: thumbnailView.bottomAnchor, constant: -8)
        unwatchedBottomConstraint?.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let historyProgressObserver {
            NotificationCenter.default.removeObserver(historyProgressObserver)
        }
    }

    // 押したときの反応は行のセルと同じく、カードの地を薄く変えるだけ。
    override var isHighlighted: Bool {
        didSet {
            cardView.backgroundColor = isHighlighted ? AppPalette.pressed : AppPalette.panel
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cleanupSwipeDeleteBand()
        thumbnailProgramID = nil
        progressDuration = 0
        progressFallbackRatio = nil
        thumbnailView.image = nil
        statusBadge.isHidden = true
        durationBadge.text = nil
        offlineBadgeView.isHidden = true
        offlineCenterView.isHidden = true
        durationBadgeTrailingConstraint?.constant = -4
        protectBadge.isHidden = true
        unwatchedBadge.isHidden = true
        progressView.isHidden = true
        fileSizeLabel.text = nil
        fileSizeLabel.isHidden = true
        noticeLabel.text = nil
        noticeLabel.isHidden = true
        actionRow.isHidden = true
        onTrashRestore = nil
        onTrashDelete = nil
        configureCardMenu(nil)
        selectionMarkView.isHidden = true
        selectionCheckView.isHidden = true
    }

    /// 状態ピル (サムネイル右上)。行のセルと同じ寸法。
    private func configureStatusBadge() {
        statusBadge.font = .scaledSystemFont(ofSize: 10.5, weight: .bold)
        statusBadge.textColor = AppPalette.text.withAlphaComponent(0.85)
        statusBadge.backgroundColor = AppPalette.panel.withAlphaComponent(0.9)
        statusBadge.layer.cornerRadius = 4
        statusBadge.clipsToBounds = true
        statusBadge.textInsets = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        statusBadge.textAlignment = .center
        statusBadge.isHidden = true
        statusBadge.translatesAutoresizingMaskIntoConstraints = false
    }

    /// 長さの表示 (サムネイル右下)。行のセルと同じ寸法。
    private func configureDurationBadge() {
        durationBadge.font = .scaledSystemFont(ofSize: 10.5)
        durationBadge.textColor = .white
        durationBadge.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        durationBadge.layer.cornerRadius = 4
        durationBadge.clipsToBounds = true
        durationBadge.textInsets = UIEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        durationBadge.textAlignment = .center
        durationBadge.translatesAutoresizingMaskIntoConstraints = false
    }

    /// 保護中ピル (サムネイル左下)。行のセルと同じ寸法。
    private func configureProtectBadge() {
        protectBadge.backgroundColor = UIColor.black.withAlphaComponent(0.82)
        protectBadge.layer.cornerRadius = 4
        protectBadge.layer.borderWidth = 1
        protectBadge.layer.borderColor = AppPalette.warning.withAlphaComponent(0.45).cgColor
        protectBadge.clipsToBounds = true
        protectBadge.textInsets = UIEdgeInsets(top: 3, left: 5, bottom: 3, right: 5)
        protectBadge.textAlignment = .center
        protectBadge.isHidden = true
        protectBadge.translatesAutoresizingMaskIntoConstraints = false

        let font = UIFont.scaledSystemFont(ofSize: 11, weight: .bold)
        let attributed = NSMutableAttributedString()
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        if let lock = UIImage(systemName: "lock.fill", withConfiguration: symbolConfig)?
            .withTintColor(AppPalette.warning, renderingMode: .alwaysOriginal) {
            let attachment = NSTextAttachment()
            attachment.image = lock
            attachment.bounds = CGRect(x: 0, y: -1.5, width: 11, height: 13)
            attributed.append(NSAttributedString(attachment: attachment))
            attributed.append(NSAttributedString(string: " "))
        }
        attributed.append(NSAttributedString(string: "保護中", attributes: [
            .font: font,
            .foregroundColor: AppPalette.warning,
        ]))
        protectBadge.attributedText = attributed
    }

    /// 未視聴ピル (サムネイル左下)。行のセルと同じ寸法。
    private func configureUnwatchedBadge() {
        unwatchedBadge.text = "未視聴"
        unwatchedBadge.font = .scaledSystemFont(ofSize: 11, weight: .bold)
        unwatchedBadge.textColor = .white
        unwatchedBadge.backgroundColor = AppPalette.accent
        unwatchedBadge.layer.cornerRadius = 4
        unwatchedBadge.clipsToBounds = true
        unwatchedBadge.textInsets = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        unwatchedBadge.textAlignment = .center
        unwatchedBadge.isHidden = true
        unwatchedBadge.translatesAutoresizingMaskIntoConstraints = false
    }

    /// ダウンロード済みの印と、ダウンロード中・変換中の進み具合の
    /// 重ね表示を用意する (行のセルと同じ組み立て)。
    private func configureOfflineBadge() {
        offlineBadgeView.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        offlineBadgeView.layer.cornerRadius = 10
        offlineBadgeView.clipsToBounds = true
        offlineBadgeView.isHidden = true
        offlineBadgeView.translatesAutoresizingMaskIntoConstraints = false
        offlineBadgeIcon.image = UIImage(
            systemName: "arrow.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        offlineBadgeIcon.contentMode = .center
        offlineBadgeIcon.translatesAutoresizingMaskIntoConstraints = false
        offlineBadgeView.addSubview(offlineBadgeIcon)

        offlineCenterView.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        offlineCenterView.layer.cornerRadius = 26
        offlineCenterView.clipsToBounds = true
        offlineCenterView.isHidden = true
        offlineCenterView.isUserInteractionEnabled = false
        offlineCenterView.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterRing.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterView.addSubview(offlineCenterRing)
        offlineCenterIcon.image = UIImage(
            systemName: "arrow.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        offlineCenterIcon.contentMode = .center
        offlineCenterIcon.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterTextLabel.font = .scaledSystemFont(ofSize: 13, weight: .bold)
        offlineCenterTextLabel.textColor = .white
        offlineCenterTextLabel.textAlignment = .center
        offlineCenterTextLabel.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterSubLabel.font = .scaledSystemFont(ofSize: 8.5, weight: .bold)
        offlineCenterSubLabel.textColor = .white
        offlineCenterSubLabel.textAlignment = .center
        offlineCenterSubLabel.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterStack.axis = .vertical
        offlineCenterStack.alignment = .center
        offlineCenterStack.spacing = 1
        offlineCenterStack.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterStack.addArrangedSubview(offlineCenterIcon)
        offlineCenterStack.addArrangedSubview(offlineCenterTextLabel)
        offlineCenterStack.addArrangedSubview(offlineCenterSubLabel)
        offlineCenterView.addSubview(offlineCenterStack)
    }

    /// ダウンロードの印を設定する (行のセルと同じ出し分け)。
    func configureOfflineBadge(downloaded: Bool, phase: OfflineDownloadPhase?) {
        var showsBadge = false
        var showsCenter = false
        offlineCenterIcon.isHidden = true
        offlineCenterTextLabel.isHidden = true
        offlineCenterSubLabel.isHidden = true
        if downloaded {
            showsBadge = true
        } else if let phase {
            switch phase {
            case .downloading(let fraction):
                offlineCenterRing.fraction = fraction
                offlineCenterIcon.isHidden = false
                showsCenter = true
            case .converting(let progress):
                offlineCenterRing.fraction = (progress ?? 0) / 100
                if let progress {
                    offlineCenterTextLabel.font = .scaledSystemFont(ofSize: 13, weight: .bold)
                    offlineCenterTextLabel.text = "\(Int(progress))%"
                    offlineCenterSubLabel.text = "変換中"
                    offlineCenterSubLabel.isHidden = false
                } else {
                    offlineCenterTextLabel.font = .scaledSystemFont(ofSize: 10, weight: .bold)
                    offlineCenterTextLabel.text = "変換中"
                }
                offlineCenterTextLabel.isHidden = false
                showsCenter = true
            case .waitingConversion:
                offlineCenterRing.fraction = 0
                offlineCenterIcon.isHidden = false
                offlineCenterSubLabel.text = "変換待ち"
                offlineCenterSubLabel.isHidden = false
                showsCenter = true
            case .failed:
                break
            }
        }
        offlineBadgeView.isHidden = !showsBadge
        offlineCenterView.isHidden = !showsCenter
        durationBadgeTrailingConstraint?.constant = showsBadge ? -28 : -4
    }

    /// 複数選択の印を設定する (行のセルと同じ出し分け)。
    func configureSelection(active: Bool, selected: Bool) {
        selectionMarkView.isHidden = !active
        selectionCheckView.isHidden = !(active && selected)
        selectionMarkView.backgroundColor = selected
            ? AppPalette.accent : UIColor.black.withAlphaComponent(0.45)
        selectionMarkView.layer.borderColor = selected
            ? AppPalette.accent.cgColor : UIColor.white.cgColor
    }

    /// 「⋮」ボタンと、そのメニューの中身の作り手を設定する
    /// (行のセルと同じ)。
    func configureCardMenu(_ provider: (() -> UIMenu?)?) {
        cardMenuProvider = provider
        menuButton.isHidden = provider == nil
        textStackTrailingConstraint?.constant = provider == nil ? -10 : -36
    }

    /// ゴミ箱用の追加表示を設定する (行のセルと同じ)。
    func configureTrash(
        notice: String?,
        showsActions: Bool,
        onRestore: (() -> Void)?,
        onDelete: (() -> Void)?
    ) {
        noticeLabel.text = notice
        noticeLabel.isHidden = notice == nil
        actionRow.isHidden = !showsActions
        onTrashRestore = onRestore
        onTrashDelete = onDelete
    }

    @objc private func trashRestoreTapped() {
        onTrashRestore?()
    }

    @objc private func trashDeleteTapped() {
        onTrashDelete?()
    }

    /// セルに番組を出す。要点だけにするため、説明文と局ロゴは
    /// 出さず、日付は短い形にする。それ以外 (状態・長さ・保護中・
    /// 未視聴・見た割合) は行のセルと同じ。
    func configure(with program: RecordedProgram) {
        thumbnailProgramID = program.id
        titleLabel.attributedText = decoratedProgramTitle(
            program.title, font: titleLabel.font, textColor: AppPalette.text,
            lineHeightMultiple: 1.4)
        // 局名行は行のカードどおり「Ch: 番号 局名」。
        if let channel = program.channel {
            if let number = channel.channel_number, !number.isEmpty {
                channelLabel.text = "Ch: \(number) \(channel.name)"
            } else {
                channelLabel.text = channel.name
            }
        } else {
            channelLabel.text = "チャンネル情報なし"
        }
        // 日付の要点は短い形 (「11/25 (水) 22:00 (45分)」)。
        // 録画期間が取れていればそちら、無ければ放送時刻を使う。
        let start = program.recorded_video.recordingStartDate ?? program.startDate
        let dateText = TimeFormat.shortDateTime(start)
        dateLabel.text = dateText.isEmpty ? ""
            : "\(dateText) (\(TimeFormat.minutesText(durationSeconds: program.recorded_video.duration))分)"
        // 容量は局名の行の右端に出す (行のセルと同じ)。
        if let fileSizeText = program.recorded_video.fileSizeText {
            fileSizeLabel.text = fileSizeText
            fileSizeLabel.isHidden = false
        } else {
            fileSizeLabel.text = nil
            fileSizeLabel.isHidden = true
        }
        // 状態ピル (右上)。行のセルと同じ優先順。
        if program.isRecording {
            statusBadge.attributedText = VideoCell.recordingStatusText
            statusBadge.isHidden = false
        } else if program.recorded_video.status == "AnalysisFailed" {
            statusBadge.attributedText = nil
            statusBadge.text = "メタデータ解析失敗"
            statusBadge.isHidden = false
        } else if program.isPartiallyRecorded {
            statusBadge.attributedText = nil
            statusBadge.text = "⚠️ 一部のみ録画"
            statusBadge.isHidden = false
        } else {
            statusBadge.isHidden = true
        }
        durationBadge.text = TimeFormat.hms(program.recorded_video.duration)
        // 録画中と解析失敗のときは、サムネイルと本文を薄くする。
        let dimmed = program.isRecording || program.recorded_video.status == "AnalysisFailed"
        thumbnailView.alpha = dimmed ? 0.65 : 1
        titleLabel.alpha = dimmed ? 0.65 : 1
        // 保護中ピルは録画の保護のトグルがオンのときだけ出す。
        let showsProtected = AppEdition.protectionEnabled && program.isProtected
        protectBadge.isHidden = !showsProtected
        unwatchedBadge.isHidden = !program.isUnwatched
        unwatchedBottomConstraint?.constant = showsProtected ? -30 : -8
        progressDuration = program.recorded_video.duration
        progressFallbackRatio = program.watched_ratio
        updateProgressBar()
    }

    /// 進捗バーの割合を決めて出す (行のセルと同じ手順)。
    private func updateProgressBar() {
        let ratio: Double?
        if let id = thumbnailProgramID,
           let historyRatio = WatchedHistoryProgressStore.shared.ratio(
               videoID: id, duration: progressDuration) {
            ratio = historyRatio
        } else {
            ratio = progressFallbackRatio
        }
        if let ratio, ratio > 0 {
            progressView.ratio = ratio
            progressView.isHidden = false
        } else {
            progressView.isHidden = true
        }
    }

    func setThumbnail(_ image: UIImage) {
        thumbnailView.image = image
    }
}

// MARK: - グリッド表示 (コレクション)

extension VideoListViewController: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        // テーブルと同じ区切り (検索でシリーズが見つかったときだけ
        // 先頭にシリーズの区切りを足す)。
        showsSearchSeriesSection ? 2 : 1
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if showsSearchSeriesSection, section == 0 {
            // 先頭に「シリーズ」の見出しのセルを1つ置く。
            return searchSeriesResults.count + 1
        }
        return programs.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if showsSearchSeriesSection, indexPath.section == 0 {
            if indexPath.item == 0 {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: SectionLabelCell.reuseID,
                    for: indexPath) as! SectionLabelCell
                cell.configure(text: "シリーズ")
                return cell
            }
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SeriesGridCell.reuseID,
                for: indexPath) as! SeriesGridCell
            cell.configure(with: searchSeriesResults[indexPath.item - 1])
            return cell
        }
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: VideoGridCell.reuseID,
            for: indexPath) as! VideoGridCell
        let program = programs[indexPath.item]
        cell.configure(with: program)
        cell.configureOfflineBadge(
            downloaded: OfflineVideoLibrary.shared.contains(videoID: program.id),
            phase: OfflineDownloadManager.shared.phase(for: program.id))
        cell.configureSelection(
            active: isSelectionMode,
            selected: selectedProgramsByID[program.id] != nil)
        // 「⋮」ボタン。選択中は出さない (行のセルと同じ)。
        cell.configureCardMenu(isSelectionMode ? nil : { [weak self] in
            self?.cardMenu(for: program)
        })
        loadThumbnail(for: program, intoGridCell: cell)
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let wrapper = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind, withReuseIdentifier: CollectionHostView.reuseID,
            for: indexPath) as! CollectionHostView
        // 先頭まわり一式と末尾の読み足し表示は、テーブルと共用の部品が
        // 1つずつしかない。こちらへ載せるのは、グリッドが表示中の
        // ときだけにする。一覧表示中 (コレクションは隠れている) に
        // 載せ替えると、隠れている側の組み直しのたびに部品が
        // テーブル側から奪われてしまい、一覧の先頭が中身のない
        // 空きになる。表示中でないときは
        // 空の入れ物のままにして、部品には触らない。
        if kind == UICollectionView.elementKindSectionHeader {
            guard isGridMode else {
                wrapper.host([], width: collectionView.bounds.width)
                return wrapper
            }
            // 先頭まわり一式を載せる。幅はコレクションの幅で並び直す。
            layoutHeadContainer(width: collectionView.bounds.width)
            var parts: [(view: UIView, height: CGFloat)] = [
                (headContainerView, headContainerHeight),
            ]
            if isOfflineFallback {
                parts.append((offlineNoticeView, 34))
            }
            wrapper.host(parts, width: collectionView.bounds.width)
        } else if isGridMode {
            // 末尾の読み足し表示 (テーブルと共用の部品) を載せる。
            // 読み足していないときは高さが無いため、部品は載せない。
            if isLoadingMore {
                wrapper.host(
                    [(loadMoreFooterView, Self.loadMoreFooterHeight)],
                    width: collectionView.bounds.width)
            } else {
                wrapper.host([], width: collectionView.bounds.width)
            }
        } else {
            wrapper.host([], width: collectionView.bounds.width)
        }
        return wrapper
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if showsSearchSeriesSection, indexPath.section == 0 {
            // 先頭の見出しのセル (item 0) は選んでも何もしない。
            guard indexPath.item > 0 else { return }
            handleSeriesTap(row: indexPath.item - 1)
            return
        }
        handleProgramTap(row: indexPath.item)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        // 幅は、コレクションの実際の幅から、レイアウトの左右の
        // 余白と列の間隔を引いて決める。余白と間隔はレイアウト
        // 側の値をそのまま使う (数字を写し持つと、レイアウトを
        // 変えたときに計算だけ古くなって列が崩れるため)。
        let contentWidth = max(
            0,
            collectionView.bounds.width
                - gridLayout.sectionInset.left - gridLayout.sectionInset.right)
        if showsSearchSeriesSection, indexPath.section == 0 {
            if indexPath.item == 0 {
                return CGSize(width: contentWidth, height: SeriesSectionHeader.height)
            }
            return CGSize(width: contentWidth, height: SeriesGridCell.height)
        }
        let itemWidth = max(
            0, floor((contentWidth - gridLayout.minimumInteritemSpacing) / 2))
        return CGSize(
            width: itemWidth,
            height: VideoGridCell.height(
                forWidth: itemWidth, showsNotice: false, showsActions: false))
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        guard section == 0 else { return .zero }
        return CGSize(
            width: 0,
            height: headContainerHeight + (isOfflineFallback ? 34 : 0))
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForFooterInSection section: Int
    ) -> CGSize {
        // 末尾の読み足し表示は最後の区切りの末尾にだけ付け、
        // 読み足しているときだけ高さを持つ。
        let lastSection = (showsSearchSeriesSection ? 2 : 1) - 1
        guard section == lastSection else { return .zero }
        return CGSize(
            width: 0,
            height: isLoadingMore ? Self.loadMoreFooterHeight : 0)
    }
}

// MARK: - タブの再タップで一番上へ

extension VideoListViewController: TabRootScrollingToTop {
    func scrollTabContentToTop() {
        let scrollView: UIScrollView = isGridMode ? collectionView : tableView
        scrollView.scrollToTopForTabRetap()
    }
}

/// ライブラリ系の一覧 (マイリスト・視聴履歴・オフライン動画・
/// シリーズの話数) で使う細い行。YouTube の再生リストの行に
/// 寄せた形で、左に小さめのサムネイル (16:9)、右に題名 (2行
/// まで)・局名・日時を並べ、右端に「⋮」を置く。カードの箱には
/// 入れない。サムネイルには長さの表示と視聴の進み具合の帯、
/// 状態の印 (録画中など)、未視聴・保護中の印、ダウンロードの
/// 印を重ねる。録画一覧とゴミ箱の大きなカード (VideoCell) は
/// 対象外で、そちらには触らない。
final class CompactVideoCell: UITableViewCell {
    static let reuseID = "CompactVideoCell"

    /// いま表示している番組の ID。サムネイルの非同期読み込みが、
    /// 使い回された先の行へ出し間違えないための照合に使う
    /// (VideoCell と同じ仕組み)。
    private(set) var thumbnailProgramID: Int?

    private let thumbnailView = UIImageView()
    private let durationBadge = BadgeLabel()
    private let statusBadge = BadgeLabel()
    private let unwatchedBadge = BadgeLabel()
    private let protectBadge = BadgeLabel()
    private let progressView = WatchedProgressView()
    private let offlineBadgeView = UIView()
    private let offlineBadgeIcon = UIImageView()
    private let offlineCenterView = UIView()
    private let offlineCenterRing = CircularProgressView()
    private let offlineCenterIcon = UIImageView()
    private let offlineCenterTextLabel = UILabel()
    private let offlineCenterSubLabel = UILabel()
    private let logoView = UIImageView()
    private let titleLabel = UILabel()
    private let channelLabel = UILabel()
    private let sizeLabel = UILabel()
    private let metaLabel = UILabel()
    private let textStack = UIStackView()
    private let menuButton = UIButton(type: .system)
    private let mylistButton = UIButton(type: .system)
    private let ripple = RippleSurface()
    /// 行の中身を全部入れる板。横滑りではこの板ごとずらす。
    /// セルの contentView はセルのレイアウトが frame を管理する
    /// ため、ずらす対象にすると移動がレイアウトに吸収されて
    /// 中身が動かなくなる (実機で確認した崩れの原因)。
    private let bodyView = UIView()
    private var durationBadgeTrailingConstraint: NSLayoutConstraint?
    private var cardMenuProvider: (() -> UIMenu?)?
    private var onMylistButtonTap: (() -> Void)?
    /// 右端のボタンが「削除の絵 (ゴミ箱の印)」で出ているかどうか。
    /// 横滑りの帯が開くときに、帯の印と2つ並ばないよう消す対象を
    /// 決めるために覚える (プラスの絵などのときは消さない)。
    private var mylistButtonShowsDeleteIcon = false
    private var progressDuration: Double = 0
    private var progressFallbackRatio: Double?
    // ゴミ箱用の要素 (ゴミ箱の画面だけが出す。他の画面では
    // 常に隠れたまま)。文言・寸法は大きなカード (VideoCell) の
    // ゴミ箱の出し方とそろえる。
    private let trashNoticeLabel = UILabel()
    private let trashActionRow = UIStackView()
    private let trashRestoreButton = RippleButton()
    private let trashDeleteButton = RippleButton()
    private var onTrashRestore: (() -> Void)?
    private var onTrashDelete: (() -> Void)?
    // 選択の印 (大きなカードと同じ位置・寸法)。
    private let selectionMarkView = UIView()
    private let selectionCheckView = UIImageView()
    private var textStackTrailingConstraint: NSLayoutConstraint?
    private var historyProgressObserver: NSObjectProtocol?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none

        // 板は画面の地と同じ色で塗り、不透明にする (横滑りで
        // ずれたときに、後ろの帯が文字の隙間から透けないため)。
        bodyView.backgroundColor = AppPalette.background
        bodyView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bodyView)

        // サムネイル (左、小さめの 16:9)。
        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        thumbnailView.backgroundColor = AppPalette.placeholder
        thumbnailView.layer.cornerRadius = 8
        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        bodyView.addSubview(thumbnailView)

        // 長さの表示 (サムネイルの右下)。
        durationBadge.font = .scaledSystemFont(ofSize: 10, weight: .semibold)
        durationBadge.textColor = .white
        durationBadge.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        durationBadge.layer.cornerRadius = 4
        durationBadge.clipsToBounds = true
        durationBadge.textInsets = UIEdgeInsets(top: 2, left: 5, bottom: 2, right: 5)
        durationBadge.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.addSubview(durationBadge)

        // 状態の印 (サムネイルの右上)。
        statusBadge.font = .scaledSystemFont(ofSize: 10, weight: .semibold)
        statusBadge.textColor = .white
        statusBadge.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        statusBadge.layer.cornerRadius = 4
        statusBadge.clipsToBounds = true
        statusBadge.textInsets = UIEdgeInsets(top: 2, left: 5, bottom: 2, right: 5)
        statusBadge.isHidden = true
        statusBadge.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.addSubview(statusBadge)

        // 未視聴・保護中の印 (サムネイルの左下に積む)。色・寸法・
        // 文字の太さは、カード表示・グリッド表示の印とまったく
        // 同じにする (未視聴は差し色の地に白の太字、保護中は
        // 黒い地に warning 色の文字と鍵の印)。
        unwatchedBadge.text = "未視聴"
        unwatchedBadge.font = .scaledSystemFont(ofSize: 11, weight: .bold)
        unwatchedBadge.textColor = .white
        unwatchedBadge.backgroundColor = AppPalette.accent
        unwatchedBadge.layer.cornerRadius = 4
        unwatchedBadge.clipsToBounds = true
        unwatchedBadge.textInsets = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        unwatchedBadge.textAlignment = .center
        unwatchedBadge.isHidden = true
        unwatchedBadge.translatesAutoresizingMaskIntoConstraints = false

        protectBadge.backgroundColor = UIColor.black.withAlphaComponent(0.82)
        protectBadge.layer.cornerRadius = 4
        protectBadge.layer.borderWidth = 1
        protectBadge.layer.borderColor = AppPalette.warning.withAlphaComponent(0.45).cgColor
        protectBadge.clipsToBounds = true
        protectBadge.textInsets = UIEdgeInsets(top: 3, left: 5, bottom: 3, right: 5)
        protectBadge.textAlignment = .center
        protectBadge.isHidden = true
        protectBadge.translatesAutoresizingMaskIntoConstraints = false
        let protectFont = UIFont.scaledSystemFont(ofSize: 11, weight: .bold)
        let protectAttributed = NSMutableAttributedString()
        let lockConfig = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        if let lock = UIImage(systemName: "lock.fill", withConfiguration: lockConfig)?
            .withTintColor(AppPalette.warning, renderingMode: .alwaysOriginal) {
            let attachment = NSTextAttachment()
            attachment.image = lock
            attachment.bounds = CGRect(x: 0, y: -1.5, width: 11, height: 13)
            protectAttributed.append(NSAttributedString(attachment: attachment))
            protectAttributed.append(NSAttributedString(string: " "))
        }
        protectAttributed.append(NSAttributedString(string: "保護中", attributes: [
            .font: protectFont,
            .foregroundColor: AppPalette.warning,
        ]))
        protectBadge.attributedText = protectAttributed
        let cornerBadges = UIStackView(arrangedSubviews: [protectBadge, unwatchedBadge])
        cornerBadges.axis = .vertical
        cornerBadges.alignment = .leading
        cornerBadges.spacing = 3
        cornerBadges.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.addSubview(cornerBadges)

        // 視聴の進み具合の帯 (サムネイルの下端)。
        progressView.isHidden = true
        progressView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.addSubview(progressView)
        // 視聴履歴の控えが更新されたら、表示中の帯を出し直す
        // (VideoCell と同じ仕組み)。
        historyProgressObserver = NotificationCenter.default.addObserver(
            forName: .watchedHistoryProgressDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateProgressBar()
        }

        // ダウンロード済みの印 (サムネイルの右下の丸)。
        offlineBadgeView.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        offlineBadgeView.layer.cornerRadius = 10
        offlineBadgeView.clipsToBounds = true
        offlineBadgeView.isHidden = true
        offlineBadgeView.translatesAutoresizingMaskIntoConstraints = false
        offlineBadgeIcon.image = UIImage(
            systemName: "arrow.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        offlineBadgeIcon.contentMode = .center
        offlineBadgeIcon.translatesAutoresizingMaskIntoConstraints = false
        offlineBadgeView.addSubview(offlineBadgeIcon)
        thumbnailView.addSubview(offlineBadgeView)

        // ダウンロード中・変換中の印 (サムネイル中央の輪)。
        offlineCenterView.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        offlineCenterView.layer.cornerRadius = 22
        offlineCenterView.clipsToBounds = true
        offlineCenterView.isHidden = true
        offlineCenterView.isUserInteractionEnabled = false
        offlineCenterView.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterRing.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterView.addSubview(offlineCenterRing)
        offlineCenterIcon.image = UIImage(
            systemName: "arrow.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        offlineCenterIcon.contentMode = .center
        offlineCenterIcon.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterTextLabel.font = .scaledSystemFont(ofSize: 11, weight: .bold)
        offlineCenterTextLabel.textColor = .white
        offlineCenterTextLabel.textAlignment = .center
        offlineCenterTextLabel.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterSubLabel.font = .scaledSystemFont(ofSize: 7.5, weight: .bold)
        offlineCenterSubLabel.textColor = .white
        offlineCenterSubLabel.textAlignment = .center
        offlineCenterSubLabel.translatesAutoresizingMaskIntoConstraints = false
        let centerStack = UIStackView(arrangedSubviews: [
            offlineCenterIcon, offlineCenterTextLabel, offlineCenterSubLabel])
        centerStack.axis = .vertical
        centerStack.alignment = .center
        centerStack.spacing = 1
        centerStack.translatesAutoresizingMaskIntoConstraints = false
        offlineCenterView.addSubview(centerStack)
        thumbnailView.addSubview(offlineCenterView)

        // 題名 (2行まで)。
        titleLabel.font = .scaledSystemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        // 局の行 (ロゴ + 局名、右端に容量)。
        logoView.contentMode = .scaleAspectFill
        logoView.clipsToBounds = true
        logoView.backgroundColor = AppPalette.placeholder
        logoView.layer.cornerRadius = 4
        logoView.isHidden = true
        logoView.translatesAutoresizingMaskIntoConstraints = false
        channelLabel.font = .scaledSystemFont(ofSize: 12)
        channelLabel.textColor = AppPalette.metaText
        channelLabel.numberOfLines = 1
        channelLabel.lineBreakMode = .byTruncatingTail
        sizeLabel.font = .scaledSystemFont(ofSize: 11)
        sizeLabel.textColor = AppPalette.metaText
        sizeLabel.textAlignment = .right
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        channelLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let channelRow = UIStackView(arrangedSubviews: [logoView, channelLabel, sizeLabel])
        channelRow.axis = .horizontal
        channelRow.alignment = .center
        channelRow.spacing = 6
        channelRow.translatesAutoresizingMaskIntoConstraints = false

        // 日時の行。
        metaLabel.font = .scaledSystemFont(ofSize: 11.5)
        metaLabel.textColor = AppPalette.metaText
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(channelRow)
        textStack.addArrangedSubview(metaLabel)

        // ゴミ箱用の案内行と操作の行 (大きなカードと同じ作り)。
        trashNoticeLabel.font = .scaledSystemFont(ofSize: 11.5)
        trashNoticeLabel.textColor = AppPalette.error
        trashNoticeLabel.numberOfLines = 1
        trashNoticeLabel.lineBreakMode = .byTruncatingTail
        trashNoticeLabel.isHidden = true
        trashRestoreButton.setTitle("復元する", for: .normal)
        trashRestoreButton.setTitleColor(AppPalette.text, for: .normal)
        trashRestoreButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        trashRestoreButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        trashRestoreButton.layer.cornerRadius = 4
        trashRestoreButton.layer.borderWidth = 1
        trashRestoreButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        trashRestoreButton.addTarget(self, action: #selector(trashRestoreTapped), for: .touchUpInside)
        trashDeleteButton.setTitle("完全に削除", for: .normal)
        trashDeleteButton.setTitleColor(.white, for: .normal)
        trashDeleteButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        trashDeleteButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        trashDeleteButton.layer.cornerRadius = 4
        trashDeleteButton.backgroundColor = AppPalette.error
        trashDeleteButton.addTarget(self, action: #selector(trashDeleteTapped), for: .touchUpInside)
        let trashActionSpacer = UIView()
        trashActionRow.addArrangedSubview(trashActionSpacer)
        trashActionRow.addArrangedSubview(trashRestoreButton)
        trashActionRow.addArrangedSubview(trashDeleteButton)
        trashActionRow.axis = .horizontal
        trashActionRow.alignment = .center
        trashActionRow.spacing = 8
        trashActionRow.isHidden = true
        textStack.addArrangedSubview(trashNoticeLabel)
        textStack.addArrangedSubview(trashActionRow)
        textStack.setCustomSpacing(8, after: trashNoticeLabel)

        textStack.axis = .vertical
        textStack.spacing = 3
        textStack.translatesAutoresizingMaskIntoConstraints = false
        bodyView.addSubview(textStack)

        // 選択の印は丸 (26px)。サムネイルの左上に、角から 8px
        // 内側へ置く (大きなカード・グリッドと同じ位置)。
        selectionMarkView.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        selectionMarkView.layer.cornerRadius = 13
        selectionMarkView.layer.borderWidth = 1.5
        selectionMarkView.layer.borderColor = UIColor.white.cgColor
        selectionMarkView.isHidden = true
        selectionMarkView.isUserInteractionEnabled = false
        selectionMarkView.translatesAutoresizingMaskIntoConstraints = false
        selectionCheckView.image = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        selectionCheckView.contentMode = .center
        selectionCheckView.isHidden = true
        selectionCheckView.translatesAutoresizingMaskIntoConstraints = false
        selectionMarkView.addSubview(selectionCheckView)
        bodyView.addSubview(selectionMarkView)

        // 「⋮」ボタン (右端の上の方)。
        menuButton.setImage(VideoCell.verticalEllipsisImage, for: .normal)
        menuButton.tintColor = AppPalette.metaText
        menuButton.accessibilityLabel = "番組の操作"
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.isHidden = true
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        // 中身は押されるたびに作り手から取り直す (大きなカードと同じ)。
        menuButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.cardMenuProvider?()?.children ?? [])
            },
        ])
        bodyView.addSubview(menuButton)

        // マイリストのボタン (右端の下の方)。
        mylistButton.isHidden = true
        mylistButton.translatesAutoresizingMaskIntoConstraints = false
        mylistButton.addTarget(self, action: #selector(mylistButtonTapped), for: .touchUpInside)
        bodyView.addSubview(mylistButton)

        // 波紋の入れ物は行の一番上に重ねる (操作は受けない)。
        bodyView.addSubview(ripple.container)

        let durationTrailing = durationBadge.trailingAnchor.constraint(
            equalTo: thumbnailView.trailingAnchor, constant: -4)
        durationBadgeTrailingConstraint = durationTrailing
        let textTrailing = textStack.trailingAnchor.constraint(
            equalTo: bodyView.trailingAnchor, constant: -40)
        textStackTrailingConstraint = textTrailing
        NSLayoutConstraint.activate([
            bodyView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bodyView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            bodyView.topAnchor.constraint(equalTo: contentView.topAnchor),
            bodyView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            thumbnailView.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor, constant: 16),
            thumbnailView.topAnchor.constraint(equalTo: bodyView.topAnchor, constant: 12),
            thumbnailView.bottomAnchor.constraint(
                lessThanOrEqualTo: bodyView.bottomAnchor, constant: -12),
            thumbnailView.widthAnchor.constraint(equalToConstant: 136),
            thumbnailView.heightAnchor.constraint(equalToConstant: 76.5),

            durationBadge.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -4),
            durationTrailing,
            statusBadge.topAnchor.constraint(equalTo: thumbnailView.topAnchor, constant: 4),
            statusBadge.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: -4),
            cornerBadges.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 4),
            cornerBadges.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -6),

            progressView.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 3),

            offlineBadgeView.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: -4),
            offlineBadgeView.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -4),
            offlineBadgeView.widthAnchor.constraint(equalToConstant: 20),
            offlineBadgeView.heightAnchor.constraint(equalToConstant: 20),
            offlineBadgeIcon.centerXAnchor.constraint(equalTo: offlineBadgeView.centerXAnchor),
            offlineBadgeIcon.centerYAnchor.constraint(equalTo: offlineBadgeView.centerYAnchor),

            offlineCenterView.centerXAnchor.constraint(equalTo: thumbnailView.centerXAnchor),
            offlineCenterView.centerYAnchor.constraint(equalTo: thumbnailView.centerYAnchor),
            offlineCenterView.widthAnchor.constraint(equalToConstant: 44),
            offlineCenterView.heightAnchor.constraint(equalToConstant: 44),
            offlineCenterRing.centerXAnchor.constraint(equalTo: offlineCenterView.centerXAnchor),
            offlineCenterRing.centerYAnchor.constraint(equalTo: offlineCenterView.centerYAnchor),
            offlineCenterRing.widthAnchor.constraint(equalToConstant: 40),
            offlineCenterRing.heightAnchor.constraint(equalToConstant: 40),
            centerStack.centerXAnchor.constraint(equalTo: offlineCenterView.centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: offlineCenterView.centerYAnchor),

            logoView.widthAnchor.constraint(equalToConstant: 24),
            logoView.heightAnchor.constraint(equalToConstant: 14),

            textStack.leadingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: 12),
            textTrailing,
            textStack.topAnchor.constraint(equalTo: bodyView.topAnchor, constant: 12),
            textStack.bottomAnchor.constraint(
                lessThanOrEqualTo: bodyView.bottomAnchor, constant: -12),

            menuButton.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor, constant: -4),
            menuButton.topAnchor.constraint(equalTo: bodyView.topAnchor, constant: 2),
            menuButton.widthAnchor.constraint(equalToConstant: 36),
            menuButton.heightAnchor.constraint(equalToConstant: 36),

            mylistButton.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor, constant: -4),
            mylistButton.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor, constant: -2),
            mylistButton.widthAnchor.constraint(equalToConstant: 36),
            mylistButton.heightAnchor.constraint(equalToConstant: 36),

            selectionMarkView.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor, constant: 8),
            selectionMarkView.topAnchor.constraint(equalTo: thumbnailView.topAnchor, constant: 8),
            selectionMarkView.widthAnchor.constraint(equalToConstant: 26),
            selectionMarkView.heightAnchor.constraint(equalToConstant: 26),
            selectionCheckView.centerXAnchor.constraint(equalTo: selectionMarkView.centerXAnchor),
            selectionCheckView.centerYAnchor.constraint(equalTo: selectionMarkView.centerYAnchor),
            selectionCheckView.widthAnchor.constraint(equalToConstant: 16),
            selectionCheckView.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let historyProgressObserver {
            NotificationCenter.default.removeObserver(historyProgressObserver)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        ripple.update(bounds: bodyView.bounds, cornerRadius: 0)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first else { return }
        ripple.startRipple(at: touch.location(in: bodyView))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        ripple.endRipple()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        ripple.cancelRipple()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cleanupSwipeDeleteBand()
        // 印の種類の控えは、片付け (透明度の復帰) が前の設定で
        // 決まるよう、cleanupSwipeDeleteBand の後に戻す。
        mylistButtonShowsDeleteIcon = false
        thumbnailProgramID = nil
        thumbnailView.image = nil
        logoView.image = nil
        logoView.isHidden = true
        cardMenuProvider = nil
        onMylistButtonTap = nil
        trashNoticeLabel.text = nil
        trashNoticeLabel.isHidden = true
        trashActionRow.isHidden = true
        onTrashRestore = nil
        onTrashDelete = nil
        selectionMarkView.isHidden = true
        selectionCheckView.isHidden = true
        textStackTrailingConstraint?.constant = -40
    }

    /// 複数選択の印を設定する (大きなカードと同じ位置・寸法)。
    /// active が false のときは印自体を出さない。
    func configureSelection(active: Bool, selected: Bool) {
        selectionMarkView.isHidden = !active
        selectionCheckView.isHidden = !(active && selected)
        selectionMarkView.backgroundColor = selected
            ? AppPalette.accent : UIColor.black.withAlphaComponent(0.45)
        selectionMarkView.layer.borderColor = selected
            ? AppPalette.accent.cgColor : UIColor.white.cgColor
    }

    /// ゴミ箱の案内 (あと何日で消えるか) と、復元・完全削除の
    /// 操作の行を設定する (ゴミ箱の画面だけが呼ぶ)。
    /// ゴミ箱では右端のボタン列 (「⋮」とマイリスト) を使わない
    /// ため、本文の右端を画面の端まで広げる。
    func configureTrash(
        notice: String?,
        showsActions: Bool,
        onRestore: (() -> Void)?,
        onDelete: (() -> Void)?
    ) {
        trashNoticeLabel.text = notice
        trashNoticeLabel.isHidden = notice == nil
        trashActionRow.isHidden = !showsActions
        onTrashRestore = onRestore
        onTrashDelete = onDelete
        textStackTrailingConstraint?.constant = -16
    }

    @objc private func trashRestoreTapped() { onTrashRestore?() }
    @objc private func trashDeleteTapped() { onTrashDelete?() }

    /// 番組の内容を行へ出す。文言と印の出し方は大きなカード
    /// (VideoCell) と同じにする。
    func configure(with program: RecordedProgram) {
        thumbnailProgramID = program.id
        titleLabel.attributedText = decoratedProgramTitle(
            program.title, font: titleLabel.font, textColor: AppPalette.text,
            lineHeightMultiple: 1.3)
        if let channel = program.channel {
            if let number = channel.channel_number, !number.isEmpty {
                channelLabel.text = "Ch: \(number) \(channel.name)"
            } else {
                channelLabel.text = channel.name
            }
        } else {
            channelLabel.text = "チャンネル情報なし"
        }
        metaLabel.text = TimeFormat.recordingTimeText(
            start: program.recorded_video.recordingStartDate ?? program.startDate,
            end: program.recorded_video.recordingEndDate ?? program.endDate,
            durationSeconds: program.recorded_video.duration
        )
        if let fileSizeText = program.recorded_video.fileSizeText {
            sizeLabel.text = fileSizeText
            sizeLabel.isHidden = false
        } else {
            sizeLabel.text = nil
            sizeLabel.isHidden = true
        }
        if program.isRecording {
            statusBadge.attributedText = VideoCell.recordingStatusText
            statusBadge.isHidden = false
        } else if program.recorded_video.status == "AnalysisFailed" {
            statusBadge.attributedText = nil
            statusBadge.text = "メタデータ解析失敗"
            statusBadge.isHidden = false
        } else if program.isPartiallyRecorded {
            statusBadge.attributedText = nil
            statusBadge.text = "⚠️ 一部のみ録画"
            statusBadge.isHidden = false
        } else {
            statusBadge.isHidden = true
        }
        let dimmed = program.isRecording || program.recorded_video.status == "AnalysisFailed"
        thumbnailView.alpha = dimmed ? 0.65 : 1
        textStack.alpha = dimmed ? 0.65 : 1
        durationBadge.text = TimeFormat.hms(program.recorded_video.duration)
        protectBadge.isHidden = !(AppEdition.protectionEnabled && program.isProtected)
        unwatchedBadge.isHidden = !program.isUnwatched
        progressDuration = program.recorded_video.duration
        progressFallbackRatio = program.watched_ratio
        updateProgressBar()
    }

    private func updateProgressBar() {
        let ratio: Double?
        if let id = thumbnailProgramID,
           let historyRatio = WatchedHistoryProgressStore.shared.ratio(
               videoID: id, duration: progressDuration) {
            ratio = historyRatio
        } else {
            ratio = progressFallbackRatio
        }
        if let ratio, ratio > 0 {
            progressView.ratio = ratio
            progressView.isHidden = false
        } else {
            progressView.isHidden = true
        }
    }

    /// ダウンロードの印を設定する (大きなカードと同じ出し方)。
    /// 済みなら右下に丸い印、途中なら中央に進み具合の輪を出す。
    /// 済みの印が出るときは、長さの表示を左へ寄せて重なりを避ける。
    func configureOfflineBadge(downloaded: Bool, phase: OfflineDownloadPhase?) {
        var showsBadge = false
        var showsCenter = false
        offlineCenterIcon.isHidden = true
        offlineCenterTextLabel.isHidden = true
        offlineCenterSubLabel.isHidden = true
        if downloaded {
            showsBadge = true
        } else if let phase {
            switch phase {
            case .downloading(let fraction):
                offlineCenterRing.fraction = fraction
                offlineCenterIcon.isHidden = false
                showsCenter = true
            case .converting(let progress):
                offlineCenterRing.fraction = (progress ?? 0) / 100
                if let progress {
                    offlineCenterTextLabel.font = .scaledSystemFont(ofSize: 11, weight: .bold)
                    offlineCenterTextLabel.text = "\(Int(progress))%"
                    offlineCenterSubLabel.text = "変換中"
                    offlineCenterSubLabel.isHidden = false
                } else {
                    offlineCenterTextLabel.font = .scaledSystemFont(ofSize: 9, weight: .bold)
                    offlineCenterTextLabel.text = "変換中"
                }
                offlineCenterTextLabel.isHidden = false
                showsCenter = true
            case .waitingConversion:
                offlineCenterRing.fraction = 0
                offlineCenterIcon.isHidden = false
                offlineCenterSubLabel.text = "変換待ち"
                offlineCenterSubLabel.isHidden = false
                showsCenter = true
            case .failed:
                break
            }
        }
        offlineBadgeView.isHidden = !showsBadge
        offlineCenterView.isHidden = !showsCenter
        durationBadgeTrailingConstraint?.constant = showsBadge ? -28 : -4
    }

    /// 「⋮」ボタンと、そのメニューの中身の作り手を設定する。
    /// 作り手が nil のときはボタンを出さない。
    func configureCardMenu(_ provider: (() -> UIMenu?)?) {
        cardMenuProvider = provider
        menuButton.isHidden = provider == nil
    }

    /// マイリストのボタンを設定する (大きなカードと同じ出方)。
    func configureMylistButton(
        style: VideoCell.MylistButtonStyle?,
        inMylist: Bool = false,
        onTap: (() -> Void)? = nil
    ) {
        onMylistButtonTap = onTap
        guard let style else {
            mylistButtonShowsDeleteIcon = false
            mylistButton.isHidden = true
            return
        }
        mylistButton.isHidden = false
        switch style {
        case .toggle:
            mylistButtonShowsDeleteIcon = false
            mylistButton.setImage(
                inMylist ? Self.mylistCheckImage : Self.mylistPlusImage, for: .normal)
            mylistButton.tintColor = inMylist ? AppPalette.accent : AppPalette.metaText
            mylistButton.accessibilityLabel = inMylist
                ? "マイリストから削除する" : "マイリストに追加する"
        case .remove(let label):
            mylistButtonShowsDeleteIcon = true
            mylistButton.setImage(Self.mylistTrashImage, for: .normal)
            mylistButton.tintColor = AppPalette.metaText
            mylistButton.accessibilityLabel = label
        }
    }

    @objc private func mylistButtonTapped() {
        onMylistButtonTap?()
    }

    func setThumbnail(_ image: UIImage) {
        thumbnailView.image = image
    }

    /// 局ロゴを出す。取れなかった局では呼ばれず、文字だけのままになる。
    func setLogo(_ image: UIImage) {
        logoView.image = image
        logoView.isHidden = false
    }

    /// マイリストのボタンの絵 (大きなカードと同じ絵を 18px に
    /// そろえて型で出す)。
    private static func mylistIcon(named name: String) -> UIImage? {
        guard let base = UIImage(named: name) else { return nil }
        let target = CGSize(width: 18, height: 18)
        let scaled = UIGraphicsImageRenderer(size: target).image { _ in
            let scale = min(target.width / base.size.width, target.height / base.size.height)
            let size = CGSize(width: base.size.width * scale, height: base.size.height * scale)
            let origin = CGPoint(
                x: (target.width - size.width) / 2, y: (target.height - size.height) / 2)
            base.draw(in: CGRect(origin: origin, size: size))
        }
        return scaled.withRenderingMode(.alwaysTemplate)
    }

    private static let mylistPlusImage = CompactVideoCell.mylistIcon(named: "ic_mylist_plus")
    private static let mylistCheckImage = CompactVideoCell.mylistIcon(named: "ic_mylist_check")
    private static let mylistTrashImage = CompactVideoCell.mylistIcon(named: "ic_mylist_trash")
}

// MARK: - 横滑り削除の帯の形 (SwipeDeleteBandCell)

extension VideoCell: SwipeDeleteBandCell {
    var swipeMovingView: UIView { cardView }
    var swipeBandSuperview: UIView { contentView }
    var swipeBandFrame: CGRect { cardView.frame }
    var swipeBandCornerRadius: CGFloat { 12 }
}

extension VideoGridCell: SwipeDeleteBandCell {
    var swipeMovingView: UIView { cardView }
    var swipeBandSuperview: UIView { contentView }
    var swipeBandFrame: CGRect { cardView.frame }
    var swipeBandCornerRadius: CGFloat { 12 }
}

extension CompactVideoCell: SwipeDeleteBandCell {
    // ずらすのは contentView ではなく、中身を入れた板 (bodyView)。
    // 帯は contentView の中で板の後ろに差し込む。
    var swipeMovingView: UIView { bodyView }
    var swipeBandSuperview: UIView { contentView }
    var swipeBandFrame: CGRect { contentView.bounds }
    var swipeBandCornerRadius: CGFloat { 0 }
    // 右端のボタンが削除の絵 (ゴミ箱の印) のときだけ、帯が開く
    // につれて消す (帯の印と2つ並ばないように)。ボタンの無い
    // 画面 (オフライン動画・録画一覧の細い行) と、プラスの絵
    // などのときは対象にしない。
    var swipeBandFadeOutViews: [UIView] {
        mylistButtonShowsDeleteIcon ? [mylistButton] : []
    }
}
