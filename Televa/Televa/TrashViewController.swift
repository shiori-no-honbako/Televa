import UIKit

/// なぞり選択専用の指の動きの受け口 (ゴミ箱・録画一覧で共用)。
///
/// なぞり選択の始め方の判定を、受け口が始まる前に済ませるための
/// もの。この受け口は選択中だけ有効になる (有効化は画面側)。
/// 選択中は、項目の上から始めたドラッグをなぞり選択として優先
/// して取り込む: 指の動きを親に渡さず手元に留め、縦の動きが
/// はっきりした時点で取り込む。一覧のスクロールはこの受け口が
/// 失敗するまで始めないよう頼んである (require(toFail:)) ため、
/// 取り込みが決まるまでの間は一覧が動かず、決まった瞬間に位置が
/// 跳ぶこともない。判定前に指が離れればタップとしてそのまま
/// 処理される。
/// 向きの判定は、指が動くたびに繰り返し行う。実物の指は、触れた
/// 直後に接地面が落ち着くまでの横揺れや、滑らせ始めの斜めの
/// 動きを含み、最初の少しの移動だけで向きを決めると、その
/// 一瞬の傾きで判定がスクロール側へ倒れて、もう取り戻せない。
/// 取り込む条件は「縦の動きが 10pt 以上で、横の動きの 0.6 倍
/// 以上」。縦と横がほぼ同じ 45 度のドラッグでも取り込む
/// (自動テストで、45 度のドラッグが「縦が横以上」の条件では
/// 最後まで取り込まれないことを確認した)。取り込まないのは、
/// 横の動きが縦の1.5倍以上で、移動量も 28pt 以上あるとき
/// (はっきり横へのドラッグ) だけ。それ以外の斜めのドラッグは、
/// 向きがはっきりするまで判定を持ち越す。決まらないまま
/// スクロールへ渡すことはしない: 先頭で下へ引く動きを渡すと
/// 引っ張って更新が走り、読み直しで選択中が終わってしまう
/// (自動テストで確認した実害)。
/// 項目の上でない場所 (見出しなど) から始めたタッチは、画面側の
/// shouldReceive でこの受け口に渡さないため、選択中でもそちらは
/// そのままスクロールになる。選択中の眺めるためのスクロールは、
/// その場所からのドラッグと、なぞり選択中の端での自動スクロール
/// で行う。
///
/// グリッド表示では、もう1つの判定の形も使う
/// (commitsRegardlessOfDirection)。グリッドは2列で、隣の列へ
/// 移る動きは横が主体になるため、縦の動きで判定すると列を
/// またいだなぞりが始まらない。グリッドは縦スクロールしか
/// ないので、横の動きをスクロールへ渡す必要もない。そちらでは
/// 向きを問わず、指が一定量 (12pt) 動いた時点で取り込む。
/// 変遷: 当初は「指を少し止めてから動かしたときだけ取り込む」
/// 形で、普通に押して滑らせる動きでは始まらなかった。次に
/// 「12pt 動いた時点で一度だけ向きを判定する」形に変えたが、
/// 実機ではまだ始まらなかった (自動テストのまっすぐな指の
/// 動きでは通ることを確認済み)。実物の指の始まりの傾きで
/// 一度だけの判定が倒れるのを避けるため、判定を繰り返す形に
/// 変えた。
final class DragSelectionPanGestureRecognizer: UIPanGestureRecognizer {
    /// なぞり選択として取り込むまでに要る、縦の動きの量。
    /// タップと区別するための最小の動きで、これ未満で指が
    /// 離れたらタップとして扱う。
    private static let commitVerticalDistance: CGFloat = 10
    /// 取り込むときに要る、横の動きに対する縦の動きの割合。
    /// 45 度 (縦と横が同じ) でも取り込むための値。
    private static let commitRatio: CGFloat = 0.6
    /// 横の動きがはっきりしたと言える移動量。この量まで動いて、
    /// なお横の動きが縦の1.5倍以上なら、取り込まずに失敗させる。
    private static let failDistance: CGFloat = 28
    /// 横と見なす、縦の動きに対する横の動きの割合。
    private static let failRatio: CGFloat = 1.5
    /// 向きを問わず取り込む形 (グリッド用) で、取り込むまでに
    /// 要る移動量。タップと区別するための最小の動き。
    private static let commitAnyDirectionDistance: CGFloat = 12

    /// 向きを問わず取り込むかどうか (グリッド表示の受け口だけ
    /// オンにする)。オンのときは、指が commitAnyDirectionDistance
    /// 以上動いた時点でなぞり選択として取り込み、向きによる
    /// 失敗はしない。既定はオフ (一覧表示の判定)。
    var commitsRegardlessOfDirection = false

    /// 指が触れた位置 (受け口の付いている画面での座標)。
    /// 判定で受け口が始まる頃には指が少し動いているため、なぞり
    /// 選択の起点には、現在の位置ではなく この位置を使う。
    private(set) var startLocation: CGPoint = .zero
    /// 判定が出たかどうか。
    private var decided = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        decided = false
        if let touch = touches.first, let view {
            startLocation = touch.location(in: view)
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if decided {
            super.touchesMoved(touches, with: event)
            return
        }
        guard let touch = touches.first, let view else {
            super.touchesMoved(touches, with: event)
            return
        }
        let point = touch.location(in: view)
        let dx = point.x - startLocation.x
        let dy = point.y - startLocation.y
        if commitsRegardlessOfDirection {
            // グリッド用: 向きを問わず、一定量動いたら取り込む。
            // 決まらない間は親に渡さず、判定を持ち越す (一覧側と
            // 同じく、決まらないドラッグをスクロールへ渡さない)。
            if hypot(dx, dy) >= Self.commitAnyDirectionDistance {
                decided = true
                super.touchesMoved(touches, with: event)
            }
            return
        }
        if abs(dy) >= Self.commitVerticalDistance,
           abs(dy) >= abs(dx) * Self.commitRatio {
            // 縦の動きがはっきりした。なぞり選択として取り込む。
            decided = true
            super.touchesMoved(touches, with: event)
        } else if hypot(dx, dy) >= Self.failDistance,
                  abs(dx) >= abs(dy) * Self.failRatio {
            // 横の動きがはっきりした。取り込まず、スクロールへ渡す。
            decided = true
            state = .failed
        }
        // それ以外はまだ判定の途中。親に渡さないので、受け口は
        // 始まらない。次の動きで判定し直す。
    }

    override func reset() {
        super.reset()
        decided = false
    }
}

