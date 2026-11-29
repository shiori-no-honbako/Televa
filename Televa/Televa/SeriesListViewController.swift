import UIKit

/// シリーズの一覧。録画ホームの「シリーズ」の区切りの
/// 「もっと見る」から開く。
/// 見出し行は録画一覧と同じ寸法で組む。取り方は録画一覧と同じく
/// 刻みごとで、末尾近くまでスクロールすると次の刻みを自動で
/// 読み足す。
/// 並びは受け口の既定 (新しい順) のまま受け取り、アプリ側では
/// 並べ替えない (本家の Series.ts も既定のまま呼ぶだけ)。
final class SeriesListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    /// 末尾の読み足し表示の高さ。読み足している間だけ出し、
    /// それ以外は 0 で場所を取らない (録画一覧と同じ)。
    private static let loadMoreFooterHeight: CGFloat = 44

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let headContainerView = UIView()
    private let countLabel = UILabel()
    /// 末尾の読み足し表示 (読み込み中の印)。テーブルの末尾に付け、
    /// 読み足していないときは高さ 0 で場所を取らない。
    private let loadMoreFooterView = UIView()
    private let loadMoreIndicator = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()

    private var seriesList: [SeriesInfo] = []
    private var total = 0
    /// 読み込み済みの刻みの数 (先頭から何刻み目まで取り込んだか)。
    private var loadedPageCount = 0
    /// サーバー側の刻みが尽きた (空で返ってきた) ら立てる。
    /// 全件数と表示件数が食い違う場合に、読み足しを繰り返さないため。
    private var reachedEnd = false
    private var isLoading = false
    /// 末尾への読み足しが進んでいるか。
    private var isLoadingMore = false
    /// 読み込みの世代。読み直しのたびに進め、古い読み込み・
    /// 読み足しの結果を捨てるために使う。
    private var loadGeneration = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "シリーズ"
        view.backgroundColor = AppPalette.background

        // 見出し行 (録画一覧と同じ: 22px 太字の題名と、14px の件数)。
        let titleLabel = UILabel()
        titleLabel.text = "シリーズ"
        titleLabel.font = .scaledSystemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = .scaledSystemFont(ofSize: 14)
        countLabel.textColor = AppPalette.metaText
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        headContainerView.addSubview(titleLabel)
        headContainerView.addSubview(countLabel)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: headContainerView.leadingAnchor, constant: 16),
            titleLabel.topAnchor.constraint(equalTo: headContainerView.topAnchor),
            titleLabel.heightAnchor.constraint(equalToConstant: 54),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 12),
            countLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            countLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: headContainerView.trailingAnchor, constant: -16),
        ])
        headContainerView.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 54)
        tableView.tableHeaderView = headContainerView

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
        tableView.register(SeriesRowCell.self, forCellReuseIdentifier: SeriesRowCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 100
        tableView.backgroundColor = AppPalette.background
        tableView.separatorStyle = .none
        tableView.contentInset.bottom = 10
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(refreshPulled), for: .valueChanged)
        tableView.refreshControl = refresh

        statusLabel.textAlignment = .center
        statusLabel.textColor = AppPalette.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])

        loadFirstPage()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = tableView.bounds.width
        if width > 0, headContainerView.frame.width != width {
            headContainerView.frame.size.width = width
            tableView.tableHeaderView = headContainerView
        }
        // テーブルの末尾に付けた読み足し表示は、幅と高さを
        // テーブル幅と読み足し中かどうかに合わせ直す。
        layoutLoadMoreFooter()
    }

    @objc private func refreshPulled() {
        loadFirstPage()
    }

    /// 先頭の刻みを取り直して、表示を丸ごと差し替える。
    /// 取得できないときは、いま出ている一覧はそのまま残す。
    private func loadFirstPage() {
        guard !isLoading else { return }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        // 読み直しが始まったら、進んでいた読み足しは無効にする
        // (古い結果が新しい一覧へ混ざらないため)。
        setLoadingMore(false)
        Task { [weak self] in
            guard let self else { return }
            let response = await APIClient.shared.fetchSeriesList(page: 1)
            guard generation == self.loadGeneration else { return }
            self.isLoading = false
            self.tableView.refreshControl?.endRefreshing()
            if let response {
                self.seriesList = response.series_list
                self.total = response.total
                self.loadedPageCount = 1
                self.reachedEnd = response.series_list.isEmpty
                    || response.series_list.count >= response.total
                self.countLabel.text = "\(self.total)件"
                self.statusLabel.text = self.total == 0 ? "シリーズがありません。" : nil
                self.tableView.reloadData()
                self.tableView.setContentOffset(.zero, animated: false)
            } else {
                self.statusLabel.text = self.seriesList.isEmpty
                    ? "読み込めませんでした。\n接続先とネットワークを確認してください。"
                    : nil
            }
            // 画面を埋め切れていないときは、続きを読み足す。
            DispatchQueue.main.async { [weak self] in
                self?.loadMoreIfNeeded()
            }
        }
    }

    /// 続きがあるかどうか。全件数との差で決め、刻みが空で
    /// 返ってきたら打ち切る。
    private var hasMoreToLoad: Bool {
        !reachedEnd && seriesList.count < total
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
        let generation = loadGeneration
        let nextPage = loadedPageCount + 1
        setLoadingMore(true)
        Task { [weak self] in
            guard let self else { return }
            let response = await APIClient.shared.fetchSeriesList(page: nextPage)
            // 読み足しの間に読み直しが始まっていたら、この結果は
            // 捨てる (読み直し側が末尾の表示も戻している)。
            guard generation == self.loadGeneration else { return }
            self.setLoadingMore(false)
            guard let response else { return }
            self.loadedPageCount = nextPage
            self.total = response.total
            if response.series_list.isEmpty {
                self.reachedEnd = true
                return
            }
            // 読み足しの間に並びがずれて同じシリーズが重なることが
            // あるため、ID で重なりを取り除く。
            let existing = Set(self.seriesList.map { $0.id })
            let fresh = response.series_list.filter { !existing.contains($0.id) }
            let start = self.seriesList.count
            self.seriesList += fresh
            if self.seriesList.count >= self.total {
                self.reachedEnd = true
            }
            if !fresh.isEmpty {
                self.appendContent(from: start)
            }
            // まだ画面を埋めていないときは、続けて読み足す。
            DispatchQueue.main.async { [weak self] in
                self?.loadMoreIfNeeded()
            }
        }
    }

    /// 読み足した分だけ、行を差し込む (先頭からの読み直しでは
    /// 使わない)。直前まで末尾だった行は、まとまりの位置 (角丸の
    /// 付き方) が変わるため、合わせて出し直す。
    private func appendContent(from start: Int) {
        let end = seriesList.count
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
        loadMoreIfNeeded()
    }

    // MARK: - テーブル

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        seriesList.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: SeriesRowCell.reuseID, for: indexPath) as? SeriesRowCell,
            seriesList.indices.contains(indexPath.row) else {
            return UITableViewCell()
        }
        cell.configure(with: seriesList[indexPath.row])
        cell.configureGroupPosition(VideoCell.groupPosition(row: indexPath.row, count: seriesList.count))
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard seriesList.indices.contains(indexPath.row) else { return }
        navigationController?.pushViewController(
            SeriesDetailViewController(seriesID: seriesList[indexPath.row].id), animated: true)
    }
}
