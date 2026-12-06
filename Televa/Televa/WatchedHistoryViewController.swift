import UIKit

/// 視聴履歴の画面。マイページの「視聴履歴」の入口から開く。
///
/// 本家 Web 版の視聴履歴 (views/WatchedHistory.vue) と同じ作り:
/// - 実体は利用者設定の watched_history (Web 版と共通で、世帯で共有される)。
///   最後に見た順 (updated_at の新しい順) に並べ、番組情報は ID 指定
///   (order=ids) でサーバーから取る。並び替えの選択は出さない。
/// - 並びは細い行 (CompactVideoCell) で、30件の刻みで取り、
///   末尾近くまでスクロールすると次の刻みを自動で読み足す
///   (録画一覧と同じ)。
/// - 行を押すと再生画面へ移る。続きの位置は再生画面側が履歴から取る
///   ため、この画面では位置を渡さない。
/// - 行の「⋮」ボタンのメニューに、録画一覧と同じ「録画ファイル情報を
///   表示」「視聴済みにする」「保護する／外す」(拡張版だけ) を出す。
/// - 履歴から外す操作は、行の横滑り削除 (確認あり) だけにする。
///   Web 版ではカード右端にゴミ箱ボタンがあるが、アプリでは出さない
///   (以前はカード上に削除の絵のボタンを出していたが、確認なしで
///   消えてしまうため外した)。「⋮」メニューにも出さない。
///
/// 履歴は、ログイン中かつ「設定をデバイス間で同期する」がオンのときだけ
/// 記録・共有される (再生画面の書き戻しと同じ条件)。その条件を満たさない
/// ときは一覧の代わりに案内を出す。端末だけに残す履歴は持たない
/// (Web 版と二重管理にしないため)。
///
/// 見出し帯は設定まわりの画面 (SettingsDetailViewController) と同じ形:
/// 高さ 60px・地は background-lighten-1、左端は矢印だけの戻るボタン、
/// ページ名 22px。端からの横スワイプでも戻れる。
final class WatchedHistoryViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    /// 末尾の読み足し表示の高さ。読み足している間だけ出し、
    /// それ以外は 0 で場所を取らない (録画一覧と同じ)。
    private static let loadMoreFooterHeight: CGFloat = 44

    private let backButton = RippleButton()
    /// 見出し帯。一覧まわりはこの帯の下端に留めて組むため保持する。
    private let headingBar = UIView()
    private let tableView = UITableView(frame: .zero, style: .plain)
    /// 外したことを知らせる、下端の短い知らせ。
    private let noticeView = BottomNoticeView()
    /// 横滑り削除の部品 (帯は行の高さいっぱいに広がる形)。
    private let swipeDelete = SwipeDeleteController()
    /// 末尾の読み足し表示 (読み込み中の印)。テーブルの末尾に付け、
    /// 読み足していないときは高さ 0 で場所を取らない。
    private let loadMoreFooterView = UIView()
    private let loadMoreIndicator = UIActivityIndicatorView(style: .medium)
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()

    /// 最後に見た順に並べた履歴の番組 ID。刻み取得の元になる。
    private var historyIDs: [Int] = []
    /// 表示している番組 (先頭から、読み足した分まで)。
    private var programs: [RecordedProgram] = []
    /// 表示上の全件数 (サーバー応答の total。履歴のうち実在する録画の件数)。
    private var total = 0
    /// 読み込み済みの刻みの数 (先頭から何刻み目まで取り込んだか)。
    private var loadedPageCount = 0
    private var isLoading = false
    /// 末尾への読み足しが進んでいるか。
    private var isLoadingMore = false
    /// 読み足しの世代。読み直しのたびに進め、古い読み足しの結果を
    /// 捨てるために使う。
    private var loadMoreSequence = 0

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
    /// ダウンロードの進み具合・端末内の控えの変化で、カードの印を
    /// 出し直すための観測 (録画一覧と同じ)。
    private let offlineChangeObserver = OfflineChangeObserver()

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "視聴履歴"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        buildHeadingBar()

        // 末尾の読み足し表示。読み込み中だけ印を回し、それ以外は
        // 高さ 0 で場所を取らない (録画一覧と同じ)。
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
        tableView.register(CompactVideoCell.self, forCellReuseIdentifier: CompactVideoCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 125
        tableView.backgroundColor = AppPalette.background
        tableView.separatorStyle = .none
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.tintColor = AppPalette.accent
        refreshControl.addTarget(self, action: #selector(refresh), for: .valueChanged)
        tableView.refreshControl = refreshControl
        view.addSubview(tableView)

        statusLabel.textAlignment = .center
        statusLabel.textColor = AppPalette.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: headingBar.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
        offlineChangeObserver.handler = { [weak self] in
            guard let self, !self.programs.isEmpty else { return }
            if let visible = self.tableView.indexPathsForVisibleRows {
                self.tableView.reloadRows(at: visible, with: .none)
            }
        }
        noticeView.install(in: view)
        setupSwipeDelete()
    }

    /// 見出し帯 (設定まわりの画面と同じ形)。
    private func buildHeadingBar() {
        // 見出しは帯の地を敷かず、画面の地 (黒) へそのまま載せる。
        headingBar.backgroundColor = .clear
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        let headingLabel = UILabel()
        headingLabel.text = "視聴履歴"
        headingLabel.font = .scaledSystemFont(ofSize: 22, weight: .semibold)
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
        view.addSubview(headingBar)
        NSLayoutConstraint.activate([
            headingBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headingBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headingBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headingBar.heightAnchor.constraint(equalToConstant: 60),
            headingStack.leadingAnchor.constraint(equalTo: headingBar.leadingAnchor, constant: 8),
            headingStack.centerYAnchor.constraint(equalTo: headingBar.centerYAnchor),
            headingStack.trailingAnchor.constraint(lessThanOrEqualTo: headingBar.trailingAnchor, constant: -16),
        ])
        // 画面の左端からの横スワイプでも前の画面へ戻れるようにする。
        installEdgeSwipeBack(action: #selector(goBack))
    }

    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // テーブルの末尾に付けた読み足し表示は、幅と高さを
        // テーブル幅と読み足し中かどうかに合わせ直す。
        layoutLoadMoreFooter()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 見出し帯を自前で出すため、ナビゲーションバーは隠す
        // (設定まわりの画面と同じ扱い)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        // 再生画面から戻ったときは、見た番組が先頭に来るよう取り直す。
        // 並びが最後に見た順なので、開くたびに先頭から読み直す。
        reloadHistory()
        // 進捗バーの元になる視聴履歴の控えも、開くたびに取り直す。
        WatchedHistoryProgressStore.shared.refreshIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func refresh() {
        reloadHistory()
    }

    // MARK: - 読み込み

    /// 履歴の ID を取り直してから、先頭の刻みの番組を取る。
    /// 同期が効いていないときは通信せず、案内だけを出す。
    /// preserveDepth が true のときは、読み足していた分まで取り直して
    /// スクロール位置も保つ (番組への操作のあとの反映用)。
    /// 読み込み中に来た読み直しの控え (捨てず、終わったあとで行う)。
    /// 中身は「深さを保つ読み直しかどうか」。
    private var pendingReloadPreserveDepth: Bool?

    /// 読み込みを始めた時点の認証・同期の世代。一覧の読み込み全体
    /// (履歴 ID の取得と、その後の録画情報の取得) を通して保持し、
    /// 各取得の後と、画面へ反映する前に照合する。間に同期の
    /// 切り替えやアカウントの変更、接続先の変更 (ログインの失効を
    /// 伴う) があったら、その読み込みの結果は今の状態のものでは
    /// ないため反映しない。
    private var loadAuthGeneration = 0
    private var loadSyncGeneration = 0

    private func reloadHistory(preserveDepth: Bool = false) {
        guard !isLoading else {
            pendingReloadPreserveDepth = preserveDepth
            refreshControl.endRefreshing()
            return
        }
        guard WatchedHistorySync.isEnabled else {
            loadMoreSequence += 1
            setLoadingMore(false)
            historyIDs = []
            programs = []
            total = 0
            loadedPageCount = 0
            // 同期が効いていないときは、保留していた読み直しの要求も
            // ここではっきり捨てる (あとで古い要求が実行されないため)。
            pendingReloadPreserveDepth = nil
            statusLabel.text = Self.guidanceText
            tableView.reloadData()
            refreshControl.endRefreshing()
            return
        }
        failedLogoIDs.removeAll()
        isLoading = true
        // 読み直しが始まったら、進んでいた読み足しは無効にする
        // (古い結果が新しい一覧へ混ざらないため)。
        loadMoreSequence += 1
        setLoadingMore(false)
        loadAuthGeneration = SettingsStore.shared.authGeneration
        loadSyncGeneration = SettingsStore.shared.syncGeneration
        let targetPages = preserveDepth ? max(loadedPageCount, 1) : 1
        let savedOffsetY = preserveDepth ? tableView.contentOffset.y : nil
        Task { [weak self] in
            guard let self else { return }
            guard let ids = await WatchedHistorySync.historyVideoIDs() else {
                // 取れなかった理由が「取得の間に状態が変わって無効に
                // なった」のか「通信の失敗」なのかを区別する。無効化の
                // ときは失敗の表示を出さず、今の状態で読み直す
                // (同期が切れていれば案内になり、別のログインなら
                // その履歴が読み込まれる)。
                if SettingsStore.shared.authGeneration != self.loadAuthGeneration
                    || SettingsStore.shared.syncGeneration != self.loadSyncGeneration
                    || !WatchedHistorySync.isEnabled {
                    self.isLoading = false
                    self.refreshControl.endRefreshing()
                    let next = self.pendingReloadPreserveDepth ?? preserveDepth
                    self.pendingReloadPreserveDepth = nil
                    self.reloadHistory(preserveDepth: next)
                    return
                }
                self.statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。"
                self.finishLoadAndRunPendingReload()
                return
            }
            self.historyIDs = ids
            if ids.isEmpty {
                self.programs = []
                self.total = 0
                self.loadedPageCount = 0
                self.statusLabel.text = Self.emptyText
                self.tableView.reloadData()
                self.finishLoadAndRunPendingReload()
                return
            }
            await self.loadPages(upTo: targetPages, savedOffsetY: savedOffsetY)
        }
    }

    /// 読み込みの終了処理 (履歴 ID の取得で終わる経路用)。
    /// 保留していた読み直しの要求があれば、一度だけ取り出して
    /// 実行する。失敗や空の結果で終わる経路でも要求を取り残すと、
    /// あとの通常の読み込みの終わりに古い要求が実行されてしまう
    /// ため、どの終わり方でもここを通す。
    private func finishLoadAndRunPendingReload() {
        isLoading = false
        refreshControl.endRefreshing()
        // 変換の口の有無を確かめる (入口の出し分けの材料)。
        if let first = programs.first {
            Task {
                await OfflineDownloadManager.shared.probeAPIAvailability(videoID: first.id)
            }
        }
        // 画面を埋め切れていないときは、続きを読み足す。
        DispatchQueue.main.async { [weak self] in
            self?.loadMoreIfNeeded()
        }
        if let pending = pendingReloadPreserveDepth {
            pendingReloadPreserveDepth = nil
            reloadHistory(preserveDepth: pending)
        }
    }

    /// 読み込みが今の状態のまま有効か (ログイン・同期・接続先が
    /// 読み込み開始時点と同じで、履歴 ID の並びも差し替わっていないか)。
    private func isLoadValid(authGeneration: Int, syncGeneration: Int, ids: [Int]) -> Bool {
        WatchedHistorySync.isEnabled
            && SettingsStore.shared.authGeneration == authGeneration
            && SettingsStore.shared.syncGeneration == syncGeneration
            && historyIDs == ids
    }

    /// 読み込みの途中で状態が変わって、この読み込みが無効になった
    /// ときの後始末。結果は反映せず、今の状態で読み直す (同期が
    /// 切れていれば案内になり、別のログインならその履歴になる)。
    private func abandonLoad() {
        isLoading = false
        refreshControl.endRefreshing()
        let preserve = pendingReloadPreserveDepth ?? false
        pendingReloadPreserveDepth = nil
        reloadHistory(preserveDepth: preserve)
    }

    /// 履歴の ID の並びのまま、先頭から指定した刻みまでを続けて取り、
    /// 表示を丸ごと差し替える。途中の刻みが取れなかったときは、
    /// いま出ている表示をそのまま残す (失敗の文は、表示が空の
    /// ときだけ出す)。
    private func loadPages(upTo targetPages: Int, savedOffsetY: CGFloat?) async {
        // 取得の間に状態が変わっていたら、返ってきた番組は今の
        // 状態のものではないため、反映する前に照合する。
        let authAtStart = loadAuthGeneration
        let syncAtStart = loadSyncGeneration
        let idsAtStart = historyIDs
        do {
            var collected: [RecordedProgram] = []
            var seen = Set<Int>()
            var fetchedTotal = 0
            var lastFetchedPage = 0
            var page = 1
            while page <= targetPages {
                let response = try await APIClient.shared.fetchVideos(page: page, ids: idsAtStart)
                guard isLoadValid(authGeneration: authAtStart, syncGeneration: syncAtStart,
                                  ids: idsAtStart) else {
                    abandonLoad()
                    return
                }
                fetchedTotal = response.total
                lastFetchedPage = page
                for program in response.recorded_programs
                where seen.insert(program.id).inserted {
                    collected.append(program)
                }
                // 全件そろったか、刻みが空で返ってきたら、そこで止める
                // (履歴が減って目標の刻みが無くなっている場合)。
                if collected.count >= fetchedTotal
                    || response.recorded_programs.isEmpty { break }
                page += 1
            }
            total = fetchedTotal
            programs = collected
            loadedPageCount = lastFetchedPage
            // 履歴の ID はあるのに録画自体が残っていない場合は、空の表示にする。
            statusLabel.text = programs.isEmpty ? Self.emptyText : nil
            tableView.reloadData()
            if let savedOffsetY {
                restoreContentOffset(savedOffsetY)
            } else {
                tableView.setContentOffset(.zero, animated: false)
            }
        } catch {
            guard isLoadValid(authGeneration: authAtStart, syncGeneration: syncAtStart,
                              ids: idsAtStart) else {
                abandonLoad()
                return
            }
            if programs.isEmpty {
                statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。"
            }
        }
        finishLoadAndRunPendingReload()
    }

    /// スクロール位置の控え (ピクセル) を、収まる範囲に丸めて戻す。
    private func restoreContentOffset(_ offsetY: CGFloat) {
        tableView.layoutIfNeeded()
        let minY = -tableView.adjustedContentInset.top
        let maxY = max(
            tableView.contentSize.height - tableView.bounds.height
                + tableView.adjustedContentInset.bottom,
            minY)
        tableView.setContentOffset(
            CGPoint(x: tableView.contentOffset.x, y: min(max(offsetY, minY), maxY)),
            animated: false)
    }

    /// 続きがあるかどうか。全件数との差で決める。
    private var hasMoreToLoad: Bool {
        programs.count < total
    }

    /// 末尾近くまでスクロールしていたら、次の刻みを読み足す。
    /// 画面を埋め切れていない (スクロールできない) ときにも続きを
    /// 読み足して埋めるため、読み込みの完了側からも呼ばれる。
    private func loadMoreIfNeeded() {
        guard hasMoreToLoad, !isLoading, !isLoadingMore else { return }
        let distanceToBottom = tableView.contentSize.height
            - tableView.bounds.height - tableView.contentOffset.y
        guard distanceToBottom < max(tableView.bounds.height, 480) else { return }
        loadMore()
    }

    /// 次の刻みを読み足す。その間だけ末尾に読み込み中の印を出す。
    /// 失敗は静かに諦め、次に末尾へ来たときにまた試す。
    /// 読み足しの間にログイン・同期の状態が変わっていたら、結果は
    /// 反映せず、今の状態で読み直す (読み直しの作法と同じ)。
    private func loadMore() {
        loadMoreSequence += 1
        let sequence = loadMoreSequence
        let nextPage = loadedPageCount + 1
        let authAtStart = SettingsStore.shared.authGeneration
        let syncAtStart = SettingsStore.shared.syncGeneration
        let idsAtStart = historyIDs
        setLoadingMore(true)
        Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await APIClient.shared.fetchVideos(page: nextPage, ids: idsAtStart)
                // 読み足しの間に読み直しが始まっていたら、この結果は
                // 捨てる (読み直し側が末尾の表示も戻している)。
                guard sequence == self.loadMoreSequence else { return }
                guard self.isLoadValid(authGeneration: authAtStart, syncGeneration: syncAtStart,
                                       ids: idsAtStart) else {
                    self.setLoadingMore(false)
                    self.abandonLoad()
                    return
                }
                self.loadedPageCount = nextPage
                self.total = response.total
                // 読み足しの間に先頭へ新しい履歴が増えていると、刻みの
                // 境目がずれて同じ番組が重なることがあるため、ID で
                // 重なりを取り除く。
                let existing = Set(self.programs.map { $0.id })
                let fresh = response.recorded_programs.filter { !existing.contains($0.id) }
                let start = self.programs.count
                self.programs += fresh
                self.setLoadingMore(false)
                if !fresh.isEmpty {
                    self.appendContent(from: start)
                }
                // まだ画面を埋めていないときは、続けて読み足す。
                DispatchQueue.main.async { [weak self] in
                    self?.loadMoreIfNeeded()
                }
            } catch {
                guard sequence == self.loadMoreSequence else { return }
                guard self.isLoadValid(authGeneration: authAtStart, syncGeneration: syncAtStart,
                                       ids: idsAtStart) else {
                    self.setLoadingMore(false)
                    self.abandonLoad()
                    return
                }
                self.setLoadingMore(false)
            }
        }
    }

    /// 読み足した分だけ、行を差し込む (先頭からの読み直しでは使わない)。
    private func appendContent(from start: Int) {
        let end = programs.count
        guard start < end else { return }
        tableView.performBatchUpdates {
            tableView.insertRows(
                at: (start ..< end).map { IndexPath(row: $0, section: 0) },
                with: .none)
            if start > 0 {
                tableView.reloadRows(
                    at: [IndexPath(row: start - 1, section: 0)], with: .none)
            }
        }
    }

    /// 読み足しの状態を、末尾の表示へ反映する。
    private func setLoadingMore(_ loading: Bool) {
        guard isLoadingMore != loading else { return }
        isLoadingMore = loading
        if loading {
            loadMoreIndicator.startAnimating()
        } else {
            loadMoreIndicator.stopAnimating()
        }
        layoutLoadMoreFooter()
    }

    /// 末尾の読み足し表示の大きさを合わせる (テーブルの末尾は
    /// 枠の大きさで高さが決まるため)。
    private func layoutLoadMoreFooter() {
        let size = CGSize(
            width: tableView.bounds.width,
            height: isLoadingMore ? Self.loadMoreFooterHeight : 0)
        if loadMoreFooterView.frame.size != size {
            loadMoreFooterView.frame = CGRect(origin: .zero, size: size)
            tableView.tableFooterView = loadMoreFooterView
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        swipeDelete.reset()
        loadMoreIfNeeded()
    }

    /// 履歴が空のときの文 (Web 版の視聴履歴の空表示と同じ文面)。
    private static let emptyText =
        "まだ視聴履歴がありません。\n録画番組を30秒以上みると、視聴履歴に追加されます。"

    /// 同期が効いていないときの案内。状態 (未ログイン／同期オフ) で出し分ける。
    private static var guidanceText: String {
        if !SettingsStore.shared.isLoggedIn {
            return "視聴履歴を使うには、ログインが必要です。\n"
                + "アカウントの設定でログインして、「設定をデバイス間で同期する」をオンにしてください。\n"
                + "録画番組を30秒以上みると、視聴履歴に追加されます。"
        }
        return "視聴履歴を使うには、「設定をデバイス間で同期する」をオンにしてください。\n"
            + "アカウントの設定で切り替えられます。\n"
            + "録画番組を30秒以上みると、視聴履歴に追加されます。"
    }

    // MARK: - UITableViewDataSource

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        programs.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: CompactVideoCell.reuseID, for: indexPath) as! CompactVideoCell
        let program = programs[indexPath.row]
        cell.configure(with: program)
        cell.configureOfflineBadge(
            downloaded: OfflineVideoLibrary.shared.contains(videoID: program.id),
            phase: OfflineDownloadManager.shared.phase(for: program.id))
        // 「⋮」ボタン (録画一覧と同じ出し方)。
        cell.configureCardMenu { [weak self] in
            self?.cardMenu(for: program)
        }
        // カード上のボタンは出さない。以前は Web 版の視聴履歴画面に
        // 合わせて削除の絵のボタンを出し、押すと確認なしで履歴から
        // 外していたが、誤って押すとそのまま消えてしまうため外した。
        // 履歴から外す操作は、行の横滑り削除 (確認あり) だけにする。
        cell.configureMylistButton(style: nil)
        loadThumbnail(for: program, into: cell)
        if let channelID = program.channel?.id {
            if let cached = logoCache.object(forKey: channelID as NSString) {
                cell.setLogo(cached)
            } else {
                loadLogo(channelID: channelID, at: indexPath)
            }
        }
        return cell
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
            if let cell = self.tableView.cellForRow(at: indexPath) as? CompactVideoCell,
               self.programs.indices.contains(indexPath.row),
               self.programs[indexPath.row].channel?.id == channelID {
                cell.setLogo(image)
            }
        }
    }

    /// サムネイルをセルへ出す。端末に控えがあれば、その場でこのセルへ
    /// 即座に出す。セルが作り直されても、控えのある番組は仮の絵のままに
    /// ならない。控えが無いときだけサーバーへ取りに行く。
    private func loadThumbnail(for program: RecordedProgram, into cell: CompactVideoCell) {
        if let cached = thumbnailCache.object(forKey: NSNumber(value: program.id)) {
            cell.setThumbnail(cached)
            return
        }
        // ダウンロード済みの録画は、端末内のサムネイルを先に使う。
        if let record = OfflineVideoLibrary.shared.record(videoID: program.id),
           let url = OfflineVideoLibrary.shared.thumbnailURL(for: record),
           let data = try? Data(contentsOf: url),
           let image = UIImage(data: data) {
            thumbnailCache.setObject(image, forKey: NSNumber(value: program.id))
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
    private func applyThumbnail(_ image: UIImage, videoID: Int) {
        guard let row = thumbnailRow(videoID: videoID),
              let cell = tableView.cellForRow(at: IndexPath(row: row, section: 0)) as? CompactVideoCell,
              cell.thumbnailProgramID == videoID else { return }
        cell.setThumbnail(image)
    }

    /// いま表示しているデータの中で、その番組の行を探す。
    private func thumbnailRow(videoID: Int) -> Int? {
        programs.firstIndex { $0.id == videoID }
    }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard programs.indices.contains(indexPath.row) else { return }
        let program = programs[indexPath.row]
        // ダウンロード済みの録画は端末内の物を再生する (録画一覧と同じ)。
        if let record = OfflineVideoLibrary.shared.record(videoID: program.id) {
            let player = PlayerViewController(
                program: record.makeProgram(), offlineRecord: record)
            openRecordedPlayer(player)
            return
        }
        let player = PlayerViewController(program: program)
        openRecordedPlayer(player)
    }

    /// カードの「⋮」ボタンのメニュー。並びは録画一覧と同じ
    /// (Web 版のカードのメニューに寄せた並び)。視聴履歴から
    /// 外す操作は、行の横滑り削除の方へ一本化し、
    /// このメニューには出さない。
    /// 中身はボタンが押されるたびに作り直す。
    private func cardMenu(for program: RecordedProgram) -> UIMenu {
        var actions: [UIMenuElement] = []
        actions.append(UIAction(
            title: "録画ファイル情報を表示",
            image: UIImage.cardMenuIcon(named: "ic_menu_info", fallbackSystemName: "info.circle")
        ) { [weak self] _ in
            self?.presentRecordedFileInfo(program: program)
        })
        if !program.isRecording, (program.watched_ratio ?? 0) < 1 {
            actions.append(UIAction(
                title: "視聴済みにする",
                image: UIImage.cardMenuIcon(named: "ic_fluent_checkmark_circle_24_regular", fallbackSystemName: "checkmark.circle")
            ) { [weak self] _ in
                self?.markWatched(program: program)
            })
        }
        // ダウンロード (オフライン再生用)。口が無いサーバーでは出さない。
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
        return UIMenu(children: actions)
    }

    /// メタデータの再解析 (録画一覧と同じ)。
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
                    self.reloadHistory(preserveDepth: true)
                }
            } catch {
                progress.dismiss(animated: true) { [weak self] in
                    self?.showAlert(title: "メタデータの再解析に失敗しました。", message: nil)
                }
            }
        }
    }

    // MARK: - 番組への操作

    private func markWatched(program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.markWatched(videoID: program.id, duration: program.duration)
                self.reloadHistory(preserveDepth: true)
            } catch {
                self.showAlert(title: "視聴済みにできませんでした", message: nil)
            }
        }
    }

    private func toggleProtection(program: RecordedProgram) {
        guard SettingsStore.shared.isLoggedIn else {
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
                self.reloadHistory(preserveDepth: true)
            } catch let error as APIError {
                self.showAlert(title: error.protectionFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "保護を切り替えられませんでした", message: nil)
            }
        }
    }

    /// 視聴履歴から1件を外す。成功したら、読み足していた分まで
    /// 取り直して位置を保つ。
    private func removeFromHistory(program: RecordedProgram, onRemoved: (() -> Void)? = nil) {
        Task { [weak self] in
            guard let self else { return }
            if await WatchedHistorySync.removeEntry(videoID: program.id) {
                self.reloadHistory(preserveDepth: true)
                onRemoved?()
            } else {
                self.showAlert(title: "視聴履歴から削除できませんでした", message: nil)
            }
        }
    }

    /// 行の横滑りで、視聴履歴から外す。
    /// 左へ滑らせると右端から赤い削除の帯 (ゴミ箱の印) が出て、
    /// 最後まで滑らせるか、出た帯を押すと、まず確認を出す。
    /// 了承された場合だけ外し、外し終えたら下端に短い知らせを
    /// 出す。外す処理は removeFromHistory を使う。
    /// 帯の形は共用部品 (SwipeDeleteController) で、行の高さいっぱいに
    /// 広がる四角い形にそろえる。
    private func setupSwipeDelete() {
        swipeDelete.targetProvider = { [weak self] point in
            guard let self,
                  let indexPath = self.tableView.indexPathForRow(at: point),
                  self.programs.indices.contains(indexPath.row),
                  let cell = self.tableView.cellForRow(at: indexPath) as? SwipeDeleteBandCell
            else { return nil }
            return (indexPath.row, cell)
        }
        swipeDelete.onDelete = { [weak self] row in
            guard let self, self.programs.indices.contains(row) else { return }
            let program = self.programs[row]
            self.removeFromHistory(program: program) { [weak self] in
                self?.noticeView.show("視聴履歴から削除しました")
            }
        }
        swipeDelete.confirmBeforeDelete = { [weak self] row, respond in
            guard let self, self.programs.indices.contains(row) else {
                respond(false)
                return
            }
            self.confirmRemoveFromHistory(program: self.programs[row], respond: respond)
        }
        swipeDelete.install(on: tableView)
    }

    /// 横滑り削除の確認。視聴履歴から外す前に確認を出す。
    /// 選んだ結果は respond で返す。
    private func confirmRemoveFromHistory(
        program: RecordedProgram, respond: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(
            title: "視聴履歴から削除しますか？",
            message: "\(program.title)\n\n視聴履歴から外します。録画自体は削除されません。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in
            respond(false)
        })
        alert.addAction(UIAlertAction(title: "削除", style: .destructive) { _ in
            respond(true)
        })
        present(alert, animated: true)
    }

    private func showAlert(title: String, message: String?) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
