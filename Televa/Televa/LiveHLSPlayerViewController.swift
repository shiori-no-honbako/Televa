import AVFoundation
import AVKit
import UIKit

/// 接続先のサーバーが生放送 HLS に対応しているかの確認結果を、
/// アプリの実行中だけ覚えておく受け口 (試作)。
///
/// 確認は生放送一覧を開いたときなどに裏で行い、再生を始めるときは
/// 覚えている結果だけを見る。確認のために再生の開始を待たせる
/// ことはしない (未確認のうちは従来の再生画面で開き、確認の結果は
/// 次に開くときから効く)。
final class LiveHLSSupportStore {

    static let shared = LiveHLSSupportStore()

    /// 確認済みの結果 (接続先の URL 文字列ごと)。nil は未確認。
    private var resultsByBaseURL: [String: Bool] = [:]
    /// 確認の通信が進んでいる最中かどうか。
    private var isProbing = false

    /// 覚えている結果で「対応している」と分かっているか。
    /// 未確認のときは false (従来の再生画面に落ちる)。
    var isSupported: Bool {
        guard let baseURL = SettingsStore.shared.baseURL else { return false }
        return resultsByBaseURL[baseURL.absoluteString] == true
    }

    /// 未確認なら、裏で確認を始める。結果は次回から効く。
    func probeIfNeeded(channel: LiveChannel) {
        guard let baseURL = SettingsStore.shared.baseURL else { return }
        let key = baseURL.absoluteString
        if resultsByBaseURL[key] != nil || isProbing { return }
        isProbing = true
        let profile = SettingsStore.shared.initialPlaybackProfile()
        let quality = SettingsStore.shared.streamingQuality(media: .tv, profile: profile)
        Task { [weak self] in
            let result = await APIClient.shared.probeLiveHLSSupport(
                displayChannelID: channel.display_channel_id,
                quality: quality,
                profile: profile
            )
            guard let self else { return }
            if let result {
                self.resultsByBaseURL[key] = result
            }
            self.isProbing = false
        }
    }
}

/// 生放送の再生画面の振り分け (試作)。
/// 生放送 HLS に対応しているサーバーでは AVPlayer の画面を、
/// それ以外では従来の VLCKit の画面を返す。
enum LivePlayerFactory {

    static func makePlayer(channel: LiveChannel) -> UIViewController {
        // 未確認なら、次回のために確認だけ始めておく (今回は従来の
        // 画面で開く。再��の開始は待たせない)。
        LiveHLSSupportStore.shared.probeIfNeeded(channel: channel)
        if LiveHLSSupportStore.shared.isSupported {
            return LiveHLSPlayerViewController(channel: channel)
        }
        return LivePlayerViewController(channel: channel)
    }
}

/// 生放送を HLS で再生する画面。
/// AVPlayer で再生するため、PiP が標準の仕組みで効く。
/// 映像の下の番組情報とチャンネル/コメント/Twitter のパネルは、
/// 従来の再生画面 (VLCKit) と同じ形で持つ。字幕は、録画の
/// fMP4 経路と同じく、再生部品の受け取り口 (メタデータ) から
/// 受けて映像の上に重ねて出す。操作帯は
/// AVPlayerViewController 自前のものを使うため、従来の画面にある
/// 独自の操作帯・全画面・再生中の設定パネル・データ放送は
/// この画面には無い (違いは報告書に明記)。
/// 読み込みに失敗したときは、従来の再生画面へ自動で切り替える。
final class LiveHLSPlayerViewController: UIViewController {

    private let channel: LiveChannel
    private let profile: PlaybackProfile
    private let quality: String
    private let sessionID = UUID().uuidString

    private var player: AVPlayer?
    private var playerViewController: AVPlayerViewController?
    private var keepAliveTimer: Timer?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var didFallback = false

    // MARK: - 画面の組み立て

    /// 映像の枠。AVPlayerViewController と重ね物 (コメント・時計・
    /// 「⌄」) を兄弟として持つ (従来の画面と同じ考え方)。
    private let videoArea = UIView()
    private var videoHeightConstraint: NSLayoutConstraint?
    /// 映像の下の情報欄 (従来の画面と同じ)。
    private let scrollView = UIScrollView()
    private let messageLabel = NoticeLabel()
    private let logoImageView = UIImageView()
    private let channelNumberLabel = UILabel()
    private let infoTitleLabel = UILabel()
    private let infoTimeLabel = UILabel()
    private let descriptionLabel = UILabel()
    private let statusLabel = UILabel()
    private let nextHeaderLabel = UILabel()
    private let nextTitleLabel = UILabel()
    private let nextTimeLabel = UILabel()
    /// 映像の右上に重ねて出す時計 (時:分:秒のみ)。出す範囲は端末の
    /// 設定「再生画面の時計を表示する範囲」で決まる (従来の画面と
    /// 同じ)。この画面では操作帯の出し入れと同期できないため、
    /// 左上の「⌄」と同じく出しっぱなしにする。
    private let clockLabel = UILabel()
    private var clockTimer: Timer?

    /// 小さい窓へ移る「⌄」ボタン。映像の左上に重ねて出す (録画・
    /// 従来の画面と同じ置き場所)。AVPlayerViewController 自前の
    /// 操作の出し入れとは同期できないため、入れ物の中で開かれて
    /// いる間は出したままにする。
    private let minimizeOverlayButton = UIButton(type: .system)
    /// 常駐の入れ物 (ミニプレーヤー) へ、再生・一時停止の状態が
    /// 変わったことを知らせるための受け口。
    var miniPlayerPlayStateDidChange: (() -> Void)?
    /// 常駐の入れ物へ、小さい窓への切り替えを頼むための受け口。
    /// 入れ物側が用意する。「⌄」が押されたときに呼ぶ。
    var miniPlayerMinimizeRequested: (() -> Void)? {
        didSet { refreshMinimizeOverlayButton() }
    }
    /// 小さい窓の間かどうか。入れ物側が切り替えのたびに知らせる。
    var miniPlayerIsMiniAppearance = false

    // MARK: - パネル (番組情報/チャンネル/コメント/Twitter) と実況コメント

    /// パネルのタブ (従来の画面と同じ4つ。値は利用者設定の保存名と
    /// 同じ)。
    private enum PanelTab: String {
        case program = "Program"
        case channel = "Channel"
        case comment = "Comment"
        case twitter = "Twitter"
    }
    private var selectedPanelTab: PanelTab = .program
    /// この画面に実物があるタブ (並び順は従来の画面と同じ)。
    private var availablePanelTabs: [PanelTab] { [.program, .channel, .comment, .twitter] }
    /// 番組情報 (土台) の下に並べるカード。
    private let channelCard = UIView()
    private let commentCard = UIView()
    private let twitterCard = UIView()
    /// 入れ物で開いているパネル (nil は番組情報だけの状態)。
    private var openPanel: PanelTab?
    /// パネルの入れ物 (映像の下の領域に、番組情報と切り替えて出す)。
    private let panelContainer = PlayerPanelContainerView()
    /// 引き継いだパネルを初回だけ自動で開くための印。
    private var didOpenInitialPanel = false
    /// Twitter パネルの中身 (録画・従来の画面と共用の部品)。
    private let twitterPanel = TwitterPanelView()

    // チャンネルパネル
    private let channelPanel = UIView()
    private let channelCategoryScrollView = UIScrollView()
    private let channelCategoryStack = UIStackView()
    private let channelStatusLabel = UILabel()
    private var channelPanelStatusWrap: UIView?
    private let channelTableView = UITableView(frame: .zero, style: .plain)
    private var channelGroups: [(type: String, channels: [LiveChannel])] = []
    private var channelResponse: LiveChannelsResponse?
    private var selectedChannelGroupIndex = 0
    private var channelPanelLoaded = false
    private var channelPanelLoading = false
    /// 一覧の左右スワイプで分類を切り替えるためのしぐさ。
    private let channelGroupSwipePan = UIPanGestureRecognizer()

    // コメントパネルと実況コメント
    private let commentPanel = UIView()
    private let commentStatusLabel = UILabel()
    private var commentPanelStatusWrap: UIView?
    private let commentTableView = UITableView(frame: .zero, style: .plain)
    private let commentEmptyLabel = UILabel()
    private let commentJumpButton = RippleButton()
    private let commentTextField = UITextField()
    private let commentSendButton = RippleButton()
    private var commentFormBottomConstraint: NSLayoutConstraint?
    private var postColorButtons: [RippleButton] = []
    private var selectedPostColorName = "white"
    private let postPositionSegment = UISegmentedControl(items: ["上", "流れ", "下"])
    private let postSizeSegment = UISegmentedControl(items: ["大", "中", "小"])
    /// 届いた実況コメント (一覧の元。初回のまとめも含む)。
    private var liveComments: [LiveJikkyoComment] = []
    /// コメントの初期化に失敗したときの文 (無ければ nil)。
    private var commentInitFailure: String?
    /// 一覧が新しいコメントへ追随するかどうか。
    private var commentFollow = true
    /// 実況コメントの土台。
    private var commentSession: LiveCommentSession?
    /// 実況コメントの接続を始めたかどうか (1回だけ始める)。
    private var commentSessionStarted = false
    /// コメントを映像の上に流す重ね物 (従来の画面と同じ描き手)。
    private let commentOverlay = JikkyoCommentOverlayView()
    /// 流れる表示の仮想の時計 (秒)。再生中だけ進む。
    private var liveCommentClockOffset: Double = 0
    private var liveCommentClockStart: Date?
    /// 流れる表示を遅らせる量 (秒)。HLS は映像自体が実時間から
    /// 遅れる (再生リストが映像の溜まりを待って返り、数個分の
    /// 映像の溜めも入る) ため、その遅れの見積もりを入れる。
    /// 従来の画面 (1秒/4秒) より大きいのはそのため。細かな
    /// 合い具合は実機の感じで調整する前提の見積もり。
    private var liveCommentDelaySeconds: Double = 15

