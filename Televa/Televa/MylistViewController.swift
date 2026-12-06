import UIKit

/// マイリストの画面。マイページの「マイリスト」の入口から開く。
///
/// 本家 Web 版のマイリスト (views/Mylist.vue) と同じ作り:
/// - 実体は利用者設定の mylist (Web 版と共通で、世帯で共有される)。
///   アプリで表示するのは録画番組の登録だけ (シリーズの登録は表示しないが、
///   保存のときに落とさない。SyncedSettings 側の読み書きで保持される)。
/// - 並び替えは4種 (追加が新しい順／古い順、録画が新しい順／古い順)。
///   追加順のときは、登録の並びを保つ取り方 (order=ids) でサーバーから取り、
///   録画順のときは、登録済みの番号の範囲内で録画日時の順に並べ替えて取る
///   (Web 版と同じ取り方)。
/// - 並びは細い行 (CompactVideoCell) で、30件の刻みで取り、
///   末尾近くまでスクロールすると次の刻みを自動で読み足す
///   (録画一覧と同じ。視聴履歴も同じ形)。
/// - 行を押すと再生画面へ移る。行の「⋮」ボタンのメニューに
///   「マイリストから削除」を置く。録画一覧と同じ「録画ファイル情報を
///   表示」「視聴済みにする」「保護する／外す」(拡張版だけ) も一緒に出す。
///
/// マイリストは、ログイン中かつ「設定をデバイス間で同期する」がオンのとき
/// だけ働く (視聴履歴と揃えた扱い)。その条件を満たさないときは一覧の代わりに
/// 案内を出す。端末だけに残す控えは持たない (Web 版と二重管理にしないため)。
///
/// 見出し帯は視聴履歴の画面と同じ形: 高さ 60px・地は background-lighten-1、
/// 左端は矢印だけの戻るボタン、ページ名 22px。端からの横スワイプでも戻れる。
final class MylistViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    /// 並び替えの種類 (Web 版の MylistSortOrder と同じ4種)。
    private enum SortOrder: CaseIterable {
        case addedDesc
        case addedAsc
        case recordedDesc
        case recordedAsc

        /// 画面に出す名前 (Web 版の選択肢と同じ文面)。
        var title: String {
            switch self {
            case .addedDesc: return "追加が新しい順"
            case .addedAsc: return "追加が古い順"
            case .recordedDesc: return "録画が新しい順"
            case .recordedAsc: return "録画が古い順"
            }
        }

        /// サーバーへ渡す並び順の指定。追加順は登録の並びを保つ "ids"、
        /// 録画順は録画日時の "desc" / "asc"。
        var apiOrder: String {
            switch self {
            case .addedDesc, .addedAsc: return "ids"
            case .recordedDesc: return "desc"
            case .recordedAsc: return "asc"
            }
        }
    }

    /// 末尾の読み足し表示の高さ。読み足している間だけ出し、
    /// それ以外は 0 で場所を取らない (録画一覧と同じ)。
    private static let loadMoreFooterHeight: CGFloat = 44

    private let backButton = RippleButton()
    /// 見出し帯。一覧まわりはこの帯の下端に留めて組むため保持する。
    private let headingBar = UIView()
    /// 見出し行 (件数と並び替えボタン)。視聴履歴には無い、マイリスト固有の行。
    private let sortRowView = UIView()
    private let countLabel = UILabel()
    private let sortButton = RippleButton()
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

    /// いまの並び替え (Web 版の既定と同じ「追加が新しい順」)。
    private var sortOrder: SortOrder = .addedDesc
    /// 並び替えに合わせて並べた、マイリストの録画番組の ID。
    /// 刻み取得の元になる。
    private var mylistIDs: [Int] = []
    /// 表示している番組 (先頭から、読み足した分まで)。
    private var programs: [RecordedProgram] = []
    /// 表示上の全件数 (サーバー応答の total。登録のうち実在する録画の件数)。
    private var total = 0
    /// 読み込み済みの刻みの数 (先頭から何刻み目まで取り込んだか)。
    private var loadedPageCount = 0
    private var isLoading = false
    /// 末尾への読み足しが進んでいるか。
    private var isLoadingMore = false
    /// 読み足しの世代。読み直し (並び替えの変更など) のたびに進め、
    /// 古い読み足しの結果を捨てるために使う。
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
        title = "マイリスト"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        buildHeadingBar()
        buildSortRow()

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
            tableView.topAnchor.constraint(equalTo: sortRowView.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
        updateSortRow()
        offlineChangeObserver.handler = { [weak self] in
            guard let self, !self.programs.isEmpty else { return }
            if let visible = self.tableView.indexPathsForVisibleRows {
                self.tableView.reloadRows(at: visible, with: .none)
            }
        }
        noticeView.install(in: view)
        setupSwipeDelete()
    }

    /// 見出し帯 (視聴履歴の画面と同じ形)。
    private func buildHeadingBar() {
        // 見出しは帯の地を敷かず、画面の地 (黒) へそのまま載せる。
        headingBar.backgroundColor = .clear
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        let headingLabel = UILabel()
        headingLabel.text = "マイリスト"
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

    /// 見出し行 (左に件数、右端に並び替えボタン)。録画一覧の見出し行と
    /// フィルタボタンの形に寄せてある。
    private func buildSortRow() {
        countLabel.font = .scaledSystemFont(ofSize: 13)
        countLabel.textColor = AppPalette.metaText
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        sortRowView.addSubview(countLabel)
        sortButton.titleLabel?.font = .scaledSystemFont(ofSize: 13)
        sortButton.setTitleColor(AppPalette.text, for: .normal)
        sortButton.setImage(
            UIImage(systemName: "arrow.up.arrow.down")?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        sortButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 12, bottom: 5, right: 12)
        sortButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        sortButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 3, bottom: 0, right: -3)
        sortButton.layer.cornerRadius = 14
        sortButton.layer.borderWidth = 1
        sortButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        // 並び替えの選択は、下から出る一覧シートで行う
        // (YouTube の再生リストの並び替えと同じ形)。
        sortButton.addTarget(self, action: #selector(sortButtonTapped), for: .touchUpInside)
        sortButton.translatesAutoresizingMaskIntoConstraints = false
        sortRowView.addSubview(sortButton)
        sortRowView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sortRowView)
        NSLayoutConstraint.activate([
            sortRowView.topAnchor.constraint(equalTo: headingBar.bottomAnchor),
            sortRowView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sortRowView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sortRowView.heightAnchor.constraint(equalToConstant: 44),
            countLabel.leadingAnchor.constraint(equalTo: sortRowView.leadingAnchor, constant: 16),
            countLabel.centerYAnchor.constraint(equalTo: sortRowView.centerYAnchor),
            sortButton.trailingAnchor.constraint(equalTo: sortRowView.trailingAnchor, constant: -16),
            sortButton.centerYAnchor.constraint(equalTo: sortRowView.centerYAnchor),
        ])
    }

    /// 件数と並び替えボタンの表示を、いまの状態に合わせる。
    private func updateSortRow() {
        countLabel.text = total > 0 ? "\(total)件" : ""
        sortButton.setTitle(sortOrder.title, for: .normal)
    }

    /// 並び替えボタンを押したら、下から一覧シートを出して
    /// 選ばせる。現在の選択にはチェック印が付く。
    @objc private func sortButtonTapped() {
        let orders = SortOrder.allCases
        let sheet = OptionSheetViewController(
            title: "並び替え",
            options: orders.map { $0.title },
            selectedIndex: orders.firstIndex(of: sortOrder) ?? 0
        ) { [weak self] index in
            self?.changeSortOrder(orders[index])
        }
        present(sheet, animated: true)
    }

    /// 並び替えの切り替え。変えたら先頭から読み直す (Web 版と同じ)。
    private func changeSortOrder(_ order: SortOrder) {
        guard !isLoading, order != sortOrder else { return }
        sortOrder = order
        updateSortRow()
        reloadMylist()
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
        // (視聴履歴の画面と同じ扱い)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        // 追加・削除が他の画面や Web 版であった場合に追いつくため、
        // 開くたびに先頭から読み直す。
        reloadMylist()
        // 進捗バーの元になる視聴履歴の控えも、開くたびに取り直す。
        WatchedHistoryProgressStore.shared.refreshIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func refresh() {
        reloadMylist()
    }

    // MARK: - 読み込み

    /// マイリストの登録を取り直してから、先頭の刻みの番組を取る。
    /// 同期が効いていないときは通信せず、案内だけを出す。
    /// refreshSettings が false のときは、設定の取り直しをせず手元の現在値で
    /// 組み立てる (この画面で削除した直後用。削除の保存がサーバーへ届く前に
    /// 取り直すと、消したはずの登録が戻って見えるため)。
    /// preserveDepth が true のときは、読み足していた分まで取り直して
    /// スクロール位置も保つ (番組への操作のあとの反映用)。
    /// 読み込み中に来た読み直しの控え (捨てず、終わったあとで行う)。
    private var pendingReload: (refreshSettings: Bool, preserveDepth: Bool)?

    private func reloadMylist(refreshSettings: Bool = true, preserveDepth: Bool = false) {
        guard !isLoading else {
            // 操作後の反映のための読み直しが、別の読み込み中というだけで
            // 捨てられて画面が古いまま残らないよう、控えておく。
            pendingReload = (refreshSettings, preserveDepth)
            refreshControl.endRefreshing()
            return
        }
        guard SyncedSettingsStore.isSyncEnabled else {
            loadMoreSequence += 1
            setLoadingMore(false)
            mylistIDs = []
            programs = []
            total = 0
            loadedPageCount = 0
            statusLabel.text = Self.guidanceText
            tableView.reloadData()
            refreshControl.endRefreshing()
            updateSortRow()
            return
        }
        failedLogoIDs.removeAll()
        isLoading = true
        // 読み直しが始まったら、進んでいた読み足しは無効にする
        // (古い結果が新しい一覧へ混ざらないため)。
        loadMoreSequence += 1
        setLoadingMore(false)
        let targetPages = preserveDepth ? max(loadedPageCount, 1) : 1
        let savedOffsetY = preserveDepth ? tableView.contentOffset.y : nil
        Task { [weak self] in
            guard let self else { return }
            // サーバー側の最新を取り込んでから、登録の並びを組み立てる
            // (取り込みに失敗しても、手元の値で表示は続ける)。
            if refreshSettings {
                _ = await SyncedSettingsStore.shared.refreshFromServer()
            }
            let entries = SyncedSettingsStore.shared.current.mylist
                .filter { $0.isRecordedProgram }
            self.mylistIDs = Self.sortedIDs(entries: entries, sortOrder: self.sortOrder)
            if self.mylistIDs.isEmpty {
                self.programs = []
                self.total = 0
                self.loadedPageCount = 0
                self.statusLabel.text = Self.emptyText
                self.tableView.reloadData()
                self.finishReload()
                return
            }
            await self.loadPages(upTo: targetPages, savedOffsetY: savedOffsetY)
        }
    }

    /// 読み直しの終了処理。どの経路で終わってもここを通し、
    /// 控えていた読み直しがあれば一度だけ取り出して実行する。
    private func finishReload() {
        isLoading = false
        refreshControl.endRefreshing()
        updateSortRow()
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
        if let pending = pendingReload {
            pendingReload = nil
            reloadMylist(
                refreshSettings: pending.refreshSettings,
                preserveDepth: pending.preserveDepth)
        }
    }

    /// 登録の並びを、いまの並び替えに合わせて番組 ID の並びにする。
    /// 録画順のときは、Web 版と同じく追加の新しい順で渡し、
    /// 並べ替え自体はサーバー側に任せる。
    private static func sortedIDs(entries: [MylistEntry], sortOrder: SortOrder) -> [Int] {
        switch sortOrder {
        case .addedDesc, .recordedDesc, .recordedAsc:
            return entries.sorted { $0.createdAt > $1.createdAt }.map { $0.id }
        case .addedAsc:
            return entries.sorted { $0.createdAt < $1.createdAt }.map { $0.id }
        }
    }

    /// 並べた ID のまま、先頭から指定した刻みまでを続けて取り、
    /// 表示を丸ごと差し替える。途中の刻みが取れなかったときは、
    /// いま出ている表示をそのまま残す (失敗の文は、表示が空の
    /// ときだけ出す)。
    private func loadPages(upTo targetPages: Int, savedOffsetY: CGFloat?) async {
        do {
            var collected: [RecordedProgram] = []
            var seen = Set<Int>()
            var fetchedTotal = 0
            var lastFetchedPage = 0
            var page = 1
            while page <= targetPages {
                let response = try await APIClient.shared.fetchVideos(
                    page: page, order: sortOrder.apiOrder, ids: mylistIDs)
                fetchedTotal = response.total
                lastFetchedPage = page
                for program in response.recorded_programs
                where seen.insert(program.id).inserted {
                    collected.append(program)
                }
                // 全件そろったか、刻みが空で返ってきたら、そこで止める
                // (登録が減って目標の刻みが無くなっている場合)。
                if collected.count >= fetchedTotal
                    || response.recorded_programs.isEmpty { break }
                page += 1
            }
            total = fetchedTotal
            programs = collected
            loadedPageCount = lastFetchedPage
            // 登録はあるのに録画自体が残っていない場合は、空の表示にする。
            statusLabel.text = programs.isEmpty ? Self.emptyText : nil
            tableView.reloadData()
            if let savedOffsetY {
                restoreContentOffset(savedOffsetY)
            } else {
                tableView.setContentOffset(.zero, animated: false)
            }
        } catch {
            if programs.isEmpty {
                statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。"
            }
        }
        finishReload()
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
    private func loadMore() {
        loadMoreSequence += 1
        let sequence = loadMoreSequence
        let nextPage = loadedPageCount + 1
        let idsAtStart = mylistIDs
        setLoadingMore(true)
        Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await APIClient.shared.fetchVideos(
                    page: nextPage, order: self.sortOrder.apiOrder, ids: idsAtStart)
                // 読み足しの間に読み直しが始まっていたら、この結果は
                // 捨てる (読み直し側が末尾の表示も戻している)。
                guard sequence == self.loadMoreSequence,
                      self.mylistIDs == idsAtStart else { return }
                self.loadedPageCount = nextPage
                self.total = response.total
                // 読み足しの間に先頭へ新しい登録が増えていると、刻みの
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

    /// マイリストが空のときの文 (Web 版のマイリストの空表示に、
    /// アプリの入り口の形を合わせたもの)。
    private static let emptyText =
        "あとで観たい番組をマイリストに保存できます。\n"
        + "録画番組のカードの「⋮」ボタンや再生画面のボタンから、番組をマイリストに追加できます。"

    /// 同期が効いていないときの案内。状態 (未ログイン／同期オフ) で出し分ける。
    private static var guidanceText: String {
        if !SettingsStore.shared.isLoggedIn {
            return "マイリストを使うには、ログインが必要です。\n"
                + "アカウントの設定でログインして、「設定をデバイス間で同期する」をオンにしてください。"
        }
        return "マイリストを使うには、「設定をデバイス間で同期する」をオンにしてください。\n"
            + "アカウントの設定で切り替えられます。"
    }

    // MARK: - UITableViewDataSource

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        programs.count
    }

    /// 行の横滑りで、マイリストから外す。
    /// 左へ滑らせると右端から赤い削除の帯 (ゴミ箱の印) が出て、
    /// 最後まで滑らせるか、出た帯を押すと、まず確認を出す。
    /// 了承された場合だけ外し、外したら下端に短い知らせを出す。
    /// 外す処理自体は、カード上のボタンと同じ手順
    /// (removeFromMylist) を使う。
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
            self.removeFromMylist(program: program)
            self.noticeView.show("マイリストから削除しました")
        }
        swipeDelete.confirmBeforeDelete = { [weak self] row, respond in
            guard let self, self.programs.indices.contains(row) else {
                respond(false)
                return
            }
            self.confirmRemoveFromMylist(program: self.programs[row], respond: respond)
        }
        swipeDelete.install(on: tableView)
    }

    /// 横滑り削除の確認。マイリストから外す前に確認を出す。
    /// 選んだ結果は respond で返す。
    private func confirmRemoveFromMylist(
        program: RecordedProgram, respond: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(
            title: "マイリストから削除しますか？",
            message: "\(program.title)\n\nマイリストから外します。録画自体は削除されません。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in
            respond(false)
        })
        alert.addAction(UIAlertAction(title: "削除", style: .destructive) { _ in
            respond(true)
        })
        present(alert, animated: true)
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
        // カード上のボタンは、Web 版のマイリスト画面と同じく
        // 削除の絵でマイリストから外す働きにする。
        cell.configureMylistButton(
            style: .remove(accessibilityLabel: "マイリストから削除する"),
            onTap: { [weak self] in self?.removeFromMylist(program: program) })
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
    /// (Web 版のカードのメニューに寄せた並び)。マイリストから
    /// 外す操作は、Web 版と同じくカード上のボタンの方へ一本化し、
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
                    self.reloadMylist(preserveDepth: true)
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
                self.reloadMylist(preserveDepth: true)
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
                self.reloadMylist(preserveDepth: true)
            } catch let error as APIError {
                self.showAlert(title: error.protectionFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "保護を切り替えられませんでした", message: nil)
            }
        }
    }

    /// マイリストから1件を外す。切り替えは SyncedSettings 側の手順
    /// (送る直前に最新を取得して、触る項目だけ差し替えて送る) に乗る。
    /// 成功したら、読み足していた分まで取り直して位置を保つ。
    private func removeFromMylist(program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            // 他の画面や Web 版での変更に追いついてから切り替える
            // (古い控えで切り替えると、別の登録を巻き戻しかねないため)。
            _ = await SyncedSettingsStore.shared.refreshFromServer()
            SyncedSettingsStore.shared.toggleMylist(videoID: program.id)
            self.reloadMylist(refreshSettings: false, preserveDepth: true)
        }
    }

    private func showAlert(title: String, message: String?) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

