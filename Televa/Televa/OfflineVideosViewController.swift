import UIKit

/// オフライン動画の管理画面 (マイページの「オフライン動画」の行き先)。
/// 頭に件数・合計容量・端末の空きを出し、上部に進行中の一覧
/// (変換待ち・変換中・ダウンロード中・失敗)、その下に
/// ダウンロード済みの一覧を出す。ダウンロード済みは通常のカードと
/// 同じ見た目で、タップでそのまま端末内再生が始まる。
/// 削除は端末内だけの操作で、サーバーの録画・変換版には触らない。
final class OfflineVideosViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let backButton = RippleButton()
    private let headingBar = UIView()
    private let deleteAllButton = RippleButton()
    private let summaryLabel = UILabel()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let statusLabel = UILabel()
    /// 削除したことを知らせる、下端の短い知らせ。
    private let noticeView = BottomNoticeView()
    /// 横滑り削除の部品 (帯は行の高さいっぱいに広がる形)。
    private let swipeDelete = SwipeDeleteController()

    /// ダウンロード済みの一覧 (ダウンロード日時の新しい順)。
    private var records: [OfflineVideoRecord] = []
    /// 進行中の一覧に出す録画 ID。
    private var activeIDs: [Int] = []

    private let offlineChangeObserver = OfflineChangeObserver()

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "オフライン動画"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        buildHeadingBar()

        summaryLabel.font = .scaledSystemFont(ofSize: 13)
        summaryLabel.textColor = AppPalette.metaText
        summaryLabel.numberOfLines = 0
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(summaryLabel)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(CompactVideoCell.self, forCellReuseIdentifier: CompactVideoCell.reuseID)
        tableView.register(OfflineProgressCell.self, forCellReuseIdentifier: OfflineProgressCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 125
        tableView.backgroundColor = AppPalette.background
        tableView.separatorStyle = .none
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        statusLabel.textAlignment = .center
        statusLabel.textColor = AppPalette.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            summaryLabel.topAnchor.constraint(equalTo: headingBar.bottomAnchor, constant: 10),
            summaryLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            summaryLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            tableView.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 6),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])

        offlineChangeObserver.handler = { [weak self] in
            self?.reload()
        }
        noticeView.install(in: view)
        setupSwipeDelete()
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 見出し帯を自前で出すため、ナビゲーションバーは隠す
        // (ゴミ箱・マイリスト・視聴履歴と同じ扱い)。これを忘れると、
        // 題名がナビゲーションバーと見出し帯で二重に出る。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // 実タスクが無いのに材料だけ残っている分があれば、
        // 取り直しをかける (起動時に通信が無くて取り直せなかった
        // 分を、ここで改めて取り直すため)。進んでいるものには
        // 触らない。
        OfflineDownloadManager.shared.reconcilePendingDownloads()
        reload()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 隠すのはこの画面の間だけ。遷移先では元に戻す。
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    /// 見出し帯 (視聴履歴の画面と同じ形)。右端に「すべて削除」を置く。
    private func buildHeadingBar() {
        // 見出しは帯の地を敷かず、画面の地 (黒) へそのまま載せる。
        headingBar.backgroundColor = .clear
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        let headingLabel = UILabel()
        headingLabel.text = "オフライン動画"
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
        deleteAllButton.setTitle("すべて削除", for: .normal)
        deleteAllButton.setTitleColor(AppPalette.error, for: .normal)
        deleteAllButton.titleLabel?.font = .scaledSystemFont(ofSize: 14)
        deleteAllButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        deleteAllButton.addTarget(self, action: #selector(deleteAllTapped), for: .touchUpInside)
        deleteAllButton.translatesAutoresizingMaskIntoConstraints = false
        headingBar.addSubview(deleteAllButton)
        view.addSubview(headingBar)
        NSLayoutConstraint.activate([
            headingBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headingBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headingBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headingBar.heightAnchor.constraint(equalToConstant: 60),
            headingStack.leadingAnchor.constraint(equalTo: headingBar.leadingAnchor, constant: 8),
            headingStack.centerYAnchor.constraint(equalTo: headingBar.centerYAnchor),
            headingStack.trailingAnchor.constraint(lessThanOrEqualTo: deleteAllButton.leadingAnchor, constant: -8),
            deleteAllButton.trailingAnchor.constraint(equalTo: headingBar.trailingAnchor, constant: -10),
            deleteAllButton.centerYAnchor.constraint(equalTo: headingBar.centerYAnchor),
        ])
        installEdgeSwipeBack(action: #selector(goBack))
    }

    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    // MARK: - 表示の更新

    private func reload() {
        records = OfflineVideoLibrary.shared.allRecords()
        activeIDs = OfflineDownloadManager.shared.activeVideoIDs().sorted()
        let count = records.count
        if count > 0 {
            var text = "\(count)件 ・ 合計 \(FileSizeFormat.text(bytes: OfflineVideoLibrary.shared.totalBytes))"
            if let free = OfflineVideoLibrary.freeDiskSpaceBytes() {
                text += "\n端末の空き \(FileSizeFormat.text(bytes: free))"
            }
            summaryLabel.text = text
        } else if let free = OfflineVideoLibrary.freeDiskSpaceBytes() {
            summaryLabel.text = "端末の空き \(FileSizeFormat.text(bytes: free))"
        } else {
            summaryLabel.text = nil
        }
        deleteAllButton.isHidden = count == 0
        if records.isEmpty, activeIDs.isEmpty {
            statusLabel.text = "ダウンロードした動画はまだありません。\n"
                + "録画一覧のカードの「⋮」メニューからダウンロードできます。"
        } else {
            statusLabel.text = nil
        }
        tableView.reloadData()
    }

    // MARK: - UITableViewDataSource

    func numberOfSections(in tableView: UITableView) -> Int {
        2
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? activeIDs.count : records.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 0 {
            return activeIDs.isEmpty ? nil : "進行中"
        }
        return records.isEmpty ? nil : "ダウンロード済み"
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            let cell = tableView.dequeueReusableCell(
                withIdentifier: OfflineProgressCell.reuseID, for: indexPath) as! OfflineProgressCell
            let videoID = activeIDs[indexPath.row]
            let manager = OfflineDownloadManager.shared
            let phase = manager.phase(for: videoID)
            let title = manager.pendingProgram(for: videoID)?.title ?? "録画 \(videoID)"
            cell.configure(title: title, phase: phase,
                           detail: manager.downloadDetail(for: videoID))
            // 進行中の一覧も、ダウンロード済みと同じく全体で
            // 1枚の面にする (面の中での位置を渡す)。
            cell.configureGroupPosition(
                VideoCell.groupPosition(row: indexPath.row, count: activeIDs.count))
            cell.onCancel = { [weak self] in
                OfflineDownloadManager.shared.cancel(videoID: videoID)
                self?.reload()
            }
            cell.onRetry = { [weak self] in
                OfflineDownloadManager.shared.retry(videoID: videoID)
                self?.reload()
            }
            return cell
        }
        let cell = tableView.dequeueReusableCell(
            withIdentifier: CompactVideoCell.reuseID, for: indexPath) as! CompactVideoCell
        let record = records[indexPath.row]
        cell.configure(with: record.makeProgram())
        cell.configureOfflineBadge(downloaded: true, phase: nil)
        cell.configureCardMenu(nil)
        if let url = OfflineVideoLibrary.shared.thumbnailURL(for: record),
           let data = try? Data(contentsOf: url),
           let image = UIImage(data: data) {
            cell.setThumbnail(image)
        }
        return cell
    }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 1, records.indices.contains(indexPath.row) else { return }
        let record = records[indexPath.row]
        let player = PlayerViewController(
            program: record.makeProgram(), offlineRecord: record)
        openRecordedPlayer(player)
    }

    /// ダウンロード済みの行の横滑りで削除する。
    /// 左へ滑らせると右端から赤い削除の帯 (ゴミ箱の印) が出て、
    /// 最後まで滑らせるか、出た帯を押すと、まず確認を出す。
    /// 了承された場合だけ削除し、削除したら下端に短い知らせを出す。
    /// 帯の形は共用部品 (SwipeDeleteController) で、行の高さいっぱいに
    /// 広がる四角い形にそろえる。
    private func setupSwipeDelete() {
        swipeDelete.targetProvider = { [weak self] point in
            guard let self,
                  let indexPath = self.tableView.indexPathForRow(at: point),
                  indexPath.section == 1,
                  self.records.indices.contains(indexPath.row),
                  let cell = self.tableView.cellForRow(at: indexPath) as? SwipeDeleteBandCell
            else { return nil }
            return (indexPath.row, cell)
        }
        swipeDelete.onDelete = { [weak self] row in
            guard let self, self.records.indices.contains(row) else { return }
            let record = self.records[row]
            OfflineVideoLibrary.shared.remove(videoID: record.videoID)
            self.reload()
            self.noticeView.show("削除しました")
        }
        swipeDelete.confirmBeforeDelete = { [weak self] row, respond in
            guard let self, self.records.indices.contains(row) else {
                respond(false)
                return
            }
            self.confirmDeleteRecord(self.records[row], respond: respond)
        }
        swipeDelete.install(on: tableView)
    }

    /// 横滑り削除の確認。端末内のファイルを消す前に確認を出す
    /// (すべて削除の確認と同じ考え方)。選んだ結果は respond で返す。
    private func confirmDeleteRecord(
        _ record: OfflineVideoRecord, respond: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(
            title: "削除しますか？",
            message: "「\(record.title)」を端末から削除します。サーバーの録画は消えません。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in
            respond(false)
        })
        alert.addAction(UIAlertAction(title: "削除", style: .destructive) { _ in
            respond(true)
        })
        present(alert, animated: true)
    }

    /// スクロールが始まったら、開いたままの帯は閉じる。
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        swipeDelete.reset()
    }

    // MARK: - 削除

    @objc private func deleteAllTapped() {
        guard !records.isEmpty else { return }
        let total = OfflineVideoLibrary.shared.totalBytes
        let alert = UIAlertController(
            title: "すべて削除しますか",
            message: "ダウンロード済みの \(records.count) 件をすべて端末から削除します。\(FileSizeFormat.text(bytes: total)) 空きます。サーバーの録画は消えません。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "すべて削除", style: .destructive) { [weak self] _ in
            OfflineVideoLibrary.shared.removeAll()
            self?.reload()
        })
        present(alert, animated: true)
    }
}

