import UIKit

/// シリーズの詳細。放送期間ごとに、その期間の録画を録画カードで並べる。
/// 録画の無い期間は出さない。上の説明とジャンルは、地の上にそのまま置く
/// (箱や面で囲まない)。見出し・面・カードは既存の部品と寸法で組む。
/// カードのメニューと番組への操作は、録画一覧と同じ運びにする。
final class SeriesDetailViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    /// 放送期間1つ分 (録画のある期間だけを持つ)。
    private struct PeriodSection {
        let period: SeriesBroadcastPeriod
        let programs: [RecordedProgram]
    }

    private let seriesID: Int
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let statusLabel = UILabel()
    private var topHeaderView: UIView?

    private var series: SeriesInfo?
    private var sections: [PeriodSection] = []
    private var isLoading = false

    private var isAdminUser = false
    private let offlineChangeObserver = OfflineChangeObserver()
    private let thumbnailCache = NSCache<NSNumber, UIImage>()
    private var thumbnailLoadingIDs: Set<Int> = []
    private var thumbnailRetryingIDs: Set<Int> = []
    private let logoCache = NSCache<NSString, UIImage>()
    private var failedLogoIDs: Set<String> = []
    private var logoLoadingIDs: Set<String> = []

    init(seriesID: Int) {
        self.seriesID = seriesID
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(VideoCell.self, forCellReuseIdentifier: VideoCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 125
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

        // ダウンロードの状態が変わったら、行の印を付け直す。
        offlineChangeObserver.handler = { [weak self] in
            self?.tableView.reloadData()
        }
        load()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshAdminState()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sizeTopHeader()
    }

    @objc private func refreshPulled() {
        load()
    }

    // MARK: - 取得

    private func load() {
        guard !isLoading else { return }
        isLoading = true
        if series == nil { statusLabel.text = "読み込み中…" }
        Task { [weak self] in
            guard let self else { return }
            let fetched = await APIClient.shared.fetchSeries(seriesID: self.seriesID)
            self.isLoading = false
            self.tableView.refreshControl?.endRefreshing()
            if let fetched {
                self.series = fetched
                self.title = fetched.title
                // 期間は開始日の古い順、期間の中は放送日時の古い順
                // (再生画面のシリーズタブと同じ並び)。録画の無い期間は出さない。
                self.sections = fetched.broadcast_periods
                    .sorted {
                        (DateParser.parse($0.start_date ?? "") ?? .distantPast)
                            < (DateParser.parse($1.start_date ?? "") ?? .distantPast)
                    }
                    .compactMap { period -> PeriodSection? in
                        let programs = period.recorded_programs.sorted {
                            ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast)
                        }
                        guard !programs.isEmpty else { return nil }
                        return PeriodSection(period: period, programs: programs)
                    }
                self.rebuildTopHeader(series: fetched)
                self.statusLabel.text = self.sections.isEmpty
                    ? "このシリーズの録画はまだありません。" : nil
            } else {
                self.statusLabel.text = self.series == nil
                    ? "読み込めませんでした。\n接続先とネットワークを確認してください。"
                    : nil
            }
            self.tableView.reloadData()
        }
    }

    /// 上の説明とジャンル。どちらも無ければ置かない。
    private func rebuildTopHeader(series: SeriesInfo) {
        let description = (series.description ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let genres = SeriesRowCell.genresText(of: series)
        guard !description.isEmpty || genres != nil else {
            topHeaderView = nil
            tableView.tableHeaderView = nil
            return
        }
        let container = UIView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        if !description.isEmpty {
            let label = UILabel()
            label.font = .scaledSystemFont(ofSize: 13)
            label.textColor = AppPalette.text
            label.numberOfLines = 0
            let paragraph = NSMutableParagraphStyle()
            let lineHeight = label.font.pointSize * 1.45
            paragraph.minimumLineHeight = lineHeight
            paragraph.maximumLineHeight = lineHeight
            label.attributedText = NSAttributedString(string: description, attributes: [
                .font: label.font,
                .foregroundColor: AppPalette.text,
                .paragraphStyle: paragraph,
            ])
            stack.addArrangedSubview(label)
        }
        if let genres {
            let label = UILabel()
            label.text = genres
            label.font = .scaledSystemFont(ofSize: 11.5)
            label.textColor = AppPalette.metaText
            label.numberOfLines = 0
            stack.addArrangedSubview(label)
        }
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        topHeaderView = container
        sizeTopHeader()
    }

    private func sizeTopHeader() {
        guard let header = topHeaderView else { return }
        let width = tableView.bounds.width > 0 ? tableView.bounds.width : view.bounds.width
        guard width > 0 else { return }
        let size = header.systemLayoutSizeFitting(
            CGSize(width: width, height: .greatestFiniteMagnitude),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel)
        if header.frame.size != size || tableView.tableHeaderView !== header {
            header.frame = CGRect(origin: .zero, size: size)
            tableView.tableHeaderView = header
        }
    }

    // MARK: - テーブル

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections.indices.contains(section) ? sections[section].programs.count : 0
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard sections.indices.contains(section) else { return nil }
        return SeriesSectionHeader.makeView(text: Self.headerText(for: sections[section].period))
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        SeriesSectionHeader.height
    }

    /// 期間の見出し: 局名と期間 (開始日 〜 終了日)。
    private static func headerText(for period: SeriesBroadcastPeriod) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy/MM/dd"
        var dates: [String] = []
        if let start = DateParser.parse(period.start_date ?? "") {
            dates.append(formatter.string(from: start))
        }
        if let end = DateParser.parse(period.end_date ?? "") {
            dates.append(formatter.string(from: end))
        }
        let range = dates.joined(separator: " 〜 ")
        let name = period.channel?.name ?? ""
        switch (name.isEmpty, range.isEmpty) {
        case (false, false): return "\(name)（\(range)）"
        case (false, true): return name
        case (true, false): return range
        case (true, true): return "放送期間"
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: VideoCell.reuseID, for: indexPath) as? VideoCell,
            sections.indices.contains(indexPath.section),
            sections[indexPath.section].programs.indices.contains(indexPath.row) else {
            return UITableViewCell()
        }
        let program = sections[indexPath.section].programs[indexPath.row]
        cell.configure(with: program)
        // 期間ごとに1枚の面にする。
        cell.configureGroupPosition(VideoCell.groupPosition(
            row: indexPath.row, count: sections[indexPath.section].programs.count))
        cell.configureOfflineBadge(
            downloaded: OfflineVideoLibrary.shared.contains(videoID: program.id),
            phase: OfflineDownloadManager.shared.phase(for: program.id))
        cell.configureCardMenu { [weak self] in
            self?.cardMenu(for: program)
        }
        cell.configureMylistButton(
            style: .toggle,
            inMylist: SyncedSettingsStore.shared.isInMylist(videoID: program.id),
            onTap: { [weak self] in self?.toggleMylist(program) })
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

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section].programs.indices.contains(indexPath.row) else { return }
        let program = sections[indexPath.section].programs[indexPath.row]
        // ダウンロード済みなら端末内のコピーを再生する (録画一覧と同じ)。
        if let record = OfflineVideoLibrary.shared.record(videoID: program.id) {
            navigationController?.pushViewController(
                PlayerViewController(program: record.makeProgram(), offlineRecord: record),
                animated: true)
            return
        }
        navigationController?.pushViewController(
            PlayerViewController(program: program), animated: true)
    }

    // MARK: - カードのメニュー (録画一覧と同じ並び)

    private func cardMenu(for program: RecordedProgram) -> UIMenu {
        var elements: [UIMenuElement] = []
        elements.append(UIAction(
            title: "録画ファイル情報を表示",
            image: UIImage.cardMenuIcon(
                named: "ic_fluent_info_24_regular", fallbackSystemName: "info.circle")
        ) { [weak self] _ in
            self?.presentRecordedFileInfo(program: program)
        })
        if !program.isRecording, (program.watched_ratio ?? 0) < 1 {
            elements.append(UIAction(
                title: "視聴済みにする",
                image: UIImage.cardMenuIcon(
                    named: "ic_fluent_checkmark_circle_24_regular",
                    fallbackSystemName: "checkmark.circle")
            ) { [weak self] _ in
                self?.markWatched(program)
            })
        }
        if let downloadElement = OfflineDownloadUI.menuElement(for: program, presenter: self) {
            elements.append(downloadElement)
        }
        elements.append(UIAction(
            title: "メタデータを再解析",
            image: UIImage.cardMenuIcon(
                named: "ic_fluent_book_arrow_clockwise_20_regular",
                fallbackSystemName: "arrow.clockwise")
        ) { [weak self] _ in
            self?.reanalyzeVideo(program)
        })
        if AppEdition.protectionEnabled {
            let isProtected = program.isProtected
            elements.append(UIAction(
                title: isProtected ? "録画の保護を外す" : "録画を保護する",
                image: UIImage.cardMenuIcon(
                    named: isProtected
                        ? "ic_fluent_lock_closed_24_regular" : "ic_fluent_lock_open_24_regular",
                    fallbackSystemName: isProtected ? "lock.fill" : "lock.open")
            ) { [weak self] _ in
                self?.toggleProtection(program)
            })
        }
        if AppEdition.trashEnabled && isAdminUser {
            let moveAction = UIAction(
                title: "ゴミ箱に移動する",
                image: UIImage.cardMenuIcon(
                    named: "ic_fluent_archive_24_regular", fallbackSystemName: "trash"),
                attributes: (program.isRecording || program.isProtected)
                    ? [.disabled] : []
            ) { [weak self] _ in
                self?.moveToTrash(program)
            }
            elements.append(moveAction)
        }
        return UIMenu(children: elements)
    }

    private func markWatched(_ program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.markWatched(
                    videoID: program.id, duration: program.duration)
                self.load()
            } catch {
                self.showAlert(title: "視聴済みにできませんでした", message: nil)
            }
        }
    }

    /// メタデータの再解析 (録画一覧と同じ)。終わるまで待ち、結果を知らせる。
    private func reanalyzeVideo(_ program: RecordedProgram) {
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
                    self.load()
                }
            } catch {
                progress.dismiss(animated: true) { [weak self] in
                    self?.showAlert(title: "メタデータの再解析に失敗しました。", message: nil)
                }
            }
        }
    }

    private func toggleProtection(_ program: RecordedProgram) {
        guard SettingsStore.shared.isLoggedIn else {
            // 未ログインなら、切り替えはせずログインへ案内する (録画一覧と同じ)。
            let alert = UIAlertController(
                title: "ログインが必要です",
                message: "保護の切り替えには、設定タブで KonomiTV へのログインが必要です。",
                preferredStyle: .alert)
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
                self.load()
            } catch let error as APIError {
                self.showAlert(title: error.protectionFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "保護を切り替えられませんでした", message: nil)
            }
        }
    }

    /// 録画をゴミ箱へ移動する。実行前に確認を出す (録画一覧と同じ文面)。
    private func moveToTrash(_ program: RecordedProgram) {
        let alert = UIAlertController(
            title: "ゴミ箱に移動しますか？",
            message: "\(program.title)\n\n"
                + "一覧や検索から隠します。ファイル自体は削除されず、保持期間内はゴミ箱から復元できます。\n"
                + "期間を過ぎると自動的に完全に削除されます。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "ゴミ箱に移動", style: .default) { [weak self] _ in
            self?.performMoveToTrash(program)
        })
        present(alert, animated: true)
    }

    private func performMoveToTrash(_ program: RecordedProgram) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.moveToTrash(videoID: program.id)
                self.load()
            } catch let error as APIError {
                self.showAlert(title: error.moveToTrashFailureMessage, message: nil)
            } catch {
                self.showAlert(title: "ゴミ箱に移動できませんでした", message: nil)
            }
        }
    }

    /// マイリストへの追加・削除 (録画一覧と同じ運び)。切り替えた
    /// あとは、表示中のカードのボタンだけを出し直す。
    private func toggleMylist(_ program: RecordedProgram) {
        guard SyncedSettingsStore.isSyncEnabled else {
            let loggedIn = SettingsStore.shared.isLoggedIn
            let alert = UIAlertController(
                title: loggedIn ? "同期をオンにしてください" : "ログインが必要です",
                message: loggedIn
                    ? "マイリストを使うには、アカウントの設定で「設定をデバイス間で同期する」をオンにしてください。"
                    : "マイリストを使うには、ログインして「設定をデバイス間で同期する」をオンにしてください。",
                preferredStyle: .alert)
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
            self.refreshVisibleMylistButtons()
        }
    }

    private func refreshVisibleMylistButtons() {
        for cell in tableView.visibleCells {
            guard let videoCell = cell as? VideoCell,
                  let indexPath = tableView.indexPath(for: videoCell),
                  sections.indices.contains(indexPath.section),
                  sections[indexPath.section].programs.indices.contains(indexPath.row) else { continue }
            let program = sections[indexPath.section].programs[indexPath.row]
            videoCell.configureMylistButton(
                style: .toggle,
                inMylist: SyncedSettingsStore.shared.isInMylist(videoID: program.id),
                onTap: { [weak self] in self?.toggleMylist(program) })
        }
    }

    private func showAlert(title: String, message: String?) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    // MARK: - 管理者かどうか (ゴミ箱の出し分け、録画ホームと同じ)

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

    // MARK: - サムネイルと局ロゴ (録画ホームと同じ方式)

    /// いま表示しているデータの中で、その番組の位置を探す。
    private func indexPath(forVideoID videoID: Int) -> IndexPath? {
        for (sectionIndex, section) in sections.enumerated() {
            if let row = section.programs.firstIndex(where: { $0.id == videoID }) {
                return IndexPath(row: row, section: sectionIndex)
            }
        }
        return nil
    }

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
}