/// ゴミ箱の画面。録画一覧の「ゴミ箱を開く」から開く (拡張版だけ)。
///
/// 本家 Web 版のゴミ箱 (views/Videos/Trash.vue) と同じ作り:
/// - 中身は GET /recorder/trash で取る。並びは見出し右のボタンで
///   切り替えられ (録画が新しい順・古い順・削除が近い順・遠い順・
///   容量が大きい順・小さい順)、
///   既定は録画が新しい順。並び替えは表示の写しにだけ効かせ、
///   取得した元の並びは変えない。並び順は開くたびに既定に戻る。
/// - 管理者は「選択する」から複数選択に入れ、選んだ分をまとめて
///   復元・完全削除できる。まとめて削除も1件のときと同じ流儀で、
///   確認を挟み、項目ごとに事前確認を取ってから削除する。
///   選択中は、カードの上から指を滑らせると、通ったカードを
///   連続で選べる (なぞって選択)。選択中はカードの上からの
///   ドラッグが なぞり選択優先になり、眺めるためのスクロールは
///   行でない場所からのドラッグで行う。
/// - 一覧の先頭に保持期間の説明を出し (一覧と一緒にスクロール
///   する)、各カードには録画一覧と同じカード部品 (VideoCell) に
///   「あと○日で完全に削除されます」の行と、「復元する」
///   「完全に削除」のボタンの行を足して出す。
/// - 操作ボタンは Web 版と同じく管理者だけに出す (一覧自体は
///   ログインしていれば見られる)。
/// - 完全削除は取り返しがつかないため、Web 版と同じ手順で
///   事前確認 (delete-preview) を取ってから確認を出し、確認用の
///   合言葉を付けて削除する。
/// - カードを押しても再生画面へは移らない (Web 版のゴミ箱の行にも
///   再生へのリンクは無い)。
///
/// 見出し帯は設定まわりの画面・視聴履歴と同じ形: 高さ 60px・地は
/// background-lighten-1、左端は矢印だけの戻るボタン、ページ名 22px。
/// 端からの横スワイプでも戻れる。
final class TrashViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate {
    /// 並び順 (Web 版のゴミ箱の並び替え4通りに、容量の2通りを
    /// 足した6通り)。
    /// 既定は「録画が新しい順」で、画面を開くたびに既定に戻る
    /// (端末への保存はしない。容量の2通りも同じ扱い)。
    private enum SortKind: CaseIterable {
        case newest
        case oldest
        case purgeNear
        case purgeFar
        case sizeDescending
        case sizeAscending

        var title: String {
            switch self {
            case .newest: return "録画が新しい順"
            case .oldest: return "録画が古い順"
            case .purgeNear: return "削除が近い順"
            case .purgeFar: return "削除が遠い順"
            case .sizeDescending: return "容量が大きい順"
            case .sizeAscending: return "容量が小さい順"
            }
        }
    }

    private let backButton = RippleButton()
    /// 見出し帯。一覧まわりはこの帯の下端に留めて組むため保持する。
    private let headingBar = UIView()
    /// 並び替えのボタン (見出しの右。Web 版のプルダウンに相当)。
    private let sortButton = RippleButton()
    /// ボタンの行 (見出し帯の下)。左に「選択する」のピル、右端に
    /// 一覧／グリッドの切り替えを置く (録画一覧のボタンの行と同じ並び)。
    private let selectRowView = UIView()
    private let selectButton = RippleButton()
    private var selectRowHeightConstraint: NSLayoutConstraint?
    /// 保持期間の説明 (Web 版の見出し下の説明と同じ文面)。
    /// 一覧の先頭に置いて、一覧と一緒にスクロールさせる
    /// (以前は一覧の上に固定していたため、スクロールすると
    /// カードが説明文の下に滑り込んで、文字と重なって見えた)。
    private let noteLabel = UILabel()
    /// 説明文を一覧の先頭に載せるための入れ物。
    private let noteContainerView = UIView()
    /// 説明文の入れ物の高さを合わせたときの一覧の幅。
    /// 幅が変わったら合わせ直すために持つ。
    private var noteHeaderWidth: CGFloat = 0
    private let tableView = UITableView(frame: .zero, style: .plain)
    /// グリッド表示 (2列) のコレクション。一覧と中身・並び・選択を
    /// 共用し、表示だけを切り替える。
    private let gridLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(
        frame: .zero, collectionViewLayout: gridLayout)
    /// グリッド表示かどうか。画面ごとに端末へ覚える
    /// (録画一覧のフィルタと同じ流儀)。
    private var isGridMode = UserDefaults.standard.bool(
        forKey: "Televa.Trash.DisplayGrid")
    /// グリッドの組み直しに使ったコレクションの幅。幅が変わったら
    /// (回転など) 列幅を決め直すために持つ。
    private var lastGridLayoutWidth: CGFloat = 0
    /// 一覧／グリッドの切り替えボタン (ボタンの行の右端)。
    private let displayToggleButton = RippleButton()
    /// 説明文の入れ物の高さ (一覧の幅に合わせた値)。グリッドでは
    /// コレクションの先頭の高さとして使う。
    private var noteHeaderHeight: CGFloat = 0
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()
    /// 選択中の下部に固定で出す操作帯とその中身。
    private let bulkBar = UIView()
    private let bulkCountLabel = UILabel()
    private let bulkSelectAllButton = RippleButton()
    private let bulkClearButton = RippleButton()
    private let bulkRestoreButton = RippleButton()
    private let bulkDeleteButton = RippleButton()
    /// 操作帯の高さ (2段組み)。
    private static let bulkBarHeight: CGFloat = 104

    /// ゴミ箱の中身 (サーバーから返った並びのまま)。
    private var items: [TrashItem] = []
    /// 表示用の並び (並び替えを適用した写し。元の並びは変えない)。
    private var displayItems: [TrashItem] = []
    /// いまの並び順。
    private var sortKind: SortKind = .newest
    /// 複数選択の状態 (この画面の中だけに持ち、保存はしない)。
    private var isSelectionMode = false
    private var selectedIDs: Set<Int> = []
    /// なぞって選択の途中経過。選択中にカードへ触れたまま指を動かした
    /// とき、触れた行を起点に範囲で選択を付け外しするための控え。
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
    /// 受け口に渡さない (shouldReceive)。
    private let dragSelectionGesture = DragSelectionPanGestureRecognizer()
    /// グリッド表示側のなぞり選択の受け口。判定は向きを問わない形
    /// (グリッドは2列で、列をまたぐ動きは横が主体になるため。
    /// DragSelectionPanGestureRecognizer の
    /// commitsRegardlessOfDirection を参照)。受け口以外は一覧側と
    /// 共用し、処理は handleDragSelection で出し分ける。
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
    /// 保持期間 (日)。取得前はサーバーの既定値 30 で仮置きし、
    /// 取得できたら実際の値で説明を出し直す。
    private var retentionDays = 30
    /// ログイン中の利用者が管理者かどうか (操作ボタンの出し分け)。
    private var isAdminUser = false
    private var isLoading = false

    private let thumbnailCache = NSCache<NSNumber, UIImage>()
    /// サムネイルを取得中の番組 ID と、失敗して取り直し待ちの番組 ID。
    /// 同じ番組への取得を重ねないことと、失敗したままにしないために使う。
    private var thumbnailLoadingIDs: Set<Int> = []
    private var thumbnailRetryingIDs: Set<Int> = []
    /// 局ロゴのキャッシュと、ロゴが無かった局の控え (録画一覧と同じ方式)。
    private let logoCache = NSCache<NSString, UIImage>()
    private var failedLogoIDs: Set<String> = []
    /// ロゴを取得中の局。同じロゴを何度も取りに行かないための
    /// 重ね防ぎ (録画一覧と同じ)。
    private var logoLoadingIDs: Set<String> = []

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "ゴミ箱"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        buildHeadingBar()
        buildSelectRow()
        buildBulkBar()

