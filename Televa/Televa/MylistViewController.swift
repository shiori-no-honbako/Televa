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
/// - 並びは録画一覧と同じカード (VideoCell) で、30件ごとのページ分け、
///   ページ送りは一覧の上と下の両方に置く (録画一覧・視聴履歴と同じ)。
/// - カードを押すと再生画面へ移る。カードの「⋮」ボタンのメニューに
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
    /// 1ページの件数。サーバー側の固定値 (PAGE_SIZE = 30) に合わせる。
    private static let pageSize = 30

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

    private let backButton = RippleButton()
    /// 見出し帯。一覧まわりはこの帯の下端に留めて組むため保持する。
    private let headingBar = UIView()
    /// 見出し行 (件数と並び替えボタン)。視聴履歴には無い、マイリスト固有の行。
    private let sortRowView = UIView()
    private let countLabel = UILabel()
    private let sortButton = RippleButton()
    private let topPaginationView = PaginationView()
    /// 上のページ送りの高さ。番組が無いときは隠すだけでなく高さも畳む
    /// (帯状の空白が残らないように)。
    private var topPaginationHeightConstraint: NSLayoutConstraint?
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let bottomPaginationView = PaginationView()
    private var bottomPaginationFooter: UIView?
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()

    /// いまの並び替え (Web 版の既定と同じ「追加が新しい順」)。
    private var sortOrder: SortOrder = .addedDesc
    /// 並び替えに合わせて並べた、マイリストの録画番組の ID。
    /// ページ取得の元になる。
    private var mylistIDs: [Int] = []
    /// いま表示しているページの番組 (最大で pageSize 件)。
    private var programs: [RecordedProgram] = []
    /// 表示上の全件数 (サーバー応答の total。登録のうち実在する録画の件数)。
    private var total = 0
    private var currentPage = 1
    private var isLoading = false
    /// 明示的なページ送りの前に取り込んだ、操作したページ送りの
    /// 画面内位置の控え (録画一覧と同じ仕組み)。「ページ切り替え時に
    /// 先頭へ移動」がオフのときだけ取り込み、切り替えの反映で
    /// 一度だけ使って捨てる。
    private var pagerPositionAnchor: PagerPositionAnchor?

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

        topPaginationView.onPageSelected = { [weak self] pagination, page in
            self?.goToPage(page, from: pagination)
        }
        view.addSubview(topPaginationView)
        topPaginationView.translatesAutoresizingMaskIntoConstraints = false

        // 下のページ送りはテーブルの末尾に付ける (録画一覧と同じ)。
        bottomPaginationView.onPageSelected = { [weak self] pagination, page in
            self?.goToPage(page, from: pagination)
        }
        let footer = UIView()
        footer.addSubview(bottomPaginationView)
        bottomPaginationView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bottomPaginationView.topAnchor.constraint(equalTo: footer.topAnchor),
            bottomPaginationView.bottomAnchor.constraint(equalTo: footer.bottomAnchor),
            bottomPaginationView.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            bottomPaginationView.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
        ])
        bottomPaginationFooter = footer
        tableView.tableFooterView = footer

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
        view.addSubview(tableView)

        statusLabel.textAlignment = .center
        statusLabel.textColor = AppPalette.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        topPaginationHeightConstraint = topPaginationView.heightAnchor
            .constraint(equalToConstant: PaginationView.preferredHeight)
        NSLayoutConstraint.activate([
            topPaginationView.topAnchor.constraint(equalTo: sortRowView.bottomAnchor),
            topPaginationView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topPaginationView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topPaginationHeightConstraint!,
            tableView.topAnchor.constraint(equalTo: topPaginationView.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
        updatePagination()
        updateSortRow()
        offlineChangeObserver.handler = { [weak self] in
            guard let self, !self.programs.isEmpty else { return }
            if let visible = self.tableView.indexPathsForVisibleRows {
                self.tableView.reloadRows(at: visible, with: .none)
            }
        }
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

    /// 並び替えの切り替え。変えたら1ページ目から読み直す (Web 版と同じ)。
    private func changeSortOrder(_ order: SortOrder) {
        guard !isLoading, order != sortOrder else { return }
        sortOrder = order
        updateSortRow()
        reloadMylist(page: 1)
    }

    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // テーブルの末尾に付けたページ送りは、幅と高さをテーブル幅に
        // 合わせ直す (録画一覧と同じ)。
        guard let footer = bottomPaginationFooter else { return }
        let size = CGSize(width: tableView.bounds.width, height: PaginationView.preferredHeight)
        if footer.frame.size != size {
            footer.frame = CGRect(origin: .zero, size: size)
            tableView.tableFooterView = footer
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 見出し帯を自前で出すため、ナビゲーションバーは隠す
        // (視聴履歴の画面と同じ扱い)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        // 追加・削除が他の画面や Web 版であった場合に追いつくため、
        // 開くたびに1ページ目から読み直す。
        reloadMylist(page: 1)
        // 進捗バーの元になる視聴履歴の控えも、開くたびに取り直す。
        WatchedHistoryProgressStore.shared.refreshIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func refresh() {
        reloadMylist(page: 1)
    }

    // MARK: - 読み込み

    /// マイリストの登録を取り直してから、指定ページの番組を取る。
    /// 同期が効いていないときは通信せず、案内だけを出す。
    /// refreshSettings が false のときは、設定の取り直しをせず手元の現在値で
    /// 組み立てる (この画面で削除した直後用。削除の保存がサーバーへ届く前に
    /// 取り直すと、消したはずの登録が戻って見えるため)。
    /// 読み込み中に来た読み直しの控え (捨てず、終わったあとで行う)。
    private var pendingReload: (page: Int, refreshSettings: Bool)?

    private func reloadMylist(page: Int, refreshSettings: Bool = true) {
        guard !isLoading else {
            // 操作後の反映のための読み直しが、別の読み込み中というだけで
            // 捨てられて画面が古いまま残らないよう、控えておく。
            pendingReload = (page, refreshSettings)
            refreshControl.endRefreshing()
            return
        }
        // ページ送り以外の読み直しでは、ページ送りの位置の控えは
        // 使わない (残っていたら捨てる)。
        pagerPositionAnchor = nil
        guard SyncedSettingsStore.isSyncEnabled else {
            mylistIDs = []
            programs = []
            total = 0
            currentPage = 1
            statusLabel.text = Self.guidanceText
            tableView.reloadData()
            refreshControl.endRefreshing()
            updatePagination()
            updateSortRow()
            return
        }
        failedLogoIDs.removeAll()
        isLoading = true
        updatePagination()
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
                self.currentPage = 1
                self.statusLabel.text = Self.emptyText
                self.tableView.reloadData()
                self.isLoading = false
                self.refreshControl.endRefreshing()
                self.updatePagination()
                self.updateSortRow()
                return
            }
            await self.loadPage(page)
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

    /// 並べた ID のまま、指定ページの番組を取る。
    private func loadPage(_ page: Int) async {
        do {
            var response = try await APIClient.shared.fetchVideos(
                page: page, order: sortOrder.apiOrder, ids: mylistIDs)
            // 指定ページが総ページ数を超えていたら、最後のページを取り直す
            // (登録を消してページが無くなっている場合。録画一覧と同じ)。
            let lastPage = max(1, Int(ceil(Double(response.total) / Double(Self.pageSize))))
            if page > lastPage {
                response = try await APIClient.shared.fetchVideos(
                    page: lastPage, order: sortOrder.apiOrder, ids: mylistIDs)
                currentPage = lastPage
            } else {
                currentPage = page
            }
            total = response.total
            programs = response.recorded_programs
            // 登録はあるのに録画自体が残っていない場合は、空の表示にする。
            statusLabel.text = programs.isEmpty ? Self.emptyText : nil
            tableView.reloadData()
            // 変換の口の有無を確かめる (入口の出し分けの材料)。
            if let first = programs.first {
                Task {
                    await OfflineDownloadManager.shared.probeAPIAvailability(videoID: first.id)
                }
            }
            if let anchor = pagerPositionAnchor {
                // 明示的なページ送りで「先頭へ移動」がオフのときは、
                // 操作したページ送りが画面内の同じ位置に残るよう
                // スクロール位置を合わせる (録画一覧と同じ)。
                pagerPositionAnchor = nil
                anchor.restore(in: tableView)
            } else {
                tableView.setContentOffset(.zero, animated: false)
            }
        } catch {
            // 反映まで届かなかった控えは、ここで捨てる。
            pagerPositionAnchor = nil
            if programs.isEmpty {
                statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。"
            }
        }
        isLoading = false
        refreshControl.endRefreshing()
        updatePagination()
        updateSortRow()
        if let pending = pendingReload {
            pendingReload = nil
            reloadMylist(page: pending.page, refreshSettings: pending.refreshSettings)
        }
    }

    /// ページ送りから指定されたページへ移る。登録の並びは取り直さず、
    /// 取得済みの並びでページだけ取り直す。操作したページ送りも
    /// 受け取り、「先頭へ移動」がオフのときの位置合わせに使う。
    private func goToPage(_ page: Int, from paginationView: PaginationView) {
        guard page != currentPage, !isLoading, !mylistIDs.isEmpty else { return }
        // 「ページ切り替え時に先頭へ移動」がオフのときだけ、操作した
        // ページ送りの画面内位置を控える (録画一覧と同じ)。
        pagerPositionAnchor = SettingsStore.shared.scrollToTopOnPageChange
            ? nil
            : PagerPositionAnchor.capture(from: paginationView)
        isLoading = true
        updatePagination()
        Task { [weak self] in
            guard let self else { return }
            await self.loadPage(page)
        }
    }

    /// 総ページ数 (最低1)。
    private var totalPages: Int {
        max(1, Int(ceil(Double(total) / Double(Self.pageSize))))
    }

    /// 上下両方のページ送りに、いまのページ状態を反映する。
    private func updatePagination() {
        for pagination in [topPaginationView, bottomPaginationView] {
            pagination.update(currentPage: currentPage, totalPages: totalPages, isEnabled: !isLoading)
            // 録画一覧と同じく、番組が1件も無いときはページ送りを出さない。
            pagination.isHidden = total == 0
        }
        // 上のページ送りは、隠すときは高さも畳む。
        topPaginationHeightConstraint?.constant = total == 0 ? 0 : PaginationView.preferredHeight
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

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: VideoCell.reuseID, for: indexPath) as! VideoCell
        let program = programs[indexPath.row]
        cell.configure(with: program)
        // 一覧全体で1枚の面にする (Web 版の組み方)。
        cell.configureGroupPosition(
            VideoCell.groupPosition(row: indexPath.row, count: programs.count))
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
            if let cell = self.tableView.cellForRow(at: indexPath) as? VideoCell,
               self.programs.indices.contains(indexPath.row),
               self.programs[indexPath.row].channel?.id == channelID {
                cell.setLogo(image)
            }
        }
    }

    /// サムネイルをセルへ出す。端末に控えがあれば、その場でこのセルへ
    /// 即座に出す。セルが作り直されても、控えのある番組は仮の絵のままに
    /// ならない。控えが無いときだけサーバーへ取りに行く。
    private func loadThumbnail(for program: RecordedProgram, into cell: VideoCell) {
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
              let cell = tableView.cellForRow(at: IndexPath(row: row, section: 0)) as? VideoCell,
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
                    self.reloadMylist(page: self.currentPage)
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
                self.reloadMylist(page: self.currentPage)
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
                self.reloadMylist(page: self.currentPage)
            } catch let error as APIError {
                self.showAlert(title: error.protectionFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "保護を切り替えられませんでした", message: nil)
            }
        }
    }

    /// マイリストから1件を外す。切り替えは SyncedSettings 側の手順
    /// (送る直前に最新を取得して、触る項目だけ差し替えて送る) に乗る。
    /// 成功したら、いまのページを取り直す (ページ自体が無くなっていたら
    /// 最後のページに落ちる)。
    private func removeFromMylist(program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            // 他の画面や Web 版での変更に追いついてから切り替える
            // (古い控えで切り替えると、別の登録を巻き戻しかねないため)。
            _ = await SyncedSettingsStore.shared.refreshFromServer()
            SyncedSettingsStore.shared.toggleMylist(videoID: program.id)
            self.reloadMylist(page: self.currentPage, refreshSettings: false)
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
