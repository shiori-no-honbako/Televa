import UIKit

/// 予約の状態の文と色 (Web 版の予約カードの状態表示と同じ)。
/// 予約一覧のカードと番組詳細の両方で使う。
enum ReservationStatusDisplay {
    static func text(isRecording: Bool, availability: String) -> String {
        if isRecording { return "録画中" }
        switch availability {
        case "Full": return "録画可能"
        case "Partial": return "一部のみ録画可能"
        default: return "チューナー不足"
        }
    }

    static func color(isRecording: Bool, availability: String) -> UIColor {
        if isRecording { return AppPalette.accent }
        switch availability {
        case "Full": return UIColor(red: 0x4C / 255, green: 0xAF / 255, blue: 0x50 / 255, alpha: 1)
        case "Partial": return AppPalette.warning
        default: return UIColor(red: 0xFF / 255, green: 0x52 / 255, blue: 0x52 / 255, alpha: 1)
        }
    }

    /// 容量の目安の文 (Web 版の「約 1.2 GB」形式)。
    static func sizeText(bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return "約 " + formatter.string(fromByteCount: Int64(bytes))
    }
}

/// 予約の変更の内容。詳細画面から、開いた側 (番組表・予約一覧) へ知らせる。
enum ReservationChange {
    /// 追加・有効/無効の切り替えが済んだあと (変更後の予約本体)。
    case updated(Reservation)
    /// 削除が済んだあと (対象の番組の ID)。
    case removed(programID: String)
    /// 変更後の状態が手元では特定できないため、開いた側での取り直しが要る
    /// (追加した予約が特定できなかった場合と、シリーズ予約の作成)。
    case needsReload
}

/// 番組の詳細画面。番組表で番組を押したときと、予約一覧で予約を押したときの
/// 両方から開く (Web 版の予約詳細の引き出しにあたる画面)。
/// 中身は Web 版の番組情報の並び: 題名 → 局と時刻 → 説明 → ジャンル →
/// 映像・音声 → 詳細情報の節ごと。
/// 予約が無い番組では「予約を追加」、予約済みでは有効/無効の切り替えと
/// 「予約を削除」を出す。録画設定そのものの編集はこの画面では行わない。
final class ReservationDetailViewController: UIViewController {

    /// 追加・切り替え・削除が成功したときに、変更の内容を開いた側
    /// (番組表・予約一覧) へ知らせる。
    var onChanged: ((ReservationChange) -> Void)?
    /// 「視聴」が押されたときに、開いた側へ生放送の再生画面への
    /// 移り方を委ねる (番組表から開いた場合は番組表を閉じる必要があるため)。
    /// 未設定の場合は、この画面が属するナビゲーションへそのまま積む。
    var onWatchRequested: ((LiveChannel) -> Void)?

    private var program: TimeTableProgram
    private var channel: ChannelInfo
    /// 生放送の再生に使うチャンネル情報。番組のチャンネルと一致するものを
    /// チャンネル一覧から探して持つ。取れなければ「視聴」は出さない。
    private var liveChannel: LiveChannel?
    /// 予約の本体。nil は「予約が無い番組」として開かれた状態。
    /// 番組表から予約済みの番組を開いた場合は、予約の番号だけを先に持ち、
    /// 画面を開いたあとで本体を取り直す。
    private var reservation: Reservation?
    private var reservationID: Int?
    /// 土台が EDCB かどうか。nil はまだ分からない状態
    /// (確認中、または確認自体が失敗したとき)。
    private var backendIsEDCB: Bool?
    /// 土台の確認が通信の失敗などでできなかったかどうか。
    /// 「EDCB でない」と取り違えて案内しないために分けて持つ。
    private var backendCheckFailed = false
    /// 予約本体の取り直しに失敗したかどうか。
    private var reservationLoadFailed = false
    private var isWorking = false

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    /// 画面の下端に固定する操作ボタンの帯 (Web 版の引き出しの下端の帯と同じ)。
    /// 中のボタンは rebuildActions で状態に合わせて作り直す。
    private let actionsBar = UIView()
    private let actionsStack = UIStackView()
    /// 見出し帯 (設定の詳細画面などと同じ形)。ナビゲーションバーは
    /// 隠し、戻るボタンと題名はここに出す。
    private let headingBar = UIView()
    private let backButton = RippleButton()
    /// スクロール範囲の下端の決まり。帯が出ているときは帯の上端に、
    /// 帯が無いときは画面の下端に付ける (2本を持って切り替える)。
    private var scrollBottomToBarConstraint: NSLayoutConstraint?
    private var scrollBottomToViewConstraint: NSLayoutConstraint?
    private let logoView = UIImageView()
    private var logoSizeConstraintsConfigured = false
    private var toggle: UISwitch?
    private var watchButton: RippleButton?
    private var addButton: RippleButton?
    private var deleteButton: RippleButton?
    private var seriesButton: RippleButton?
    /// シリーズ予約の作成中フラグ (二重実行の防止)。
    private var isCreatingSeries = false
    /// この番組のシリーズ予約の条件 (特定できた場合だけ持つ)。
    /// ある間は下のボタンを「シリーズ予約を削除」に出し分ける。
    private var seriesCondition: ReservationCondition?
    /// シリーズ予約の削除中フラグ (二重実行の防止)。
    private var isDeletingSeries = false

    /// 予約一覧から開く場合。
    init(reservation: Reservation) {
        self.program = reservation.program
        self.channel = reservation.channel
        self.reservation = reservation
        self.reservationID = reservation.id
        super.init(nibName: nil, bundle: nil)
    }