        noteLabel.font = .scaledSystemFont(ofSize: 13.5)
        noteLabel.textColor = AppPalette.text.withAlphaComponent(0.8)
        noteLabel.numberOfLines = 0
        noteLabel.translatesAutoresizingMaskIntoConstraints = false
        noteContainerView.addSubview(noteLabel)
        NSLayoutConstraint.activate([
            noteLabel.topAnchor.constraint(
                equalTo: noteContainerView.topAnchor, constant: 10),
            noteLabel.leadingAnchor.constraint(
                equalTo: noteContainerView.leadingAnchor, constant: 16),
            noteLabel.trailingAnchor.constraint(
                equalTo: noteContainerView.trailingAnchor, constant: -16),
            noteLabel.bottomAnchor.constraint(
                equalTo: noteContainerView.bottomAnchor, constant: -6),
        ])

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(VideoCell.self, forCellReuseIdentifier: VideoCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 125
        tableView.backgroundColor = AppPalette.background
        tableView.separatorStyle = .none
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

        // グリッド表示 (2列)。録画一覧と同じ組み方で、セルは
        // 録画一覧と共用のグリッド用セルを使う。なぞり選択は
        // グリッドでも使える (下の受け口の配線を参照)。
        gridLayout.minimumInteritemSpacing = 12
        gridLayout.minimumLineSpacing = 12
        // 左右の余白 (8) と行の間隔 (12) は、一覧表示のカードと
        // そろえる (録画一覧と同じ)。
        gridLayout.sectionInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            VideoGridCell.self, forCellWithReuseIdentifier: VideoGridCell.reuseID)
        collectionView.register(
            CollectionHostView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: CollectionHostView.reuseID)
        collectionView.backgroundColor = AppPalette.background
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.isHidden = true
        view.addSubview(collectionView)
        // グリッド表示でも なぞって連続で選べるよう、グリッド側にも
        // なぞり選択の受け口を付ける (録画一覧と同じ作り)。判定は
        // 向きを問わない形にする。選択中だけ有効にし、それ以外
        // ではグリッドのスクロールに触れない。グリッドの
        // スクロールは、受け口が失敗するまで始めない (一覧側と同じ)。
        gridDragSelectionGesture.commitsRegardlessOfDirection = true
        gridDragSelectionGesture.addTarget(
            self, action: #selector(handleDragSelection(_:)))
        gridDragSelectionGesture.delegate = self
        gridDragSelectionGesture.isEnabled = false
        collectionView.addGestureRecognizer(gridDragSelectionGesture)
        collectionView.panGestureRecognizer.require(
            toFail: gridDragSelectionGesture)

        statusLabel.textAlignment = .center
        statusLabel.textColor = AppPalette.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: selectRowView.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            collectionView.topAnchor.constraint(equalTo: selectRowView.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
        // 端末に覚えてある表示 (一覧／グリッド) を反映する。
        applyDisplayMode()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // グリッドの列幅はコレクションの幅から決まるため、幅が
        // 変わったら (回転など) 組み直す。
        if collectionView.bounds.width != lastGridLayoutWidth {
            lastGridLayoutWidth = collectionView.bounds.width
            gridLayout.invalidateLayout()
        }
        // 一覧の幅が変わったら、説明文の入れ物の高さを合わせ直す。
        if tableView.bounds.width != noteHeaderWidth {
            layoutNoteHeader()
        }
    }

    /// 説明文を一覧の先頭 (一緒にスクロールする側) へ載せる。
    /// 文が変わったときと、一覧の幅が変わったときに呼ぶ。
    /// 文が無いときは高さを 0 にして、先頭を詰める。
    /// グリッド表示のときは、コレクションの先頭に載せるため、
    /// テーブル側からは外し、高さだけを覚えておく。
    private func layoutNoteHeader() {
        let width = tableView.bounds.width
        guard width > 0 else { return }
        noteHeaderWidth = width
        let oldHeight = noteHeaderHeight
        if (noteLabel.text ?? "").isEmpty {
            noteContainerView.frame = CGRect(x: 0, y: 0, width: width, height: 0)
            noteHeaderHeight = 0
        } else {
            let size = noteContainerView.systemLayoutSizeFitting(
                CGSize(width: width,
                       height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel)
            noteContainerView.frame = CGRect(
                x: 0, y: 0, width: width, height: size.height)
            noteHeaderHeight = size.height
        }
        tableView.tableHeaderView = isGridMode ? nil : noteContainerView
        if isGridMode, oldHeight != noteHeaderHeight {
            gridLayout.invalidateLayout()
        }
    }

    /// 見出し帯 (設定まわりの画面・視聴履歴と同じ形)。
    private func buildHeadingBar() {
        headingBar.backgroundColor = AppPalette.panel
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        headingBar.layer.shadowColor = UIColor.black.cgColor
        headingBar.layer.shadowOpacity = 0.12
        headingBar.layer.shadowOffset = CGSize(width: 0, height: 3)
        headingBar.layer.shadowRadius = 7
        let headingLabel = UILabel()
        headingLabel.text = "ゴミ箱"
        headingLabel.font = .scaledSystemFont(ofSize: 22, weight: .bold)
        headingLabel.textColor = AppPalette.text
        backButton.setImage(
            UIImage(systemName: "chevron.left")?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)
        backButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        let headingStack = UIStackView(arrangedSubviews: [backButton, headingLabel])
        headingStack.axis = .horizontal
        headingStack.alignment = .center
        headingStack.spacing = 4
        headingStack.translatesAutoresizingMaskIntoConstraints = false
        headingBar.addSubview(headingStack)
        // 並び替えのボタンは見出しの右に置く (Web 版のプルダウンと同じ
        // 置き場所)。いまの並び順の名前を出し、押すとメニューが開く。
        sortButton.setTitleColor(AppPalette.text, for: .normal)
        sortButton.titleLabel?.font = .scaledSystemFont(ofSize: 13)
        sortButton.backgroundColor = AppPalette.pressed
        sortButton.layer.cornerRadius = 14
        sortButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
        sortButton.setImage(
            UIImage(systemName: "chevron.down",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold))?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        // 絵は文字の右に置く (プルダウンの見た目に合わせる)。
        sortButton.semanticContentAttribute = .forceRightToLeft
        sortButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: -4)
        sortButton.showsMenuAsPrimaryAction = true
        sortButton.translatesAutoresizingMaskIntoConstraints = false
        headingBar.addSubview(sortButton)
        view.addSubview(headingBar)
        NSLayoutConstraint.activate([
            headingBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headingBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headingBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headingBar.heightAnchor.constraint(equalToConstant: 60),
            headingStack.leadingAnchor.constraint(equalTo: headingBar.leadingAnchor, constant: 8),
            headingStack.centerYAnchor.constraint(equalTo: headingBar.centerYAnchor),
            headingStack.trailingAnchor.constraint(lessThanOrEqualTo: sortButton.leadingAnchor, constant: -8),
            sortButton.trailingAnchor.constraint(equalTo: headingBar.trailingAnchor, constant: -12),
            sortButton.centerYAnchor.constraint(equalTo: headingBar.centerYAnchor),
        ])
        updateSortButton()
        // 画面の左端からの横スワイプでも前の画面へ戻れるようにする。
        installEdgeSwipeBack(action: #selector(goBack))
    }

    /// 並び替えボタンの表示 (題名とメニュー) をいまの並び順に合わせる。
    private func updateSortButton() {
        sortButton.setTitle(sortKind.title, for: .normal)
        sortButton.menu = UIMenu(children: SortKind.allCases.map { kind in
            UIAction(title: kind.title, state: kind == sortKind ? .on : .off) { [weak self] _ in
                guard let self, kind != self.sortKind else { return }
                // なぞり選択の最中に並びが変わると、選択の起点の行が
                // ずれて意図しない範囲が選ばれるため、読み直しと同じく
                // なぞり選択中は並び替えを受け付けない。
                guard !self.isDragSelecting else { return }
                self.sortKind = kind
                self.updateSortButton()
                self.applyItems()
            }
        })
    }

    /// 「選択する」のピルと、一覧／グリッドの切り替えの行を作る。
    /// 行自体はゴミ箱が空でないときだけ出し、「選択する」のピルは
    /// その中でも管理者のときだけ出す (出し分けは
    /// updateControlsVisibility)。
    private func buildSelectRow() {
        selectRowView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(selectRowView)
        // 一覧／グリッドの切り替えは行の右端に置く (録画一覧と同じ)。
        displayToggleButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 12, bottom: 5, right: 12)
        displayToggleButton.layer.cornerRadius = 14
        displayToggleButton.layer.borderWidth = 1
        displayToggleButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        displayToggleButton.addTarget(self, action: #selector(toggleDisplayMode), for: .touchUpInside)
        // 録画一覧と同じく、自動テスト用の固定の識別子を付ける。
        displayToggleButton.accessibilityIdentifier = "displayToggleButton"
        displayToggleButton.translatesAutoresizingMaskIntoConstraints = false
        selectRowView.addSubview(displayToggleButton)
        selectButton.setTitle("選択する", for: .normal)
        selectButton.setTitleColor(AppPalette.text, for: .normal)
        selectButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        selectButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 14, bottom: 5, right: 14)
        selectButton.layer.cornerRadius = 14
        selectButton.layer.borderWidth = 1
        selectButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        selectButton.addTarget(self, action: #selector(toggleSelectionMode), for: .touchUpInside)
        selectButton.translatesAutoresizingMaskIntoConstraints = false
        selectRowView.addSubview(selectButton)
        selectRowHeightConstraint = selectRowView.heightAnchor.constraint(equalToConstant: 0)
        // 左右のボタンは高さ (28) と角の丸み (14) をそろえる。
        // 中身 (絵と文字) の大きさで高さが決まると、同じ行でも
        // 上下の空きが左右で違って見えるため。
        NSLayoutConstraint.activate([
            selectRowView.topAnchor.constraint(equalTo: headingBar.bottomAnchor),
            selectRowView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            selectRowView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            selectRowHeightConstraint!,
            selectButton.leadingAnchor.constraint(equalTo: selectRowView.leadingAnchor, constant: 16),
            selectButton.centerYAnchor.constraint(equalTo: selectRowView.centerYAnchor),
            selectButton.heightAnchor.constraint(equalToConstant: 28),
            displayToggleButton.trailingAnchor.constraint(equalTo: selectRowView.trailingAnchor, constant: -16),
            displayToggleButton.centerYAnchor.constraint(equalTo: selectRowView.centerYAnchor),
            displayToggleButton.heightAnchor.constraint(equalToConstant: 28),
            // 幅は録画一覧と同じ 44 に固定する。絵だけのボタンを
            // 中身の大きさ任せにすると、幅が足りないときに潰れる。
            displayToggleButton.widthAnchor.constraint(equalToConstant: 44),
            // 「選択する」と重ならないための下限。
            displayToggleButton.leadingAnchor.constraint(greaterThanOrEqualTo: selectButton.trailingAnchor, constant: 8),
        ])
        selectRowView.isHidden = true
    }

    /// 選択中の操作帯を作る (画面の下部に固定、タブバーの上)。
    /// 並びは Web 版と同じ: 選んだ件数・すべて選択・選択を解除・
    /// 復元する・完全に削除。幅の都合で2段に分ける。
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
        // 復元・完全削除の見た目は、カードのボタンと揃える。
        bulkRestoreButton.setTitle("復元する", for: .normal)
        bulkRestoreButton.setTitleColor(AppPalette.text, for: .normal)
        bulkRestoreButton.titleLabel?.font = .scaledSystemFont(ofSize: 13.5, weight: .semibold)
        bulkRestoreButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        bulkRestoreButton.layer.cornerRadius = 4
        bulkRestoreButton.layer.borderWidth = 1
        bulkRestoreButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        bulkRestoreButton.addTarget(self, action: #selector(bulkRestore), for: .touchUpInside)
        bulkDeleteButton.setTitle("完全に削除", for: .normal)
        bulkDeleteButton.setTitleColor(.white, for: .normal)
        bulkDeleteButton.titleLabel?.font = .scaledSystemFont(ofSize: 13.5, weight: .semibold)
        bulkDeleteButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        bulkDeleteButton.layer.cornerRadius = 4
        bulkDeleteButton.backgroundColor = AppPalette.error
        bulkDeleteButton.addTarget(self, action: #selector(bulkDelete), for: .touchUpInside)

        let topRow = UIStackView(arrangedSubviews: [
            bulkCountLabel, UIView(), bulkSelectAllButton, bulkClearButton,
        ])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 4
        let bottomRow = UIStackView(arrangedSubviews: [
            UIView(), bulkRestoreButton, bulkDeleteButton,
        ])
        bottomRow.axis = .horizontal
        bottomRow.alignment = .center
        bottomRow.spacing = 8
        let stack = UIStackView(arrangedSubviews: [topRow, bottomRow])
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

    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 拡張オプションが切られたら、この画面は開いたままにしない
        // (別のタブに残っていた画面が、そのまま使えてしまうため)。
        guard AppEdition.trashEnabled else {
            navigationController?.popViewController(animated: false)
            return
        }
        // 見出し帯を自前で出すため、ナビゲーションバーは隠す
        // (設定まわりの画面・視聴履歴と同じ扱い)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        reloadTrash()
        // 進捗バーの元になる視聴履歴の控えも、開くたびに取り直す。
        WatchedHistoryProgressStore.shared.refreshIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
        // なぞり選択中の自動スクロールの刻みが残らないよう、離れるときに
        // 止める (指を離さずに画面遷移が重なった場合の守り。録画一覧と同じ)。
        if dragScrollLink != nil {
            finishDragSelection()
        }
    }

    @objc private func refresh() {
        reloadTrash()
    }

    // MARK: - 読み込み

    /// ゴミ箱の中身を取り直す。未ログインのときは通信せず案内だけ出す
    /// (ゴミ箱の口はログイン必須)。
    private func reloadTrash() {
        // ロゴの取り直し: 一度失敗した局も、読み直しのたびに試し直す。
        failedLogoIDs.removeAll()
        // なぞり選択の最中は読み直さない (並びが入れ替わると
        // 選択の範囲が崩れるため)。更新の表示だけ止めて戻る。
        guard !isDragSelecting else {
            refreshControl.endRefreshing()
            return
        }
        // まとめて操作の実行中も読み直さない (実行中の処理が使って
        // いる一覧の中身が入れ替わり、表示や件数が食い違うため)。
        guard !isBulkRunning else {
            refreshControl.endRefreshing()
            return
        }
        guard !isLoading else {
            refreshControl.endRefreshing()
            return
        }
        guard SettingsStore.shared.isLoggedIn else {
            items = []
            displayItems = []
            selectedIDs = []
            if isSelectionMode { exitSelectionMode() }
            updateControlsVisibility()
            statusLabel.text = "ゴミ箱を使うには、ログインが必要です。\n"
                + "アカウントの設定でログインしてください。"
            noteLabel.text = nil
            layoutNoteHeader()
            reloadContent()
            refreshControl.endRefreshing()
            return
        }
        isLoading = true
        if items.isEmpty {
            statusLabel.text = "読み込み中です…"
        }
        Task { [weak self] in
            guard let self else { return }
            // 管理者かどうかも一緒に取り直す (操作ボタンの出し分け)。
            // 取れなかったときは前回の値を残さず、管理者ではない側に
            // 倒す (実際の権限と違うボタンが出続けないように)。
            let user = try? await APIClient.shared.fetchCurrentUser()
            self.isAdminUser = user?.is_admin ?? false
            do {
                let response = try await APIClient.shared.fetchTrashList()
                self.items = response.items
                self.retentionDays = response.retention_days
                self.applyItems()
            } catch let error as APIError {
                if case .badStatus(401) = error {
                    self.items = []
                    self.displayItems = []
                    self.selectedIDs = []
                    if self.isSelectionMode { self.exitSelectionMode() }
                    self.updateControlsVisibility()
                    self.statusLabel.text = "ログインの有効期限が切れています。\n"
                        + "アカウントの設定でログインし直してください。"
                    self.noteLabel.text = nil
                    self.layoutNoteHeader()
                    self.reloadContent()
                } else if self.items.isEmpty {
                    self.statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。"
                }
            } catch {
                if self.items.isEmpty {
                    self.statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。"
                }
            }
            self.isLoading = false
            self.refreshControl.endRefreshing()
        }
    }

    /// 取得した中身を画面へ反映する (説明文・空の表示・一覧)。
    /// 一覧は並び替えを適用した写しで出し、取得した元の並びは変えない。
    private func applyItems() {
        // 説明文には、保持期間に続けて、入っている件数と合計容量も出す
        // (合計は一覧で取得している各録画の容量の合算、表記はカードと
        // 同じ FileSizeFormat)。空のときは保持期間の説明だけにして、
        // 空の表示と矛盾させない。
        var note = "ゴミ箱に移動した録画は \(retentionDays) 日間保持され、"
            + "期間を過ぎると自動的に完全に削除されます。"
        if !items.isEmpty {
            let totalBytes = items.reduce(Int64(0)) {
                $0 + ($1.program.recorded_video.file_size ?? 0)
            }
            note += " 現在 \(items.count) 件、合計 \(FileSizeFormat.text(bytes: totalBytes)) です。"
        }
        noteLabel.text = note
        statusLabel.text = items.isEmpty ? "ゴミ箱は空です" : nil
        displayItems = Self.sorted(items, by: sortKind)
        // 消えた録画が選択に残っていたら取り除く。
        selectedIDs.formIntersection(Set(items.map { $0.program.id }))
        if items.isEmpty, isSelectionMode {
            exitSelectionMode()
        }
        updateControlsVisibility()
        layoutNoteHeader()
        reloadContent()
    }

    /// 並び替えを適用した写しを作る (Web 版と同じ規則)。
    private static func sorted(_ items: [TrashItem], by kind: SortKind) -> [TrashItem] {
        switch kind {
        case .newest:
            return items.sorted { ($0.program.startDate ?? .distantPast) > ($1.program.startDate ?? .distantPast) }
        case .oldest:
            return items.sorted { ($0.program.startDate ?? .distantPast) < ($1.program.startDate ?? .distantPast) }
        case .purgeNear:
            return items.sorted { ($0.purgeDate ?? .distantFuture) < ($1.purgeDate ?? .distantFuture) }
        case .purgeFar:
            return items.sorted { ($0.purgeDate ?? .distantPast) > ($1.purgeDate ?? .distantPast) }
        case .sizeDescending:
            return items.sorted { ($0.program.recorded_video.file_size ?? 0) > ($1.program.recorded_video.file_size ?? 0) }
        case .sizeAscending:
            return items.sorted { ($0.program.recorded_video.file_size ?? 0) < ($1.program.recorded_video.file_size ?? 0) }
        }
    }

    /// 並び替え・選択まわりの出し分けを現在の状態に合わせる。
    /// 切り替えの行はゴミ箱が空でないときだけ出し、その中の
    /// 「選択する」のピルは管理者のときだけ出す。
    private func updateControlsVisibility() {
        let showsSelectRow = !items.isEmpty
        selectRowView.isHidden = !showsSelectRow
        selectRowHeightConstraint?.constant = showsSelectRow ? 38 : 0
        selectButton.isHidden = !isAdminUser
        bulkBar.isHidden = !isSelectionMode
        if isSelectionMode {
            // 操作帯は一覧より前面に出す (組み立て順では一覧が後から
            // 重なっているため)。
            view.bringSubviewToFront(bulkBar)
        }
        // 選択中は、操作帯の分だけ一覧の下に余白を空ける (Web 版と同じ)。
        tableView.contentInset.bottom = isSelectionMode ? Self.bulkBarHeight + 10 : 10
        collectionView.contentInset.bottom = isSelectionMode ? Self.bulkBarHeight + 10 : 10
        updateBulkBar()
    }

    /// 操作帯の表示 (件数と各ボタンの有効・無効) を合わせる。
    /// 1件も選んでいないときは復元・削除を押せない (Web 版と同じ)。
    private func updateBulkBar() {
        bulkCountLabel.text = "\(selectedIDs.count) 件選択中"
        let hasSelection = !selectedIDs.isEmpty
        bulkRestoreButton.isEnabled = hasSelection && !isBulkRunning
        bulkDeleteButton.isEnabled = hasSelection && !isBulkRunning
        bulkRestoreButton.alpha = bulkRestoreButton.isEnabled ? 1 : 0.5
        bulkDeleteButton.alpha = bulkDeleteButton.isEnabled ? 1 : 0.5
        bulkSelectAllButton.isEnabled = !isBulkRunning
        bulkClearButton.isEnabled = hasSelection && !isBulkRunning
        bulkClearButton.alpha = bulkClearButton.isEnabled ? 1 : 0.5
    }

    // MARK: - UITableViewDataSource

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        displayItems.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: VideoCell.reuseID, for: indexPath) as! VideoCell
        let item = displayItems[indexPath.row]
        cell.configure(with: item.program)
        // 一覧全体で1枚の面にする (Web 版の組み方)。
        cell.configureGroupPosition(
            VideoCell.groupPosition(row: indexPath.row, count: displayItems.count))
        cell.configureTrash(
            notice: "あと \(item.remainingDays) 日で完全に削除されます",
            // 選択中はカードごとのボタンを隠す (Web 版と同じ)。
            showsActions: isAdminUser && !isSelectionMode,
            onRestore: { [weak self] in self?.restore(item: item) },
            onDelete: { [weak self] in self?.confirmDelete(item: item) }
        )
        cell.configureSelection(
            active: isSelectionMode,
            selected: selectedIDs.contains(item.program.id))
        loadThumbnail(for: item.program, into: cell)
        if let channelID = item.program.channel?.id {
            if let cached = logoCache.object(forKey: channelID as NSString) {
                cell.setLogo(cached)
            } else {
                loadLogo(channelID: channelID, at: indexPath)
            }
        }
        return cell
    }

    // MARK: - UITableViewDelegate

    /// 選択中は、カードを選ぶと選択の付け外しになる。
    /// 選択中でないときは今までどおり何もしない (再生画面へは移らない)。
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        toggleSelection(atRow: indexPath.row)
    }