/// 下から出る選択肢の一覧シート (YouTube の再生リストの
/// 並び替えと同じ形)。現在の選択の左にチェック印が付く。
/// カードの外側を触ると閉じる。選ぶと閉じてから知らせる。
final class OptionSheetViewController: UIViewController {
    private let sheetTitle: String
    private let options: [String]
    private let selectedIndex: Int
    private let onSelect: (Int) -> Void
    private let cardView = UIView()

    init(title: String, options: [String], selectedIndex: Int,
         onSelect: @escaping (Int) -> Void) {
        self.sheetTitle = title
        self.options = options
        self.selectedIndex = selectedIndex
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        // 背面の暗い部分を触ると閉じる。受け口は背面専用の
        // ビューにだけ付け、カードの中身のタップと競合させない。
        let dimView = UIView()
        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        dimView.translatesAutoresizingMaskIntoConstraints = false
        dimView.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(dismissSheet)))
        view.addSubview(dimView)

        cardView.backgroundColor = AppPalette.panel
        cardView.layer.cornerRadius = 12
        cardView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        cardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cardView)

        let titleLabel = UILabel()
        titleLabel.text = sheetTitle
        titleLabel.font = .scaledSystemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(titleLabel)

        let rowsStack = UIStackView()
        rowsStack.axis = .vertical
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(rowsStack)
        for (index, option) in options.enumerated() {
            rowsStack.addArrangedSubview(makeRow(index: index, title: option))
        }

        NSLayoutConstraint.activate([
            dimView.topAnchor.constraint(equalTo: view.topAnchor),
            dimView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dimView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dimView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            cardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            titleLabel.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -16),
            rowsStack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            rowsStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            rowsStack.bottomAnchor.constraint(
                equalTo: cardView.safeAreaLayoutGuide.bottomAnchor, constant: -8),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // カードは下からせり上がる (背面の暗転は遷移側に任せる)。
        cardView.transform = CGAffineTransform(translationX: 0, y: cardView.bounds.height)
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.curveEaseOut]) {
            self.cardView.transform = .identity
        }
    }

    private func makeRow(index: Int, title: String) -> UIControl {
        let row = UIControl()
        row.tag = index
        row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
        row.translatesAutoresizingMaskIntoConstraints = false
        let checkView = UIImageView(
            image: index == selectedIndex
                ? UIImage(systemName: "checkmark")?
                    .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal)
                : nil)
        checkView.contentMode = .center
        checkView.translatesAutoresizingMaskIntoConstraints = false
        let label = UILabel()
        label.text = title
        label.font = .scaledSystemFont(ofSize: 15)
        label.textColor = AppPalette.text
        label.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(checkView)
        row.addSubview(label)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 52),
            checkView.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 8),
            checkView.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            checkView.widthAnchor.constraint(equalToConstant: 32),
            label.leadingAnchor.constraint(equalTo: checkView.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            label.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    @objc private func rowTapped(_ sender: UIControl) {
        let index = sender.tag
        dismiss(animated: true) { [weak self] in
            self?.onSelect(index)
        }
    }

    @objc private func dismissSheet() {
        dismiss(animated: true)
    }
}