    // MARK: - 字幕

    /// 字幕の本体 (録画の再生画面と共用)。サーバー側は生放送 HLS
    /// でも、録画の fMP4 経路と同じ変換で字幕のデータを映像と
    /// 一緒に載せて送ってくる (fMP4 では emsg、TS では timed_id3
    /// の流れ。本番のセグメントで中身を確認済み)。この画面では
    /// 録画と同じく、再生部品の受け取り口から受けて重ねて出す。
    private let captionEngine = CaptionDisplayEngine()
    /// 字幕の重ね物 (映像の上、流れるコメントの下)。
    private let captionOverlayView = CaptionOverlayView()
    /// 字幕データの受け取り口 (再生項目ごとに付け替える)。
    private var captionMetadataOutput: AVPlayerItemMetadataOutput?
    /// 字幕の表示を再生位置に追随させるための、進み具合の見張り。
    private var captionTimeObserver: Any?

    init(channel: LiveChannel) {
        self.channel = channel
        // 画質と回線の区分の決め方は、従来の再生画面と同じ。
        let profile = SettingsStore.shared.initialPlaybackProfile()
        self.profile = profile
        self.quality = SettingsStore.shared.streamingQuality(media: .tv, profile: profile)
        super.init(nibName: nil, bundle: nil)
        title = channel.name
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        clockTimer?.invalidate()
        keepAliveTimer?.invalidate()
        itemStatusObservation?.invalidate()
        timeControlObservation?.invalidate()
        commentSession?.stop()
        commentOverlay.stop()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 上の題名バー (ナビゲーションバー) は出さない (録画再生・
        // 従来の生放送画面と同じ)。チャンネル名は下の番組情報にも
        // 出ているため重複になる。戻る・小さくする手段は、映像の
        // 左上の「⌄」にそろえる。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // 字幕の出し分けを、設定の変更に追いつかせる。
        applyCaptionDisplayState()
        // パネルのカードの出し分けを、設定の変更に追いつかせる。
        let selectedBeforeRefresh = selectedPanelTab
        refreshPanelCards()
        if selectedPanelTab != selectedBeforeRefresh {
            applyPanelTab(selectedPanelTab, save: false)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 隠していた題名バーを戻す (この画面の間だけ隠しているため)。
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 引き継いだパネル (番組情報以外) は、初回だけ開く
        // (従来の画面と同じ扱い)。
        if !didOpenInitialPanel {
            didOpenInitialPanel = true
            if selectedPanelTab != .program, openPanel == nil {
                applyPanelTab(selectedPanelTab, save: false)
            }
        }
        // 実況コメントの接続は、画面が開ききってから始める
        // (従来の画面と同じ)。
        guard !commentSessionStarted else { return }
        commentSessionStarted = true
        startCommentSession()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // この画面を離れるときだけ止める (別の画面を上に重ねた
        // ときは止めない)。コメントの接続も一緒に止める。
        if isMovingFromParent || isBeingDismissed {
            stopPlayback()
            commentSession?.stop()
            commentSession = nil
            commentOverlay.stop()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 映像の高さ: 幅なりの 16:9 が下の領域の最低限 (タブ 50pt +
        // パネル 120pt) を残して収まるならそのまま、収まらない
        // (主に横向き) なら収まる高さまで縮める (従来の画面と同じ
        // 決め方)。
        if let heightConstraint = videoHeightConstraint {
            let ideal = view.bounds.width * 9.0 / 16.0
            let available = view.bounds.height
                - view.safeAreaInsets.top
                - view.safeAreaInsets.bottom
                - 170
            let target = max(120, min(ideal, available))
            if abs(heightConstraint.constant - target) > 0.5 {
                heightConstraint.constant = target
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 再生は常に1つだけにそろえるのは、開く側 (常駐の入れ物が
        // 前の再生を片付けてから出す) が担う。この画面自身が
        // 入れ物の中で開かれる場合もあるため、ここでは片付けない。
        view.backgroundColor = AppPalette.background
        // パネルのタブは、前回開いていたものを引き継ぐ (利用者設定。
        // 従来の画面と同じ)。
        selectedPanelTab = PanelTab(
            rawValue: SyncedSettingsStore.shared.current.tvPanelActiveTab) ?? .program
        buildLayout()
        // 出し分けで隠れているパネルが引き継がれていたら、番組情報に
        // 倒す。引き継いだパネルは、画面が出た直後に初回だけ開く
        // (viewDidAppear)。
        refreshPanelCards()
        // 実況コメントの流れる表示の用意 (従来の画面と同じ描き手・
        // 同じ設定)。
        commentOverlay.positionProvider = { [weak self] in self?.liveCommentNow() ?? 0 }
        let synced = SyncedSettingsStore.shared.current
        commentOverlay.displayOpacity = SettingsStore.shared.commentOpacity
        commentOverlay.speedRate = synced.commentSpeedRate
        commentOverlay.fontSizeReference = synced.commentFontSize
        commentOverlay.unlimited = SettingsStore.shared.showCommentsUnlimited
        commentOverlay.setDisplayEnabled(SettingsStore.shared.showComments)
        commentOverlay.start()
        startPlayback()
    }

    private func buildLayout() {
        // MARK: 映像まわり
        videoArea.backgroundColor = .black
        videoArea.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoArea)
        let heightConstraint = videoArea.heightAnchor.constraint(equalToConstant: 200)
        videoHeightConstraint = heightConstraint
        NSLayoutConstraint.activate([
            videoArea.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            videoArea.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            heightConstraint,
        ])

        // 再生部品は映像の枠の中へ収める (以前は画面全体に広げて
        // いたため、映像が画面の真ん中に浮き、下の情報欄が出る
        // 場所が無かった)。
        let playerViewController = AVPlayerViewController()
        playerViewController.allowsPictureInPicturePlayback = true
        playerViewController.canStartPictureInPictureAutomaticallyFromInline = true
        addChild(playerViewController)
        playerViewController.view.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(playerViewController.view)
        NSLayoutConstraint.activate([
            playerViewController.view.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            playerViewController.view.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
            playerViewController.view.topAnchor.constraint(equalTo: videoArea.topAnchor),
            playerViewController.view.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
        ])
        playerViewController.didMove(toParent: self)
        self.playerViewController = playerViewController

        // 字幕の重ね物 (映像の上、流れるコメントの下に重ねる。
        // 操作は受けない)。出し分けは設定の字幕表示に従う。
        captionOverlayView.translatesAutoresizingMaskIntoConstraints = false
        captionOverlayView.isAccessibilityElement = true
        captionOverlayView.accessibilityIdentifier = "player.captionOverlay"
        captionOverlayView.accessibilityLabel = "字幕表示"
        videoArea.addSubview(captionOverlayView)
        NSLayoutConstraint.activate([
            captionOverlayView.topAnchor.constraint(equalTo: videoArea.topAnchor),
            captionOverlayView.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            captionOverlayView.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            captionOverlayView.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
        ])
        applyCaptionDisplayState()

        // 実況コメントの流れる表示の重ね物 (映像の上に重ねる。
        // 操作は受けない)。
        commentOverlay.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(commentOverlay)
        NSLayoutConstraint.activate([
            commentOverlay.topAnchor.constraint(equalTo: videoArea.topAnchor),
            commentOverlay.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            commentOverlay.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            commentOverlay.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
        ])

        // 小さい窓へ移る「⌄」ボタン (映像の左上、録画・従来の画面と
        // 同じ置き場所)。入れ物の中で開かれている間だけ出す。
        minimizeOverlayButton.setImage(
            UIImage(systemName: "chevron.down",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)),
            for: .normal)
        minimizeOverlayButton.tintColor = .white
        minimizeOverlayButton.accessibilityLabel = "小さい窓にする"
        minimizeOverlayButton.addTarget(self, action: #selector(minimizeOverlayTapped), for: .touchUpInside)
        minimizeOverlayButton.translatesAutoresizingMaskIntoConstraints = false
        if let layer = minimizeOverlayButton.imageView?.layer {
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.55
            layer.shadowRadius = 2.5
            layer.shadowOffset = CGSize(width: 0, height: 1)
        }
        minimizeOverlayButton.isHidden = true
        videoArea.addSubview(minimizeOverlayButton)
        NSLayoutConstraint.activate([
            minimizeOverlayButton.topAnchor.constraint(
                equalTo: videoArea.safeAreaLayoutGuide.topAnchor, constant: 8),
            minimizeOverlayButton.leadingAnchor.constraint(
                equalTo: videoArea.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            minimizeOverlayButton.widthAnchor.constraint(equalToConstant: 44),
            minimizeOverlayButton.heightAnchor.constraint(equalToConstant: 44),
        ])
        refreshMinimizeOverlayButton()

        // 時計は映像の右上に重ねて出す (従来の画面と同じ置き場所・
        // 見た目)。左上の「⌄」と高さをそろえる。
        clockLabel.font = .scaledMonospacedDigitSystemFont(ofSize: 13, weight: .regular)
        clockLabel.textColor = AppPalette.text
        clockLabel.shadowColor = UIColor.black.withAlphaComponent(0.65)
        clockLabel.shadowOffset = CGSize(width: 0, height: 1)
        clockLabel.isUserInteractionEnabled = false
        clockLabel.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(clockLabel)
        NSLayoutConstraint.activate([
            clockLabel.centerYAnchor.constraint(equalTo: minimizeOverlayButton.centerYAnchor),
            clockLabel.trailingAnchor.constraint(
                equalTo: videoArea.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ])
        updateClockLabel()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.updateClockLabel()
            self?.updateCommentClock()
        }

        // MARK: 映像の下の情報欄
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.backgroundColor = AppPalette.background
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: videoArea.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])

        // パネルの入れ物。情報欄と全く同じ場所に重ね、パネルを
        // 開いたときだけ情報欄と切り替える (映像は上に残る)。
        panelContainer.translatesAutoresizingMaskIntoConstraints = false
        panelContainer.isHidden = true
        view.addSubview(panelContainer)
        NSLayoutConstraint.activate([
            panelContainer.topAnchor.constraint(equalTo: scrollView.topAnchor),
            panelContainer.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            panelContainer.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            panelContainer.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
        ])

        messageLabel.textColor = .systemYellow
        messageLabel.font = .scaledSystemFont(ofSize: 12.5)
        messageLabel.numberOfLines = 0
        messageLabel.isHidden = true

        // 局の並び (従来の画面と同じ形): ロゴ 44x36 (角丸 4pt) +
        // 「Ch: 番号 局名」14pt と番組の時刻 12.5pt の縦並び。
        logoImageView.backgroundColor = AppPalette.placeholder
        logoImageView.contentMode = .scaleAspectFill
        logoImageView.clipsToBounds = true
        logoImageView.layer.cornerRadius = 4
        channelNumberLabel.text = channel.channel_number.map { "Ch: \($0) \(channel.name)" } ?? channel.name
        channelNumberLabel.textColor = AppPalette.text
        channelNumberLabel.font = .scaledSystemFont(ofSize: 14)
        channelNumberLabel.numberOfLines = 1
        channelNumberLabel.lineBreakMode = .byTruncatingTail
        infoTimeLabel.text = channel.program_present.map { programTimeText($0) } ?? ""
        infoTimeLabel.textColor = AppPalette.metaText
        infoTimeLabel.font = .scaledSystemFont(ofSize: 12.5)
        let channelTexts = UIStackView(arrangedSubviews: [channelNumberLabel, infoTimeLabel])
        channelTexts.axis = .vertical
        channelTexts.spacing = 2
        let broadcasterRow = UIStackView(arrangedSubviews: [logoImageView, channelTexts])
        broadcasterRow.axis = .horizontal
        broadcasterRow.spacing = 12
        broadcasterRow.alignment = .center
        NSLayoutConstraint.activate([
            logoImageView.widthAnchor.constraint(equalToConstant: 44),
            logoImageView.heightAnchor.constraint(equalToConstant: 36),
        ])
        loadChannelLogo()

        // 番組名: パネルの見出し (19pt 太字)。
        infoTitleLabel.text = channel.program_present?.title
        infoTitleLabel.textColor = AppPalette.text
        infoTitleLabel.font = .scaledSystemFont(ofSize: 19, weight: .bold)
        infoTitleLabel.numberOfLines = 0

        // 説明: 12pt、行間 168% 相当。
        if let description = channel.program_present?.description, !description.isEmpty {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 12 * 0.68
            descriptionLabel.attributedText = NSAttributedString(string: description, attributes: [
                .font: UIFont.scaledSystemFont(ofSize: 12),
                .foregroundColor: AppPalette.metaText,
                .paragraphStyle: paragraph,
            ])
        }
        descriptionLabel.numberOfLines = 0

        // 勢い・視聴数: 12.5pt。
        var statusParts: [String] = []
        statusParts.append("勢い: \(channel.jikkyo_force.map(String.init) ?? "--") コメ/分")
        statusParts.append("視聴数: \(channel.viewer_count.map(String.init) ?? "--")")
        statusLabel.text = statusParts.joined(separator: "　")
        statusLabel.textColor = AppPalette.metaText
        statusLabel.font = .scaledSystemFont(ofSize: 12.5)
        statusLabel.numberOfLines = 0

        // 次の番組 (NEXT): 見出し + 題名 + 時刻。
        nextHeaderLabel.text = "NEXT"
        nextHeaderLabel.textColor = AppPalette.text
        nextHeaderLabel.font = .scaledSystemFont(ofSize: 12.5, weight: .bold)
        nextTitleLabel.text = channel.program_following?.title
        nextTitleLabel.textColor = AppPalette.text
        nextTitleLabel.font = .scaledSystemFont(ofSize: 13.5)
        nextTitleLabel.numberOfLines = 0
        nextTimeLabel.text = channel.program_following.map { programTimeText($0) } ?? ""
        nextTimeLabel.textColor = AppPalette.metaText
        nextTimeLabel.font = .scaledSystemFont(ofSize: 12)
        let hasNext = channel.program_following != nil
        for label in [nextHeaderLabel, nextTitleLabel, nextTimeLabel] {
            label.isHidden = !hasNext
        }

        let infoStack = UIStackView(arrangedSubviews: [
            messageLabel, infoTitleLabel, broadcasterRow, descriptionLabel,
            statusLabel, nextHeaderLabel, nextTitleLabel, nextTimeLabel,
        ])
        infoStack.axis = .vertical
        infoStack.spacing = 12
        infoStack.isLayoutMarginsRelativeArrangement = true
        infoStack.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        // 並びは従来の画面と同じ (題名 → 局の並び → 説明 →
        // 勢い・視聴数 → NEXT)。
        infoStack.setCustomSpacing(10, after: infoTitleLabel)
        infoStack.setCustomSpacing(12, after: broadcasterRow)
        infoStack.setCustomSpacing(16, after: statusLabel)
        infoStack.setCustomSpacing(4, after: nextHeaderLabel)
        infoStack.setCustomSpacing(2, after: nextTitleLabel)
        infoStack.setCustomSpacing(16, after: nextTimeLabel)
        scrollView.addSubview(infoStack)
        NSLayoutConstraint.activate([
            infoStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            infoStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            infoStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            infoStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            infoStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])

        // MARK: パネルのカードと、チャンネル/コメントのパネル
        buildChannelPanel()
        buildCommentPanel()
        // Twitter パネルの中身 (録画・従来の画面と共用の部品)。
        twitterPanel.translatesAutoresizingMaskIntoConstraints = false
        twitterPanel.context = TwitterPanelView.Context(channelName: channel.name)
        twitterPanel.onNotice = { [weak self] text in
            self?.messageLabel.text = text
        }
        // 番組情報 (土台) の末尾に、3つのカードを並べる。
        buildPanelCard(channelCard, title: "チャンネル",
                       subText: "局の一覧から切り替え",
                       action: #selector(openChannelPanel))
        buildPanelCard(commentCard, title: "コメント",
                       subText: "実況コメントの表示と投稿",
                       action: #selector(openCommentPanel))
        buildPanelCard(twitterCard, title: "Twitter",
                       subText: "投稿とタイムライン",
                       action: #selector(openTwitterPanel))
        infoStack.addArrangedSubview(channelCard)
        infoStack.addArrangedSubview(commentCard)
        infoStack.addArrangedSubview(twitterCard)
        infoStack.setCustomSpacing(16, after: channelCard)
        infoStack.setCustomSpacing(16, after: commentCard)
    }

    private func loadChannelLogo() {
        let channelID = channel.id
        Task { [weak self] in
            guard let data = try? await APIClient.shared.fetchChannelLogo(channelID: channelID),
                  let image = UIImage(data: data) else { return }
            self?.logoImageView.image = image
        }
    }

    /// 番組の時刻表示 (従来の画面と同じ形)。
    private func programTimeText(_ program: LiveProgram) -> String {
        guard let start = program.startDate, let end = program.endDate else {
            return program.timeRangeText
        }
        return "\(TimeFormat.dateTime(start)) ～ \(TimeFormat.hourMinute(end))"
    }

    /// 時計の表示を今の状態に合わせる (1秒ごとにタイマーから呼ぶ)。
    /// 表示範囲の設定が生放送を含まないときと、小さい窓の間は隠す。
    /// 生放送では放送時の時刻と現在時刻が同じため、常に現在時刻。
    /// 書式は時:分:秒のみ。
    private func updateClockLabel() {
        let scope = SettingsStore.shared.playerClockScope
        clockLabel.isHidden = !(scope == .both || scope == .liveOnly)
            || miniPlayerIsMiniAppearance
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        clockLabel.text = TimeFormat.apply28HourClock(formatter.string(from: Date()))
    }

    // MARK: - パネルのカードと入れ物 (チャンネル/コメント/Twitter)

    /// 番組情報の下に並べるカードを作る (従来の画面と同じ形:
    /// 地は panel、角丸 12、題名 15pt + 右端の ›、下に補助の行)。
    private func buildPanelCard(_ card: UIView, title: String, subText: String,
                                action: Selector) {
        card.backgroundColor = AppPalette.panel
        card.layer.cornerRadius = 12
        card.clipsToBounds = true
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .scaledSystemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        let chevron = UIImageView(image: UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)))
        chevron.tintColor = AppPalette.metaText
        chevron.contentMode = .scaleAspectFit
        let header = UIStackView(arrangedSubviews: [titleLabel, UIView(), chevron])
        header.axis = .horizontal
        header.spacing = 6
        header.alignment = .center
        let subLabel = UILabel()
        subLabel.text = subText
        subLabel.font = .scaledSystemFont(ofSize: 13)
        subLabel.textColor = AppPalette.metaText
        subLabel.numberOfLines = 1
        let stack = UIStackView(arrangedSubviews: [header, subLabel])
        stack.axis = .vertical
        stack.spacing = 6
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        card.addGestureRecognizer(UITapGestureRecognizer(target: self, action: action))
        card.isAccessibilityElement = true
        card.accessibilityTraits = .button
        card.accessibilityLabel = title
    }

    @objc private func openChannelPanel() { applyPanelTab(.channel) }
    @objc private func openCommentPanel() { applyPanelTab(.comment) }
    @objc private func openTwitterPanel() { applyPanelTab(.twitter) }

    /// パネルを設定の出し分けで出すかどうか。番組情報は土台として
    /// 常に出す (従来の画面と同じ)。
    private func isPanelTabVisible(_ tab: PanelTab) -> Bool {
        switch tab {
        case .program: return true
        case .channel: return SettingsStore.shared.panelShowChannelTab
        case .comment: return SettingsStore.shared.panelShowCommentTab
        case .twitter: return SettingsStore.shared.extraPanelTabsUnlocked
            && SettingsStore.shared.panelShowTwitterTab
        }
    }

    /// カードの出し分けを設定に合わせる。選択中のパネルが隠れたら、
    /// 番組情報に倒す。
    private func refreshPanelCards() {
        channelCard.isHidden = !isPanelTabVisible(.channel)
        commentCard.isHidden = !isPanelTabVisible(.comment)
        twitterCard.isHidden = !isPanelTabVisible(.twitter)
        if !availablePanelTabs.contains(selectedPanelTab) || !isPanelTabVisible(selectedPanelTab) {
            selectedPanelTab = .program
        }
    }

    /// パネルを切り替える。切り替えの状態は利用者設定に保存し、
    /// 次に開いたとき (と Web 版) に引き継ぐ。番組情報以外は、映像の
    /// 下の領域をパネルの入れ物に切り替えて出し、閉じたら番組情報に
    /// 戻る。
    private func applyPanelTab(_ tab: PanelTab, save: Bool = true) {
        selectedPanelTab = tab
        if save {
            var settings = SyncedSettingsStore.shared.current
            if settings.tvPanelActiveTab != tab.rawValue {
                settings.tvPanelActiveTab = tab.rawValue
                SyncedSettingsStore.shared.update(settings)
            }
        }
        switch tab {
        case .program:
            closePanelIfNeeded()
        case .channel:
            loadChannelPanelIfNeeded()
            presentPanel(for: .channel)
        case .comment:
            commentFollow = true
            commentJumpButton.isHidden = true
            presentPanel(for: .comment)
        case .twitter:
            presentPanel(for: .twitter)
        }
    }

    /// パネルの題名と中身 (タブごと)。中身のパネルは入れ物へ移る。
    private func panelContent(for tab: PanelTab) -> (title: String, view: UIView)? {
        switch tab {
        case .program:
            return nil
        case .channel:
            return ("チャンネル", channelPanel)
        case .comment:
            return ("コメント", commentPanel)
        case .twitter:
            return ("Twitter", twitterPanel)
        }
    }

    /// 横スワイプで行き来できるパネルの並び (カードの並び順で、
    /// 出し分けで出ているものだけ)。
    private func swipePanelOrder() -> [PanelTab] {
        [.channel, .comment, .twitter].filter { isPanelTabVisible($0) }
    }

    /// パネルの頭の隣に出す名前 (パネルの題名と同じ固定の名前)。
    private func panelBaseTitle(for tab: PanelTab) -> String {
        switch tab {
        case .channel: return "チャンネル"
        case .comment: return "コメント"
        case .twitter: return "Twitter"
        case .program: return ""
        }
    }

    /// パネルを、映像の下の領域を切り替えて開く。別の表示が
    /// 重なっているとき (全画面の再生など) は開かない。
    private func presentPanel(for tab: PanelTab) {
        guard openPanel != tab, let content = panelContent(for: tab) else { return }
        guard presentedViewController == nil else { return }
        openPanel = tab
        panelContainer.onClose = { [weak self] in
            guard let self, self.openPanel == tab else { return }
            self.applyPanelTab(.program)
        }
        panelContainer.showContent(title: content.title, contentView: content.view)
        // 横スワイプの行き来: 並びと現在位置を入れ物へ渡し、
        // 切り替えの知らせはカードを選ぶのと同じ入口で受ける。
        let order = swipePanelOrder()
        panelContainer.setPanelNavigation(
            titles: order.map { panelBaseTitle(for: $0) },
            currentIndex: order.firstIndex(of: tab) ?? 0)
        panelContainer.onSwipeToNeighbor = { [weak self] direction in
            guard let self, let current = self.openPanel else { return }
            let currentOrder = self.swipePanelOrder()
            guard let index = currentOrder.firstIndex(of: current) else { return }
            let next = index + direction
            guard currentOrder.indices.contains(next) else { return }
            self.applyPanelTab(currentOrder[next])
        }
        panelContainer.isHidden = false
        scrollView.isHidden = true
        if tab == .twitter {
            twitterPanel.setActive(true)
        }
        if tab == .comment {
            // 配置が確定してから、コメント一覧を末尾へ寄せる。
            view.layoutIfNeeded()
            scrollCommentListToBottom(animated: false)
        }
    }

    /// 開いているパネルを閉じ、番組情報に戻す。
    private func closePanelIfNeeded() {
        if openPanel == .twitter {
            twitterPanel.setActive(false)
        }
        openPanel = nil
        panelContainer.setPanelNavigation(titles: [], currentIndex: 0)
        panelContainer.clearContent()
        panelContainer.isHidden = true
        scrollView.isHidden = false
    }

    // MARK: - チャンネルパネル

    private func buildChannelPanel() {
        // 画面には足さない。パネルを開くときに中身として移す。
        channelPanel.backgroundColor = AppPalette.background
        channelPanel.translatesAutoresizingMaskIntoConstraints = false

        channelCategoryScrollView.showsHorizontalScrollIndicator = false
        channelCategoryScrollView.translatesAutoresizingMaskIntoConstraints = false
        channelCategoryStack.axis = .horizontal
        channelCategoryStack.spacing = 8
        channelCategoryStack.alignment = .center
        channelCategoryStack.isLayoutMarginsRelativeArrangement = true
        channelCategoryStack.layoutMargins = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        channelCategoryStack.translatesAutoresizingMaskIntoConstraints = false
        channelCategoryScrollView.addSubview(channelCategoryStack)

        channelStatusLabel.textColor = AppPalette.metaText
        channelStatusLabel.font = .scaledSystemFont(ofSize: 12.5)
        channelStatusLabel.numberOfLines = 0
        let statusWrap = UIView()
        statusWrap.isHidden = true
        statusWrap.translatesAutoresizingMaskIntoConstraints = false
        channelStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusWrap.addSubview(channelStatusLabel)
        NSLayoutConstraint.activate([
            channelStatusLabel.topAnchor.constraint(equalTo: statusWrap.topAnchor, constant: 4),
            channelStatusLabel.bottomAnchor.constraint(equalTo: statusWrap.bottomAnchor, constant: -4),
            channelStatusLabel.leadingAnchor.constraint(equalTo: statusWrap.leadingAnchor, constant: 16),
            channelStatusLabel.trailingAnchor.constraint(equalTo: statusWrap.trailingAnchor, constant: -16),
        ])
        channelPanelStatusWrap = statusWrap

        channelTableView.dataSource = self
        channelTableView.delegate = self
        channelTableView.register(LiveChannelCell.self, forCellReuseIdentifier: LiveChannelCell.reuseID)
        channelTableView.rowHeight = UITableView.automaticDimension
        channelTableView.estimatedRowHeight = 172
        channelTableView.backgroundColor = AppPalette.background
        channelTableView.separatorStyle = .none
        channelTableView.translatesAutoresizingMaskIntoConstraints = false

        // 一覧の左右スワイプでも分類を切り替えられるようにする
        // (生放送一覧・従来の画面と揃える)。
        channelGroupSwipePan.addTarget(self, action: #selector(handleChannelGroupSwipe(_:)))
        channelGroupSwipePan.delegate = self
        channelTableView.addGestureRecognizer(channelGroupSwipePan)
        channelTableView.panGestureRecognizer.require(toFail: channelGroupSwipePan)

        let stack = UIStackView(arrangedSubviews: [
            channelCategoryScrollView, statusWrap, channelTableView,
        ])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        channelPanel.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: channelPanel.topAnchor),
            stack.bottomAnchor.constraint(equalTo: channelPanel.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: channelPanel.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: channelPanel.trailingAnchor),
            channelCategoryScrollView.heightAnchor.constraint(equalToConstant: 44),
            channelCategoryStack.topAnchor.constraint(
                equalTo: channelCategoryScrollView.contentLayoutGuide.topAnchor),
            channelCategoryStack.bottomAnchor.constraint(
                equalTo: channelCategoryScrollView.contentLayoutGuide.bottomAnchor),
            channelCategoryStack.leadingAnchor.constraint(
                equalTo: channelCategoryScrollView.contentLayoutGuide.leadingAnchor),
            channelCategoryStack.trailingAnchor.constraint(
                equalTo: channelCategoryScrollView.contentLayoutGuide.trailingAnchor),
            channelCategoryStack.heightAnchor.constraint(
                equalTo: channelCategoryScrollView.frameLayoutGuide.heightAnchor),
        ])
    }

    /// チャンネルパネルの状態の文を出す (nil で消す)。
    private func setChannelStatus(_ text: String?) {
        channelStatusLabel.text = text
        channelPanelStatusWrap?.isHidden = text == nil
    }

    /// チャンネルパネルを初めて開いたときに、一覧を取りに行く。
    private func loadChannelPanelIfNeeded() {
        guard !channelPanelLoaded, !channelPanelLoading else { return }
        channelPanelLoading = true
        setChannelStatus("読み込み中…")
        Task { [weak self] in
            do {
                let response = try await APIClient.shared.fetchChannels()
                guard let self else { return }
                self.channelPanelLoading = false
                self.channelPanelLoaded = true
                self.channelResponse = response
                self.setChannelStatus(nil)
                self.rebuildChannelGroups()
            } catch {
                self?.channelPanelLoading = false
                self?.setChannelStatus("チャンネルを取得できませんでした。")
            }
        }
    }

    /// 取得したチャンネルを、ピン留め + 放送の種類ごとの分類に
    /// 組み直す (生放送一覧・従来の画面と同じ並び・絞り込み)。
    private func rebuildChannelGroups() {
        guard let response = channelResponse else { return }
        let synced = SyncedSettingsStore.shared.current
        let sortByForce = synced.tvChannelSortByJikkyoForce
        let allChannels = response.groups.flatMap { $0.channels }
        var pinned = synced.pinnedChannelIDs.compactMap { id in
            allChannels.first { $0.id == id }
        }
        if sortByForce {
            pinned = pinned.enumerated().sorted { lhs, rhs in
                let lhsForce = lhs.element.jikkyo_force ?? 0
                let rhsForce = rhs.element.jikkyo_force ?? 0
                if lhsForce != rhsForce { return lhsForce > rhsForce }
                return lhs.offset < rhs.offset
            }.map(\.element)
        }
        var newGroups: [(type: String, channels: [LiveChannel])] = [("PINNED", pinned)]
        for group in response.groups {
            var channels = group.channels.filter { $0.is_display ?? true }
            if sortByForce {
                channels = channels.enumerated().sorted { lhs, rhs in
                    let lhsForce = lhs.element.jikkyo_force ?? 0
                    let rhsForce = rhs.element.jikkyo_force ?? 0
                    if lhsForce != rhsForce { return lhsForce > rhsForce }
                    return lhs.offset < rhs.offset
                }.map(\.element)
            }
            if !channels.isEmpty {
                newGroups.append((type: group.type, channels: channels))
            }
        }
        let previousType = channelGroups.indices.contains(selectedChannelGroupIndex)
            ? channelGroups[selectedChannelGroupIndex].type : nil
        channelGroups = newGroups
        if let previousType, let index = newGroups.firstIndex(where: { $0.type == previousType }) {
            selectedChannelGroupIndex = index
        } else if let index = newGroups.firstIndex(where: { group in
            group.channels.contains { $0.id == channel.id }
        }) {
            selectedChannelGroupIndex = index
        } else {
            selectedChannelGroupIndex = 0
        }
        rebuildChannelCategoryChips()
        channelTableView.reloadData()
    }

    /// 分類の切り替えの帯を作り直す。
    private func rebuildChannelCategoryChips() {
        for arranged in channelCategoryStack.arrangedSubviews {
            channelCategoryStack.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        for (index, group) in channelGroups.enumerated() {
            let button = RippleButton()
            button.setTitle(Self.channelGroupTitle(group.type), for: .normal)
            button.titleLabel?.font = .scaledSystemFont(ofSize: 13.5, weight: .medium)
            button.setTitleColor(
                index == selectedChannelGroupIndex ? AppPalette.accent : AppPalette.text,
                for: .normal)
            button.backgroundColor =
                index == selectedChannelGroupIndex ? AppPalette.pressed : .clear
            button.layer.cornerRadius = 16
            button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
            button.tag = index
            button.addTarget(self, action: #selector(selectChannelGroup(_:)), for: .touchUpInside)
            channelCategoryStack.addArrangedSubview(button)
        }
    }

    @objc private func selectChannelGroup(_ sender: RippleButton) {
        applyChannelGroupSelection(sender.tag)
    }

    /// 分類の切り替えを反映する (タップとスワイプで共用)。
    private func applyChannelGroupSelection(_ index: Int) {
        guard channelGroups.indices.contains(index) else { return }
        selectedChannelGroupIndex = index
        rebuildChannelCategoryChips()
        channelTableView.reloadData()
        channelTableView.contentOffset = CGPoint(
            x: 0, y: -channelTableView.adjustedContentInset.top)
        if channelCategoryStack.arrangedSubviews.indices.contains(index) {
            let chip = channelCategoryStack.arrangedSubviews[index]
            channelCategoryScrollView.scrollRectToVisible(
                chip.frame.insetBy(dx: -12, dy: 0), animated: true)
        }
    }

    /// 一覧の左右スワイプ。左へ払えば次の分類、右へ払えば前の分類。
    @objc private func handleChannelGroupSwipe(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended else { return }
        let translation = pan.translation(in: channelTableView)
        let velocity = pan.velocity(in: channelTableView)
        guard abs(translation.x) > 40 || abs(velocity.x) > 300 else { return }
        let directionX = abs(translation.x) > 2 ? translation.x : velocity.x
        let step = directionX < 0 ? 1 : -1
        let target = selectedChannelGroupIndex + step
        guard channelGroups.indices.contains(target) else { return }
        applyChannelGroupSelection(target)
        channelTableView.transform = CGAffineTransform(
            translationX: CGFloat(step) * 40, y: 0)
        channelTableView.alpha = 0.35
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
            self.channelTableView.transform = .identity
            self.channelTableView.alpha = 1
        }
    }

    /// API の種別名を表示用の名前にする (生放送一覧と同じ)。
    private static func channelGroupTitle(_ type: String) -> String {
        switch type {
        case "PINNED": return "ピン留め"
        case "GR": return "地デジ"
        default: return type
        }
    }

    /// チャンネルのピン留めを付け外しする (生放送一覧と同じ動き)。
    private func toggleChannelPin(_ target: LiveChannel) {
        var settings = SyncedSettingsStore.shared.current
        if settings.pinnedChannelIDs.contains(target.id) {
            settings.pinnedChannelIDs.removeAll { $0 == target.id }
        } else {
            settings.pinnedChannelIDs.append(target.id)
        }
        SyncedSettingsStore.shared.update(settings)
        rebuildChannelGroups()
    }

    /// その場で別のチャンネルへ切り替える。今の再生画面を、新しい
    /// チャンネルの再生画面に入れ替える (振り分けは従来どおり
    /// LivePlayerFactory に任せる)。
    private func switchChannel(to target: LiveChannel) {
        guard target.id != channel.id else { return }
        if AppEdition.tunerInUseEnabled, !target.isTunerViewable {
            setChannelStatus("チューナーに空きがないため、このチャンネルは視聴できません。録画中のチャンネルは視聴できます。")
            return
        }
        setChannelStatus(nil)
        let next = LivePlayerFactory.makePlayer(channel: target)
        guard let navigationController else { return }
        var stack = navigationController.viewControllers
        guard let index = stack.firstIndex(of: self) else { return }
        stack[index] = next
        navigationController.setViewControllers(stack, animated: false)
    }

    // MARK: - コメントパネル

    private func buildCommentPanel() {
        // 画面には足さない。パネルを開くときに中身として移す。
        commentPanel.backgroundColor = AppPalette.background
        commentPanel.translatesAutoresizingMaskIntoConstraints = false

        // 見出しの行: 「コメント」 + ミュート設定への入口。
        let titleLabel = UILabel()
        titleLabel.text = "コメント"
        titleLabel.textColor = AppPalette.text
        titleLabel.font = .scaledSystemFont(ofSize: 15, weight: .bold)
        let muteButton = RippleButton()
        muteButton.setTitle("ミュート設定", for: .normal)
        muteButton.addTarget(self, action: #selector(openCommentMuteSettings), for: .touchUpInside)
        stylePlayerChip(muteButton)
        let headerRow = UIStackView(arrangedSubviews: [titleLabel, UIView(), muteButton])
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.isLayoutMarginsRelativeArrangement = true
        headerRow.layoutMargins = UIEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        commentStatusLabel.textColor = .systemYellow
        commentStatusLabel.font = .scaledSystemFont(ofSize: 12.5)
        commentStatusLabel.numberOfLines = 0
        commentStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        let statusWrap = UIView()
        statusWrap.isHidden = true
        statusWrap.translatesAutoresizingMaskIntoConstraints = false
        statusWrap.addSubview(commentStatusLabel)
        NSLayoutConstraint.activate([
            commentStatusLabel.topAnchor.constraint(equalTo: statusWrap.topAnchor, constant: 2),
            commentStatusLabel.bottomAnchor.constraint(equalTo: statusWrap.bottomAnchor, constant: -2),
            commentStatusLabel.leadingAnchor.constraint(equalTo: statusWrap.leadingAnchor, constant: 16),
            commentStatusLabel.trailingAnchor.constraint(equalTo: statusWrap.trailingAnchor, constant: -16),
        ])
        commentPanelStatusWrap = statusWrap

        commentTableView.dataSource = self
        commentTableView.delegate = self
        commentTableView.register(
            LiveCommentListCell.self, forCellReuseIdentifier: LiveCommentListCell.reuseID)
        commentTableView.rowHeight = UITableView.automaticDimension
        commentTableView.estimatedRowHeight = 34
        commentTableView.backgroundColor = AppPalette.background
        commentTableView.separatorStyle = .none
        commentTableView.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [headerRow, statusWrap, commentTableView])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        commentPanel.addSubview(stack)

        // 一覧を遡っているときに出る「最新へ戻る」ボタン。
        commentJumpButton.setImage(
            UIImage(systemName: "arrow.down",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold)),
            for: .normal)
        commentJumpButton.tintColor = AppPalette.text
        commentJumpButton.backgroundColor = AppPalette.panel
        commentJumpButton.layer.cornerRadius = 20
        commentJumpButton.layer.shadowColor = UIColor.black.cgColor
        commentJumpButton.layer.shadowOpacity = 0.3
        commentJumpButton.layer.shadowRadius = 6
        commentJumpButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        commentJumpButton.isHidden = true
        commentJumpButton.addTarget(self, action: #selector(jumpToLatestComments), for: .touchUpInside)
        commentJumpButton.translatesAutoresizingMaskIntoConstraints = false
        commentPanel.addSubview(commentJumpButton)

        let form = buildCommentForm()
        commentPanel.addSubview(form)

        let formBottom = form.bottomAnchor.constraint(equalTo: commentPanel.bottomAnchor)
        commentFormBottomConstraint = formBottom
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: commentPanel.topAnchor),
            stack.leadingAnchor.constraint(equalTo: commentPanel.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: commentPanel.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: form.topAnchor),
            form.leadingAnchor.constraint(equalTo: commentPanel.leadingAnchor),
            form.trailingAnchor.constraint(equalTo: commentPanel.trailingAnchor),
            formBottom,
            commentJumpButton.trailingAnchor.constraint(
                equalTo: commentPanel.trailingAnchor, constant: -12),
            commentJumpButton.bottomAnchor.constraint(equalTo: form.topAnchor, constant: -12),
            commentJumpButton.widthAnchor.constraint(equalToConstant: 40),
            commentJumpButton.heightAnchor.constraint(equalToConstant: 40),
        ])
        updateCommentEmptyState()
        updateCommentFormState()
        // キーボードの出し入れに投稿欄を追随させる。
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    }

    /// 投稿欄 (入力欄 + 送信ボタン + 色・位置・大きさの選択) を作る。
    private func buildCommentForm() -> UIView {
        let form = UIView()
        form.backgroundColor = AppPalette.background
        form.translatesAutoresizingMaskIntoConstraints = false

        commentTextField.placeholder = "コメントを入力"
        commentTextField.textColor = AppPalette.text
        commentTextField.font = .scaledSystemFont(ofSize: 14)
        commentTextField.backgroundColor = AppPalette.panel
        commentTextField.layer.cornerRadius = 8
        commentTextField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        commentTextField.leftViewMode = .always
        commentTextField.returnKeyType = .send
        commentTextField.delegate = self
        commentTextField.translatesAutoresizingMaskIntoConstraints = false

        commentSendButton.setTitle("送信", for: .normal)
        commentSendButton.addTarget(self, action: #selector(sendCommentTapped), for: .touchUpInside)
        stylePlayerChip(commentSendButton)

        let inputRow = UIStackView(arrangedSubviews: [commentTextField, commentSendButton])
        inputRow.axis = .horizontal
        inputRow.spacing = 8
        inputRow.alignment = .center

        // 色の選択 (Web 版の入力欄と同じ8色)。
        let colorsStack = UIStackView()
        colorsStack.axis = .horizontal
        colorsStack.spacing = 8
        colorsStack.alignment = .center
        for (index, color) in NicoCommentCommand.postingColors.enumerated() {
            let button = RippleButton()
            button.backgroundColor = Self.colorFromHex(color.hex)
            button.layer.cornerRadius = 13
            button.tag = index
            button.addTarget(self, action: #selector(postColorTapped(_:)), for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 26),
                button.heightAnchor.constraint(equalToConstant: 26),
            ])
            colorsStack.addArrangedSubview(button)
            postColorButtons.append(button)
        }
        updatePostColorSelection()

        postPositionSegment.selectedSegmentIndex = 1
        postSizeSegment.selectedSegmentIndex = 1
        let optionsRow = UIStackView(arrangedSubviews: [
            colorsStack, UIView(), postPositionSegment, postSizeSegment,
        ])
        optionsRow.axis = .horizontal
        optionsRow.spacing = 10
        optionsRow.alignment = .center

        let stack = UIStackView(arrangedSubviews: [inputRow, optionsRow])
        stack.axis = .vertical
        stack.spacing = 8
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 8, left: 12, bottom: 10, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        form.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: form.topAnchor),
            stack.bottomAnchor.constraint(equalTo: form.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: form.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: form.trailingAnchor),
            commentTextField.heightAnchor.constraint(equalToConstant: 38),
        ])
        return form
    }

    /// "#RRGGBB" を UIColor に直す。解釈できなければ白。
    private static func colorFromHex(_ hex: String) -> UIColor {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return .white }
        return UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1)
    }

    @objc private func postColorTapped(_ sender: RippleButton) {
        guard NicoCommentCommand.postingColors.indices.contains(sender.tag) else { return }
        selectedPostColorName = NicoCommentCommand.postingColors[sender.tag].name
        updatePostColorSelection()
    }

    /// 色の選択の見た目 (選んでいる色に枠を付ける)。
    private func updatePostColorSelection() {
        for (index, button) in postColorButtons.enumerated() {
            let selected = NicoCommentCommand.postingColors.indices.contains(index)
                && NicoCommentCommand.postingColors[index].name == selectedPostColorName
            button.layer.borderWidth = selected ? 2.5 : 0
            button.layer.borderColor = AppPalette.accent.cgColor
        }
    }

    @objc private func openCommentMuteSettings() {
        // パネルを開いたまま設定へ重ねると戻り先が分かりにくくなる
        // ため、先にパネルを閉じて番組情報へ戻してから進む。
        if openPanel != nil {
            applyPanelTab(.program)
        }
        navigationController?.pushViewController(
            CommentMuteSettingsViewController(), animated: true)
    }

    /// コメントパネルの知らせを出す (nil で消す)。
    private func showCommentStatus(_ text: String?) {
        commentStatusLabel.text = text
        commentPanelStatusWrap?.isHidden = text == nil
    }

    /// コメント一覧の空表示を、状態に合わせて出し分ける。
    private func updateCommentEmptyState() {
        guard liveComments.isEmpty else {
            commentTableView.backgroundView = nil
            return
        }
        if let failure = commentInitFailure {
            commentEmptyLabel.text = "コメントがありません。\n\(failure)"
        } else {
            commentEmptyLabel.text = "まだコメントがありません。\nこのチャンネルに対応するニコニコ実況のコメントが、リアルタイムで表示されます。"
        }
        if commentTableView.backgroundView == nil {
            let container = UIView()
            commentEmptyLabel.textColor = AppPalette.metaText
            commentEmptyLabel.font = .scaledSystemFont(ofSize: 13)
            commentEmptyLabel.numberOfLines = 0
            commentEmptyLabel.textAlignment = .center
            commentEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(commentEmptyLabel)
            NSLayoutConstraint.activate([
                commentEmptyLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                commentEmptyLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 32),
                commentEmptyLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -32),
            ])
            commentTableView.backgroundView = container
        }
    }

    /// 投稿欄の有効・無効を、初期化の成否に合わせる。
    private func updateCommentFormState() {
        let failed = commentInitFailure != nil
        commentTextField.isEnabled = !failed
        commentSendButton.isEnabled = !failed
        commentTextField.placeholder = failed
            ? "このチャンネルではコメントできません"
            : "コメントを入力"
    }

    /// コメントを送信する。成否は知らせに出し、成功したら入力を消す。
    @objc private func sendCommentTapped() {
        let text = commentTextField.text?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, let session = commentSession else { return }
        let position = ["ue", "naka", "shita"][postPositionSegment.selectedSegmentIndex]
        let size = ["big", "medium", "small"][postSizeSegment.selectedSegmentIndex]
        commentSendButton.isEnabled = false
        session.postComment(
            text: text, colorName: selectedPostColorName,
            position: position, size: size
        ) { [weak self] error in
            guard let self else { return }
            self.commentSendButton.isEnabled = true
            if let error {
                self.showCommentStatus(error)
            } else {
                self.commentTextField.text = ""
                self.showCommentStatus(nil)
                if SyncedSettingsStore.shared.current.closeCommentFormAfterSending {
                    self.commentTextField.resignFirstResponder()
                }
            }
        }
    }

    @objc private func jumpToLatestComments() {
        commentFollow = true
        commentJumpButton.isHidden = true
        scrollCommentListToBottom(animated: true)
    }

    private func scrollCommentListToBottom(animated: Bool) {
        guard !liveComments.isEmpty, commentTableView.bounds.height > 0 else { return }
        commentTableView.scrollToRow(
            at: IndexPath(row: liveComments.count - 1, section: 0),
            at: .bottom, animated: animated)
    }

    /// キーボードの出し入れに合わせて、投稿欄の位置を持ち上げる。
    @objc private func keyboardWillChangeFrame(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let constraint = commentFormBottomConstraint else { return }
        let overlap = max(
            0, view.bounds.height - frame.origin.y - view.safeAreaInsets.bottom)
        constraint.constant = -overlap
        UIView.animate(withDuration: 0.25) { self.commentPanel.layoutIfNeeded() }
    }

    /// コメント1件の操作 (従来の画面と同じ顔ぶれ)。
    private func showCommentMenu(for comment: LiveJikkyoComment) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "クリップボードにコピー", style: .default) { _ in
            UIPasteboard.general.string = comment.text
        })
        sheet.addAction(UIAlertAction(title: "このコメントのユーザー ID をコピー", style: .default) { _ in
            UIPasteboard.general.string = comment.userID
        })
        sheet.addAction(UIAlertAction(title: "このコメントをミュート", style: .default) { [weak self] _ in
            self?.muteComment(comment)
        })
        sheet.addAction(UIAlertAction(title: "このコメントの投稿者をミュート", style: .default) { [weak self] _ in
            self?.muteCommentAuthor(comment)
        })
        sheet.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        present(sheet, animated: true)
    }

    /// コメント本文をミュートに足す (従来の画面と同じ)。
    private func muteComment(_ comment: LiveJikkyoComment) {
        var settings = SyncedSettingsStore.shared.current
        guard !settings.mutedCommentKeywords.contains(
            where: { $0.match == "exact" && $0.pattern == comment.text }) else { return }
        settings.mutedCommentKeywords.append(
            MutedCommentKeyword(match: "exact", pattern: comment.text))
        SyncedSettingsStore.shared.update(settings)
        showCommentStatus("このコメントをミュートしました。")
    }

    /// 投稿者の ID をミュートに足す (従来の画面と同じ)。
    private func muteCommentAuthor(_ comment: LiveJikkyoComment) {
        var settings = SyncedSettingsStore.shared.current
        guard !settings.mutedNiconicoUserIDs.contains(comment.userID) else { return }
        settings.mutedNiconicoUserIDs.append(comment.userID)
        SyncedSettingsStore.shared.update(settings)
        showCommentStatus("このコメントの投稿者をミュートしました。")
    }

    // MARK: - 実況コメントの土台と時計

    /// 実況コメントの接続を始める (画面を開いたときに1回だけ)。
    private func startCommentSession() {
        let session = LiveCommentSession(channelID: channel.id)
        session.nowProvider = { [weak self] in self?.liveCommentNow() ?? 0 }
        session.delayProvider = { [weak self] in self?.liveCommentDelaySeconds ?? 0 }
        session.onComments = { [weak self] comments, isInitial in
            self?.receiveLiveComments(comments, isInitial: isInitial)
        }
        session.onNotice = { [weak self] text in
            self?.messageLabel.text = text
            self?.showCommentStatus(text)
        }
        session.onInitFailure = { [weak self] message in
            self?.commentInitFailure = message
            self?.updateCommentEmptyState()
            self?.updateCommentFormState()
        }
        commentSession = session
        session.start()
    }

    /// 届いたコメントを、一覧と流れる表示へ回す。
    /// 初回のまとめは一覧にだけ出す (従来の画面と同じ)。
    private func receiveLiveComments(_ comments: [LiveJikkyoComment], isInitial: Bool) {
        var incoming = comments
        if isInitial {
            let knownIDs = Set(liveComments.map { $0.id }.filter { $0 != 0 })
            let knownKeys = Set(liveComments.map {
                "\($0.userID)|\($0.date.timeIntervalSince1970)|\($0.text)"
            })
            incoming = incoming.filter { comment in
                if comment.id != 0, knownIDs.contains(comment.id) { return false }
                return !knownKeys.contains(
                    "\(comment.userID)|\(comment.date.timeIntervalSince1970)|\(comment.text)")
            }
            var seenIDs = Set<Int>()
            var seenKeys = Set<String>()
            incoming = incoming.filter { comment in
                let key = "\(comment.userID)|\(comment.date.timeIntervalSince1970)|\(comment.text)"
                if comment.id != 0, !seenIDs.insert(comment.id).inserted { return false }
                return seenKeys.insert(key).inserted
            }
        }
        liveComments.append(contentsOf: incoming)
        if liveComments.count > 1200 {
            liveComments.removeFirst(liveComments.count - 1000)
        }
        if !isInitial {
            commentOverlay.appendComments(comments.map { $0.asJikkyoComment })
            commentOverlay.pruneSpawnedComments(before: liveCommentNow() - 30)
        }
        commentTableView.reloadData()
        updateCommentEmptyState()
        if commentFollow {
            scrollCommentListToBottom(animated: false)
        } else if selectedPanelTab == .comment {
            commentJumpButton.isHidden = false
        }
    }

    /// 流れる表示の仮想の時計 (秒)。再生中だけ進む。
    private func liveCommentNow() -> Double {
        var now = liveCommentClockOffset
        if let start = liveCommentClockStart {
            now += Date().timeIntervalSince(start)
        }
        return now
    }

    /// 再生の状態に合わせて、仮想の時計の進みを切り替える
    /// (時計のタイマーから1秒ごとに呼ばれる)。
    private func updateCommentClock() {
        let playing = (player?.rate ?? 0) != 0
        if playing, liveCommentClockStart == nil {
            liveCommentClockStart = Date()
        } else if !playing, let start = liveCommentClockStart {
            liveCommentClockOffset += Date().timeIntervalSince(start)
            liveCommentClockStart = nil
        }
    }

    // MARK: - 再生

    /// 映像の左上の「⌄」の出し分け。出せるのは、小さい窓への
    /// 受け口がある (入れ物の中で開かれている) ときだけ。
    private func refreshMinimizeOverlayButton() {
        minimizeOverlayButton.isHidden = miniPlayerMinimizeRequested == nil
            || miniPlayerIsMiniAppearance
    }

    @objc private func minimizeOverlayTapped() {
        miniPlayerMinimizeRequested?()
    }

    private func startPlayback() {
        guard let url = APIClient.shared.liveHLSPlaylistURL(
            displayChannelID: channel.display_channel_id,
            quality: quality,
            profile: profile,
            sessionID: sessionID
        ) else {
            showMessage("接続先が設定されていません。")
            return
        }
        // 認証が掛かっているサーバーでは、録画の AVPlayer 再生と
        // 同じくアプリ内の中継を通す。
        if SettingsStore.shared.avPlaybackRequiresRelay {
            StreamRelayServer.shared.relayURL(for: url) { [weak self] relayedURL in
                guard let self else { return }
                guard let relayedURL else {
                    self.showMessage("中継の用意ができず、再生を開始できませんでした。")
                    return
                }
                self.play(url: relayedURL)
            }
            return
        }
        play(url: url)
    }

    private func play(url: URL) {
        let item = AVPlayerItem(url: url)
        // 字幕データの受け取り口を、この再生項目へ付ける (録画と同じ)。
        attachCaptionMetadataOutput(to: item)
        // 読み込みに失敗したら、黒い画面のままにせず従来の
        // 再生画面へ切り替える。
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async {
                self?.fallbackToStandardPlayer()
            }
        }
        let player = AVPlayer(playerItem: item)
        // 届いた分から再生を始める (録画の AVPlayer 再生と同じ)。
        player.automaticallyWaitsToMinimizeStalling = false
        self.player = player
        // 字幕の表示を再生位置に追随させる (録画と同じ 0.5 秒ごと)。
        captionTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            self?.refreshCaptions()
        }
        // 再生・一時停止の変化を、小さい窓のボタンの絵と実況
        // コメントの時計へ伝える。
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.miniPlayerPlayStateDidChange?()
            }
        }
        playerViewController?.player = player
        player.play()
        startKeepAlive()
    }

    /// 一時停止でプレイリストの取得が止まっても、サーバー側の
    /// セッションが切れないよう定期的に維持を送る。
    private func startKeepAlive() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task {
                _ = await APIClient.shared.liveHLSKeepAlive(
                    displayChannelID: self.channel.display_channel_id,
                    quality: self.quality,
                    profile: self.profile,
                    sessionID: self.sessionID
                )
            }
        }
    }

    /// HLS で再生できなかったときの受け皿。同じ場所に、従来の
    /// 再生画面を差し込んで開き直す。
    private func fallbackToStandardPlayer() {
        guard !didFallback else { return }
        didFallback = true
        stopPlayback()
        commentSession?.stop()
        commentSession = nil
        commentOverlay.stop()
        let standardPlayer = LivePlayerViewController(channel: channel)
        guard let navigationController,
              var stack = navigationController.viewControllers as [UIViewController]?,
              let index = stack.firstIndex(of: self) else { return }
        stack[index] = standardPlayer
        navigationController.setViewControllers(stack, animated: false)
    }

    private func stopPlayback() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let player, let captionTimeObserver {
            player.removeTimeObserver(captionTimeObserver)
        }
        captionTimeObserver = nil
        // 字幕データの受け取り口も外す (蓄えは次の再生の開始で空にする)。
        captionMetadataOutput = nil
        player?.pause()
        player = nil
        playerViewController?.player = nil
    }

    // MARK: - 字幕

    /// 字幕データの受け取り口を、AVPlayer の再生項目へ付ける。
    /// 届いた包みはファイル末尾の受け取り側で字幕の本体へ渡す。
    /// 再生を作り直すたびに、字幕の蓄えも空にし直す (録画と同じ)。
    private func attachCaptionMetadataOutput(to item: AVPlayerItem) {
        captionEngine.resetForNewPlayback()
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(self, queue: .main)
        item.add(output)
        captionMetadataOutput = output
    }

    /// 字幕を出すかどうかを、重ね物へ反映する (録画と同じく、
    /// 設定の字幕表示に従う)。
    private func applyCaptionDisplayState() {
        captionOverlayView.isHidden = !SettingsStore.shared.showCaptions
        if !captionOverlayView.isHidden {
            refreshCaptions()
        }
    }

    /// 字幕の絵を、いまの再生位置に合わせて更新する。
    /// 包みの位置も再生位置も、再生項目の時間軸の上でそろう
    /// (サーバー側の変換が、区切りの開始位置を emsg の時刻へ
    /// 足し込んでいるため)。時刻合わせの補正値は 0 (録画・従来の
    /// 生放送画面で確定済みの扱いに合わせる)。
    private func refreshCaptions() {
        guard !captionOverlayView.isHidden else { return }
        let seconds = player?.currentTime().seconds ?? 0
        let position = seconds.isFinite ? seconds : 0
        if captionEngine.update(position: position) {
            captionOverlayView.setImage(captionEngine.currentImage)
        }
    }

    private func showMessage(_ text: String) {
        messageLabel.text = text
    }
}