    /// 選択中に項目を選んだときの付け外し (一覧・グリッド共用)。
    /// 表示中の両方のセルの印を合わせる。
    private func toggleSelection(atRow row: Int) {
        guard isSelectionMode, displayItems.indices.contains(row) else { return }
        let id = displayItems[row].program.id
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
        let selected = selectedIDs.contains(id)
        if let cell = tableView.cellForRow(
            at: IndexPath(row: row, section: 0)) as? VideoCell {
            cell.configureSelection(active: true, selected: selected)
        }
        if let cell = collectionView.cellForItem(
            at: IndexPath(item: row, section: 0)) as? VideoGridCell {
            cell.configureSelection(active: true, selected: selected)
        }
        updateBulkBar()
    }

    /// 選択中に、カードの上から指を滑らせたときの処理
    /// (なぞって選択)。指の下にある行と、なぞり始めの行の間の
    /// 範囲をまとめて選択／解除する。逆向きに戻れば、範囲から外れた分は
    /// なぞる前の状態へ戻る。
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
            dragSelecting = !selectedIDs.contains(displayItems[row].program.id)
            dragRangeIDs = []
            dragBaseline = [:]
            dragAutoScrollDirection = 0
            dragFingerPoint = gesture.location(in: view)
            // 一覧が指に付いて動かないようにする (この指については
            // 一覧のスクロール側が既に外れているが、別の指で
            // 流れたりしないための用心)。引っ張って更新も、
            // 最中は止める。
            scrollView.isScrollEnabled = false
            refreshControl.isEnabled = false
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

