import UIKit

/// 録画ホームの画面。「録画ホームを表示」がオンのとき、録画タブの
/// 入口になる (オフのときは、今までどおり録画番組一覧が直接開く)。
///
/// Web 版 KonomiTV の「ビデオをみる」トップ (/videos/) と同じ構成:
/// - 区切りは「新着の録画番組」「マイリスト」「視聴履歴」の3つで、
///   それぞれ先頭の数件だけを、録画一覧と同じカード (VideoCell) で
///   並べる (件数は Web 版と同じく、新着は10件、マイリストと
///   視聴履歴は4件)。
/// - 各区切りの見出しの右端に「もっと見る」を置き、対応する一覧
///   全体へ入れる。録画一覧へは1ページ目から始める形で入る
///   (保存しておいたページは持ち込まない)。
/// - ロゴ帯の右端の虫眼鏡からは、検索欄を開いた状態で録画一覧へ
///   入れる。
/// - カードを押すと再生画面へ移り、「⋮」ボタンのメニューは、
///   区切りに対応する一覧 (録画一覧・マイリスト・視聴履歴) と
///   同じ中身を出す。
///
/// マイリストと視聴履歴の区切りは、それぞれの画面が使える条件
/// (ログイン中かつ「設定をデバイス間で同期する」がオン) のとき
/// だけ出す。条件を満たさないときは、区切りごと出さない。
/// 最後尾には「シリーズ」の区切りを足す (このアプリ独自の入口)。
/// シリーズの行 (SeriesRowCell) を最大4件並べ、行を押すとシリーズの
/// 詳細へ、「もっと見る」でシリーズの一覧へ入る。シリーズが無い
/// 環境 (取得できない場合を含む) では、区切りごと出さない。
/// 見出し帯はロゴ帯 (SPHeaderView) を一覧と一緒にスクロールさせる
/// 形で、録画一覧の先頭まわりと同じ置き方にする。
final class VideoHomeViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    /// 区切りの種類と、見出し・空のときの文・ホームに出す件数。
    private enum SectionKind {
        case recent, mylist, history, series

        var title: String {
            switch self {
            case .recent: return "新着の録画番組"
            case .mylist: return "マイリスト"
            case .history: return "視聴履歴"
            case .series: return "シリーズ"
            }
        }

        /// 区切りに1件も無いときに出す文 (Web 版の空表示に合わせたもの)。
        var emptyMessage: String {
            switch self {
            case .recent: return "録画番組がありません。"
            case .mylist: return "あとで観たい番組をマイリストに保存できます。"
            case .history: return "まだ視聴履歴がありません。\n録画番組を30秒以上みると追加されます。"
            case .series: return "シリーズがありません。"
            }
        }

        /// ホームに出す件数 (Web 版の「ビデオをみる」トップと同じ)。
        var homeCount: Int {
            switch self {
            case .recent: return 10
            case .mylist, .history, .series: return 4
            }
        }
    }

    /// 区切り1つ分の表示状態。
    private struct Section {
        let kind: SectionKind
        var programs: [RecordedProgram] = []
        /// シリーズの区切りだけが持つ、シリーズの行の中身。
        var seriesList: [SeriesInfo] = []
        var total = 0
        var loaded = false
        var failed = false
    }

    /// 区切りの取得結果。
    private struct SectionData {
        let programs: [RecordedProgram]
        let total: Int
        let failed: Bool
    }

    private let headerView = SPHeaderView()
    /// 先頭まわり (ロゴ帯と検索の入り口) をまとめる枠。テーブルの
    /// 先頭に付けて、一覧と一緒にスクロールさせる (録画一覧と同じ)。
    private let headContainerView = UIView()
    /// 検索の入り口 (虫眼鏡のボタン)。録画一覧と同じく、ロゴ帯の
    /// 右端に重ねる。
    private let searchButton = RippleButton()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let refreshControl = UIRefreshControl()

    /// いま出している区切り。条件 (同期が効くかどうか) で読み直しの
    /// たびに組み直す。
    private var sections: [Section] = []
    private var isLoading = false
    /// 読み込み中に来た読み直しの控え (捨てず、終わったあとで行う)。
    private var pendingReload = false
    private var pendingReloadRefreshSettings = true
    /// 読み込みの世代。途中で始まった別の読み込みの結果と
    /// 取り違えないために使う。
    private var loadGeneration = 0
    /// ログイン中の利用者が管理者かどうか。録画一覧と同じく、
    /// 新着の区切りのカードのメニューの「ゴミ箱に移動する」の
    /// 出し分けに使う。
    private var isAdminUser = false

    private let thumbnailCache = NSCache<NSNumber, UIImage>()
    /// サムネイルを取得中の番組 ID と、失敗して取り直し待ちの番組 ID
    /// (録画一覧と同じ方式)。
    private var thumbnailLoadingIDs: Set<Int> = []
    private var thumbnailRetryingIDs: Set<Int> = []
    /// 局ロゴのキャッシュと、ロゴが無かった局の控え (録画一覧と同じ方式)。
    private let logoCache = NSCache<NSString, UIImage>()
    private var failedLogoIDs: Set<String> = []
    private var logoLoadingIDs: Set<String> = []
    /// ダウンロードの進み具合・端末内の控えの変化で、カードの印を
    /// 出し直すための観測 (録画一覧と同じ)。
    private let offlineChangeObserver = OfflineChangeObserver()

    init() {
        super.init(nibName: nil, bundle: nil)
        // この画面ではナビゲーションバーを隠すため見出しには出ない。
        // 押し込んだ先の画面の戻るボタンの文字としてだけ残してある。
        title = "ビデオをみる"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background

        // ロゴのタップでは Web 版のリンク先 (/tv/) に合わせて
        // 生放送タブへ移る (録画一覧と同じ)。
        headerView.onLogoTap = { [weak self] in
            self?.mainTabBarController?.selectedIndex = 0
        }
        headContainerView.addSubview(headerView)
        // 検索の入り口はロゴ帯の右端 (録画一覧と同じ位置・同じ印)。
        searchButton.setImage(
            UIImage(systemName: "magnifyingglass",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 24))?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        searchButton.accessibilityLabel = "検索"
        searchButton.addTarget(self, action: #selector(openSearch), for: .touchUpInside)
        headContainerView.addSubview(searchButton)
        tableView.tableHeaderView = headContainerView

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(VideoCell.self, forCellReuseIdentifier: VideoCell.reuseID)
        tableView.register(SeriesRowCell.self, forCellReuseIdentifier: SeriesRowCell.reuseID)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "VideoHomeStatusCell")
        // 行の高さはカードの中身に合わせて自動で決める (録画一覧と同じ)。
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
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        offlineChangeObserver.handler = { [weak self] in
            guard let self else { return }
            if let visible = self.tableView.indexPathsForVisibleRows {
                self.tableView.reloadRows(at: visible, with: .none)
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // テーブルの先頭に付けた先頭まわりは、幅と高さをテーブル幅に
        // 合わせ直す (録画一覧と同じ)。
        let size = CGSize(width: tableView.bounds.width, height: SPHeaderView.height)
        if headContainerView.frame.size != size {
            headContainerView.frame = CGRect(origin: .zero, size: size)
            headerView.frame = CGRect(origin: .zero, size: size)
            // 検索の入り口はロゴ帯の右端。縦位置はロゴの中央
            // (SPHeaderView.logoCenterY) に合わせる (録画一覧と同じ)。
            searchButton.frame = CGRect(
                x: size.width - 16 - 44, y: SPHeaderView.logoCenterY - 22, width: 44, height: 44)
            tableView.tableHeaderView = headContainerView
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 先頭画面ではシステムのナビゲーションバーを隠し、自前の
        // ロゴ帯だけを出す (録画一覧と同じ)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // 他の画面や Web 版での変更に追いつくため、開くたびに取り直す。
        reload()
        // 進捗バーの元になる視聴履歴の控えも、開くたびに取り直す。
        WatchedHistoryProgressStore.shared.refreshIfNeeded()
        // ゴミ箱まわりの出し分けのため、管理者かどうかも取り直す。
        refreshAdminState()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 押し込んだ先の画面ではナビゲーションバーを元に戻す。
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func refresh() {
        reload()
    }

    // MARK: - 読み込み

    /// 区切りを今の条件で組み直し、それぞれの先頭だけを取り直す。
    /// 前の表示があれば引き継ぎ、取り直しの間も空にしない。
    /// refreshSettings が false のときは、設定の取り直しをせず手元の
    /// 現在値でマイリストの区切りを組み立てる (この画面でマイリストを
    /// 切り替えた直後用。保存がサーバーへ届く前に取り直すと、切り替えた
    /// はずの登録が戻って見えるため)。
    private func reload(refreshSettings: Bool = true) {
        guard !isLoading else {
            pendingReload = true
            pendingReloadRefreshSettings = refreshSettings
            refreshControl.endRefreshing()
            return
        }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        let authGeneration = SettingsStore.shared.authGeneration
        let syncGeneration = SettingsStore.shared.syncGeneration
        let kinds: [SectionKind] = {
            var kinds: [SectionKind] = [.recent]
            if SyncedSettingsStore.isSyncEnabled { kinds.append(.mylist) }
            if WatchedHistorySync.isEnabled { kinds.append(.history) }
            // シリーズの区切りは最後尾に置く。シリーズが無い環境では
            // 取得後に区切りごと取り除く。
            kinds.append(.series)
            return kinds
        }()
        let previous = sections
        sections = kinds.map { kind in
            var section = Section(kind: kind)
            if let old = previous.first(where: { $0.kind == kind }), old.loaded {
                section.programs = old.programs
                section.seriesList = old.seriesList
                section.total = old.total
                section.loaded = true
            }
            return section
        }
        failedLogoIDs.removeAll()
        tableView.reloadData()
        Task { [weak self] in
            guard let self else { return }
            // シリーズの先頭は、録画の区切りと並行して取る。
            async let seriesFetch = APIClient.shared.fetchSeriesList(page: 1)
            var results: [SectionKind: SectionData] = [:]
            await withTaskGroup(of: (SectionKind, SectionData).self) { group in
                for kind in kinds where kind != .series {
                    group.addTask {
                        switch kind {
                        case .recent:
                            return (kind, await Self.loadRecentPrograms())
                        case .mylist:
                            return (kind, await Self.loadMylistPrograms(refreshSettings: refreshSettings))
                        case .history:
                            return (kind, await Self.loadHistoryPrograms())
                        case .series:
                            return (kind, SectionData(programs: [], total: 0, failed: false))
                        }
                    }
                }
                for await (kind, data) in group {
                    results[kind] = data
                }
            }
            let seriesResponse = await seriesFetch
            // 取得の間にログインや同期の状態が変わっていたら、その結果は
            // 今の状態のものではないため使わず、今の状態で読み直す
            // (視聴履歴の画面と同じ考え方)。
            guard generation == self.loadGeneration,
                  SettingsStore.shared.authGeneration == authGeneration,
                  SettingsStore.shared.syncGeneration == syncGeneration else {
                self.isLoading = false
                self.reload()
                return
            }
            for index in self.sections.indices {
                guard let data = results[self.sections[index].kind] else { continue }
                self.sections[index].programs = data.programs
                self.sections[index].total = data.total
                self.sections[index].failed = data.failed
                self.sections[index].loaded = true
            }
            // シリーズの区切りは、シリーズがあるときだけ残す。取得
            // できなかったとき (受け口の無いサーバーを含む) と、
            // 1件も無いときは区切りごと出さない。
            if let seriesIndex = self.sections.firstIndex(where: { $0.kind == .series }) {
                if let seriesResponse, seriesResponse.total > 0 {
                    self.sections[seriesIndex].seriesList = Array(
                        seriesResponse.series_list.prefix(SectionKind.series.homeCount))
                    self.sections[seriesIndex].total = seriesResponse.total
                    self.sections[seriesIndex].loaded = true
                } else {
                    self.sections.remove(at: seriesIndex)
                }
            }
            self.tableView.reloadData()
            self.isLoading = false
            self.refreshControl.endRefreshing()
            // 変換の口の有無を確かめる (入口の出し分けの材料)。
            if let first = self.sections.lazy.flatMap({ $0.programs }).first {
                Task {
                    await OfflineDownloadManager.shared.probeAPIAvailability(videoID: first.id)
                }
            }
            if self.pendingReload {
                self.pendingReload = false
                let refreshSettings = self.pendingReloadRefreshSettings
                self.pendingReloadRefreshSettings = true
                self.reload(refreshSettings: refreshSettings)
            }
        }
    }

    /// 新着の録画番組 (録画が新しい順の先頭)。
    private static func loadRecentPrograms() async -> SectionData {
        do {
            let response = try await APIClient.shared.fetchVideos(page: 1, order: "desc")
            return SectionData(
                programs: Array(response.recorded_programs.prefix(SectionKind.recent.homeCount)),
                total: response.total, failed: false)
        } catch {
            return SectionData(programs: [], total: 0, failed: true)
        }
    }

    /// マイリストの先頭 (追加が新しい順。マイリストの画面の既定の
    /// 並びと同じ)。サーバー側の最新を取り込んでから組み立てる
    /// (取り込みに失敗しても、手元の値で表示は続ける)。
    private static func loadMylistPrograms(refreshSettings: Bool) async -> SectionData {
        if refreshSettings {
            _ = await SyncedSettingsStore.shared.refreshFromServer()
        }
        let ids = SyncedSettingsStore.shared.current.mylist
            .filter { $0.isRecordedProgram }
            .sorted { $0.createdAt > $1.createdAt }
            .map { $0.id }
        guard !ids.isEmpty else {
            return SectionData(programs: [], total: 0, failed: false)
        }
        do {
            let response = try await APIClient.shared.fetchVideos(page: 1, order: "ids", ids: ids)
            return SectionData(
                programs: Array(response.recorded_programs.prefix(SectionKind.mylist.homeCount)),
                total: response.total, failed: false)
        } catch {
            return SectionData(programs: [], total: 0, failed: true)
        }
    }

    /// 視聴履歴の先頭 (最後に見た順)。
    private static func loadHistoryPrograms() async -> SectionData {
        guard let ids = await WatchedHistorySync.historyVideoIDs() else {
            return SectionData(programs: [], total: 0, failed: true)
        }
        guard !ids.isEmpty else {
            return SectionData(programs: [], total: 0, failed: false)
        }
        do {
            let response = try await APIClient.shared.fetchVideos(page: 1, order: "ids", ids: ids)
            return SectionData(
                programs: Array(response.recorded_programs.prefix(SectionKind.history.homeCount)),
                total: response.total, failed: false)
        } catch {
            return SectionData(programs: [], total: 0, failed: true)
        }
    }

    /// 管理者かどうかを取り直す (録画一覧と同じ。ゴミ箱のトグルが
    /// オンでログインしているときだけ通信する)。カードのメニューは
    /// 押された時点で作るため、変わっても画面の組み直しは要らない。
    private func refreshAdminState() {
        guard AppEdition.trashEnabled, SettingsStore.shared.isLoggedIn else {
            isAdminUser = false
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let user = try? await APIClient.shared.fetchCurrentUser()
            self.isAdminUser = user?.is_admin ?? false
        }
    }

    // MARK: - 入り口

    /// 検索の入り口。検索欄を開いた状態で、録画一覧へ入る。
    @objc private func openSearch() {
        navigationController?.pushViewController(
            VideoListViewController(startsAtFirstPage: true, opensSearch: true),
            animated: true)
    }

    /// 区切りの「もっと見る」。対応する一覧全体へ入る。録画一覧へは
    /// 1ページ目から始める形で入る。
    @objc private func openFullList(_ sender: UIButton) {
        guard sections.indices.contains(sender.tag) else { return }
        switch sections[sender.tag].kind {
        case .recent:
            navigationController?.pushViewController(
                VideoListViewController(startsAtFirstPage: true), animated: true)
        case .mylist:
            navigationController?.pushViewController(MylistViewController(), animated: true)
        case .history:
            navigationController?.pushViewController(WatchedHistoryViewController(), animated: true)
        case .series:
            navigationController?.pushViewController(SeriesListViewController(), animated: true)
        }
    }

    // MARK: - UITableViewDataSource

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        let data = sections[section]
        // シリーズの区切りは、シリーズの行の数だけ出す (読み込みが
        // 終わるまでは0行で、見出しごと出さない)。
        if data.kind == .series { return data.seriesList.count }
        // 読み込みが終わって1件も無い区切りは、空の文を1行で出す。
        if data.loaded, data.programs.isEmpty { return 1 }
        return data.programs.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let data = sections[indexPath.section]
        if data.kind == .series {
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: SeriesRowCell.reuseID, for: indexPath) as? SeriesRowCell,
                data.seriesList.indices.contains(indexPath.row) else {
                return UITableViewCell()
            }
            cell.configure(with: data.seriesList[indexPath.row])
            // 他の区切りと同じく、区切りごとに1枚の面にする。
            cell.configureGroupPosition(
                VideoCell.groupPosition(row: indexPath.row, count: data.seriesList.count))
            return cell
        }
        if data.programs.isEmpty {
            let cell = tableView.dequeueReusableCell(
                withIdentifier: "VideoHomeStatusCell", for: indexPath)
            var content = cell.defaultContentConfiguration()
            content.text = data.failed
                ? "読み込めませんでした。\n接続先とネットワークを確認してください。"
                : data.kind.emptyMessage
            content.textProperties.alignment = .center
            content.textProperties.color = AppPalette.secondaryText
            content.textProperties.font = .scaledSystemFont(ofSize: 14)
            content.textProperties.numberOfLines = 0
            content.directionalLayoutMargins =
                NSDirectionalEdgeInsets(top: 18, leading: 24, bottom: 18, trailing: 24)
            cell.contentConfiguration = content
            cell.backgroundColor = .clear
            cell.selectionStyle = .none
            // 空の区切りも、Web 版と同じく面の中に文を出す形にする
            // (面はセルの背景に置く)。
            if cell.backgroundView == nil {
                let container = UIView()
                let surface = UIView()
                surface.backgroundColor = AppPalette.panel
                surface.layer.cornerRadius = 8
                surface.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(surface)
                NSLayoutConstraint.activate([
                    surface.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
                    surface.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
                    surface.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
                    surface.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                ])
                cell.backgroundView = container
            }
            return cell
        }
        let cell = tableView.dequeueReusableCell(
            withIdentifier: VideoCell.reuseID, for: indexPath) as! VideoCell
        let program = data.programs[indexPath.row]
        cell.configure(with: program)
        // 区切りごとに1枚の面にする (Web 版の録画ホームの組み方)。
        cell.configureGroupPosition(
            VideoCell.groupPosition(row: indexPath.row, count: data.programs.count))
        cell.configureOfflineBadge(
            downloaded: OfflineVideoLibrary.shared.contains(videoID: program.id),
            phase: OfflineDownloadManager.shared.phase(for: program.id))
        // 「⋮」ボタン。メニューの中身は、区切りに対応する一覧と同じ。
        cell.configureCardMenu { [weak self] in
            self?.cardMenu(for: program, kind: data.kind)
        }
        configureMylistButton(for: cell, program: program, kind: data.kind)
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

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let data = sections[section]
        // シリーズの区切りは、読み込みが終わるまで見出しも出さない
        // (シリーズが無い環境では、区切りごと取り除かれる)。
        if data.kind == .series, !data.loaded { return nil }
        let container = UIView()
        container.backgroundColor = AppPalette.background
        let titleLabel = UILabel()
        titleLabel.text = data.kind.title
        titleLabel.font = .scaledSystemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(titleLabel)
        let countLabel = UILabel()
        countLabel.text = data.total > 0 ? "\(data.total)件" : ""
        countLabel.font = .scaledSystemFont(ofSize: 14)
        countLabel.textColor = AppPalette.metaText
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(countLabel)
        // 「もっと見る」は見出し行の右端。録画一覧のゴミ箱への入口と
        // 同じ大きさで、文字の右に進む印を置く。
        let moreButton = RippleButton()
        moreButton.setTitle("もっと見る", for: .normal)
        moreButton.setTitleColor(AppPalette.text.withAlphaComponent(0.85), for: .normal)
        moreButton.titleLabel?.font = .scaledSystemFont(ofSize: 15)
        moreButton.setImage(
            UIImage(systemName: "chevron.right",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 12))?
                .withTintColor(AppPalette.text.withAlphaComponent(0.85), renderingMode: .alwaysOriginal),
            for: .normal)
        moreButton.semanticContentAttribute = .forceRightToLeft
        moreButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: 3, bottom: 0, right: -3)
        moreButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        moreButton.contentEdgeInsets = UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6)
        moreButton.tag = section
        moreButton.addTarget(self, action: #selector(openFullList(_:)), for: .touchUpInside)
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(moreButton)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 12),
            countLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            moreButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            moreButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            moreButton.leadingAnchor.constraint(greaterThanOrEqualTo: countLabel.trailingAnchor, constant: 8),
        ])
        return container
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if sections[section].kind == .series, !sections[section].loaded { return 0 }
        // Web 版の見出し (文字 22px、上の余白 8px・下の余白 16px) の合計。
        return 54
    }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let data = sections[indexPath.section]
        if data.kind == .series {
            guard data.seriesList.indices.contains(indexPath.row) else { return }
            navigationController?.pushViewController(
                SeriesDetailViewController(seriesID: data.seriesList[indexPath.row].id),
                animated: true)
            return
        }
        guard data.programs.indices.contains(indexPath.row) else { return }
        let program = data.programs[indexPath.row]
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

    // MARK: - サムネイルと局ロゴ

    /// 局ロゴを取ってきて、表示中の行がまだ同じ番組ならその場で
    /// 反映する (録画一覧と同じ方式)。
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
               self.sections.indices.contains(indexPath.section),
               self.sections[indexPath.section].programs.indices.contains(indexPath.row),
               self.sections[indexPath.section].programs[indexPath.row].channel?.id == channelID {
                cell.setLogo(image)
            }
        }
    }

    /// サムネイルをセルへ出す (録画一覧と同じ方式)。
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

    private func scheduleThumbnailRetry(videoID: Int) {
        guard !thumbnailRetryingIDs.contains(videoID),
              indexPath(forVideoID: videoID) != nil else { return }
        thumbnailRetryingIDs.insert(videoID)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self else { return }
            self.thumbnailRetryingIDs.remove(videoID)
            guard self.thumbnailCache.object(forKey: NSNumber(value: videoID)) == nil,
                  self.indexPath(forVideoID: videoID) != nil else { return }
            self.fetchThumbnail(videoID: videoID, isRetry: true)
        }
    }

    private func applyThumbnail(_ image: UIImage, videoID: Int) {
        guard let indexPath = indexPath(forVideoID: videoID),
              let cell = tableView.cellForRow(at: indexPath) as? VideoCell,
              cell.thumbnailProgramID == videoID else { return }
        cell.setThumbnail(image)
    }

    /// いま表示しているデータの中で、その番組の位置を探す。
    private func indexPath(forVideoID videoID: Int) -> IndexPath? {
        for (sectionIndex, section) in sections.enumerated() {
            if let row = section.programs.firstIndex(where: { $0.id == videoID }) {
                return IndexPath(row: row, section: sectionIndex)
            }
        }
        return nil
    }

    // MARK: - カードのメニューと番組への操作

    /// カード上のマイリストのボタンの出方を、区切りごとに決める。
    /// 新着は追加・削除の切り替え、マイリストと視聴履歴の区切りは
    /// それぞれの一覧から外す削除の絵 (Web 版の各画面と同じ)。
    private func configureMylistButton(
        for cell: VideoCell, program: RecordedProgram, kind: SectionKind
    ) {
        switch kind {
        case .recent:
            cell.configureMylistButton(
                style: .toggle,
                inMylist: SyncedSettingsStore.shared.isInMylist(videoID: program.id),
                onTap: { [weak self] in self?.toggleMylist(program: program) })
        case .mylist:
            cell.configureMylistButton(
                style: .remove(accessibilityLabel: "マイリストから削除する"),
                onTap: { [weak self] in self?.removeFromMylist(program: program) })
        case .history:
            cell.configureMylistButton(
                style: .remove(accessibilityLabel: "視聴履歴から削除する"),
                onTap: { [weak self] in self?.removeFromHistory(program: program) })
        case .series:
            // シリーズの区切りの行は録画カードではないため、ここには来ない。
            break
        }
    }

    /// カードの「⋮」ボタンのメニュー。区切りに対応する一覧と
    /// 同じ中身を出す (並びは Web 版のカードのメニューに寄せた
    /// 録画一覧と同じ)。マイリストへの追加・削除と、各一覧から
    /// 外す操作は、Web 版と同じくカード上のボタンの方へ一本化し、
    /// このメニューには出さない。
    /// 中身はボタンが押されるたびに作り直す。
    private func cardMenu(for program: RecordedProgram, kind: SectionKind) -> UIMenu {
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
        if kind == .recent, AppEdition.trashEnabled, isAdminUser {
            let trashAction = UIAction(
                title: "ゴミ箱に移動する",
                image: UIImage.cardMenuIcon(named: "ic_fluent_archive_24_regular", fallbackSystemName: "archivebox")
            ) { [weak self] _ in
                self?.moveToTrash(program: program)
            }
            // 録画中と保護中は Web 版と同じく押せなくする。
            if program.isRecording || program.isProtected {
                trashAction.attributes.insert(.disabled)
            }
            actions.append(trashAction)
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
                    self.reload()
                }
            } catch {
                progress.dismiss(animated: true) { [weak self] in
                    self?.showAlert(title: "メタデータの再解析に失敗しました。", message: nil)
                }
            }
        }
    }

    private func markWatched(program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.markWatched(videoID: program.id, duration: program.duration)
                self.reload()
            } catch {
                self.showAlert(title: "視聴済みにできませんでした", message: nil)
            }
        }
    }

    /// マイリストへの追加・削除を切り替える (録画一覧と同じ。
    /// 条件を満たさないときは切り替えず、案内を出す)。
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
            guard let self else { return }
            // 他の画面や Web 版での変更に追いついてから切り替える。
            _ = await SyncedSettingsStore.shared.refreshFromServer()
            SyncedSettingsStore.shared.toggleMylist(videoID: program.id)
            // 切り替えた結果は、手元の現在値でマイリストの区切りへ
            // 反映する (保存が届く前に取り直すと戻って見えるため)。
            self.reload(refreshSettings: false)
        }
    }

    /// マイリストから1件を外す (マイリストの画面と同じ手順)。
    private func removeFromMylist(program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            _ = await SyncedSettingsStore.shared.refreshFromServer()
            SyncedSettingsStore.shared.toggleMylist(videoID: program.id)
            self.reload(refreshSettings: false)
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
                self.reload()
            } catch let error as APIError {
                self.showAlert(title: error.protectionFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "保護を切り替えられませんでした", message: nil)
            }
        }
    }

    /// 録画をゴミ箱へ移動する (録画一覧と同じく、実行前に確認を出す)。
    private func moveToTrash(program: RecordedProgram) {
        let alert = UIAlertController(
            title: "ゴミ箱に移動しますか？",
            message: "\(program.title)\n\n"
                + "一覧や検索から隠します。ファイル自体は削除されず、保持期間内はゴミ箱から復元できます。\n"
                + "期間を過ぎると自動的に完全に削除されます。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "ゴミ箱に移動", style: .default) { [weak self] _ in
            self?.performMoveToTrash(program: program)
        })
        present(alert, animated: true)
    }

    private func performMoveToTrash(program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.moveToTrash(videoID: program.id)
                self.reload()
            } catch let error as APIError {
                self.showAlert(title: error.moveToTrashFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "ゴミ箱に移動できませんでした", message: nil)
            }
        }
    }

    /// 視聴履歴から1件を外す (視聴履歴の画面と同じ手順)。
    private func removeFromHistory(program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            if await WatchedHistorySync.removeEntry(videoID: program.id) {
                self.reload()
            } else {
                self.showAlert(title: "視聴履歴から削除できませんでした", message: nil)
            }
        }
    }

    private func showAlert(title: String, message: String?) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

/// ビデオタブの先頭画面を作る。「録画ホームを表示」がオンなら
/// 録画ホーム、オフなら今までどおり録画番組一覧。起動時の組み立てと、
/// 先頭画面の作り直し (表示の大きさや設定の変更時) の両方から使う。
func makeVideoTabRootViewController() -> UIViewController {
    SettingsStore.shared.showRecordedHome
        ? VideoHomeViewController()
        : VideoListViewController()
}

// MARK: - タブの再タップで一番上へ

extension VideoHomeViewController: TabRootScrollingToTop {
    func scrollTabContentToTop() {
        tableView.scrollToTopForTabRetap()
    }
}