    /// 番組表から開く場合。reservation は番組に付いてきた要約 (あれば)。
    init(program: TimeTableProgram, channel: ChannelInfo,
         reservationSummary: TimeTableProgramReservation?) {
        self.program = program
        self.channel = channel
        self.reservationID = reservationSummary?.id
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "番組詳細"
        view.backgroundColor = AppPalette.background

        // 見出し帯 (設定の詳細画面などと同じ形: 高さ 60、左端は
        // 矢印だけの戻るボタン、題名は 22pt の中太で左寄せ、地は
        // 敷かず画面の地へそのまま載せる)。ナビゲーションバーは
        // viewWillAppear で隠す。
        headingBar.backgroundColor = .clear
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        backButton.setImage(
            UIImage(systemName: "chevron.left")?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)
        // 矢印だけでも押しやすいよう、当たり判定は広めに取る。
        backButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        let headingLabel = UILabel()
        headingLabel.text = "番組詳細"
        headingLabel.font = .scaledSystemFont(ofSize: 22, weight: .semibold)
        headingLabel.textColor = AppPalette.text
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
        // 画面の左端からの横スワイプでも前の画面へ戻れるようにする
        // (見出し帯の矢印ボタンと両立させる)。
        installEdgeSwipeBack(action: #selector(goBack))

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        // 操作ボタンの帯。Web 版の引き出しの下端と同じく、高さ 52、
        // 地は一段明るい面 (panel)、上端に 1px の線 (pressed)。
        // ボタンは右寄せの横並びで、帯の中身は rebuildActions が作る。
        actionsBar.backgroundColor = AppPalette.panel
        actionsBar.translatesAutoresizingMaskIntoConstraints = false
        actionsBar.isHidden = true
        view.addSubview(actionsBar)
        let actionsBarTopLine = UIView()
        actionsBarTopLine.backgroundColor = AppPalette.pressed
        actionsBarTopLine.translatesAutoresizingMaskIntoConstraints = false
        actionsBar.addSubview(actionsBarTopLine)
        actionsStack.axis = .horizontal
        actionsStack.spacing = 6
        actionsStack.alignment = .center
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        actionsBar.addSubview(actionsStack)
        NSLayoutConstraint.activate([
            actionsBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            actionsBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            actionsBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            actionsBarTopLine.topAnchor.constraint(equalTo: actionsBar.topAnchor),
            actionsBarTopLine.leadingAnchor.constraint(equalTo: actionsBar.leadingAnchor),
            actionsBarTopLine.trailingAnchor.constraint(equalTo: actionsBar.trailingAnchor),
            actionsBarTopLine.heightAnchor.constraint(equalToConstant: 1),
            // 帯の高さはボタン (36) と上下の余白 (8 ずつ) で決まる 52 が基本。
            // ホームバーのある端末では、その分だけ帯が下へ伸びて
            // ボタンがホームバーに重ならないようにする。
            actionsStack.topAnchor.constraint(equalTo: actionsBar.topAnchor, constant: 8),
            actionsStack.bottomAnchor.constraint(equalTo: actionsBar.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            actionsStack.trailingAnchor.constraint(equalTo: actionsBar.trailingAnchor, constant: -16),
            actionsStack.leadingAnchor.constraint(greaterThanOrEqualTo: actionsBar.leadingAnchor, constant: 16),
        ])
        scrollBottomToBarConstraint = scrollView.bottomAnchor.constraint(equalTo: actionsBar.topAnchor)
        // 操作の帯が出ていないときの下端は、画面の最下端ではなく
        // セーフエリアの下端に留める (最下端まで伸ばすと末尾が
        // 下部バーの裏に入り込み、届かなくなるため)。
        scrollBottomToViewConstraint = scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        scrollBottomToViewConstraint?.isActive = true

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: headingBar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32),
        ])

        rebuildContent()
        loadLogo()
        loadBackendAndReservation()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 見出し帯を自前で出すため、ナビゲーションバーは隠す
        // (設定の詳細画面などと同じ扱い)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    // MARK: - 読み込み

    private func loadLogo() {
        let channelID = channel.display_channel_id
        Task { [weak self] in
            guard let data = try? await APIClient.shared.fetchChannelLogo(channelID: channelID),
                  let image = UIImage(data: data) else { return }
            self?.logoView.image = image
            self?.logoView.isHidden = false
        }
    }

    /// 土台の確認と、予約本体の取り直し (番組表から開いた場合) を行う。
    /// あわせて「視聴」用に、番組のチャンネルと一致する生放送の
    /// チャンネル情報をチャンネル一覧から探す。
    private func loadBackendAndReservation() {
        Task { [weak self] in
            guard let self else { return }
            async let backend = APIClient.shared.fetchServerBackendResult()
            async let channels = APIClient.shared.fetchChannels()
            async let creatingCondition = ReservationConditions.findCreatingCondition(
                title: self.program.title, seriesTitle: nil,
                networkID: self.program.network_id, serviceID: self.program.service_id,
                transportStreamID: self.channel.transport_stream_id)
            if let reservationID = self.reservationID, self.reservation == nil {
                if let fetched = try? await APIClient.shared.fetchReservation(id: reservationID) {
                    self.reservation = fetched
                } else {
                    self.reservationLoadFailed = true
                }
            }
            switch await backend {
            case .backend(let value):
                self.backendIsEDCB = value == "EDCB"
                self.backendCheckFailed = false
            case .unavailable:
                // 取れなかっただけでは「EDCB でない」とは言えない。
                self.backendIsEDCB = nil
                self.backendCheckFailed = true
            }
            if let response = try? await channels {
                self.liveChannel = response.groups
                    .flatMap { $0.channels }
                    .first { $0.id == self.program.channel_id }
            }
            // シリーズ予約の条件の有無も、ボタンの出し分けのため
            // ここで合わせて持っておく (特定できなければ無いものとして
            // 「シリーズ予約」の表示に倒す)。
            self.seriesCondition = await creatingCondition
            self.rebuildContent()
        }
    }

    /// いま放送中かどうか (開始時刻は含み、終了時刻は含まない。本家と同じ)。
    private var isOnAirNow: Bool {
        guard let start = program.startDate, let end = program.endDate else { return false }
        let now = Date()
        return start <= now && now < end
    }

    /// 「視聴」を出せるかどうか。放送中で、チャンネル情報が取れていて、
    /// 視聴できないことが明示されていない場合だけ (本家の条件と同じ)。
    private var canWatchNow: Bool {
        guard isOnAirNow, let liveChannel else { return false }
        return liveChannel.is_watchable != false
    }

    // MARK: - 中身の組み立て