    /// なぞり選択の受け口に渡すのは、項目の行 (グリッドではカード)
    /// の上から始めたタッチだけにする。見出しなど項目でない場所
    /// から始めたタッチは受け口に渡さないので、選択中でもそちらは
    /// そのままスクロールになる。
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        if gestureRecognizer === dragSelectionGesture {
            return tableView.indexPathForRow(
                at: touch.location(in: tableView)) != nil
        }
        if gestureRecognizer === gridDragSelectionGesture {
            return collectionView.indexPathForItem(
                at: touch.location(in: collectionView)) != nil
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
        guard !displayItems.isEmpty else { return nil }
        if let indexPath = tableView.indexPathForRow(at: point) {
            return indexPath.row
        }
        let firstRect = tableView.rectForRow(at: IndexPath(row: 0, section: 0))
        return point.y < firstRect.minY ? 0 : displayItems.count - 1
    }

    /// 指の位置にある項目の番号 (表示の並び順)。受け口が付いている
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
    /// 範囲が端まで届くように)。
    private func dragGridItem(at point: CGPoint) -> Int? {
        guard !displayItems.isEmpty else { return nil }
        if let indexPath = collectionView.indexPathForItem(at: point) {
            return indexPath.item
        }
        // 隙間の上では、一番近いカードに寄せる。距離はカードの
        // 枠から外れた分だけで測る (枠の中は 0)。
        var bestItem: Int?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for item in displayItems.indices {
            guard let attributes = collectionView.layoutAttributesForItem(
                at: IndexPath(item: item, section: 0)) else { continue }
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
        where displayItems.indices.contains(index) {
            newRange.insert(displayItems[index].program.id)
        }
        for id in dragRangeIDs.union(newRange) {
            if dragBaseline[id] == nil {
                dragBaseline[id] = selectedIDs.contains(id)
            }
            let target = newRange.contains(id)
                ? dragSelecting : (dragBaseline[id] ?? false)
            guard selectedIDs.contains(id) != target else { continue }
            if target {
                selectedIDs.insert(id)
            } else {
                selectedIDs.remove(id)
            }
            if let index = displayItems.firstIndex(where: { $0.program.id == id }) {
                if let cell = tableView.cellForRow(
                    at: IndexPath(row: index, section: 0)) as? VideoCell {
                    cell.configureSelection(active: true, selected: target)
                }
                if let cell = collectionView.cellForItem(
                    at: IndexPath(item: index, section: 0)) as? VideoGridCell {
                    cell.configureSelection(active: true, selected: target)
                }
            }
        }
        dragRangeIDs = newRange
        updateBulkBar()
    }

    /// 局ロゴを取ってきて、表示中の行がまだ同じ番組ならその場で反映する
    /// (録画一覧と同じ方式)。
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
               self.displayItems.indices.contains(indexPath.row),
               self.displayItems[indexPath.row].program.channel?.id == channelID {
                cell.setLogo(image)
            }
        }
    }

    /// サムネイルをセルへ出す。端末に控えがあれば、その場でこのセルへ
    /// 即座に出す。選択モードに入るなどでセルが作り直されても、控えの
    /// ある番組は仮の絵のままにならない。控えが無いときだけサーバーへ
    /// 取りに行く。
    private func loadThumbnail(for program: RecordedProgram, into cell: VideoCell) {
        if let cached = thumbnailCache.object(forKey: NSNumber(value: program.id)) {
            cell.setThumbnail(cached)
            return
        }
        fetchThumbnail(videoID: program.id, isRetry: false)
    }

    /// グリッドのセルへサムネイルを出す (一覧のセルと同じ手順。
    /// 番組 ID の照合はセルの configure で済んでいる)。
    private func loadThumbnail(for program: RecordedProgram, intoGridCell cell: VideoGridCell) {
        if let cached = thumbnailCache.object(forKey: NSNumber(value: program.id)) {
            cell.setThumbnail(cached)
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
    /// 一覧とグリッドの両方のセルへ出す (隠れている側はセルが
    /// 無いので何も起きない)。
    private func applyThumbnail(_ image: UIImage, videoID: Int) {
        guard let row = thumbnailRow(videoID: videoID) else { return }
        if let cell = tableView.cellForRow(
            at: IndexPath(row: row, section: 0)) as? VideoCell,
           cell.thumbnailProgramID == videoID {
            cell.setThumbnail(image)
        }
        if let cell = collectionView.cellForItem(
            at: IndexPath(item: row, section: 0)) as? VideoGridCell,
           cell.thumbnailProgramID == videoID {
            cell.setThumbnail(image)
        }
    }

    /// いま表示しているデータの中で、その番組の行を探す。
    private func thumbnailRow(videoID: Int) -> Int? {
        displayItems.firstIndex { $0.program.id == videoID }
    }

    // MARK: - 復元と完全削除

    /// ゴミ箱から復元する。成功したらその行を取り除く。
    private func restore(item: TrashItem) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.restoreFromTrash(videoID: item.program.id)
                self.items.removeAll { $0.program.id == item.program.id }
                self.applyItems()
            } catch let error as APIError {
                self.showAlert(title: error.restoreFromTrashFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "ゴミ箱から復元できませんでした", message: nil)
            }
        }
    }

    /// 完全削除の確認を出す。Web 版と同じく、まず事前確認を取って
    /// 管理元と削除対象を確かめる。取れなければ削除自体を中止する。
    private func confirmDelete(item: TrashItem) {
        Task { [weak self] in
            guard let self else { return }
            let preview: RecordingDeletePreview
            do {
                preview = try await APIClient.shared.fetchDeletePreview(videoID: item.program.id)
            } catch {
                self.showAlert(
                    title: "管理元と削除対象を確認できないため、削除を中止しました。", message: nil)
                return
            }
            self.presentDeleteConfirmation(item: item, preview: preview)
        }
    }

    private func presentDeleteConfirmation(item: TrashItem, preview: RecordingDeletePreview) {
        var message = item.program.title
        if preview.enabled, let plan = preview.plan {
            message += "\n\n管理元: EPGStation / 録画ID: \(plan.epgstation_id)\n"
                + "録画本体はEPGStationで削除し、KonomiTVの一覧も更新します。"
        }
        message += "\n\nゴミ箱からも消え、元に戻すことはできません。"
        let alert = UIAlertController(
            title: "本当に完全に削除しますか？",
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "完全に削除", style: .destructive) { [weak self] _ in
            self?.performDelete(item: item, preview: preview)
        })
        present(alert, animated: true)
    }

    /// 完全に削除する。削除には時間がかかることがあるため、実行中は
    /// 進み具合の表示を出す (Web 版の「削除を開始します」の知らせに相当)。
    private func performDelete(item: TrashItem, preview: RecordingDeletePreview) {
        let progress = UIAlertController(title: "削除しています…", message: nil, preferredStyle: .alert)
        present(progress, animated: true)
        Task { [weak self] in
            guard let self else { return }
            do {
                let jellyfinPending = try await APIClient.shared.deleteVideo(
                    videoID: item.program.id, confirmationToken: preview.confirmation_token)
                progress.dismiss(animated: true) { [weak self] in
                    guard let self else { return }
                    self.items.removeAll { $0.program.id == item.program.id }
                    self.applyItems()
                    if jellyfinPending {
                        // 完了の窓は題名だけ (一覧更新の後回しの
                        // 文言は出さない。2026-11-29 の決定)。
                        self.showAlert(title: "完全に削除しました", message: nil)
                    }
                }
            } catch let error as APIError {
                progress.dismiss(animated: true) { [weak self] in
                    self?.showAlert(title: error.deleteVideoFailureMessage, message: nil)
                }
            } catch {
                progress.dismiss(animated: true) { [weak self] in
                    self?.showAlert(title: "完全に削除できませんでした", message: nil)
                }
            }
        }
    }

    // MARK: - 表示の切り替え (一覧／グリッド)

    /// 切り替えボタンの見た目を、いまの表示に合わせる。
    /// 絵はいまの表示の形にする (グリッド表示中はグリッドの絵、
    /// 一覧表示中は一覧の絵)。切り替え先の絵を出すと、画面に
    /// 出ている表示と逆に見えてしまうため (録画一覧と同じ)。
    /// 説明文は操作の案内として、切り替え先を指す文のままにする。
    private func updateDisplayToggleButton() {
        let name = isGridMode ? "square.grid.2x2" : "list.bullet"
        displayToggleButton.setImage(
            UIImage(systemName: name,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        displayToggleButton.accessibilityLabel = isGridMode
            ? "一覧表示に切り替える" : "グリッド表示に切り替える"
    }

    @objc private func toggleDisplayMode() {
        isGridMode.toggle()
        UserDefaults.standard.set(isGridMode, forKey: "Televa.Trash.DisplayGrid")
        applyDisplayMode()
    }

    /// 表示の切り替えを画面へ反映する。引っ張って更新は
    /// いま見えている側へ付け替え、切り替えた先は先頭から出す。
    private func applyDisplayMode() {
        tableView.isHidden = isGridMode
        collectionView.isHidden = !isGridMode
        if isGridMode {
            tableView.refreshControl = nil
            collectionView.refreshControl = refreshControl
        } else {
            collectionView.refreshControl = nil
            tableView.refreshControl = refreshControl
        }
        updateDisplayToggleButton()
        layoutNoteHeader()
        reloadContent()
        let activeScrollView: UIScrollView = isGridMode ? collectionView : tableView
        activeScrollView.setContentOffset(.zero, animated: false)
    }

    /// 一覧とグリッドの両方を読み直す (隠れている側も合わせておき、
    /// 切り替えたときに古い表示が残らないようにする)。
    private func reloadContent() {
        tableView.reloadData()
        collectionView.reloadData()
    }

    // MARK: - 複数選択とまとめて操作

    /// 「選択する／選択を終える」のピルの切り替え。
    /// まとめて操作の実行中は切り替えない。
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
            updateControlsVisibility()
            reloadContent()
        }
    }

    /// 選択中を終える。選んでいた内容は破棄する。
    private func exitSelectionMode() {
        isSelectionMode = false
        dragSelectionGesture.isEnabled = false
        gridDragSelectionGesture.isEnabled = false
        finishDragSelection()
        selectedIDs = []
        selectButton.setTitle("選択する", for: .normal)
        updateControlsVisibility()
        reloadContent()
    }

    @objc private func selectAllItems() {
        guard !isBulkRunning else { return }
        selectedIDs = Set(items.map { $0.program.id })
        reloadContent()
        updateBulkBar()
    }

    @objc private func clearSelection() {
        guard !isBulkRunning else { return }
        selectedIDs = []
        reloadContent()
        updateBulkBar()
    }

    /// 選んだ分をまとめて復元する。1件ずつのときと同じ受け口を
    /// 順に使う (Web 版と同じ)。成功分だけ一覧と選択から取り除き、
    /// 失敗分は残して件数と題名入りの警告を出す。全部成功したら
    /// 選択中を終える。
    @objc private func bulkRestore() {
        guard !isBulkRunning, !selectedIDs.isEmpty else { return }
        let targets = items.filter { selectedIDs.contains($0.program.id) }
        guard !targets.isEmpty else { return }
        isBulkRunning = true
        updateBulkBar()
        Task { [weak self] in
            guard let self else { return }
            var failed: [TrashItem] = []
            for item in targets {
                do {
                    try await APIClient.shared.restoreFromTrash(videoID: item.program.id)
                    self.items.removeAll { $0.program.id == item.program.id }
                    self.selectedIDs.remove(item.program.id)
                } catch {
                    failed.append(item)
                }
            }
            self.isBulkRunning = false
            self.applyItems()
            if failed.isEmpty {
                self.exitSelectionMode()
            } else {
                self.showAlert(
                    title: "\(failed.count) 件を復元できませんでした",
                    message: failed.map { $0.program.title }.joined(separator: "\n"))
            }
        }
    }

    /// 選んだ分をまとめて完全に削除する。まず対象の件数と題名を
    /// 出して確認し、実行時は項目ごとに事前確認を取ってから
    /// 削除する (事前確認が取れない項目は削除しない。1件のときと
    /// 同じ流儀)。一部失敗時は成功分だけ取り除き、失敗分は残して
    /// 警告を出す。全部成功したら選択中を終える。
    @objc private func bulkDelete() {
        guard !isBulkRunning, !selectedIDs.isEmpty else { return }
        let targets = items.filter { selectedIDs.contains($0.program.id) }
        guard !targets.isEmpty else { return }
        let message = "対象: \(targets.count) 件\n"
            + targets.map { $0.program.title }.joined(separator: "\n")
            + "\n\nゴミ箱からも消え、元に戻すことはできません。"
        let alert = UIAlertController(
            title: "本当に完全に削除しますか？",
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "完全に削除", style: .destructive) { [weak self] _ in
            self?.performBulkDelete(targets: targets)
        })
        present(alert, animated: true)
    }

    private func performBulkDelete(targets: [TrashItem]) {
        guard !isBulkRunning else { return }
        isBulkRunning = true
        updateBulkBar()
        let total = targets.count
        // 2件以上のときだけ、進み具合 (バーと件数) を窓に足す。
        // 1件のときは今までどおり (バーも件数も出さない)。
        let showsProgress = total >= 2
        let progress = UIAlertController(
            title: "削除しています…",
            message: showsProgress ? "0 / \(total) 件\n " : nil,
            preferredStyle: .alert)
        let progressView = UIProgressView(progressViewStyle: .default)
        progressView.progressTintColor = AppPalette.accent
        progressView.trackTintColor = AppPalette.pressed
        present(progress, animated: true) {
            guard showsProgress else { return }
            // バーは窓の下部に置く (文の空行が、その場所になる)。
            progressView.translatesAutoresizingMaskIntoConstraints = false
            progress.view.addSubview(progressView)
            NSLayoutConstraint.activate([
                progressView.leadingAnchor.constraint(
                    equalTo: progress.view.leadingAnchor, constant: 24),
                progressView.trailingAnchor.constraint(
                    equalTo: progress.view.trailingAnchor, constant: -24),
                progressView.bottomAnchor.constraint(
                    equalTo: progress.view.bottomAnchor, constant: -12),
            ])
        }
        Task { [weak self] in
            guard let self else { return }
            var failed: [TrashItem] = []
            var jellyfinPending = false
            var done = 0
            for item in targets {
                if let preview = try? await APIClient.shared.fetchDeletePreview(
                    videoID: item.program.id) {
                    do {
                        let pending = try await APIClient.shared.deleteVideo(
                            videoID: item.program.id, confirmationToken: preview.confirmation_token)
                        jellyfinPending = jellyfinPending || pending
                        self.items.removeAll { $0.program.id == item.program.id }
                        self.selectedIDs.remove(item.program.id)
                    } catch {
                        failed.append(item)
                    }
                } else {
                    failed.append(item)
                }
                done += 1
                if showsProgress {
                    progress.message = "\(done) / \(total) 件\n "
                    progressView.setProgress(
                        Float(done) / Float(total), animated: true)
                }
            }
            self.isBulkRunning = false
            progress.dismiss(animated: true) { [weak self] in
                guard let self else { return }
                self.applyItems()
                if failed.isEmpty {
                    self.exitSelectionMode()
                    if jellyfinPending {
                        // 完了の窓は題名だけ (一覧更新の後回しの
                        // 文言は出さない。2026-11-29 の決定)。
                        self.showAlert(title: "完全に削除しました", message: nil)
                    }
                } else {
                    self.showAlert(
                        title: "\(failed.count) 件を完全に削除できませんでした",
                        message: failed.map { $0.program.title }.joined(separator: "\n"))
                }
            }
        }
    }

    private func showAlert(title: String, message: String?) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