// MARK: - パネルの一覧 (チャンネル/コメント)

extension LiveHLSPlayerViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if tableView === channelTableView {
            guard channelGroups.indices.contains(selectedChannelGroupIndex) else { return 0 }
            return channelGroups[selectedChannelGroupIndex].channels.count
        }
        return liveComments.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if tableView === channelTableView {
            let cell = tableView.dequeueReusableCell(
                withIdentifier: LiveChannelCell.reuseID, for: indexPath) as! LiveChannelCell
            guard channelGroups.indices.contains(selectedChannelGroupIndex),
                  channelGroups[selectedChannelGroupIndex].channels.indices.contains(indexPath.row)
            else { return UITableViewCell() }
            let target = channelGroups[selectedChannelGroupIndex].channels[indexPath.row]
            let isPinned = SyncedSettingsStore.shared.current.pinnedChannelIDs.contains(target.id)
            cell.configure(with: target, isPinned: isPinned)
            cell.onPinToggle = { [weak self] in self?.toggleChannelPin(target) }
            return cell
        }
        let cell = tableView.dequeueReusableCell(
            withIdentifier: LiveCommentListCell.reuseID, for: indexPath) as! LiveCommentListCell
        guard liveComments.indices.contains(indexPath.row) else { return UITableViewCell() }
        let comment = liveComments[indexPath.row]
        cell.configure(with: comment)
        cell.onMenu = { [weak self] in self?.showCommentMenu(for: comment) }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard tableView === channelTableView,
              channelGroups.indices.contains(selectedChannelGroupIndex) else { return }
        let channels = channelGroups[selectedChannelGroupIndex].channels
        guard channels.indices.contains(indexPath.row) else { return }
        let target = channels[indexPath.row]
        // 選局は次の回しへ回す (従来の画面と同じ守り)。
        DispatchQueue.main.async { [weak self] in
            self?.switchChannel(to: target)
        }
    }

    /// コメント一覧を手で動かしているときは、一番下にいるかどうかで
    /// 「最新に追いかける」状態を切り替える。
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === commentTableView,
              scrollView.isDragging || scrollView.isDecelerating else { return }
        let distanceToBottom = scrollView.contentSize.height
            - scrollView.contentOffset.y - scrollView.bounds.height
        let atBottom = distanceToBottom < 60
        if atBottom != commentFollow {
            commentFollow = atBottom
            commentJumpButton.isHidden = atBottom
        }
    }
}