    /// 状態 (予約の有無・土台) が変わるたびに中身を作り直す。
    private func rebuildContent() {
        for view in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        toggle = nil
        watchButton = nil
        addButton = nil
        deleteButton = nil

        let isPast = (program.endDate ?? .distantFuture) < Date()
        let isRecording = reservation?.is_recording_in_progress ?? false

        // 注意の帯。Web 版の番組情報の先頭に出るものと同じ文。
        if let reservation {
            if reservation.recording_availability == "Partial" {
                contentStack.addArrangedSubview(makeBanner(
                    text: "チューナー不足のため、この番組は一部のみ録画されます。優先度を上げるか、重複する録画予約を調整してください。",
                    color: AppPalette.warning))
            } else if reservation.recording_availability == "Unavailable" {
                contentStack.addArrangedSubview(makeBanner(
                    text: "チューナー不足のため、この番組は録画できません。優先度を上げるか、重複する録画予約を削除してください。",
                    color: UIColor(red: 0xFF / 255, green: 0x52 / 255, blue: 0x52 / 255, alpha: 1)))
            }
        }
        if backendCheckFailed && !isPast {
            contentStack.addArrangedSubview(makeBanner(
                text: "サーバーの土台を確認できませんでした。接続先とネットワークを確認してください。",
                color: AppPalette.warning))
        } else if backendIsEDCB == false && !isPast {
            contentStack.addArrangedSubview(makeBanner(
                text: "録画予約機能は EDCB バックエンド選択時のみ利用できます。",
                color: AppPalette.accent))
        }

        // 題名。本家の予約カードと同じく letter-spacing 0.07em を
        // カーニングで当てる。
        let titleFont = UIFont.scaledSystemFont(ofSize: 17, weight: .bold)
        let titleText = makeSelectableTextView()
        titleText.attributedText = NSAttributedString(
            string: program.title,
            attributes: [.font: titleFont,
                         .foregroundColor: AppPalette.text])
            .applyingLetterSpacing(titleFont.pointSize * 0.07)
        contentStack.addArrangedSubview(titleText)

        // 局ロゴ + 「Ch: 番号 局名」と時刻。
        logoView.contentMode = .scaleAspectFill
        logoView.clipsToBounds = true
        logoView.backgroundColor = AppPalette.placeholder
        logoView.layer.cornerRadius = 4
        logoView.isHidden = logoView.image == nil
        logoView.translatesAutoresizingMaskIntoConstraints = false
        if !logoSizeConstraintsConfigured {
            logoSizeConstraintsConfigured = true
            logoView.widthAnchor.constraint(equalToConstant: 40).isActive = true
            logoView.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }

        let channelText = makeSelectableTextView()
        let channelNumber = channel.channel_number.map { "Ch: \($0) " } ?? ""
        channelText.font = .scaledSystemFont(ofSize: 13)
        channelText.textColor = AppPalette.text
        channelText.text = channelNumber + channel.name
        // ラベルのときと同じく1行で末尾を省略する。
        channelText.textContainer.maximumNumberOfLines = 1
        channelText.textContainer.lineBreakMode = .byTruncatingTail

        let timeText = makeSelectableTextView()
        timeText.font = .scaledSystemFont(ofSize: 12)
        timeText.textColor = AppPalette.metaText
        timeText.text = TimeFormat.recordingTimeText(
            start: program.startDate, end: program.endDate, durationSeconds: program.duration)

        let channelStack = UIStackView(arrangedSubviews: [channelText, timeText])
        channelStack.axis = .vertical
        channelStack.spacing = 2
        let broadcasterRow = UIStackView(arrangedSubviews: [logoView, channelStack])
        broadcasterRow.axis = .horizontal
        broadcasterRow.alignment = .center
        broadcasterRow.spacing = 10
        contentStack.addArrangedSubview(broadcasterRow)

        // 説明文。題名と同じく letter-spacing 0.07em を当てる。
        if let description = program.description, !description.isEmpty {
            let descriptionFont = UIFont.scaledSystemFont(ofSize: 13)
            let descriptionText = makeSelectableTextView()
            descriptionText.attributedText = NSAttributedString(
                string: description,
                attributes: [.font: descriptionFont,
                             .foregroundColor: AppPalette.text])
                .applyingLetterSpacing(descriptionFont.pointSize * 0.07)
            contentStack.addArrangedSubview(descriptionText)
        }

        // ジャンルの印。再生画面の番組情報と同じ形 (地は pressed、
        // 字は 10.5pt、内側の余白は 3pt、印の間隔は横 4pt・行間 4pt)
        // で、幅に収まらなければ次の行へ折り返す。
        if let genres = program.genres, !genres.isEmpty {
            let chipFlow = ChipFlowView()
            chipFlow.horizontalSpacing = 4
            chipFlow.verticalSpacing = 4
            for genre in genres {
                let chip = BadgeLabel()
                chip.text = "\(genre.major) / \(genre.middle)"
                chip.font = .scaledSystemFont(ofSize: 10.5)
                chip.textColor = AppPalette.text
                chip.backgroundColor = AppPalette.pressed
                chip.layer.cornerRadius = 4
                chip.clipsToBounds = true
                chip.textInsets = UIEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
                chipFlow.addSubview(chip)
            }
            contentStack.addArrangedSubview(chipFlow)
        }

        // 映像・音声の情報。
        var statusLines: [String] = []
        if let codec = program.video_codec, let resolution = program.video_resolution {
            statusLines.append("映像: \(codec) / \(resolution)")
        }
        if let audioType = program.primary_audio_type {
            var line = "主音声: \(audioType)"
            if let rate = program.primary_audio_sampling_rate { line += " \(rate)" }
            if let language = program.primary_audio_language { line += " / \(language)" }
            statusLines.append(line)
        }
        if let audioType = program.secondary_audio_type {
            var line = "副音声: \(audioType)"
            if let rate = program.secondary_audio_sampling_rate { line += " \(rate)" }
            if let language = program.secondary_audio_language { line += " / \(language)" }
            statusLines.append(line)
        }
        for line in statusLines {
            let text = makeSelectableTextView()
            text.font = .scaledSystemFont(ofSize: 12)
            text.textColor = AppPalette.metaText
            text.text = line
            contentStack.addArrangedSubview(text)
        }

        // 詳細情報 (見出しと本文の組)。並びは見出しの順にそろえる
        // (Web 版はサーバーの返した順だが、こちらでは順序を保てないため)。
        // 見出しと本文の形は、再生画面の説明の並びと同じ (見出しは
        // 18pt 太字、本文は 12pt で行間 168% 相当、見出しと本文の
        // 間は 8pt)。
        if let detail = program.detail {
            for heading in detail.keys.sorted() {
                guard let body = detail[heading], !body.isEmpty else { continue }
                let headingText = makeSelectableTextView()
                headingText.font = .scaledSystemFont(ofSize: 18, weight: .bold)
                headingText.textColor = AppPalette.text
                headingText.text = heading
                let bodyText = makeSelectableTextView()
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = 12 * 0.68
                bodyText.attributedText = NSAttributedString(string: body, attributes: [
                    .font: UIFont.scaledSystemFont(ofSize: 12),
                    .foregroundColor: AppPalette.metaText,
                    .paragraphStyle: paragraph,
                ])
                let section = UIStackView(arrangedSubviews: [headingText, bodyText])
                section.axis = .vertical
                section.spacing = 8
                contentStack.addArrangedSubview(section)
            }
        }

        // 予約まわりの情報 (状態・コメント・サイズ・有効/無効の切り替え)。
        // 終了済みの番組には出さない (Web 版と同じ)。
        // 操作ボタンは本文ではなく、画面下端の帯にまとめる (rebuildActions)。
        if !isPast {
            if let reservation {
                contentStack.addArrangedSubview(makeDivider())
                buildReservationSection(reservation: reservation, isRecording: isRecording)
            } else if reservationID != nil {
                // 番組表から開いて予約本体を取り直している途中 (または失敗)。
                let text = makeSelectableTextView()
                text.font = .scaledSystemFont(ofSize: 13)
                text.textColor = AppPalette.metaText
                text.text = reservationLoadFailed
                    ? "予約の情報を読み込めませんでした。画面を開き直してください。"
                    : "読み込み中…"
                contentStack.addArrangedSubview(text)
            }
        }
        rebuildActions(isPast: isPast)
    }