// MARK: - グリッド表示 (コレクション)

extension TrashViewController: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        displayItems.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: VideoGridCell.reuseID, for: indexPath) as! VideoGridCell
        let item = displayItems[indexPath.item]
        cell.configure(with: item.program)
        cell.configureTrash(
            notice: "あと \(item.remainingDays) 日で完全に削除されます",
            // 選択中はカードごとのボタンを隠す (一覧と同じ)。
            showsActions: isAdminUser && !isSelectionMode,
            onRestore: { [weak self] in self?.restore(item: item) },
            onDelete: { [weak self] in self?.confirmDelete(item: item) }
        )
        cell.configureSelection(
            active: isSelectionMode,
            selected: selectedIDs.contains(item.program.id))
        loadThumbnail(for: item.program, intoGridCell: cell)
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
        // 先頭には説明文 (一覧と共用の入れ物) を載せる。共用の
        // 入れ物は1つしかないため、こちらへ載せるのはグリッドが
        // 表示中のときだけにする。一覧表示中 (コレクションは
        // 隠れている) に載せ替えると、隠れている側の組み直しの
        // たびに入れ物がテーブルの先頭から奪われてしまい、
        // 一覧で説明文が消える。表示中でないときは空の入れ物の
        // ままにして、入れ物には触らない。
        guard kind == UICollectionView.elementKindSectionHeader, isGridMode else {
            wrapper.host([], width: collectionView.bounds.width)
            return wrapper
        }
        wrapper.host(
            [(noteContainerView, noteHeaderHeight)],
            width: collectionView.bounds.width)
        return wrapper
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        // 一覧と同じく、選択中の付け外しだけ (再生画面へは移らない)。
        toggleSelection(atRow: indexPath.item)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        // 幅は、コレクションの実際の幅から、レイアウトの左右の
        // 余白と列の間隔を引いて決める。余白と間隔はレイアウト
        // 側の値をそのまま使う (録画一覧と同じ決め方)。
        let contentWidth = max(
            0,
            collectionView.bounds.width
                - gridLayout.sectionInset.left - gridLayout.sectionInset.right)
        let itemWidth = max(
            0, floor((contentWidth - gridLayout.minimumInteritemSpacing) / 2))
        return CGSize(
            width: itemWidth,
            height: VideoGridCell.height(
                forWidth: itemWidth, showsNotice: true,
                showsActions: isAdminUser && !isSelectionMode))
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        CGSize(width: 0, height: noteHeaderHeight)
    }
}