extension LiveHLSPlayerViewController: UIGestureRecognizerDelegate {
    /// チャンネルパネルの左右スワイプのしぐさが成立するかどうか。
    /// 横方向の動きのときだけ成立させ、縦スクロールを遅らせない
    /// (従来の画面と同じ判定の仕方)。
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
              pan === channelGroupSwipePan else { return true }
        guard selectedPanelTab == .channel, channelGroups.count > 1 else { return false }
        let velocity = pan.velocity(in: channelTableView)
        let translation = pan.translation(in: channelTableView)
        let useVelocity = abs(velocity.x) > 1 || abs(velocity.y) > 1
        let dx = useVelocity ? velocity.x : translation.x
        let dy = useVelocity ? velocity.y : translation.y
        return abs(dx) > abs(dy)
    }
}

extension LiveHLSPlayerViewController: UITextFieldDelegate {
    /// 送信キーでもコメントを送る。
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === commentTextField {
            sendCommentTapped()
        }
        return true
    }
}

// MARK: - 常駐の入れ物 (ミニプレーヤー) からの読み取り口

extension LiveHLSPlayerViewController: MiniPlayerPlayable {
    /// 実際に映像が描かれている範囲 (自分の view の座標系)。
    /// AVPlayerViewController が報告する映像の範囲を使う。
    /// まだ再生が始まっていないなどで取れないときは、映像の枠で
    /// 代用する。
    var miniPlayerPictureRect: CGRect {
        if let playerViewController, playerViewController.view.superview != nil {
            let rect = playerViewController.videoBounds
            if rect.width > 1, rect.height > 1 {
                return playerViewController.view.convert(rect, to: view)
            }
        }
        return videoArea.frame
    }