    /// 予約済みの場合の部分: 状態と有効/無効の切り替え
    /// (削除ボタンは画面下端の帯に置く)。
    private func buildReservationSection(reservation: Reservation, isRecording: Bool) {
        let statusRow = UIStackView()
        statusRow.axis = .horizontal
        statusRow.spacing = 8
        statusRow.alignment = .center
        let statusTitle = makeSelectableTextView()
        statusTitle.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        statusTitle.textColor = AppPalette.text
        statusTitle.text = "予約の状態"
        let chip = BadgeLabel()
        chip.text = ReservationStatusDisplay.text(
            isRecording: isRecording, availability: reservation.recording_availability)
        chip.font = .scaledSystemFont(ofSize: 11, weight: .semibold)
        chip.textColor = .white
        chip.backgroundColor = ReservationStatusDisplay.color(
            isRecording: isRecording, availability: reservation.recording_availability)
        chip.layer.cornerRadius = 4
        chip.clipsToBounds = true
        chip.textInsets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        statusRow.addArrangedSubview(statusTitle)
        statusRow.addArrangedSubview(chip)
        statusRow.addArrangedSubview(UIView())
        contentStack.addArrangedSubview(statusRow)

        if !reservation.comment.isEmpty {
            let commentText = makeSelectableTextView()
            commentText.font = .scaledSystemFont(ofSize: 12)
            commentText.textColor = AppPalette.metaText
            commentText.text = "コメント: \(reservation.comment)"
            contentStack.addArrangedSubview(commentText)
        }
        let sizeText = makeSelectableTextView()
        sizeText.font = .scaledSystemFont(ofSize: 12)
        sizeText.textColor = AppPalette.metaText
        sizeText.text = "録画予定サイズ: "
            + ReservationStatusDisplay.sizeText(bytes: reservation.estimated_recording_file_size)
        contentStack.addArrangedSubview(sizeText)

        // 有効/無効の切り替え。録画中は切り替えられない (Web 版と同じ)。
        // 手動予約には録画側に「無効」の状態が無いため、切り替え自体を
        // 出さず「有効」の固定表示にする (Web 版の予約詳細と同じ)。
        // 切り替えを出してしまうと、押したときにサーバー側で失敗する。
        let toggleRow = UIStackView()
        toggleRow.axis = .horizontal
        toggleRow.alignment = .center
        toggleRow.spacing = 10
        let toggleLabel = UILabel()
        toggleLabel.text = "この予約を有効にする"
        toggleLabel.font = .scaledSystemFont(ofSize: 14)
        toggleLabel.textColor = AppPalette.text
        toggleRow.addArrangedSubview(toggleLabel)
        toggleRow.addArrangedSubview(UIView())
        if isRecording {
            let recordingLabel = UILabel()
            recordingLabel.text = "録画中"
            recordingLabel.font = .scaledSystemFont(ofSize: 13)
            recordingLabel.textColor = AppPalette.accent
            toggleRow.addArrangedSubview(recordingLabel)
        } else if reservation.isManualReservation {
            let enabledLabel = UILabel()
            enabledLabel.text = "有効"
            enabledLabel.font = .scaledSystemFont(ofSize: 13)
            enabledLabel.textColor = AppPalette.metaText
            toggleRow.addArrangedSubview(enabledLabel)
        } else {
            let toggle = UISwitch()
            toggle.isOn = reservation.record_settings.is_enabled
            toggle.addTarget(self, action: #selector(toggleChanged(_:)), for: .valueChanged)
            self.toggle = toggle
            toggleRow.addArrangedSubview(toggle)
        }
        contentStack.addArrangedSubview(toggleRow)
    }

    // MARK: - 操作ボタンの帯

    /// 画面下端の帯の中身を、状態に合わせて作り直す。
    /// 並びは Web 版の引き出しの下端と同じで、左から「視聴」→
    /// 「予約を削除」→「予約を追加」の順の右寄せ横並び
    /// (削除と追加は同時には出ない)。
    /// 終了済みの番組と、予約本体の取り直し中は帯ごと隠す。
    /// 取り直しに失敗したときは、予約の情報が無くても出せる操作
    /// (放送中なら「視聴」) だけを出す。予約の追加・削除・シリーズ
    /// 予約は、予約が本当にあるかどうか分からない間は出さない。
    private func rebuildActions(isPast: Bool) {
        for view in actionsStack.arrangedSubviews {
            actionsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        watchButton = nil
        addButton = nil
        deleteButton = nil
        seriesButton = nil

        let isLoadingReservation = reservation == nil && reservationID != nil
            && !reservationLoadFailed
        guard !isPast, !isLoadingReservation else {
            setActionsBarVisible(false)
            return
        }
        if reservationLoadFailed, reservation == nil, reservationID != nil {
            if canWatchNow {
                let button = makeActionButton(
                    title: "視聴", systemImage: "play.fill",
                    action: #selector(watchTapped))
                watchButton = button
                actionsStack.addArrangedSubview(button)
                setActionsBarVisible(true)
            } else {
                setActionsBarVisible(false)
            }
            return
        }

        // 「視聴」。いま放送中の番組のときだけ、並びの先頭に出す
        // (Web 版の番組詳細で、操作ボタンの先頭に「視聴」があるのと同じ)。
        if canWatchNow {
            let button = makeActionButton(
                title: "視聴", systemImage: "play.fill",
                action: #selector(watchTapped))
            watchButton = button
            actionsStack.addArrangedSubview(button)
        }
        if reservation != nil {
            // 「予約を削除」。
            let button = makeActionButton(
                title: "予約を削除", systemImage: "trash",
                action: #selector(deleteTapped))
            button.isEnabled = !isWorking
            deleteButton = button
            actionsStack.addArrangedSubview(button)
        } else {
            // 「予約を追加」。
            let button = makeActionButton(
                title: "予約を追加", systemImage: "timer",
                action: #selector(addTapped))
            // 土台が EDCB でない間は押せない (Web 版と同じ)。
            button.isEnabled = backendIsEDCB == true && !isWorking
            button.alpha = button.isEnabled ? 1 : 0.5
            addButton = button
            actionsStack.addArrangedSubview(button)
        }
        // 「シリーズ予約」。Web 版の予約詳細と同じく、並びの最後に
        // 出す。押すと、この番組の名前から作った
        // キーワード + 同じチャンネルの自動予約の条件が作られ、
        // 以後は自動で予約される。拡張オプションのトグルからは
        // 外し、「予約を追加」と同じ条件 (土台が EDCB のときだけ
        // 押せる) に寄せた。
        // この番組の条件が既にある場合は「シリーズ予約を削除」に
        // 出し分け、その場で条件を消せるようにする。
        let hasSeriesCondition = seriesCondition != nil
        let seriesActionButton = makeActionButton(
            title: hasSeriesCondition ? "シリーズ予約を削除" : "シリーズ予約",
            systemImage: hasSeriesCondition ? "calendar.badge.minus" : "calendar.badge.plus",
            action: hasSeriesCondition ? #selector(seriesDeleteTapped) : #selector(seriesTapped))
        // 土台が EDCB でない間は押せない (Web 版と同じ)。
        seriesActionButton.isEnabled = backendIsEDCB == true && !isWorking
            && !isCreatingSeries && !isDeletingSeries
        seriesActionButton.alpha = seriesActionButton.isEnabled ? 1 : 0.5
        seriesButton = seriesActionButton
        actionsStack.addArrangedSubview(seriesActionButton)
        setActionsBarVisible(true)
    }

    /// 帯の表示・非表示と、スクロール範囲の下端の付け替え。
    private func setActionsBarVisible(_ visible: Bool) {
        actionsBar.isHidden = !visible
        // 付け替えは外す方を先にする (一瞬でも両方が効いて
        // 制約がぶつかる状態を作らないため)。
        if visible {
            scrollBottomToViewConstraint?.isActive = false
            scrollBottomToBarConstraint?.isActive = true
        } else {
            scrollBottomToBarConstraint?.isActive = false
            scrollBottomToViewConstraint?.isActive = true
        }
    }

    /// 操作ボタンの共通の作り (録画一覧・ゴミ箱の操作帯のボタンと
    /// 同じ形)。塗りつぶしは使わず、地は透明、枠線 1pt、角丸 4、
    /// 文字は 13.5 の太字、内側の余白は上下 8・左右 12、
    /// 絵と文字の間は 4。高さは 36 に固定する。
    /// 3つ並ぶと幅が足りず文字が途中で切れたため (実機の報告)、
    /// それでも足りないときは文字を小さくして収める
    /// (切れるより読める形を優先する)。
    private func makeActionButton(
        title: String, systemImage: String, action: Selector
    ) -> RippleButton {
        let button = RippleButton()
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .scaledSystemFont(ofSize: 13.5, weight: .semibold)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.75
        let icon = UIImage(
            systemName: systemImage,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular))
        button.setImage(icon, for: .normal)
        button.imageEdgeInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 2)
        button.titleEdgeInsets = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 0)
        button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        button.setTitleColor(AppPalette.text, for: .normal)
        button.tintColor = AppPalette.text
        button.backgroundColor = .clear
        button.layer.cornerRadius = 4
        button.layer.borderWidth = 1
        button.layer.borderColor = AppPalette.fieldBorder.cgColor
        button.clipsToBounds = true
        button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    /// 選択してコピーできる本文の表示 (編集不可・選択可のテキスト表示)。
    /// 見た目が UILabel と同じになるよう、内側の余白と行の断片の
    /// 余白を消し、地は透明にする。リンクや電話番号などの自動検出は
    /// 付けない。自分ではスクロールせず、画面のスクロールの中で
    /// 一緒に動く (選択の長押しとスクロールのドラッグは取り合わない)。
    private func makeSelectableTextView() -> UITextView {
        let textView = UITextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.contentInset = .zero
        textView.dataDetectorTypes = []
        return textView
    }

    private func makeBanner(text: String, color: UIColor) -> UIView {
        let textView = makeSelectableTextView()
        textView.font = .scaledSystemFont(ofSize: 12.5)
        textView.textColor = AppPalette.text
        textView.text = text
        let container = UIView()
        container.backgroundColor = color.withAlphaComponent(0.18)
        container.layer.cornerRadius = 12
        container.layer.borderWidth = 1
        container.layer.borderColor = color.withAlphaComponent(0.7).cgColor
        textView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            textView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            textView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            textView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
        ])
        return container
    }

    private func makeDivider() -> UIView {
        let divider = UIView()
        divider.backgroundColor = AppPalette.panel
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return divider
    }

    // MARK: - 操作

    /// 「視聴」が押されたら、そのチャンネルの生放送の再生画面へ移る。
    /// 移り方は開いた側に委ねる (番組表から開いた場合は番組表を閉じる)。
    /// 委ね先が無い場合は、この画面が属するナビゲーションへそのまま積む。
    @objc private func watchTapped() {
        guard let liveChannel else { return }
        if let onWatchRequested {
            onWatchRequested(liveChannel)
        } else {
            // 生放送も録画と同じく常駐の入れ物で開く (小さい窓に
            // できる)。入れ物にたどり着けない場所では押し込みに落ちる。
            openLivePlayer(LivePlayerFactory.makePlayer(channel: liveChannel))
        }
    }

    @objc private func addTapped() {
        guard !isWorking else { return }
        isWorking = true
        rebuildContent()
        Task { [weak self] in
            guard let self else { return }
            do {
                // 既定の録画設定が取れなかったら、代用の設定では作らず
                // 失敗として知らせる (下の catch で表示される)。
                let settings = try await APIClient.shared.fetchDefaultRecordSettings()
                try await APIClient.shared.addReservation(
                    programID: self.program.id, recordSettings: settings)
                // 追加できた予約の本体を取り直して、状態表示に切り替える。
                var created: Reservation?
                var fetchedReservations: [Reservation] = []
                if let list = try? await APIClient.shared.fetchReservations() {
                    fetchedReservations = list.reservations
                    if let found = list.reservations.first(where: { $0.program.id == self.program.id }) {
                        self.reservation = found
                        self.reservationID = found.id
                        created = found
                    }
                }
                self.isWorking = false
                if let created {
                    self.onChanged?(.updated(created))
                    self.rebuildContent()
                    self.showAlert(title: "録画予約を追加しました",
                                   message: Self.addedMessage(
                                       program: self.program, created: created,
                                       reservations: fetchedReservations))
                } else {
                    // 追加はできたが取り直せなかった場合は、一覧側の
                    // 再読み込みに任せて画面を戻す。
                    self.onChanged?(.needsReload)
                    self.navigationController?.popViewController(animated: true)
                }
            } catch {
                self.isWorking = false
                self.rebuildContent()
                // 追加が失敗し、サーバーから具体的な理由が返らなかった
                // 場合だけ、他の予約と重なっていないかを手元で確かめ、
                // 重なりがあれば相手を添える。具体的な理由がある失敗と
                // 通信エラーなどは、従来の表示のままにする。
                // (文が入った失敗は、追加の送信への応答からだけ生じる。
                // 既定の設定の取得は別の失敗の形で返るため、ここでは
                // 混ざらない。)
                if let apiError = error as? APIError, case .message(let text) = apiError,
                   text == Self.genericAddFailureMessage {
                    let overlaps = await Self.fetchOverlaps(for: self.program)
                    if !overlaps.isEmpty {
                        self.showAlert(title: "録画予約を追加できませんでした",
                                       message: text + "\n\n" + Self.overlapNote(overlaps))
                        return
                    }
                }
                self.showAlert(title: "録画予約を追加できませんでした",
                               message: Self.message(from: error, fallback: Self.genericAddFailureMessage))
            }
        }
    }

    /// サーバーから具体的な理由が返らなかったときの追加失敗の文
    /// (APIClient の予約追加の既定文と同じ文)。
    private static let genericAddFailureMessage = "録画予約の追加に失敗しました。"

    /// 追加成功のアラートの文。作られた予約が、他の予約との重なりに
    /// よるチューナー不足で録画できない・一部しか録画できない状態なら、
    /// その旨と、重なっている予約を添える。
    private static func addedMessage(
        program: TimeTableProgram, created: Reservation, reservations: [Reservation]
    ) -> String {
        var message = program.title
        switch created.recording_availability {
        case "Unavailable":
            message += "\n\nただし、チューナー不足のため、このままでは録画できません。"
        case "Partial":
            message += "\n\nただし、チューナー不足のため、このままでは一部のみ録画されます。"
        default:
            return message
        }
        let overlaps = overlappingReservations(
            for: program, in: reservations, excludingID: created.id)
        if !overlaps.isEmpty {
            message += "\n" + overlapNote(overlaps)
        }
        return message
    }

    /// 予約一覧を取り直して、対象の番組と時刻が重なる有効な予約を返す。
    /// 一覧が取れなければ空を返す (呼び出し側は従来の表示に倒す)。
    private static func fetchOverlaps(for program: TimeTableProgram) async -> [Reservation] {
        guard let list = try? await APIClient.shared.fetchReservations() else { return [] }
        return overlappingReservations(for: program, in: list.reservations, excludingID: nil)
    }

    /// 対象の番組と時刻が重なる予約を探す。無効な予約はチューナーを
    /// 使わないため除き、開始時刻の早い順に並べる。
    private static func overlappingReservations(
        for program: TimeTableProgram, in reservations: [Reservation], excludingID: Int?
    ) -> [Reservation] {
        guard let start = program.startDate, let end = program.endDate else { return [] }
        return reservations
            .filter { reservation in
                if let excludingID, reservation.id == excludingID { return false }
                guard reservation.record_settings.is_enabled,
                      let otherStart = reservation.program.startDate,
                      let otherEnd = reservation.program.endDate else { return false }
                return start < otherEnd && otherStart < end
            }
            .sorted { ($0.program.startDate ?? .distantFuture) < ($1.program.startDate ?? .distantFuture) }
    }

    /// 重なっている予約の一覧の文 (番組名・チャンネル・時刻)。
    private static func overlapNote(_ overlaps: [Reservation]) -> String {
        var lines = ["重なっている予約:"]
        for reservation in overlaps {
            let program = reservation.program
            var line = "・\(program.title)（\(reservation.channel.name)）"
            if let start = program.startDate, let end = program.endDate {
                let startText = BroadcastTime.formatter(dateFormat: "M/d (E) H:mm").string(from: start)
                let endText = BroadcastTime.formatter(dateFormat: "H:mm").string(from: end)
                line += " " + TimeFormat.apply28HourClock("\(startText) ～ \(endText)")
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// 「シリーズ予約」が押されたら、この番組の名前から作った
    /// キーワード + 同じチャンネルの自動予約の条件を作る
    /// (Web 版の予約詳細の「シリーズ予約」と同じ手順)。
    /// 使う録画設定は、この予約の設定 (予約がある場合) か既定の設定
    /// (Web 版は編集中の設定を優先するが、この画面には録画設定の
    /// 編集が無いため、予約の設定から取る)。
    @objc private func seriesTapped() {
        guard !isCreatingSeries, !isWorking else { return }
        isCreatingSeries = true
        rebuildContent()
        let source = program
        let channelInfo = channel
        let existingSettings = reservation?.record_settings
        Task { [weak self] in
            guard let self else { return }
            let recordSettings: RecordSettings
            if let existingSettings {
                recordSettings = existingSettings
            } else {
                do {
                    recordSettings = try await APIClient.shared.fetchDefaultRecordSettings()
                } catch {
                    // 既定の録画設定が取れなかったら、代用の設定では
                    // 作らず、その旨を知らせて終わる。
                    self.isCreatingSeries = false
                    self.rebuildContent()
                    self.showAlert(
                        title: "シリーズ予約を作成できませんでした",
                        message: "録画設定を取得できなかったため、予約は作成していません。通信状態を確認して、もう一度お試しください。")
                    return
                }
            }
            let result = await ReservationConditions.addSeriesReservation(
                title: source.title, seriesTitle: nil,
                networkID: source.network_id, serviceID: source.service_id,
                transportStreamID: channelInfo.transport_stream_id,
                recordSettings: recordSettings)
            self.isCreatingSeries = false
            self.rebuildContent()
            var needsConditionRefresh = false
            switch result {
            case .created(let keyword):
                // 条件に合う番組へ予約が付くため、開いた側には
                // 取り直しを頼む (どの番組に付くかは手元では分からない)。
                self.onChanged?(.needsReload)
                self.showAlert(
                    title: "シリーズ予約を作成しました",
                    message: "以後の「\(keyword)」は自動で予約されます。")
                needsConditionRefresh = true
            case .duplicate:
                self.showAlert(
                    title: "すでに作成されています",
                    message: "このシリーズの自動予約はすでに作成されています。")
                needsConditionRefresh = true
            case .failed(let error):
                self.showAlert(
                    title: "シリーズ予約を作成できませんでした",
                    message: Self.message(from: error, fallback: "キーワード自動予約条件の追加に失敗しました。"))
            }
            if needsConditionRefresh {
                // 作成の結果に合わせて条件の有無を取り直し、
                // ボタンの出し分けに反映する (条件があれば
                // 「シリーズ予約を削除」になる)。
                await self.refreshSeriesCondition()
                self.rebuildContent()
            }
        }
    }

    /// この番組のシリーズ予約の条件を取り直し、ボタンの出し分けに
    /// 反映できるよう持っておく。特定できなかった場合 (取得の失敗・
    /// 一致なし・複数一致) は、条件が無いものとして
    /// 「シリーズ予約」の表示に倒す。
    private func refreshSeriesCondition() async {
        seriesCondition = await ReservationConditions.findCreatingCondition(
            title: program.title, seriesTitle: nil,
            networkID: program.network_id, serviceID: program.service_id,
            transportStreamID: channel.transport_stream_id)
    }

    /// 「シリーズ予約を削除」が押されたら、確認を挟んでから
    /// この番組の条件を削除する。条件を消しても、その条件で
    /// 作られた予約は残る (サーバー側の仕様)。
    @objc private func seriesDeleteTapped() {
        guard let condition = seriesCondition,
              !isDeletingSeries, !isCreatingSeries, !isWorking else { return }
        let alert = UIAlertController(
            title: "シリーズ予約を削除しますか？",
            message: "キーワード自動予約（\(conditionLabel(condition))）の条件を削除します。\nすでに作成された録画予約はそのまま残ります。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "削除する", style: .destructive) { [weak self] _ in
            self?.performSeriesDelete(condition: condition)
        })
        present(alert, animated: true)
    }

    private func performSeriesDelete(condition: ReservationCondition) {
        guard !isDeletingSeries else { return }
        isDeletingSeries = true
        rebuildContent()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.deleteReservationCondition(id: condition.id)
                self.isDeletingSeries = false
                self.seriesCondition = nil
                self.rebuildContent()
                self.showAlert(
                    title: "シリーズ予約を削除しました",
                    message: "キーワード自動予約（\(self.conditionLabel(condition))）を削除しました。すでに作成された録画予約はそのまま残ります。")
            } catch {
                self.isDeletingSeries = false
                self.rebuildContent()
                self.showAlert(
                    title: "自動予約の条件を削除できませんでした",
                    message: Self.message(from: error, fallback: "キーワード自動予約条件の削除に失敗しました。"))
            }
        }
    }

    @objc private func toggleChanged(_ sender: UISwitch) {
        guard let reservation, !isWorking else { return }
        // 手動予約の無効化は録画側に対応する状態が無いため、送らずに
        // 案内する (Web 版の保存時の守りと同じ)。切り替え自体は手動予約
        // では出していないため、通常はここへは来ない。
        if reservation.isManualReservation, !sender.isOn,
           reservation.record_settings.is_enabled {
            sender.isOn = true
            showAlert(title: "手動予約は無効化できません",
                      message: "予約を取りやめる場合は「予約を削除」を使ってください。")
            return
        }
        isWorking = true
        var settings = reservation.record_settings
        settings.is_enabled = sender.isOn
        Task { [weak self] in
            guard let self else { return }
            do {
                let updated = try await APIClient.shared.updateReservation(
                    id: reservation.id, recordSettings: settings)
                self.reservation = updated
                self.isWorking = false
                self.onChanged?(.updated(updated))
                self.rebuildContent()
            } catch {
                self.isWorking = false
                sender.isOn = reservation.record_settings.is_enabled
                self.showAlert(title: "録画予約を更新できませんでした",
                               message: Self.message(from: error, fallback: "録画予約の更新に失敗しました。"))
            }
        }
    }

    @objc private func deleteTapped() {
        guard let reservation, !isWorking else { return }
        guard reservation.isKeywordAutoReservation else {
            showDeleteConfirmation(reservation: reservation, condition: nil)
            return
        }
        // キーワード自動予約で作られた予約は、作った条件が特定できれば
        // 条件も一緒に消せるようにする。条件の一覧を取って特定する間は
        // 操作を受け付けない (取得に失敗した場合は特定できなかった
        // ものとして、従来の確認に倒す)。
        isWorking = true
        let source = program
        let channelInfo = channel
        Task { [weak self] in
            guard let self else { return }
            let condition = await ReservationConditions.findCreatingCondition(
                title: source.title, seriesTitle: nil,
                networkID: source.network_id, serviceID: source.service_id,
                transportStreamID: channelInfo.transport_stream_id)
            self.isWorking = false
            self.showDeleteConfirmation(reservation: reservation, condition: condition)
        }
    }

    /// 削除の確認を出す。キーワード自動予約で作られた予約で、作った
    /// 条件が特定できた場合は「条件も一緒に削除」の選択肢を足す。
    /// 特定できなかった場合は、従来の注意書きのままにする。
    private func showDeleteConfirmation(
        reservation: Reservation, condition: ReservationCondition?
    ) {
        let isRecording = reservation.is_recording_in_progress
        var message = program.title + "\n"
            + TimeFormat.recordingTimeText(
                start: program.startDate, end: program.endDate, durationSeconds: program.duration)
            + "\n\n"
        if isRecording {
            message += "この番組は現在録画中です。\n予約を削除すると、現在までの録画ファイルは残りますが、残りの期間の録画は中断されます。"
        } else {
            message += "録画予約を削除すると、番組開始時刻までに再度予約を追加しない限り、この番組は録画されません。"
        }
        if let condition {
            message += "\n\nこの予約はキーワード自動予約（\(conditionLabel(condition))）で追加されました。「条件も一緒に削除」を選ぶと、この条件による自動予約も止まります。"
        } else if reservation.isKeywordAutoReservation {
            message += "\n\nこの予約はキーワード自動予約で追加されました。削除してもすぐに再追加される可能性があります。録画が不要な場合は削除ではなく「無効」にすることをおすすめします。"
        }
        let alert = UIAlertController(
            title: "録画予約を削除しますか？", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "予約を削除", style: .destructive) { [weak self] _ in
            self?.performDelete(reservation: reservation)
        })
        if let condition {
            alert.addAction(UIAlertAction(title: "条件も一緒に削除", style: .destructive) { [weak self] _ in
                self?.performDeleteWithCondition(reservation: reservation, condition: condition)
            })
        }
        present(alert, animated: true)
    }

    /// 条件の表示名 (キーワードとチャンネル名)。確認の文に使う。
    /// チャンネル指定のある条件は、この予約のチャンネルと一致している
    /// ことが特定の条件なので、この画面のチャンネル名をそのまま使う。
    private func conditionLabel(_ condition: ReservationCondition) -> String {
        let search = condition.program_search_condition
        let keywordText = search.keyword.isEmpty
            ? "キーワード指定なし" : "「\(search.keyword)」"
        let hasChannel = !(search.service_ranges?.isEmpty ?? true)
        return "\(keywordText)・\(hasChannel ? channel.name : "全チャンネル")"
    }

    private func performDelete(reservation: Reservation) {
        isWorking = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.deleteReservation(id: reservation.id)
            } catch APIError.reservationNotFound {
                // サーバー側に予約が既に無い = 消す目的は果たせている
                // (他の端末で先に削除された等)。失敗を知らせてこの
                // 画面に残すと、利用者は消せていないと誤解し、もう
                // 一度押しても同じ結果が返り続ける。削除できたときと
                // 同じ後処理 (変更の通知と画面を閉じる) にする。
            } catch {
                self.isWorking = false
                self.showAlert(title: "録画予約を削除できませんでした",
                               message: Self.message(from: error, fallback: "録画予約の削除に失敗しました。"))
                return
            }
            self.isWorking = false
            self.onChanged?(.removed(programID: self.program.id))
            self.navigationController?.popViewController(animated: true)
        }
    }

