import UIKit

/// シリーズの一覧。録画ホームの「シリーズ」の区切りの
/// 「もっと見る」から開く。
/// 見出し行・面・ページ送りは録画一覧と同じ部品と寸法で組む。
/// 並びは受け口の既定 (新しい順) のまま受け取り、アプリ側では
/// 並べ替えない (本家の Series.ts も既定のまま呼ぶだけ)。
final class SeriesListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let headContainerView = UIView()
    private let countLabel = UILabel()
    private let topPaginationView = PaginationView()
    private let bottomPaginationView = PaginationView()
    private var bottomPaginationFooter: UIView?
    private let statusLabel = UILabel()

    private var seriesList: [SeriesInfo] = []
    private var total = 0
    private var currentPage = 1
    /// 1ページの件数はサーバー側の決まりで、応答からは分からない。
    /// 最初のページの件数から覚えて、総ページ数を出す。
    private var learnedPageSize = 30
    private var isLoading = false
    private var loadGeneration = 0

    private var totalPages: Int {
        guard total > 0, learnedPageSize > 0 else { return 1 }
        return max(1, (total + learnedPageSize - 1) / learnedPageSize)
    }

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
        topPaginationView.onPageSelected = { [weak self] pagination, page in
            self?.goToPage(page, from: pagination)
        }
        topPaginationView.translatesAutoresizingMaskIntoConstraints = false
        headContainerView.addSubview(topPaginationView)
        NSLayoutConstraint.activate([
            topPaginationView.topAnchor.constraint(
                equalTo: headContainerView.topAnchor, constant: 54),
            topPaginationView.leadingAnchor.constraint(equalTo: headContainerView.leadingAnchor),
            topPaginationView.trailingAnchor.constraint(equalTo: headContainerView.trailingAnchor),
            topPaginationView.heightAnchor.constraint(equalToConstant: PaginationView.preferredHeight),
        ])
        headContainerView.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 110)
        tableView.tableHeaderView = headContainerView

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

        loadPage(1)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = tableView.bounds.width
        if width > 0, headContainerView.frame.width != width {
            headContainerView.frame.size.width = width
            tableView.tableHeaderView = headContainerView
        }
        if width > 0, let footer = bottomPaginationFooter,
           footer.frame.width != width || footer.frame.height != PaginationView.preferredHeight {
            footer.frame = CGRect(x: 0, y: 0, width: width, height: PaginationView.preferredHeight)
            tableView.tableFooterView = footer
        }
    }

    @objc private func refreshPulled() {
        loadPage(currentPage)
    }

    private func goToPage(_ page: Int, from pagination: PaginationView) {
        guard page != currentPage, (1...totalPages).contains(page), !isLoading else { return }
        let anchor = SettingsStore.shared.scrollToTopOnPageChange
            ? nil : PagerPositionAnchor.capture(from: pagination)
        loadPage(page, anchor: anchor)
    }

    private func loadPage(_ page: Int, anchor: PagerPositionAnchor? = nil) {
        guard !isLoading else { return }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        updatePagination()
        Task { [weak self] in
            guard let self else { return }
            let response = await APIClient.shared.fetchSeriesList(page: page)
            guard generation == self.loadGeneration else { return }
            self.isLoading = false
            self.tableView.refreshControl?.endRefreshing()
            if let response {
                self.seriesList = response.series_list
                self.total = response.total
                self.currentPage = page
                if page == 1, !response.series_list.isEmpty {
                    self.learnedPageSize = response.series_list.count
                }
                self.countLabel.text = "\(self.total)件"
                self.statusLabel.text = self.total == 0 ? "シリーズがありません。" : nil
            } else {
                // 取得できないときは、いま出ている一覧はそのまま残す。
                self.statusLabel.text = self.seriesList.isEmpty
                    ? "読み込めませんでした。\n接続先とネットワークを確認してください。"
                    : nil
            }
            self.tableView.reloadData()
            if let anchor {
                anchor.restore(in: self.tableView)
            } else if SettingsStore.shared.scrollToTopOnPageChange, !self.seriesList.isEmpty {
                self.tableView.scrollToRow(
                    at: IndexPath(row: 0, section: 0), at: .top, animated: false)
            }
            self.updatePagination()
        }
    }

    private func updatePagination() {
        for pagination in [topPaginationView, bottomPaginationView] {
            pagination.update(
                currentPage: currentPage, totalPages: totalPages, isEnabled: !isLoading)
            // 録画一覧と同じく、1件も無いときはページ送りを出さない。
            pagination.isHidden = total == 0
        }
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