    /// 全画面は AVPlayerViewController 側の表示に任せており、
    /// この画面自体は全画面の状態を持たない。
    var miniPlayerIsFullscreen: Bool { false }

    /// いま再生中かどうか (小さい窓のボタンの絵の出し分け用)。
    var miniPlayerIsPlaying: Bool {
        (player?.rate ?? 0) != 0
    }

    /// 小さい窓の再生/一時停止ボタンから呼ばれる操作。
    func miniPlayerTogglePlayPause() {
        guard let player else { return }
        if player.rate != 0 {
            player.pause()
        } else {
            player.play()
        }
        miniPlayerPlayStateDidChange?()
    }

    /// 小さい窓へ移ったこと・広げた状態へ戻ったことを、入れ物側から
    /// 知らせる受け口。小さい窓の間は知らせ文と時計を隠し、「⌄」も
    /// 畳む (中身への操作は入れ物側で止めている)。
    func miniPlayerSetMiniAppearance(_ mini: Bool) {
        guard mini != miniPlayerIsMiniAppearance else { return }
        miniPlayerIsMiniAppearance = mini
        if mini {
            messageLabel.isHidden = true
        }
        refreshMinimizeOverlayButton()
        updateClockLabel()
    }
}

// MARK: - 字幕データの受け取り

