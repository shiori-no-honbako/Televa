import UIKit

/// 録画結果一覧の画面 (Web 版 RecordingResultsDialog の写し。拡張版だけ)。
///
/// 録画一覧の容量行の「録画結果」から開く。サーバーが記録している
/// 予約録画の結果 (録れた・一部のみ・失敗) を新しい順に並べ、
/// 失敗の理由の案内と、受信の乱れ (ドロップなど) の件数も出す。
/// 録画が残っている結果は、選ぶとその録画の再生画面へ移る。
///
/// 見出し帯はゴミ箱の画面と同じ形: 高さ 60px・地は
/// background-lighten-1、左端は矢印だけの戻るボタン、ページ名 22px。
/// 端からの横スワイプでも戻れる。
final class RecordingResultsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let backButton = RippleButton()
    private let headingBar = UIView()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()

    private var results: [RecordingResult] = []
    private var isLoading = false
    /// 再生画面への移動の処理中か (行の連打で取得と移動が重ならないため)。
    private var isOpeningPlayer = false
    /// 画面の世代。離れた時点で進め、取得の完了時に照合する
    /// (離れたあとに遅れて届いた結果で画面が開かないため)。
    private var screenGeneration = 0

    /// 録画予約タブの中に埋め込まれているか。埋め込みのときは
    /// 自前の見出し帯 (戻るボタン付き) を出さず、一覧を画面の
    /// 上端から始める。子として追加する前に設定すること。
    var isEmbeddedInTab = false

    /// 埋め込みのとき、上部の重ね物 (ロゴ帯 + 切り替え) の高さ。
    /// 重ね物は一覧の上に残るため、一覧の上端にはこの分だけ
    /// 空きを入れる。親 (録画予約タブ) が大きさの確定後に渡す。
    var embeddedTopInset: CGFloat = 0 {
        didSet { applyEmbeddedTopInset() }
    }

    /// 埋め込みのときの上端の空きを一覧へ反映する。
    private func applyEmbeddedTopInset() {
        guard isViewLoaded, isEmbeddedInTab else { return }
        tableView.contentInset.top = embeddedTopInset
        tableView.scrollIndicatorInsets.top = embeddedTopInset
        // 先頭にいるときは、空きに合わせて位置もそろえる。
        if tableView.contentOffset.y > -embeddedTopInset {
            tableView.contentOffset.y = -embeddedTopInset
        }
    }

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "録画結果"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        if !isEmbeddedInTab {
            buildHeadingBar()
        }

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(RecordingResultCell.self, forCellReuseIdentifier: RecordingResultCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76
        tableView.backgroundColor = AppPalette.background
        tableView.separatorStyle = .none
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

        if isEmbeddedInTab {
            tableView.topAnchor.constraint(equalTo: view.topAnchor).isActive = true
        } else {
            tableView.topAnchor.constraint(equalTo: headingBar.bottomAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
        applyEmbeddedTopInset()
    }

    /// 見出し帯 (ゴミ箱の画面と同じ形)。
    private func buildHeadingBar() {
        headingBar.backgroundColor = AppPalette.panel
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        headingBar.layer.shadowColor = UIColor.black.cgColor
        headingBar.layer.shadowOpacity = 0.12
        headingBar.layer.shadowOffset = CGSize(width: 0, height: 3)
        headingBar.layer.shadowRadius = 7
        let headingLabel = UILabel()
        headingLabel.text = "録画結果"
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

    /// タブ内の切り替えで再び表示されたときに、親から読み直させる
    /// (埋め込みでは表示・非表示の切り替えだけでは viewWillAppear が
    /// 呼ばれないため)。
    func reloadForTabDisplay() {
        reloadResults()
    }

    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 拡張オプションが切られたら、この画面は開いたままにしない
        // (別のタブに残っていた画面が、そのまま使えてしまうため)。
        // 埋め込みのときは、親 (録画予約タブ) 側の切り替えの
        // 出し分けに任せ、ここでは戻らない。
        guard AppEdition.recordingResultsEnabled else {
            if !isEmbeddedInTab {
                navigationController?.popViewController(animated: false)
            }
            return
        }
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        isOpeningPlayer = false
        reloadResults()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        screenGeneration += 1
        isOpeningPlayer = false
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func refresh() {
        reloadResults()
    }

    // MARK: - 読み込み

    private func reloadResults() {
        guard !isLoading else {
            refreshControl.endRefreshing()
            return
        }
        isLoading = true
        if results.isEmpty {
            statusLabel.text = "読み込み中です…"
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                self.results = try await APIClient.shared.fetchRecordingResults()
                self.statusLabel.text = self.results.isEmpty ? "まだ録画結果がありません" : nil
                self.tableView.reloadData()
            } catch {
                if self.results.isEmpty {
                    self.statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。"
                } else {
                    // 一覧が出ている状態での失敗も、古い一覧のまま黙らない。
                    self.showFailureNotice("読み直しに失敗しました。前の一覧を表示しています。")
                }
            }
            self.isLoading = false
            self.refreshControl.endRefreshing()
        }
    }

    // MARK: - UITableViewDataSource

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        results.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: RecordingResultCell.reuseID, for: indexPath) as! RecordingResultCell
        cell.configure(with: results[indexPath.row])
        return cell
    }

    // MARK: - UITableViewDelegate

    /// 録画が残っている結果は、録画データを取り直してから再生画面へ移る
    /// (開き先でも番組情報の表示に材料が要るため)。
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard results.indices.contains(indexPath.row),
              let recordedID = results[indexPath.row].recorded_id else { return }
        // 取得中は次の選択を受けない (連打で取得と移動が重ならないため)。
        guard !isOpeningPlayer else { return }
        isOpeningPlayer = true
        let generation = screenGeneration
        Task { [weak self] in
            guard let self else { return }
            let program = await APIClient.shared.fetchVideo(videoID: recordedID)
            self.isOpeningPlayer = false
            // 取得の間に画面を離れていたら、移動も案内もしない。
            guard generation == self.screenGeneration,
                  self.navigationController?.topViewController === self else { return }
            if let program {
                self.openRecordedPlayer(PlayerViewController(program: program))
            } else {
                self.showFailureNotice("録画の情報を取り込めませんでした。接続先とネットワークを確認してください。")
            }
        }
    }

    /// 失敗を短く知らせる (一覧が出ているとき用)。
    private func showFailureNotice(_ message: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

/// 録画結果1件分の行。Web 版の並びどおり: 状態の印 (20px) の右に
/// 番組名・日時と尺の行・案内文、右端に結果の文字。
private final class RecordingResultCell: UITableViewCell {
    static let reuseID = "RecordingResultCell"

    private let statusIconView = UIImageView()
    private let nameLabel = UILabel()
    private let metaLabel = UILabel()
    private let noteLabel = UILabel()
    private let statusLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none

        statusIconView.contentMode = .scaleAspectFit
        statusIconView.translatesAutoresizingMaskIntoConstraints = false

        // 番組名は Web 版どおり 14px 太字、1行で省略。
        nameLabel.font = .scaledSystemFont(ofSize: 14, weight: .bold)
        nameLabel.textColor = AppPalette.text
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        // 日時と尺の行は 12px・不透明度 0.75。
        metaLabel.font = .scaledSystemFont(ofSize: 12)
        metaLabel.textColor = AppPalette.text.withAlphaComponent(0.75)
        metaLabel.numberOfLines = 0
        // 案内文 (失敗の理由・受信の乱れ) は 12px、色は状態で変える。
        noteLabel.font = .scaledSystemFont(ofSize: 12)
        noteLabel.numberOfLines = 0

        let bodyStack = UIStackView(arrangedSubviews: [nameLabel, metaLabel, noteLabel])
        bodyStack.axis = .vertical
        bodyStack.spacing = 2
        bodyStack.translatesAutoresizingMaskIntoConstraints = false

        // 結果の文字は Web 版どおり 13px 太字で、状態の色にする。
        statusLabel.font = .scaledSystemFont(ofSize: 13, weight: .bold)
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        // 行の下端の区切り線 (Web 版の 1px の薄い線)。
        let separator = UIView()
        separator.backgroundColor = UIColor(white: 0.5, alpha: 0.25)
        separator.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(statusIconView)
        contentView.addSubview(bodyStack)
        contentView.addSubview(statusLabel)
        contentView.addSubview(separator)
        NSLayoutConstraint.activate([
            statusIconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            statusIconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 11),
            statusIconView.widthAnchor.constraint(equalToConstant: 20),
            statusIconView.heightAnchor.constraint(equalToConstant: 20),
            bodyStack.leadingAnchor.constraint(equalTo: statusIconView.trailingAnchor, constant: 10),
            bodyStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            bodyStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            statusLabel.leadingAnchor.constraint(equalTo: bodyStack.trailingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            statusLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 11),
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            separator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(with result: RecordingResult) {
        let style = Self.style(for: result.status)
        statusIconView.image = UIImage(
            systemName: style.symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))?
            .withTintColor(style.color, renderingMode: .alwaysOriginal)
        statusLabel.text = style.label
        statusLabel.textColor = style.color
        nameLabel.text = result.name
        metaLabel.text = Self.metaLine(result)
        // 失敗のときは理由の案内、それ以外は受信の乱れがあればその行を出す。
        if result.status == "failed" {
            noteLabel.text = "録画ファイルが作成されませんでした（チューナー不足や受信不良の可能性があります）"
            noteLabel.textColor = Self.failedColor
            noteLabel.isHidden = false
        } else if let dropLine = Self.dropLine(result) {
            noteLabel.text = dropLine
            noteLabel.textColor = Self.partialColor
            noteLabel.isHidden = false
        } else {
            noteLabel.text = nil
            noteLabel.isHidden = true
        }
    }

    // MARK: - 状態ごとの見た目 (Web 版の対応表どおり)

    private static let successColor = UIColor(red: 0x66 / 255, green: 0xBB / 255, blue: 0x6A / 255, alpha: 1)
    private static let partialColor = UIColor(red: 0xFF / 255, green: 0xB3 / 255, blue: 0x40 / 255, alpha: 1)
    private static let failedColor = UIColor(red: 0xEF / 255, green: 0x53 / 255, blue: 0x50 / 255, alpha: 1)

    private static func style(for status: String) -> (label: String, symbol: String, color: UIColor) {
        switch status {
        case "partial":
            return ("一部のみ", "exclamationmark.triangle.fill", partialColor)
        case "failed":
            return ("失敗", "xmark.circle.fill", failedColor)
        default:
            return ("録画できた", "checkmark.circle.fill", successColor)
        }
    }

    /// 「チャンネル名 ・ M/D(曜) HH:mm〜HH:mm」の行。尺が取れている
    /// 結果では「 ・ 尺 ○ / 予定 ○」を続ける (Web 版と同じ)。
    private static func metaLine(_ result: RecordingResult) -> String {
        let startFormatter = DateFormatter()
        startFormatter.locale = Locale(identifier: "ja_JP")
        startFormatter.dateFormat = "M/d(EEE) HH:mm"
        let endFormatter = DateFormatter()
        endFormatter.locale = Locale(identifier: "ja_JP")
        endFormatter.dateFormat = "HH:mm"
        var line = "\(result.channel_name) ・ \(startFormatter.string(from: result.startDate))"
            + "〜\(endFormatter.string(from: result.endDate))"
        if let duration = result.duration {
            line += " ・ 尺 \(playbackTime(duration)) / 予定 \(playbackTime(result.end_at - result.start_at))"
        }
        return line
    }

    /// 受信の乱れの行。0 でない項目だけを「 ・ 」でつなぐ。
    /// どれも無ければ nil (行自体を出さない)。
    private static func dropLine(_ result: RecordingResult) -> String? {
        var parts: [String] = []
        if let count = result.drop_count, count > 0 { parts.append("ドロップ \(count) 件") }
        if let count = result.error_count, count > 0 { parts.append("エラー \(count) 件") }
        if let count = result.scrambling_count, count > 0 { parts.append("スクランブル \(count) 件") }
        return parts.isEmpty ? nil : "受信の乱れ: \(parts.joined(separator: " ・ "))"
    }

    /// 秒数を "m:ss" / "h:mm:ss" の形にする (Web 版 formatPlaybackTime と
    /// 同じく、秒は切り捨て)。
    private static func playbackTime(_ seconds: Double) -> String {
        // サーバーから来た巨大な値で Int への変換が落ちないよう、
        // 安全な変換を使う (TimeFormat.hms と同じ備え)。
        let total = TimeFormat.safeSecondsTruncated(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