    /// 条件と予約を続けて削除する。再作成が起きないよう、条件を先に消す
    /// (予約を先に消すと、条件が残っている間に番組表が更新されて、
    /// 予約が作り直される可能性があるため)。
    /// 片方だけ失敗した場合は、済んだ分と失敗した分が分かるように伝える。
    private func performDeleteWithCondition(
        reservation: Reservation, condition: ReservationCondition
    ) {
        isWorking = true
        let label = conditionLabel(condition)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.deleteReservationCondition(id: condition.id)
            } catch {
                self.isWorking = false
                self.showAlert(
                    title: "自動予約の条件を削除できませんでした",
                    message: Self.message(from: error, fallback: "キーワード自動予約条件の削除に失敗しました。")
                        + "\n録画予約は削除していません。")
                return
            }
            do {
                try await APIClient.shared.deleteReservation(id: reservation.id)
            } catch APIError.reservationNotFound {
                // 条件を消したときに、その条件で作られた予約も
                // サーバー側で一緒に消える動きがある (実機で確認)。
                // 予約は実際に消えているため、失敗ではなく削除完了
                // として扱い、下の後処理へ進む。
            } catch {
                self.isWorking = false
                self.showAlert(
                    title: "録画予約を削除できませんでした",
                    message: "自動予約の条件（\(label)）は削除しましたが、録画予約の削除に失敗しました。\n"
                        + Self.message(from: error, fallback: "録画予約の削除に失敗しました。"))
                return
            }
            self.isWorking = false
            self.onChanged?(.removed(programID: self.program.id))
            self.navigationController?.popViewController(animated: true)
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    /// サーバーからの文が入っている失敗はその文を、それ以外は予備の文を返す。
    private static func message(from error: Error, fallback: String) -> String {
        if let apiError = error as? APIError, case .message(let text) = apiError {
            return text
        }
        return fallback
    }
}