extension LiveHLSPlayerViewController: AVPlayerItemMetadataOutputPushDelegate {
    /// AVPlayer から時刻つきデータが届いたときに呼ばれる (メイン側で受ける)。
    /// 字幕データは ID3 の PRIV フレームで届き、再生部品が渡す値は
    /// 宛先名を含まない「字幕の中身」そのもの (識別子は id3/PRIV)
    /// という届き方は、録画の fMP4 経路で実機確認済み (2026-11-23)。
    /// 生放送でも届き方は同じ想定で、包みの位置は届いた組の
    /// 開始時刻をそのまま使う (録画と同じ扱い)。
    /// 取り出した包みは字幕の本体へ渡し、その場で表示にも反映する。
    func metadataOutput(_ output: AVPlayerItemMetadataOutput,
                        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        guard captionMetadataOutput != nil, !groups.isEmpty else { return }
        var ingested = false
        for group in groups {
            let start = group.timeRange.start.seconds
            let position = start.isFinite ? start : (player?.currentTime().seconds ?? 0)
            for item in group.items {
                if let payload = captionPayload(from: item) {
                    captionEngine.ingest(position: position, payload: payload)
                    ingested = true
                }
            }
        }
        if ingested {
            refreshCaptions()
        }
    }

    /// 受け取った項目から、字幕の中身を取り出す (録画と同じ)。
    /// 値は中身そのものが入っている形が実機で確定しているが、
    /// 宛先名が付いた形で届く場合に備え、先頭の宛先名は取り除く。
    /// 中身の形 (先頭 0x80/0x81 + 0xFF 0xF0) に合わないものは、
    /// 字幕ではないとして捨てる。
    private func captionPayload(from item: AVMetadataItem) -> Data? {
        guard let bytes = metadataItemBytes(item) else { return nil }
        var payload = bytes
        var ownerPrefix = Data()
        ownerPrefix.append(contentsOf: "aribb24.js".utf8)
        ownerPrefix.append(0)
        if payload.starts(with: ownerPrefix) {
            payload = Data(payload.dropFirst(ownerPrefix.count))
        }
        guard payload.count >= 3 else { return nil }
        let head = [UInt8](payload.prefix(3))
        guard (head[0] == 0x80 || head[0] == 0x81), head[1] == 0xFF, head[2] == 0xF0 else {
            return nil
        }
        return payload
    }

    /// 受け取った項目からバイト列を取り出す (録画と同じ)。
    /// データ値があればそれを、無ければ値そのもの (データとして入っている
    /// 場合) や文字列値を使う。
    private func metadataItemBytes(_ item: AVMetadataItem) -> Data? {
        if let dataValue = item.dataValue {
            return dataValue
        }
        if let valueData = item.value as? NSData {
            return valueData as Data
        }
        if let stringValue = item.stringValue {
            return stringValue.data(using: .utf8)
        }
        return nil
    }
}