/// 進行中の1件分の行 (変換待ち・変換中・ダウンロード中・失敗)。
/// 題名、状態の文、進み具合の帯、取り消し／再試行のボタンを持つ。
/// 行の組み方はダウンロード済みと同じで、進行中の一覧全体で
/// 1枚の面に平らな行が並び、行の間に区切り線を引く
/// (configureGroupPosition で面の中での位置を受ける)。
final class OfflineProgressCell: UITableViewCell {
    static let reuseID = "OfflineProgressCell"

    var onCancel: (() -> Void)?
    var onRetry: (() -> Void)?
    /// いま表示しているのが失敗の行かどうか (ボタンの行き先の判定)。
    private var isFailedRow = false

    private let cardView = UIView()
    /// 行と行の間の区切り線 (ダウンロード済みの行と同じ作り)。
    private let dividerView = UIView()
    /// 面の上端の制約。面の先頭の行だけ上の間隔を空けるため、
    /// 位置により付け替える (ダウンロード済みの行と同じ)。
    private var cardTopConstraint: NSLayoutConstraint?
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let actionButton = UIButton(type: .system)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        cardView.backgroundColor = AppPalette.panel
        cardView.layer.cornerRadius = 8
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)
        dividerView.backgroundColor = AppPalette.pressed
        dividerView.isHidden = true
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(dividerView)

        titleLabel.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        statusLabel.font = .scaledSystemFont(ofSize: 12)
        statusLabel.textColor = AppPalette.metaText
        statusLabel.numberOfLines = 2
        progressView.tintColor = AppPalette.accent
        progressView.trackTintColor = AppPalette.pressed
        actionButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        actionButton.setTitleColor(AppPalette.text, for: .normal)
        actionButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        actionButton.layer.cornerRadius = 4
        actionButton.layer.borderWidth = 1
        actionButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        actionButton.addTarget(self, action: #selector(actionTapped), for: .touchUpInside)

        let textStack = UIStackView(arrangedSubviews: [titleLabel, statusLabel, progressView])
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(textStack)
        cardView.addSubview(actionButton)
        actionButton.translatesAutoresizingMaskIntoConstraints = false
        cardTopConstraint = cardView.topAnchor.constraint(
            equalTo: contentView.topAnchor, constant: 10)
        NSLayoutConstraint.activate([
            cardTopConstraint!,
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            textStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            textStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 10),
            textStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -10),
            textStack.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -10),
            actionButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -10),
            actionButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            dividerView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 9),
            dividerView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -9),
            dividerView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            dividerView.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    /// 面の中での行の位置を設定する (ダウンロード済みの行と
    /// 同じ組み方: 先頭と単独のときだけ上に間隔を空け、途中の
    /// 行同士は間を空けずにつなげ、末尾以外の行の下端に
    /// 区切り線を出す)。
    func configureGroupPosition(_ position: VideoCell.GroupPosition) {
        switch position {
        case .single:
            cardView.layer.cornerRadius = 8
            cardView.layer.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner,
                .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
            ]
            cardTopConstraint?.constant = 10
            dividerView.isHidden = true
        case .first:
            cardView.layer.cornerRadius = 8
            cardView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            cardTopConstraint?.constant = 10
            dividerView.isHidden = false
        case .middle:
            cardView.layer.cornerRadius = 0
            cardTopConstraint?.constant = 0
            dividerView.isHidden = false
        case .last:
            cardView.layer.cornerRadius = 8
            cardView.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            cardTopConstraint?.constant = 0
            dividerView.isHidden = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        onCancel = nil
        onRetry = nil
    }

    /// 状態に合わせて表示を組み立てる。
    /// detail はダウンロードのバイト数と残り目安 (取れているときだけ)。
    func configure(title: String, phase: OfflineDownloadPhase?,
                   detail: (received: Int64, expected: Int64, remainingSeconds: Double?)?) {
        titleLabel.text = title
        var showsProgress = false
        var isFailed = false
        switch phase {
        case .waitingConversion:
            statusLabel.text = "変換待ち"
        case .converting(let progress):
            if let progress {
                statusLabel.text = "変換中… \(Int(progress))%"
                progressView.progress = Float(progress / 100)
                showsProgress = true
            } else {
                statusLabel.text = "変換中…"
            }
        case .downloading(let fraction):
            var text = "ダウンロード中… \(Int(fraction * 100))%"
            if let detail {
                text += " (\(FileSizeFormat.text(bytes: detail.received)) / \(FileSizeFormat.text(bytes: detail.expected)))"
                if let remaining = detail.remainingSeconds, remaining.isFinite, remaining > 0 {
                    text += " ・ あと約\(Self.remainingText(seconds: remaining))"
                }
            }
            statusLabel.text = text
            progressView.progress = Float(fraction)
            showsProgress = true
        case .failed(let message):
            statusLabel.text = "失敗: \(message)"
            isFailed = true
        case nil:
            statusLabel.text = ""
        }
        progressView.isHidden = !showsProgress
        isFailedRow = isFailed
        actionButton.setTitle(isFailed ? "再試行" : "取り消し", for: .normal)
    }

    /// 残り時間の目安の文 (分単位に丸め、1分未満は「1分未満」)。
    private static func remainingText(seconds: Double) -> String {
        if seconds < 60 { return "1分未満" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes)分" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest > 0 ? "\(hours)時間\(rest)分" : "\(hours)時間"
    }

    @objc private func actionTapped() {
        if isFailedRow {
            onRetry?()
        } else {
            onCancel?()
        }
    }
}
