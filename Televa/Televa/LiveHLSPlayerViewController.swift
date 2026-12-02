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
/// 合言葉側の「本家サーバーの環境を再現」がオンの間は、対応
/// 状況の確認結果を無視し、対応していないものとして扱って
/// 常に VLCKit の画面を返す。
enum LivePlayerFactory {

    static func makePlayer(channel: LiveChannel) -> UIViewController {
        if SettingsStore.shared.upstreamServerPlaybackEnabled {
            return LivePlayerViewController(channel: channel)
        }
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
/// 受けて映像の上に重ねて出す。データ放送も、従来の画面と同じ
/// 材料の口・同じリモコンで出す。操作まわりは、標準の再生画面
/// (AVPlayerViewController) の表示を使わず、従来の画面と
/// そろえた自前のものを映像の上に重ねる (映像の表示自体も
/// AVPlayerLayer で行い、PiP はその層から起こす。録画の
/// AVPlayer 経路と同じ作り)。
/// 読み込みに失敗したときは、従来の再生画面へ自動で切り替える。
final class LiveHLSPlayerViewController: UIViewController, PlaybackScreen {

    private let channel: LiveChannel
    /// 回線の区分と画質は、再生中の設定パネルからの切り替えで
    /// 変わるため、変えられる形で持つ (従来の画面と同じ)。
    private var profile: PlaybackProfile
    private var quality: String
    private let sessionID = UUID().uuidString

    private var player: AVPlayer?
    /// 止めたままつなぎ直すときの印。つなぎ直し (画質・区分の
    /// 切り替え、再起動) の開始時に付け、再生を始める側で
    /// 消費して、始めてすぐ止める。
    private var pauseAfterStart = false
    /// 映像の層 (AVPlayerLayer) を持つ土台のビュー。標準の再生画面
    /// (AVPlayerViewController) は使わない (自前の操作まわりを
    /// 重ねるため。PiP はこの層から起こす)。
    private let videoContentView = PlayerLayerHostView()
    /// 映像の層そのもの (再生のたびに作り直す)。
    private var playerLayer: AVPlayerLayer?
    /// 小窓再生 (PiP) の受け口 (映像の層から作る。録画と同じ作り)。
    private var pipController: AVPictureInPictureController?
    /// 小窓再生の最中かどうか。
    private var pipInProgress = false
    /// 小窓再生の最中に画面を離れた印。戻す操作が無く小窓が
    /// 終わったら、その時点で後片付けをする (録画と同じ扱い)。
    private var leftScreenDuringPiP = false
    /// 小窓再生の最中に画面を離れた場合の、画面の保持の控え。
    private static var retainedForPiP: LiveHLSPlayerViewController?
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
    private let statusLabel = UILabel()
    /// チャンネルの塊の2行目に出す NEXT の行 (共通部品
    /// NextProgramRowView。一覧のタイルと流れる条件は同一)。
    private let nextProgramRow = NextProgramRowView()
    /// 映像の右上に重ねて出す時計 (時:分:秒のみ)。出す範囲は端末の
    /// 設定「再生画面の時計を表示する範囲」で決まる (従来の画面と
    /// 同じ)。左上の「⌄」と一緒に、操作まわりとそろえて出し入れする。
    private let clockLabel = UILabel()
    private var clockTimer: Timer?

    // MARK: - 操作まわり (自前)

    /// 映像の上端・下端の影 (操作まわりの読みやすさのため。
    /// 従来の画面と同じく、操作まわりと一緒に透明度で出し入れする)。
    private let topGradientView = GradientView(direction: .top)
    private let bottomGradientView = GradientView(direction: .bottom)
    /// 映像の下辺に重ねる操作の帯 (高さ 56)。中身の並びは従来の
    /// 生放送画面と同じ (左に番組の時刻、右にボタンの並び)。
    private let controlsContainer = UIView()
    private let liveTimeLabel = UILabel()
    private let restartButton = RippleButton()
    /// ライブ同期ボタン (Web 版の「ライブストリームを同期する」)。
    /// 再生位置を放送の先端へ移動する。
    private let liveSyncButton = RippleButton()
    private let captionButton = RippleButton()
    private let commentButton = RippleButton()
    private let settingsButton = RippleButton()
    private let fullscreenButton = RippleButton()
    /// 撮影ボタン (カメラ)。並びは従来の生放送画面と同じく、
    /// 再起動の次に置く。撮影の本体は VideoCaptureController で、
    /// 映像は再生中の項目から取り出す (録画の AVPlayer 経路と
    /// 同じ取り出し口)。
    private let captureButton = RippleButton()
    private let captureController = VideoCaptureController()
    /// 撮影の結果・失敗を、映像の上に知らせるための覆い。
    private let captureNoticeView = UIView()
    private let captureNoticeLabel = UILabel()
    private var captureNoticeDismissWork: DispatchWorkItem?
    /// 音声のみ再生かどうかと、入れる前に使っていた画質
    /// (切ると元の画質へ戻すため)。従来の画面・録画と同じ持ち方。
    private var audioOnly = false
    private var qualityBeforeAudioOnly: String?
    /// 映像の真ん中の再生/一時停止ボタン (絵は 36、当たり判定は 64x64)。
    private let playPauseButton = RippleButton()
    /// 操作まわりを出しているかどうか。出し入れは透明度で行い、
    /// 再生中はしばらく触らなければ自動で消す (従来の画面と同じ)。
    private var controlsVisible = true
    private var hideControlsTimer: Timer?
    /// フォアグラウンドへ戻った合図の受け口 (消去タイマーの仕掛け直し用)。
    private var foregroundObserver: NSObjectProtocol?

    // MARK: - 全画面 (この画面の中の状態)

    /// 全画面かどうか。全画面は別の画面へ移らず、映像の領域を
    /// 画面いっぱいに広げて行う (従来の画面と同じ)。
    private var isFullscreen = false
    /// 全画面のスワイプ (通常表示で上へ引くと全画面、全画面で
    /// 下へ引くと戻る)。判定は、引く距離の境目 (48pt) か、速い
    /// 弾き (550pt/秒以上) のどちらかで決まる。
    private let fullscreenSwipePan = UIPanGestureRecognizer()
    /// 入る側で、映像の高さを指に付いて動かしている間は true
    /// (高さの自動計算を止める)。
    private var fullscreenSwipeDriving = false
    /// 境目を越えて全画面への切り替えを始めたら true (その後の
    /// 指の動きは受けない)。
    private var fullscreenSwipeCommitted = false
    /// 引っ張り始めの映像の高さ (戻すときの基準)。
    private var fullscreenSwipeStartHeight: CGFloat = 0
    /// 切り替わりが決まる引く距離 (pt)。行きも戻りも同じ。
    /// YouTube は短い引きでも入るため小さく取る (以前は 140pt で、
    /// 実機で「難しすぎる」と報告があった)。
    private let fullscreenSwipeThreshold: CGFloat = 48
    /// 速い弾きで切り替わりが決まる速さ (pt/秒)。引く距離が
    /// 境目未満でも、この速さ以上で弾けば切り替える。
    private let fullscreenSwipeFlickVelocity: CGFloat = 550
    /// 弾きで切り替えるときに要る、その向きへの最小の引く距離
    /// (pt)。ほんの少し触れただけでは切り替わらないための歯止め。
    private let fullscreenSwipeFlickMinDistance: CGFloat = 12
    /// 終える側で映像が縮む見た目の進み具合の基準 (pt)。判定の
    /// 境目とは別で、以前の進み方 (280pt で半分まで縮む) を保つ。
    private let fullscreenSwipeShrinkDistance: CGFloat = 280
    /// 全画面の上部帯 (左に終了ボタン、横にチャンネル名)。
    private let fsTopBar = UIStackView()
    private let fsNameLabel = UILabel()
    /// 映像の領域の置き場所の決まり (通常画面用と全画面用)。
    private var videoAreaTopConstraint: NSLayoutConstraint?
    private var videoAreaFullscreenConstraints: [NSLayoutConstraint] = []

    // MARK: - 再生中の設定パネル

    /// 再生中の設定パネル (従来の画面と共用の部品)。置き方は
    /// 従来の画面と同じ3通り (縦向きでは画面の下に寄せて重ね、
    /// 横向きでは映像の下へ固定し、全画面では中央のカード)。
    private let settingsPanel = PlayerSettingsPanelView()
    private var settingsPanelOpen = false
    /// 下寄せのときに後ろへ敷く暗い覆い (押すと閉じる)。
    private let settingsCoverView = UIView()
    /// いま下寄せの置き方になっているかどうか。
    private var settingsPanelBottomApplied = false
    private var settingsPanelDockedConstraints: [NSLayoutConstraint] = []
    private var settingsPanelDockedHeightConstraint: NSLayoutConstraint?
    private var settingsPanelBottomConstraints: [NSLayoutConstraint] = []
    private var settingsPanelBottomHeightConstraint: NSLayoutConstraint?
    private var settingsPanelOverlayConstraints: [NSLayoutConstraint] = []
    private var settingsPanelOverlayWidthConstraint: NSLayoutConstraint?
    private var settingsPanelOverlayHeightConstraint: NSLayoutConstraint?
    /// L字画面のクロップの調整パネル。設定パネルと全く同じ枠に
    /// 重ねて出す (枠の決まりは設定パネル側が持つ。従来の画面と
    /// 同じ作り)。
    private let cropPanel = LShapedScreenCropPanelView()
    private var cropPanelOpen = false
    /// 番組情報の上端の決まり (映像の下端に付ける分と、設定パネルの
    /// 下端に付ける分)。横向きの固定の置き方でのみ入れ替える。
    private var scrollTopToVideoConstraint: NSLayoutConstraint?
    private var scrollTopToPanelConstraint: NSLayoutConstraint?

    /// 小さい窓へ移る「⌄」ボタン。映像の左上に重ねて出す (録画・
    /// 従来の画面と同じ置き場所)。操作まわりとそろえて出し入れする。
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
    /// 番組情報 (土台) の下に置く、パネルの入り口のカード
    /// (チャンネル/コメント/Twitter を1枚にまとめ、横スワイプで
    /// 切り替える。PanelCardCarouselView)。押すと、そのパネルが
    /// 映像の下の領域で開く。
    private let panelCarousel = PanelCardCarouselView()
    /// 入れ物で開いているパネル (nil は番組情報だけの状態)。
    private var openPanel: PanelTab?
    /// 説明のパネルを開いているか (パネルのタブとは別に持つ。
    /// 録画側と同じ扱い)。
    private var descriptionPanelOpen = false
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

    // MARK: - データ放送 (重ね合わせ)

    /// リモコンの浮きボタン (情報欄の右下に浮かせ、押すとリモコンの
    /// パネルが出る。従来の画面と同じ置き場所)。
    /// 設定でデータ放送機能がオフのときは出さない。
    private let remoteFloatingButton = RippleButton()
    private var dataBroadcastOverlay: DataBroadcastOverlay?
    private var isDataBroadcastActive = false
    /// 知らせ欄にデータ放送の状態を出しているかどうか。
    private var showingDataBroadcastStatus = false
    /// 「データ」を押して開始したとき、常駐文書が開けたところで
    /// データボタンの合図 (20) を送るための控え。
    private var pendingDataKey = false
    /// 常駐文書まで開けたかどうか (読み込み中かどうかの判定に使う)。
    private var dataBroadcastLoaded = false
    /// 開始が失敗したままかどうか。失敗のままなら、次の「データ」で
    /// 作り直して開始し直す。
    private var dataBroadcastStartFailed = false
    /// リモコンのパネル (従来の画面と同じ顔ぶれ) と、その後ろの幕。
    /// 置き場所は出すたびに決める (縦向きでは映像の下、横向きでは
    /// 右端) ため、置き場所の決まりは控えに分けて付け替える。
    private var remoteBackdrop: UIView?
    private var remotePanel: UIView?
    private var remotePlacementConstraints: [NSLayoutConstraint] = []
    /// リモコンのパネルをドラッグで動かした量 (置き場所の決まりからの
    /// ずらし)。置き場所の種類が替わるか、回転で既定へ戻す。
    private var remotePanelDragOffset = CGPoint.zero
    /// ずらしが属する置き場所の種類 (ドラッグの控え)。
    private var remotePanelDragMode: RemotePanelMode?
    /// ドラッグを始めた時点のずらし (移動量を足すための控え)。
    private var remotePanelDragStartOffset = CGPoint.zero
    /// ドラッグの指が触れ始めた場所 (パネルの中での位置の控え)。
    /// ボタンの上で始まった指をドラッグにしないための判定に使う。
    private var remotePanelDragTouchStart: CGPoint?
    /// リモコンのパネルのドラッグのしぐさ。
    private var remotePanelPanGesture: UIPanGestureRecognizer?
    /// 前回の配置時点の画面の大きさ (回転の検出用)。
    private var remotePanelLayoutSize = CGSize.zero
    private var remoteSpinner: UIActivityIndicatorView?
    /// 双方向の通信中かどうか (つなぎからの知らせで切り替わる)。
    /// リモコンの読み込み中のぐるぐるの判定に使う。
    private var dataBroadcastNetworkBusy = false
    /// 「データ」以外のデータ放送キー (十字・戻る・色・数字) の置き場。
    /// 始まっていない間と読み込み中は薄くして押せなくする
    /// (従来の画面と同じ見せ方)。
    private var remoteDimmableViews: [UIView] = []
    /// 重ね合わせを映像の領域へ固定する決まり (制約) の控え。
    /// 止めるときに外すために持つ (置き場所自体は変えない)。
    private var bmlConstraints: [NSLayoutConstraint] = []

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
        hideControlsTimer?.invalidate()
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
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
        // 別の画面から戻ってきたとき用に、消去タイマーを仕掛け直す
        // (再生中でなければ判定で仕掛けられない)。
        scheduleHideControls()
        // 字幕の出し分けを、設定の変更に追いつかせる。
        applyCaptionDisplayState()
        // データ放送の入り口の出し分けを、設定の変更に追いつかせる。
        refreshDataBroadcastAvailability()
        // パネルのカードの出し分けを、設定の変更に追いつかせる。
        let selectedBeforeRefresh = selectedPanelTab
        refreshPanelCards()
        if selectedPanelTab != selectedBeforeRefresh {
            applyPanelTab(selectedPanelTab, save: false)
        }
        // 小窓再生が続いたまま、この画面が再び見えるように
        // なったら、小窓を終えて映像を画面の中へ戻す。戻す
        // 操作の受け口の処理と重ならないよう、このターンの
        // 終わりに回す。
        if pipInProgress {
            DispatchQueue.main.async { [weak self] in
                self?.restorePiPToInlineIfNeeded()
            }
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
        // データ放送も、離れるときに止める (従来の画面と同じ)。
        if isMovingFromParent || isBeingDismissed {
            hideRemotePanelImmediately()
            stopDataBroadcast()
            if pipController?.isPictureInPictureActive == true {
                // 小窓再生の最中は、再生とコメントの接続は止めずに
                // 画面を保持する (録画と同じ扱い)。小窓が戻す操作
                // なしに終わったら、その時点で片付ける。
                leftScreenDuringPiP = true
                Self.retainedForPiP = self
            } else {
                stopPlayback()
                commentSession?.stop()
                commentSession = nil
                commentOverlay.stop()
            }
        }
    }

    // 全画面の間だけ横向きに寄せる (別の画面へ移らないため、この
    // 画面で宣言する。従来の画面と同じ)。
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        isFullscreen ? .landscape : super.supportedInterfaceOrientations
    }

    // 全画面の間は、操作まわりが消えているときだけステータスバーも
    // 隠す (従来の画面と同じ扱い)。
    override var prefersStatusBarHidden: Bool {
        isFullscreen ? !controlsVisible : super.prefersStatusBarHidden
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 映像の高さ: 幅なりの 16:9 が下の領域の最低限 (タブ 50pt +
        // パネル 120pt) を残して収まるならそのまま、収まらない
        // (主に横向き) なら収まる高さまで縮める (従来の画面と同じ
        // 決め方)。全画面の間は、映像の領域自体が画面いっぱいに
        // なっているため触らない。
        // 全画面のスワイプで高さを指に付いて動かしている間も触らない。
        if !isFullscreen, !fullscreenSwipeDriving, let heightConstraint = videoHeightConstraint {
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
        // 画面の大きさが変わったら (回転)、リモコンのパネルの
        // ドラッグのずらしは既定へ戻す (従来の画面と同じ)。
        if view.bounds.size != remotePanelLayoutSize {
            remotePanelLayoutSize = view.bounds.size
            if remotePanelDragOffset != .zero {
                resetRemotePanelDragOffset()
            }
        }
        // 設定パネルの置き方 (下寄せかどうか) も、画面の形に合わせて
        // 決め直す。開いている間だけが対象 (閉じている間は、次に
        // 開くときに決め直される。従来の画面と同じ)。
        if !isFullscreen, settingsPanelOpen,
           settingsPanelUsesBottomPlacement != settingsPanelBottomApplied {
            applySettingsPanelPlacement()
        }
        // クロップの変形は枠の大きさで決まるため、配置のたびに
        // 掛け直す (回転や全画面の切り替えで大きさが変わるため。
        // 従来の画面と同じ)。
        applyCropTransform()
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
        // フォアグラウンドへ戻ったときも、消去タイマーを仕掛け直す
        // (ロック画面やコントロールセンターで操作して戻った場合は、
        // 画面の出入りの合図が来ないため。従来の画面と同じ)。
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.scheduleHideControls()
            // 小窓再生の最中に戻ってきたら、映像を画面の中へ戻す。
            self.restorePiPToInlineIfNeeded()
        }
        startPlayback()
    }

    private func buildLayout() {
        // MARK: 映像まわり
        videoArea.backgroundColor = .black
        videoArea.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoArea)
        let heightConstraint = videoArea.heightAnchor.constraint(equalToConstant: 200)
        videoHeightConstraint = heightConstraint
        let topConstraint = videoArea.topAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.topAnchor)
        videoAreaTopConstraint = topConstraint
        // 全画面のときの置き場所 (画面いっぱい)。通常は止めておく。
        videoAreaFullscreenConstraints = [
            videoArea.topAnchor.constraint(equalTo: view.topAnchor),
            videoArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]
        NSLayoutConstraint.activate([
            topConstraint,
            videoArea.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            heightConstraint,
        ])

        // 映像の土台は映像の枠の中へ収める。標準の再生画面
        // (AVPlayerViewController) は使わず、映像の層 (AVPlayerLayer)
        // だけを置く (操作まわりを自前で重ねるため。PiP はこの層から
        // 起こす。録画の AVPlayer 経路と同じ作り)。
        videoContentView.backgroundColor = .black
        videoContentView.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(videoContentView)
        NSLayoutConstraint.activate([
            videoContentView.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            videoContentView.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
            videoContentView.topAnchor.constraint(equalTo: videoArea.topAnchor),
            videoContentView.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
        ])
        // 映像をタップしたら操作まわりを出し入れする (従来の画面と同じ作り)。
        let videoTap = UITapGestureRecognizer(target: self, action: #selector(toggleControls))
        videoContentView.addGestureRecognizer(videoTap)
        // 全画面のスワイプ (上へ引くと全画面、全画面で下へ引くと戻る)。
        fullscreenSwipePan.addTarget(self, action: #selector(handleFullscreenSwipe(_:)))
        fullscreenSwipePan.delegate = self
        fullscreenSwipePan.maximumNumberOfTouches = 1
        videoContentView.addGestureRecognizer(fullscreenSwipePan)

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

        // MARK: 操作まわり (自前。従来の生放送画面と同じ並び・置き場所)
        // 映像の上端・下端の影。操作は受けない (GradientView の
        // 既定で無効)。
        topGradientView.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(topGradientView)
        bottomGradientView.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(bottomGradientView)
        NSLayoutConstraint.activate([
            topGradientView.topAnchor.constraint(equalTo: videoArea.topAnchor),
            topGradientView.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            topGradientView.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
            topGradientView.heightAnchor.constraint(equalToConstant: 64),
            bottomGradientView.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            bottomGradientView.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            bottomGradientView.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
            bottomGradientView.heightAnchor.constraint(equalToConstant: 96),
        ])

        // 中央の再生/一時停止 (絵は 36、当たり判定は 64x64)。
        playPauseButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_play", pointSize: 36,
                                        fallbackSystemName: "play.fill"),
            for: .normal)
        playPauseButton.tintColor = .white
        playPauseButton.accessibilityLabel = "再生/一時停止"
        playPauseButton.addTarget(self, action: #selector(togglePlayPause), for: .touchUpInside)
        playPauseButton.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(playPauseButton)

        // 下辺の操作の帯 (高さ 56)。左に放送中の番組の時刻、右に
        // ボタンの並び (従来の生放送画面の並びに、録画と同じ小窓再生
        // ボタンを足したもの)。
        liveTimeLabel.text = channel.program_present.map { bandTimeText($0) } ?? ""
        liveTimeLabel.textColor = AppPalette.text
        liveTimeLabel.font = .scaledSystemFont(ofSize: 13, weight: .medium)
        // 時刻は常に全文を出す。狭い画面ではボタンの幅の方が譲る
        // (録画の操作帯と同じ決まり)。ボタンが 8 つあるこの画面では、
        // 幅 375pt でも時刻が省略されず、ボタンは 32pt 前後まで
        // 縮むことで収まる (報告書の計算を参照)。
        liveTimeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        restartButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_player_restart", pointSize: 24,
                                        fallbackSystemName: "arrow.clockwise"),
            for: .normal)
        restartButton.tintColor = .white
        restartButton.accessibilityLabel = "プレイヤーを再起動"
        restartButton.addTarget(self, action: #selector(restartStream), for: .touchUpInside)
        // ライブ同期ボタン。再起動の隣に置く (役割は、先端へ飛ぶこと)。
        liveSyncButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_player_live_sync", pointSize: 24,
                                        fallbackSystemName: "forward.end.fill"),
            for: .normal)
        liveSyncButton.tintColor = .white
        liveSyncButton.accessibilityLabel = "ライブ同期"
        liveSyncButton.addTarget(self, action: #selector(syncToLiveEdge), for: .touchUpInside)
        // 撮影ボタン (カメラ)。従来の生放送画面と同じ絵・文言。
        // 撮影の結果・失敗は、映像の上の知らせで伝える。
        captureButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_camera", pointSize: 24,
                                        fallbackSystemName: "camera"),
            for: .normal)
        captureButton.tintColor = .white
        captureButton.accessibilityLabel = "キャプチャ"
        captureButton.addTarget(self, action: #selector(captureVideo), for: .touchUpInside)
        captureController.onStateChanged = { [weak self] in self?.updateCaptureButton() }
        captureController.onError = { [weak self] message in self?.showCaptureNotice(message) }
        captureController.onResult = { [weak self] message in self?.showCaptureNotice(message) }
        updateCaptureButton()
        captionButton.addTarget(self, action: #selector(toggleCaptions), for: .touchUpInside)
        updateCaptionButton()
        commentButton.addTarget(self, action: #selector(toggleComments), for: .touchUpInside)
        updateCommentButton()
        settingsButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_setting", pointSize: 24,
                                        fallbackSystemName: "gearshape.fill"),
            for: .normal)
        settingsButton.tintColor = .white
        settingsButton.accessibilityLabel = "再生中の設定"
        settingsButton.addTarget(self, action: #selector(toggleSettingsPanel), for: .touchUpInside)
        fullscreenButton.addTarget(self, action: #selector(toggleFullscreen), for: .touchUpInside)
        updateFullscreenButton()
        for button in [restartButton, liveSyncButton, captureButton, captionButton,
                       commentButton, settingsButton, fullscreenButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            // 幅は通常 44。時刻表示と場所を取り合うときは、時刻を
            // 潰さず幅だけが譲る (下限 30 は残す)。高さは 44 のまま。
            let width = button.widthAnchor.constraint(equalToConstant: 44)
            width.priority = .defaultHigh
            NSLayoutConstraint.activate([
                width,
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: 30),
                button.heightAnchor.constraint(equalToConstant: 44),
            ])
        }
        let controlsRow = UIStackView(arrangedSubviews: [
            liveTimeLabel, UIView(), restartButton, liveSyncButton, captureButton,
            captionButton, commentButton, settingsButton, fullscreenButton,
        ])
        controlsRow.axis = .horizontal
        // 間隔は置かない (従来版・録画の操作帯と同じく、ボタンの箱
        // 自身が絵との間を決める)。以前の 6pt × 8 か所は、時刻の
        // 省略の一因だった。
        controlsRow.spacing = 0
        controlsRow.alignment = .center
        controlsRow.translatesAutoresizingMaskIntoConstraints = false
        controlsContainer.translatesAutoresizingMaskIntoConstraints = false
        controlsContainer.addSubview(controlsRow)
        videoArea.addSubview(controlsContainer)
        NSLayoutConstraint.activate([
            controlsContainer.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            controlsContainer.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
            controlsContainer.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            controlsContainer.heightAnchor.constraint(equalToConstant: 56),
            controlsRow.leadingAnchor.constraint(equalTo: controlsContainer.leadingAnchor, constant: 16),
            controlsRow.trailingAnchor.constraint(equalTo: controlsContainer.trailingAnchor, constant: -16),
            controlsRow.centerYAnchor.constraint(equalTo: controlsContainer.centerYAnchor),
            playPauseButton.centerXAnchor.constraint(equalTo: videoArea.centerXAnchor),
            playPauseButton.centerYAnchor.constraint(equalTo: videoArea.centerYAnchor),
            playPauseButton.widthAnchor.constraint(equalToConstant: 64),
            playPauseButton.heightAnchor.constraint(equalToConstant: 64),
        ])

        // 撮影の知らせの置き場所 (映像の上端寄り、操作の邪魔を
        // しない。従来の生放送画面と同じ)。
        captureNoticeView.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        captureNoticeView.layer.cornerRadius = 8
        captureNoticeView.alpha = 0
        captureNoticeView.isUserInteractionEnabled = false
        captureNoticeView.translatesAutoresizingMaskIntoConstraints = false
        captureNoticeLabel.textColor = .white
        captureNoticeLabel.font = .scaledSystemFont(ofSize: 13, weight: .medium)
        captureNoticeLabel.numberOfLines = 0
        captureNoticeLabel.translatesAutoresizingMaskIntoConstraints = false
        captureNoticeView.addSubview(captureNoticeLabel)
        videoArea.addSubview(captureNoticeView)
        NSLayoutConstraint.activate([
            captureNoticeView.topAnchor.constraint(equalTo: videoArea.topAnchor, constant: 12),
            captureNoticeView.centerXAnchor.constraint(equalTo: videoArea.centerXAnchor),
            captureNoticeView.leadingAnchor.constraint(
                greaterThanOrEqualTo: videoArea.leadingAnchor, constant: 16),
            captureNoticeView.trailingAnchor.constraint(
                lessThanOrEqualTo: videoArea.trailingAnchor, constant: -16),
            captureNoticeLabel.topAnchor.constraint(equalTo: captureNoticeView.topAnchor, constant: 8),
            captureNoticeLabel.bottomAnchor.constraint(equalTo: captureNoticeView.bottomAnchor, constant: -8),
            captureNoticeLabel.leadingAnchor.constraint(equalTo: captureNoticeView.leadingAnchor, constant: 12),
            captureNoticeLabel.trailingAnchor.constraint(equalTo: captureNoticeView.trailingAnchor, constant: -12),
        ])

        // 全画面の上部帯 (左に終了ボタン、横にチャンネル名)。
        // 全画面の間だけ出す。
        let fsExitButton = RippleButton()
        fsExitButton.setImage(
            UIImage(systemName: "chevron.down",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)),
            for: .normal)
        fsExitButton.tintColor = .white
        fsExitButton.accessibilityLabel = "全画面を終了する"
        fsExitButton.addTarget(self, action: #selector(toggleFullscreen), for: .touchUpInside)
        fsExitButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            fsExitButton.widthAnchor.constraint(equalToConstant: 44),
            fsExitButton.heightAnchor.constraint(equalToConstant: 44),
        ])
        fsNameLabel.text = channel.name
        fsNameLabel.textColor = AppPalette.text
        fsNameLabel.font = .scaledSystemFont(ofSize: 15, weight: .semibold)
        fsNameLabel.lineBreakMode = .byTruncatingTail
        fsTopBar.axis = .horizontal
        fsTopBar.spacing = 12
        fsTopBar.alignment = .center
        fsTopBar.addArrangedSubview(fsExitButton)
        fsTopBar.addArrangedSubview(fsNameLabel)
        fsTopBar.translatesAutoresizingMaskIntoConstraints = false
        fsTopBar.isHidden = true
        videoArea.addSubview(fsTopBar)
        NSLayoutConstraint.activate([
            fsTopBar.topAnchor.constraint(equalTo: videoArea.safeAreaLayoutGuide.topAnchor, constant: 8),
            fsTopBar.leadingAnchor.constraint(equalTo: videoArea.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            fsTopBar.trailingAnchor.constraint(equalTo: videoArea.safeAreaLayoutGuide.trailingAnchor, constant: -12),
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
        // 上端は通常は映像の下端に付ける。横向きで設定パネルを映像の
        // 下へ固定する間だけ、パネルの下端へ付け替える。
        let scrollTop = scrollView.topAnchor.constraint(equalTo: videoArea.bottomAnchor)
        scrollTopToVideoConstraint = scrollTop
        NSLayoutConstraint.activate([
            scrollTop,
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

        // 局の並び: ロゴ 44x36 (角丸 4pt) + 「Ch: 番号 局名」14pt
        // と NEXT の行の縦並び (チャンネル名と NEXT を1つの塊に
        // まとめる。次の番組が無いときは NEXT の行ごと出ない)。
        logoImageView.backgroundColor = AppPalette.placeholder
        logoImageView.contentMode = .scaleAspectFill
        logoImageView.clipsToBounds = true
        logoImageView.layer.cornerRadius = 4
        channelNumberLabel.text = channel.channel_number.map { "Ch: \($0) \(channel.name)" } ?? channel.name
        channelNumberLabel.textColor = AppPalette.text
        channelNumberLabel.font = .scaledSystemFont(ofSize: 14)
        channelNumberLabel.numberOfLines = 1
        channelNumberLabel.lineBreakMode = .byTruncatingTail
        // NEXT の行の文字は、局の行にそろえた大きさにする
        // (共通部品の既定はタイルの 12.5pt)。
        nextProgramRow.nameFont = .scaledSystemFont(ofSize: 13.5)
        nextProgramRow.prefixFont = .scaledSystemFont(ofSize: 13.5, weight: .bold)
        nextProgramRow.setTitle(channel.program_following?.title)
        let channelTexts = UIStackView(arrangedSubviews: [channelNumberLabel, nextProgramRow])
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

        // 説明は情報欄には出さず、番組名のタップで開く (録画側と
        // 同じ出し方)。説明が無い番組ではタップも付けない
        // (開く中身が無いため)。
        if let description = channel.program_present?.description, !description.isEmpty {
            infoTitleLabel.isUserInteractionEnabled = true
            infoTitleLabel.addGestureRecognizer(
                UITapGestureRecognizer(target: self, action: #selector(openDescriptionPanel)))
            infoTitleLabel.isAccessibilityElement = true
            infoTitleLabel.accessibilityTraits = .button
            infoTitleLabel.accessibilityLabel = channel.program_present?.title
            infoTitleLabel.accessibilityHint = "説明を開きます"
        }

        // 勢い・視聴数: 12.5pt。
        var statusParts: [String] = []
        statusParts.append("勢い: \(channel.jikkyo_force.map(String.init) ?? "--") コメ/分")
        statusParts.append("視聴数: \(channel.viewer_count.map(String.init) ?? "--")")
        statusLabel.text = statusParts.joined(separator: "　")
        statusLabel.textColor = AppPalette.metaText
        statusLabel.font = .scaledSystemFont(ofSize: 12.5)
        statusLabel.numberOfLines = 0

        let infoStack = UIStackView(arrangedSubviews: [
            messageLabel, infoTitleLabel, broadcasterRow, statusLabel,
        ])
        infoStack.axis = .vertical
        infoStack.spacing = 12
        infoStack.isLayoutMarginsRelativeArrangement = true
        infoStack.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        // 並びは録画側と同じ考え方 (題名 → 局の並び (NEXT はその
        // 塊の中) → 勢い・視聴数 → カード)。情報欄に操作ボタンの
        // 行は置かない (画質などは設定パネルの中だけ、という
        // 既存の決まりのまま)。
        infoStack.setCustomSpacing(10, after: infoTitleLabel)
        infoStack.setCustomSpacing(12, after: broadcasterRow)
        infoStack.setCustomSpacing(16, after: statusLabel)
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
        // 番組情報 (土台) の末尾に、パネルの入り口のカードを置く。
        buildPanelCarousel()
        infoStack.addArrangedSubview(panelCarousel)

        // MARK: データ放送の入り口 (リモコンの浮きボタンとパネル)
        // 浮きボタンは情報欄の右下に浮かせる (従来の画面と同じ:
        // 48x48 の円、地は panel、余白 16、置き場所は安全領域の
        // 下端から 66 上)。押すとリモコンのパネルが出る。データ放送の
        // 開始はパネルの「データ」ボタンから行う (テレビで dボタンを
        // 押して開くのと同じ入り口)。パネル本体は buildRemotePanel()
        // で作る。設定でデータ放送機能がオフのときは、入り口自体を
        // 出さない。
        remoteFloatingButton.setImage(
            UIImage(systemName: "appletvremote.gen4.fill",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 25))
                ?? UIImage(systemName: "tv", withConfiguration: UIImage.SymbolConfiguration(pointSize: 25)),
            for: .normal
        )
        remoteFloatingButton.tintColor = AppPalette.text
        remoteFloatingButton.backgroundColor = AppPalette.panel
        remoteFloatingButton.layer.cornerRadius = 24
        remoteFloatingButton.layer.shadowColor = UIColor.black.cgColor
        remoteFloatingButton.layer.shadowOpacity = 0.3
        remoteFloatingButton.layer.shadowRadius = 6
        remoteFloatingButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        remoteFloatingButton.accessibilityLabel = "リモコン"
        remoteFloatingButton.addTarget(self, action: #selector(showRemotePanel), for: .touchUpInside)
        remoteFloatingButton.translatesAutoresizingMaskIntoConstraints = false
        remoteFloatingButton.isHidden = !SettingsStore.shared.dataBroadcastingEnabled
        view.addSubview(remoteFloatingButton)
        NSLayoutConstraint.activate([
            remoteFloatingButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            remoteFloatingButton.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -66),
            remoteFloatingButton.widthAnchor.constraint(equalToConstant: 48),
            remoteFloatingButton.heightAnchor.constraint(equalToConstant: 48),
        ])

        // リモコンのパネルと幕は、開いたときに一番上へ来るよう最後に足す。
        buildRemotePanel()

        // MARK: 再生中の設定パネル (置き場所の決まり一式)
        // 下寄せのときに後ろへ敷く暗い覆い (押すと閉じる)。
        settingsCoverView.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        settingsCoverView.isHidden = true
        settingsCoverView.translatesAutoresizingMaskIntoConstraints = false
        settingsCoverView.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(settingsCoverTapped)))
        view.addSubview(settingsCoverView)
        NSLayoutConstraint.activate([
            settingsCoverView.topAnchor.constraint(equalTo: view.topAnchor),
            settingsCoverView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            settingsCoverView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            settingsCoverView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        settingsPanel.translatesAutoresizingMaskIntoConstraints = false
        settingsPanel.isHidden = true
        settingsPanel.clipsToBounds = true
        settingsPanel.onClose = { [weak self] in self?.closeSettingsPanel() }
        // 選択肢の一覧へ進む・戻ると中身の高さが変わるため、
        // 開いている間は置き場所の高さを追随させる。
        settingsPanel.onContentHeightChanged = { [weak self] in
            guard let self, self.settingsPanelOpen else { return }
            UIView.animate(withDuration: 0.25) {
                self.applySettingsPanelPlacement()
                self.view.layoutIfNeeded()
            }
        }
        view.addSubview(settingsPanel)
        // 横向きの固定: 映像の下へ付け、番組情報の上端はパネルの下端へ。
        let dockedHeight = settingsPanel.heightAnchor.constraint(equalToConstant: 0)
        settingsPanelDockedHeightConstraint = dockedHeight
        settingsPanelDockedConstraints = [
            settingsPanel.topAnchor.constraint(equalTo: videoArea.bottomAnchor),
            settingsPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            settingsPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dockedHeight,
        ]
        scrollTopToPanelConstraint = scrollView.topAnchor.constraint(
            equalTo: settingsPanel.bottomAnchor)
        // 縦向きの下寄せ: 画面の下に寄せて重ねる (高さは中身に合わせる)。
        let bottomHeight = settingsPanel.heightAnchor.constraint(equalToConstant: 0)
        settingsPanelBottomHeightConstraint = bottomHeight
        settingsPanelBottomConstraints = [
            settingsPanel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            settingsPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            settingsPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomHeight,
        ]
        // 全画面: 中央のカード (幅は置き直しのときに画面から決める)。
        let overlayHeight = settingsPanel.heightAnchor.constraint(equalToConstant: 0)
        settingsPanelOverlayHeightConstraint = overlayHeight
        let overlayWidth = settingsPanel.widthAnchor.constraint(equalToConstant: 320)
        settingsPanelOverlayWidthConstraint = overlayWidth
        settingsPanelOverlayConstraints = [
            overlayWidth,
            settingsPanel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            settingsPanel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            settingsPanel.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            settingsPanel.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            overlayHeight,
        ]

        // L字画面のクロップの調整パネル。設定パネルと全く同じ枠に
        // 重ねて出す (枠の決まりは設定パネル側が持つ。従来の画面と
        // 同じ作り)。
        cropPanel.translatesAutoresizingMaskIntoConstraints = false
        cropPanel.isHidden = true
        cropPanel.clipsToBounds = true
        cropPanel.onBack = { [weak self] in self?.closeCropPanel() }
        cropPanel.onValuesChanged = { [weak self] values in
            guard let self else { return }
            SettingsStore.shared.lshapedScreenCrop = values
            self.applyCropTransform()
        }
        view.addSubview(cropPanel)
        NSLayoutConstraint.activate([
            cropPanel.topAnchor.constraint(equalTo: settingsPanel.topAnchor),
            cropPanel.bottomAnchor.constraint(equalTo: settingsPanel.bottomAnchor),
            cropPanel.leadingAnchor.constraint(equalTo: settingsPanel.leadingAnchor),
            cropPanel.trailingAnchor.constraint(equalTo: settingsPanel.trailingAnchor),
        ])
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
    /// 操作の帯の左に出す、放送中の番組の時刻。帯はボタンの並びで
    /// 幅が限られるため、日付を落として時刻だけの短い形にする
    /// (日付は情報エリアの局の行に出ている)。開始と終了の時刻は
    /// 落とさない。幅が足りないときは時刻ではなくボタンの幅が
    /// 譲る (操作帯の組み立て側の決まり)。
    private func bandTimeText(_ program: LiveProgram) -> String {
        guard let start = program.startDate, let end = program.endDate else {
            return program.timeRangeText
        }
        return "\(TimeFormat.hourMinute(start)) ～ \(TimeFormat.hourMinute(end))"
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

    /// パネルの入り口のカードを組み立てる。押すと、いま出ている
    /// カードのパネルを開く (カードを選ぶのと同じ入口)。
    private func buildPanelCarousel() {
        panelCarousel.onSelect = { [weak self] key in
            guard let self, let tab = PanelTab(rawValue: key) else { return }
            self.applyPanelTab(tab)
        }
        refreshPanelCarousel()
    }

    /// カードの中身を組み直す。並びはパネルを開いた後の横スワイプ
    /// 切替と同じ (swipePanelOrder)。中身は定型の一文だけ (新しい
    /// 取得はしない)。出すパネルが無ければカードごと隠す。
    private func refreshPanelCarousel() {
        let items: [PanelCardCarouselView.Item] = swipePanelOrder().map { tab in
            switch tab {
            case .channel:
                return PanelCardCarouselView.Item(
                    key: tab.rawValue, title: "チャンネル",
                    accessory: nil, preview: "局の一覧から切り替え")
            case .comment:
                return PanelCardCarouselView.Item(
                    key: tab.rawValue, title: "コメント",
                    accessory: nil, preview: "実況コメントの表示と投稿")
            case .twitter:
                return PanelCardCarouselView.Item(
                    key: tab.rawValue, title: "Twitter",
                    accessory: nil, preview: "投稿とタイムライン")
            case .program:
                return PanelCardCarouselView.Item(
                    key: tab.rawValue, title: "", accessory: nil, preview: nil)
            }
        }
        panelCarousel.setItems(items)
        panelCarousel.isHidden = items.isEmpty
    }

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
        refreshPanelCarousel()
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
        updateRemoteButtonVisibility()
        if tab == .twitter {
            twitterPanel.setActive(true)
        }
        if tab == .comment {
            // 配置が確定してから、コメント一覧を末尾へ寄せる。
            view.layoutIfNeeded()
            scrollCommentListToBottom(animated: false)
        }
    }

    /// 説明のパネルを開く。番組名と説明の全文を、映像の下の
    /// 領域を切り替えて出す (録画側と同じ出し方)。横スワイプの
    /// 行き来の対象ではない (並びを空にする)。
    @objc private func openDescriptionPanel() {
        guard !isFullscreen, presentedViewController == nil else { return }
        guard openPanel == nil, !descriptionPanelOpen else { return }
        guard let description = channel.program_present?.description,
              !description.isEmpty else { return }
        descriptionPanelOpen = true
        panelContainer.onClose = { [weak self] in self?.closePanelIfNeeded() }
        panelContainer.setPanelNavigation(titles: [], currentIndex: 0)
        panelContainer.showContent(
            title: "説明", contentView: makeDescriptionPanelContent(description: description))
        panelContainer.isHidden = false
        scrollView.isHidden = true
        // リモコンの浮きボタンは、番組情報とチャンネルのパネルの
        // ときだけ出す決まりのため、説明の間は隠す (閉じれば
        // closePanelIfNeeded が出し直す)。
        remoteFloatingButton.isHidden = true
    }

    /// 説明のパネルの中身 (番組名 → 説明の全文)。録画側の説明と
    /// 同じ組み立て。
    private func makeDescriptionPanelContent(description: String) -> UIView {
        let sheetScrollView = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 16
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 4, left: 20, bottom: 28, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        sheetScrollView.addSubview(stack)
        let titleLabel = UILabel()
        titleLabel.text = channel.program_present?.title
        titleLabel.font = .scaledSystemFont(ofSize: 17, weight: .bold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 0
        stack.addArrangedSubview(titleLabel)
        let bodyLabel = UILabel()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 12 * 0.68
        bodyLabel.attributedText = NSAttributedString(string: description, attributes: [
            .font: UIFont.scaledSystemFont(ofSize: 12),
            .foregroundColor: AppPalette.metaText,
            .paragraphStyle: paragraph,
        ])
        bodyLabel.numberOfLines = 0
        stack.addArrangedSubview(bodyLabel)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: sheetScrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: sheetScrollView.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: sheetScrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: sheetScrollView.contentLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: sheetScrollView.frameLayoutGuide.widthAnchor),
        ])
        return sheetScrollView
    }

    /// 開いているパネルを閉じ、番組情報に戻す。
    private func closePanelIfNeeded() {
        if openPanel == .twitter {
            twitterPanel.setActive(false)
        }
        openPanel = nil
        descriptionPanelOpen = false
        panelContainer.setPanelNavigation(titles: [], currentIndex: 0)
        panelContainer.clearContent()
        panelContainer.isHidden = true
        scrollView.isHidden = false
        updateRemoteButtonVisibility()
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
    /// 受け口があり (入れ物の中で開かれている)、全画面でない
    /// ときだけ (全画面では上部帯の終了ボタンが左上にあるため、
    /// 重ねない)。濃さと受け付けは操作まわりの出し分け
    /// (applyControlsVisibility) に合わせる (従来の画面と同じ)。
    private func refreshMinimizeOverlayButton() {
        minimizeOverlayButton.isHidden = miniPlayerMinimizeRequested == nil
            || miniPlayerIsMiniAppearance || isFullscreen
        let shown = controlsVisible && !miniPlayerIsMiniAppearance
        minimizeOverlayButton.alpha = shown ? 1 : 0
        minimizeOverlayButton.isUserInteractionEnabled = shown
            && miniPlayerMinimizeRequested != nil && !isFullscreen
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
            DispatchQueue.main.async {
                guard let self else { return }
                // 映像の寸法が分かるようになったら、撮影ボタンの
                // 出し分けも追いつかせる。
                self.updateCaptureButton()
                if item.status == .failed {
                    self.fallbackToStandardPlayer()
                }
            }
        }
        let player = AVPlayer(playerItem: item)
        // 届いた分から再生を始める (録画の AVPlayer 再生と同じ)。
        player.automaticallyWaitsToMinimizeStalling = false
        self.player = player
        // 映像の層を土台へ載せ、小窓再生の受け口を用意する
        // (録画の AVPlayer 経路と同じ作り)。
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        // 音声のみの間は、つなぎ直して層を作り直しても映像を
        // 出さない (従来の画面が繋ぎ直しのたびに映像なしで付ける
        // のと同じ扱い)。
        layer.isHidden = audioOnly
        videoContentView.playerLayer = layer
        playerLayer = layer
        setupPictureInPictureIfPossible(layer: layer)
        // 字幕の表示を再生位置に追随させる (録画と同じ 0.5 秒ごと)。
        captionTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            self?.refreshCaptions()
        }
        // 再生・一時停止の変化を、中央のボタンの絵と操作まわりの
        // 自動消し、小さい窓のボタンの絵と実況コメントの時計へ伝える。
        // 溜めている間 (waiting) は、絵だけ追いつかせて出し入れは
        // しない (溜まり直しのたびに操作まわりが出てしまうため)。
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.updatePlayPauseButton()
                switch self.player?.timeControlStatus {
                case .playing:
                    self.scheduleHideControls()
                case .paused:
                    self.hideControlsTimer?.invalidate()
                    self.hideControlsTimer = nil
                    self.setControlsVisible(true)
                default:
                    break
                }
                self.miniPlayerPlayStateDidChange?()
            }
        }
        updatePlayPauseButton()
        updateCaptureButton()
        // 再生を始めるので、音の仕組みを有効化する (有効化は
        // 起動時ではなく、再生を始めるときに行う)。
        PlaybackAudioSession.shared.activate()
        // 止めたままつなぎ直した場合は、始めてすぐ止める
        // (つなぎ直しの側で印を付ける)。
        if pauseAfterStart {
            pauseAfterStart = false
            player.pause()
        } else {
            player.play()
        }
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
        hideControlsTimer?.invalidate()
        hideControlsTimer = nil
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
        // 小窓再生の受け口も外す。最中なら先に終える (映像の層が
        // 無くなるため。録画と同じ扱い)。
        if let pipController {
            if pipController.isPictureInPictureActive {
                pipController.stopPictureInPicture()
            }
            self.pipController = nil
        }
        // 止める自体はその場で行う (音と映像はすぐ止まる)。
        player?.pause()
        videoContentView.playerLayer = nil
        playerLayer = nil
        // 再生部品の最後の手放しは裏へ渡す (録画再生と同じ考え方。
        // 解放がメイン側で同期して走ると、画面の反応を止める
        // ことがあるため)。
        if let player {
            DispatchQueue.global(qos: .userInitiated).async {
                _ = player
            }
        }
        player = nil
        updateCaptureButton()
        // 再生が終わるので、音の仕組みを無効化する (他のアプリへ
        // 再開してよいことを知らせる形)。
        PlaybackAudioSession.shared.deactivate()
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
    /// 設定の字幕表示に従う)。音声のみの間は映像が出ていない
    /// ので、字幕も出さない (従来の画面・録画と同じ)。
    private func applyCaptionDisplayState() {
        captionOverlayView.isHidden = !SettingsStore.shared.showCaptions || audioOnly
        if !captionOverlayView.isHidden {
            refreshCaptions()
        }
    }

    /// 流れるコメントの出し分け。音声のみの間は映像が出ていない
    /// ので、コメントも流さない (従来の画面・録画と同じ)。
    private func applyCommentDisplayState() {
        commentOverlay.setDisplayEnabled(SettingsStore.shared.showComments && !audioOnly)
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

    // MARK: - 操作まわりの出し入れ

    @objc private func toggleControls() {
        setControlsVisible(!controlsVisible)
        if controlsVisible {
            scheduleHideControls()
        }
    }

    private func setControlsVisible(_ visible: Bool) {
        // 状態が変わるときだけ動かす (従来の画面と同じ)。
        guard visible != controlsVisible else { return }
        controlsVisible = visible
        applyControlsVisibility()
        if isFullscreen {
            setNeedsStatusBarAppearanceUpdate()
        }
        if !visible {
            hideControlsTimer?.invalidate()
            hideControlsTimer = nil
        }
    }

    /// 操作の重ね物へ、いまの出し分けを反映する。小さい窓の間は、
    /// 操作まわりの状態が「出す」でも重ね物は一切出さない
    /// (小さい窓の操作は入れ物側の専用ボタンだけにする。従来の
    /// 画面と同じ扱い)。
    private func applyControlsVisibility() {
        let visible = controlsVisible && !miniPlayerIsMiniAppearance
        UIView.animate(withDuration: 0.25) {
            self.topGradientView.alpha = visible ? 1 : 0
            self.bottomGradientView.alpha = visible ? 1 : 0
            self.controlsContainer.alpha = visible ? 1 : 0
            self.playPauseButton.alpha = visible ? 1 : 0
            // 全画面の上部帯も、操作まわりと一緒に透明度で出し入れ
            // する (全画面でないときは隠したままなので、透明度は
            // 効かない)。
            self.fsTopBar.alpha = visible ? 1 : 0
            // 映像の左上の「⌄」と右上の時計も、操作まわりと一緒に
            // 透明度で出し入れする (「⌄」を隠すかどうか自体は
            // refreshMinimizeOverlayButton が決める)。
            self.minimizeOverlayButton.alpha = visible ? 1 : 0
            self.clockLabel.alpha = visible ? 1 : 0
            // 全画面の間は、リモコンの浮きボタンも操作類と一緒に
            // 出し入れする (通常画面では常に出したまま)。
            if self.isFullscreen {
                self.remoteFloatingButton.alpha = visible ? 1 : 0
            }
        }
        controlsContainer.isUserInteractionEnabled = visible
        playPauseButton.isUserInteractionEnabled = visible
        fsTopBar.isUserInteractionEnabled = visible
        minimizeOverlayButton.isUserInteractionEnabled = visible
            && miniPlayerMinimizeRequested != nil && !isFullscreen
        if isFullscreen {
            remoteFloatingButton.isUserInteractionEnabled = visible
        }
    }

    /// 再生中だけ、しばらく触らなければ操作まわりを消すタイマーを
    /// 仕掛け直す (従来の画面と同じ 3.5 秒)。設定パネルを開いている
    /// 間は消さない。
    private func scheduleHideControls() {
        hideControlsTimer?.invalidate()
        hideControlsTimer = nil
        guard player?.timeControlStatus == .playing, !settingsPanelOpen else { return }
        hideControlsTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            self?.setControlsVisible(false)
        }
    }

    // MARK: - 操作まわりのボタン

    /// 中央のボタンの絵を、再生中かどうかに合わせる。
    private func updatePlayPauseButton() {
        let playing = player?.timeControlStatus == .playing
        playPauseButton.setImage(
            UIImage.bundledTemplateIcon(
                named: playing ? "ic_dplayer_pause" : "ic_dplayer_play", pointSize: 36,
                fallbackSystemName: playing ? "pause.fill" : "play.fill"),
            for: .normal)
    }

    @objc private func togglePlayPause() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            player.play()
        }
        // 絵と自動消しは、状態の変化の知らせ (timeControlStatus) 側で
        // 追いつかせる。押した直後の手応えとして、操作まわりは
        // 出したままにする。
        setControlsVisible(true)
        miniPlayerPlayStateDidChange?()
    }

    /// プレイヤーの再起動 (従来の画面と同じボタン)。流れを
    /// つなぎ直す。止めていた場合は、つなぎ直した後も止めたままに
    /// する。
    @objc private func restartStream() {
        pauseAfterStart = player?.timeControlStatus != .playing
        stopPlayback()
        startPlayback()
        setControlsVisible(true)
        scheduleHideControls()
    }

    /// ライブ同期 (Web 版の「ライブストリームを同期する」)。
    /// 再生位置を、シーク可能な範囲の末尾 (= 放送の先端) へ移動し、
    /// 先端で再生している状態にする。流れるコメントの遅れの見積もりも、
    /// 移動後の位置の時刻が取れれば合わせ直す (取れなければ今の
    /// 見積もりのまま)。
    @objc private func syncToLiveEdge() {
        guard let player, let item = player.currentItem else { return }
        if let range = item.seekableTimeRanges.last?.timeRangeValue {
            let edge = CMTimeAdd(range.start, range.duration)
            player.seek(
                to: edge, toleranceBefore: .zero, toleranceAfter: .positiveInfinity
            ) { [weak self] _ in
                if let date = self?.player?.currentItem?.currentDate() {
                    let delay = Date().timeIntervalSince(date)
                    self?.liveCommentDelaySeconds = min(max(delay, 0), 60)
                }
            }
        }
        player.play()
        updatePlayPauseButton()
        setControlsVisible(true)
        scheduleHideControls()
    }

    /// 字幕の切り替え (録画・従来の画面と同じ)。
    @objc private func toggleCaptions() {
        SettingsStore.shared.showCaptions.toggle()
        updateCaptionButton()
        applyCaptionDisplayState()
        scheduleHideControls()
    }

    /// 字幕切り替えボタンの見た目を、現在の設定に合わせる。
    /// 絵は1種類で、明るさで出し分ける (録画と同じ)。
    private func updateCaptionButton() {
        let on = SettingsStore.shared.showCaptions
        captionButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_subtitle", pointSize: 24,
                                        fallbackSystemName: on ? "captions.bubble.fill" : "captions.bubble"),
            for: .normal)
        captionButton.tintColor = .white
        captionButton.alpha = on ? 1 : 0.4
        captionButton.accessibilityLabel = on ? "字幕表示オン" : "字幕表示オフ"
    }

    /// コメント表示の切り替え (従来の画面と同じ)。
    @objc private func toggleComments() {
        SettingsStore.shared.showComments.toggle()
        updateCommentButton()
        applyCommentDisplayState()
        scheduleHideControls()
    }

    /// コメント切り替えボタンの見た目を、現在の設定に合わせる。
    private func updateCommentButton() {
        let on = SettingsStore.shared.showComments
        commentButton.setImage(
            UIImage.bundledTemplateIcon(
                named: on ? "ic_dplayer_comment" : "ic_dplayer_comment_off", pointSize: 24,
                fallbackSystemName: on ? "text.bubble.fill" : "text.bubble"),
            for: .normal)
        commentButton.tintColor = .white
        commentButton.alpha = on ? 1 : 0.4
        commentButton.accessibilityLabel = on ? "コメント表示オン" : "コメント表示オフ"
    }

    /// 小窓再生の最中にアプリへ戻ってきて、この画面が見えている
    /// ときは、小窓を終えて映像を画面の中へ戻す (録画再生と同じ
    /// 出入りの形。小窓再生はボタンではなく出入りが自動)。
    /// 別の画面が出ているときや、画面を離れたまま小窓再生が
    /// 続いているときは、小窓のままにする。
    private func restorePiPToInlineIfNeeded() {
        guard view.window != nil,
              navigationController?.topViewController === self
                || miniPlayerIsMiniAppearance,
              let pipController, pipController.isPictureInPictureActive else { return }
        // 戻す操作の受け口は呼ばれない終わり方だが、再生は
        // そのまま画面の中で続く (止まることはない)。
        pipController.stopPictureInPicture()
    }

    /// 小窓再生の受け口を用意する。映像の層ができたときに呼ぶ。
    /// 対応していない端末では用意しない。
    /// アプリを閉じたときに自動で小窓になる動きは、今まで
    /// (AVPlayerViewController のとき) と同じになるよう、
    /// 自動開始を有効にしておく。ただし音声のみの間は、映像の
    /// 無い小窓が出てしまわないよう自動開始を止める (切り替えの
    /// たびに toggleAudioOnly でも合わせ直す)。
    private func setupPictureInPictureIfPossible(layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = !audioOnly
        pipController = controller
    }

    // MARK: - 全画面

    /// 全画面ボタンの見た目を、全画面かどうかで切り替える
    /// (従来の画面と同じ絵・文言)。
    private func updateFullscreenButton() {
        fullscreenButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_full", pointSize: 24,
                                        fallbackSystemName: isFullscreen
                                            ? "arrow.down.right.and.arrow.up.left"
                                            : "arrow.up.left.and.arrow.down.right"),
            for: .normal)
        fullscreenButton.tintColor = .white
        fullscreenButton.accessibilityLabel = isFullscreen ? "全画面を終了する" : "全画面にする"
    }

    @objc private func toggleFullscreen() {
        if isFullscreen {
            exitFullscreen()
        } else {
            enterFullscreen()
        }
    }

    /// 全画面のスワイプ。YouTube の実物に合わせ、指に付いて途中
    /// まで動き、境目を越えた時点で切り替わりが決まる形にする。
    /// 境目は2通りあり、引く距離 (48pt) を越えたときと、速い
    /// 弾き (550pt/秒以上で 12pt 以上引いたとき) のどちらでも
    /// 決まる (以前は距離 140pt だけで、実機で「難しすぎる」と
    /// 報告があったため判定を緩めた)。
    /// - 入る側 (通常表示で上へ引く): 映像の高さが指に付いて
    ///   広がる。境目を越えたら、その場で enterFullscreen へ
    ///   切り替える。境目未満で離したら、高さを元の値へ戻す。
    /// - 終える側 (全画面で下へ引く): 映像の領域が指に付いて
    ///   縮む。境目を越えたら、その場で exitFullscreen へ切り
    ///   替える。境目未満で離したら、縮みを元へ戻す。
    /// 状態の切り替えは enterFullscreen / exitFullscreen に
    /// 一本化されているため、ボタンで入ってスワイプで戻る
    /// (その逆も) でずれない。
    @objc private func handleFullscreenSwipe(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        let velocity = gesture.velocity(in: view)
        switch gesture.state {
        case .began:
            fullscreenSwipeCommitted = false
            if !isFullscreen {
                fullscreenSwipeDriving = true
                fullscreenSwipeStartHeight = videoHeightConstraint?.constant
                    ?? view.bounds.width * 9 / 16
            }
        case .changed:
            guard !fullscreenSwipeCommitted else { return }
            if isFullscreen {
                let drag = max(translation.y, 0)
                if fullscreenSwipeShouldCommit(
                    translation: translation, velocity: velocity) {
                    fullscreenSwipeCommitted = true
                    UIView.animate(withDuration: 0.2) {
                        self.videoArea.transform = .identity
                    }
                    exitFullscreen()
                } else {
                    let scale = 1 - 0.5 * min(
                        drag / fullscreenSwipeShrinkDistance, 1)
                    videoArea.transform = CGAffineTransform(
                        scaleX: scale, y: scale)
                }
            } else {
                let extra = max(-translation.y, 0)
                let maxHeight = view.bounds.height
                    - view.safeAreaInsets.top - view.safeAreaInsets.bottom
                videoHeightConstraint?.constant = min(
                    fullscreenSwipeStartHeight + extra, maxHeight)
                if fullscreenSwipeShouldCommit(
                    translation: translation, velocity: velocity) {
                    fullscreenSwipeCommitted = true
                    fullscreenSwipeDriving = false
                    enterFullscreen()
                }
            }
        case .ended, .cancelled:
            guard !fullscreenSwipeCommitted else { return }
            // 離した瞬間の速い弾きでも切り替える (ドラッグの途中で
            // 境目に届かなかった弾きの受け口)。システムに取り消
            // されたとき (.cancelled) は切り替えない。
            if gesture.state == .ended,
               fullscreenSwipeShouldCommit(
                translation: translation, velocity: velocity) {
                fullscreenSwipeCommitted = true
                if isFullscreen {
                    UIView.animate(withDuration: 0.2) {
                        self.videoArea.transform = .identity
                    }
                    exitFullscreen()
                } else {
                    fullscreenSwipeDriving = false
                    enterFullscreen()
                }
                return
            }
            if isFullscreen {
                UIView.animate(withDuration: 0.25) {
                    self.videoArea.transform = .identity
                }
            } else if fullscreenSwipeDriving {
                let startHeight = fullscreenSwipeStartHeight
                UIView.animate(withDuration: 0.25, animations: {
                    self.videoHeightConstraint?.constant = startHeight
                    self.view.layoutIfNeeded()
                }) { _ in
                    self.fullscreenSwipeDriving = false
                }
            }
        default:
            break
        }
    }

    /// 全画面のスワイプで切り替わりが決まったかどうか。引く距離
    /// が境目を越えたときと、その向きへの速い弾き (距離は最小限
    /// 以上、速さは十分、横の成分より縦がはっきり勝つ) の
    /// どちらでも決まる。向きは全画面かどうかで決まる (入る側は
    /// 上、終える側は下)。
    private func fullscreenSwipeShouldCommit(
        translation: CGPoint, velocity: CGPoint
    ) -> Bool {
        let drag = isFullscreen
            ? max(translation.y, 0) : max(-translation.y, 0)
        if drag >= fullscreenSwipeThreshold { return true }
        let directionalVelocity = isFullscreen ? velocity.y : -velocity.y
        return drag >= fullscreenSwipeFlickMinDistance
            && directionalVelocity >= fullscreenSwipeFlickVelocity
            && abs(velocity.y) > abs(velocity.x) * 1.5
    }

    /// 全画面へ移る。別の画面へは移らず、この画面のまま、映像の
    /// 領域を画面いっぱいに広げ、情報欄などを隠し、横向きを
    /// 要求する (従来の画面と同じ)。映像の土台も、字幕・コメント・
    /// データ放送の重ね物も、置き場所を変えないため、受信は
    /// 途切れない。
    private func enterFullscreen() {
        guard !isFullscreen else { return }
        isFullscreen = true
        // 「⌄」は全画面では出さない (上部帯の終了ボタンと重なるため)。
        refreshMinimizeOverlayButton()
        // 開いていたリモコンのパネルは閉じる (置き場所が通常画面の
        // 前提のため。全画面では浮きボタンから出し直せる)。
        hideRemotePanelImmediately()
        resetRemotePanelDragOffset()
        // 開いているパネルは閉じる (全画面では土台だけにする)。
        closePanelIfNeeded()
        scrollView.isHidden = true
        videoAreaTopConstraint?.isActive = false
        videoHeightConstraint?.isActive = false
        NSLayoutConstraint.activate(videoAreaFullscreenConstraints)
        fsTopBar.isHidden = false
        // リモコンの浮きボタンは、全画面では操作まわりと一緒に
        // 出し入れされる (applyControlsVisibility)。
        updateRemoteButtonVisibility()
        // 設定パネルが開いていれば、全画面の置き方 (中央のカード) へ
        // 切り替える。
        applySettingsPanelPlacement()
        updateFullscreenButton()
        setControlsVisible(true)
        scheduleHideControls()
        setNeedsStatusBarAppearanceUpdate()
        // 横向きへの回転を明示的に促す (iOS 16 以降の作法)。
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
        }
        view.setNeedsLayout()
    }

    /// 全画面から通常画面へ戻る。
    private func exitFullscreen() {
        guard isFullscreen else { return }
        isFullscreen = false
        hideRemotePanelImmediately()
        resetRemotePanelDragOffset()
        // 土台の番組情報は常に出す (パネルは全画面へ入るときに
        // 閉じてある)。
        scrollView.isHidden = false
        NSLayoutConstraint.deactivate(videoAreaFullscreenConstraints)
        videoAreaTopConstraint?.isActive = true
        videoHeightConstraint?.isActive = true
        fsTopBar.isHidden = true
        // リモコンの浮きボタンの出し分けと透明度を、通常画面の
        // 扱いへ戻す。
        remoteFloatingButton.alpha = 1
        remoteFloatingButton.isUserInteractionEnabled = true
        updateRemoteButtonVisibility()
        // 設定パネルが開いていれば、通常画面の置き方へ戻す。
        applySettingsPanelPlacement()
        updateFullscreenButton()
        // 「⌄」は通常画面に戻ったら出し直す。
        refreshMinimizeOverlayButton()
        setNeedsStatusBarAppearanceUpdate()
        // 向きを縦へ戻すよう促す。
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        }
        view.setNeedsLayout()
    }

    // MARK: - 再生中の設定パネル

    /// いまの設定パネルが、縦向きの下寄せの置き方になるかどうか
    /// (全画面でなく、画面が縦長なとき。従来の画面と同じ)。
    private var settingsPanelUsesBottomPlacement: Bool {
        !isFullscreen && view.bounds.height >= view.bounds.width
    }

    /// 下寄せの閉じた位置へのずらし (パネルの高さ分だけ下へずらす)。
    private var settingsPanelBottomClosedOffset: CGFloat {
        if settingsPanel.bounds.height > 0 {
            return settingsPanel.bounds.height
        }
        if let constant = settingsPanelBottomHeightConstraint?.constant, constant > 0 {
            return constant
        }
        return view.bounds.height * 0.4
    }

    /// 後ろの暗い覆いが押されたとき (設定を閉じる)。
    @objc private func settingsCoverTapped() {
        closeSettingsPanel()
    }

    /// 設定ボタンの受け口。開いていれば閉じ、閉じていれば開く。
    /// 開いている間も再生は背後で続く (画面遷移はしない)。
    /// クロップの調整パネルが出ている間は、両方まとめて閉じる
    /// (従来の画面と同じ)。
    @objc private func toggleSettingsPanel() {
        if cropPanelOpen {
            closeSettingsPanel()
            return
        }
        if settingsPanelOpen {
            closeSettingsPanel()
            return
        }
        settingsPanelOpen = true
        // 開くときは、グループや選択肢の表示は1段目へ戻してから
        // 組み直す (閉じたときの表示のまま開かないように)。
        settingsPanel.resetNavigation()
        refreshSettingsPanelRows()
        settingsPanel.isHidden = false
        applySettingsPanelPlacement()
        setControlsVisible(true)
        if settingsPanelUsesBottomPlacement {
            // 下寄せは、下からせり上がる形で出し、後ろの暗い覆いは
            // 薄く出しながら重ねる (従来の画面と同じ。クロップの
            // 調整パネルも同じ枠のため一緒に動く)。
            view.layoutIfNeeded()
            let closed = CGAffineTransform(
                translationX: 0, y: settingsPanelBottomClosedOffset)
            settingsPanel.transform = closed
            cropPanel.transform = closed
            settingsCoverView.alpha = 0
            UIView.animate(withDuration: 0.25) {
                self.settingsPanel.transform = .identity
                self.cropPanel.transform = .identity
                self.settingsCoverView.alpha = 1
                self.view.layoutIfNeeded()
            }
        } else {
            UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
        }
    }

    /// 設定パネルを閉じる (パネルの閉じるボタンからも呼ばれる)。
    /// クロップの調整パネルが出ていれば一緒に閉じる。
    private func closeSettingsPanel() {
        guard settingsPanelOpen else { return }
        settingsPanelOpen = false
        cropPanelOpen = false
        if settingsPanelUsesBottomPlacement {
            // 下寄せは下へ滑らせてから隠し、後ろの暗い覆いも一緒に
            // 薄く消す。滑り終わる前に開き直されたときは、隠す
            // 片付けをしない。
            applySettingsPanelPlacement()
            let closed = CGAffineTransform(
                translationX: 0, y: settingsPanelBottomClosedOffset)
            UIView.animate(withDuration: 0.25, animations: {
                self.settingsPanel.transform = closed
                self.cropPanel.transform = closed
                self.settingsCoverView.alpha = 0
            }, completion: { _ in
                guard !self.settingsPanelOpen else { return }
                self.cropPanel.isHidden = true
                self.settingsPanel.isHidden = true
                self.settingsCoverView.isHidden = true
                self.settingsCoverView.alpha = 1
            })
        } else {
            cropPanel.isHidden = true
            settingsPanel.isHidden = true
            applySettingsPanelPlacement()
            UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
        }
        scheduleHideControls()
    }

    /// パネルに出ている中身の高さ (クロップの調整パネルを重ねて
    /// いる間はそちら。従来の画面と同じ)。
    private var panelContentHeight: CGFloat {
        cropPanelOpen ? cropPanel.contentHeight : settingsPanel.contentHeight
    }

    /// L字画面のクロップの調整パネルを開く (設定パネルに重ねる)。
    /// スライダーを動かすと、その場で映像の切り取りが変わる
    /// (パネル側の onValuesChanged から applyCropTransform が走る)。
    private func openCropPanel() {
        cropPanel.setValues(SettingsStore.shared.lshapedScreenCrop)
        cropPanelOpen = true
        cropPanel.isHidden = false
        applySettingsPanelPlacement()
        setControlsVisible(true)
        scheduleHideControls()
        UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
    }

    /// クロップの調整パネルを閉じて、設定パネルに戻る。
    private func closeCropPanel() {
        guard cropPanelOpen else { return }
        cropPanelOpen = false
        cropPanel.isHidden = true
        refreshSettingsPanelRows()
        UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
        scheduleHideControls()
    }

    /// L字画面のクロップを映像まわりへ反映する。映像・字幕・実況
    /// コメントの重ね物へ同じ変形を掛け、一緒に切り取る。クロップ
    /// が効いている間は映像の領域で範囲外を隠す (拡大した分が
    /// 情報欄へはみ出さないように)。
    /// データ放送の間は、文書側の画面 (映像の上に重なる Web の
    /// 表示) と映像の位置がずれないよう、クロップを止める
    /// (従来の画面と同じ)。
    private func applyCropTransform() {
        let values = SettingsStore.shared.lshapedScreenCrop
        let effective = isDataBroadcastActive ? LShapedScreenCropValues.defaults : values
        effective.applyTransform(to: videoContentView)
        effective.applyTransform(to: captionOverlayView)
        effective.applyTransform(to: commentOverlay)
        videoArea.clipsToBounds = !effective.isIdentityTransform
    }

    /// 設定パネルの置き方を、画面の形に合わせて決め直す。
    /// 全画面では中央のカード、縦向きの通常画面では画面の下に
    /// 寄せて重ね、横向きの通常画面では映像の下へ固定する
    /// (従来の画面と同じ3通り。固定のときだけ、番組情報の上端を
    /// パネルの下端へ付け替える)。
    private func applySettingsPanelPlacement() {
        if isFullscreen {
            settingsPanelBottomApplied = false
            NSLayoutConstraint.deactivate(settingsPanelDockedConstraints)
            NSLayoutConstraint.deactivate(settingsPanelBottomConstraints)
            scrollTopToPanelConstraint?.isActive = false
            scrollTopToVideoConstraint?.isActive = true
            settingsPanel.transform = .identity
            cropPanel.transform = .identity
            // 暗い覆いは、開いている間だけ浮いたカードの後ろに敷く
            // (下の if 側で出し分ける)。
            settingsCoverView.alpha = 1
            settingsPanel.layer.cornerRadius = 12
            settingsPanel.backgroundColor = PlayerSettingsPanelView.floatingBackgroundColor
            // クロップの調整パネルも同じ枠に重なるため、地を揃える。
            cropPanel.backgroundColor = PlayerSettingsPanelView.floatingBackgroundColor
            if settingsPanelOpen {
                settingsPanelOverlayWidthConstraint?.constant =
                    min(480, view.bounds.width - 48)
                settingsPanelOverlayHeightConstraint?.constant =
                    min(panelContentHeight, view.bounds.height * 0.8)
                NSLayoutConstraint.activate(settingsPanelOverlayConstraints)
                // 浮いたカードの外側を触ったら閉じられるよう、後ろへ
                // 暗い覆いを敷く (覆いのタップで閉じる。下寄せと
                // 同じ受け口)。覆い・設定パネル・クロップの調整
                // パネルの順に前面へ出す。
                settingsCoverView.isHidden = false
                view.bringSubviewToFront(settingsCoverView)
                view.bringSubviewToFront(settingsPanel)
                view.bringSubviewToFront(cropPanel)
            } else {
                settingsCoverView.isHidden = true
                NSLayoutConstraint.deactivate(settingsPanelOverlayConstraints)
            }
        } else if settingsPanelUsesBottomPlacement {
            settingsPanelBottomApplied = true
            NSLayoutConstraint.deactivate(settingsPanelDockedConstraints)
            NSLayoutConstraint.deactivate(settingsPanelOverlayConstraints)
            scrollTopToPanelConstraint?.isActive = false
            scrollTopToVideoConstraint?.isActive = true
            settingsPanelBottomHeightConstraint?.constant =
                min(panelContentHeight, view.bounds.height * 0.62)
            NSLayoutConstraint.activate(settingsPanelBottomConstraints)
            settingsPanel.layer.cornerRadius = 0
            settingsPanel.backgroundColor = AppPalette.background
            cropPanel.backgroundColor = AppPalette.background
            if settingsPanelOpen {
                // 暗い覆い・設定パネル・クロップの調整パネルの
                // 順に前面へ出す。
                settingsCoverView.isHidden = false
                view.bringSubviewToFront(settingsCoverView)
                view.bringSubviewToFront(settingsPanel)
                view.bringSubviewToFront(cropPanel)
            }
        } else {
            settingsPanelBottomApplied = false
            NSLayoutConstraint.deactivate(settingsPanelOverlayConstraints)
            NSLayoutConstraint.deactivate(settingsPanelBottomConstraints)
            settingsPanel.transform = .identity
            cropPanel.transform = .identity
            settingsCoverView.isHidden = true
            settingsCoverView.alpha = 1
            settingsPanel.layer.cornerRadius = 0
            settingsPanel.backgroundColor = AppPalette.panel
            cropPanel.backgroundColor = AppPalette.panel
            NSLayoutConstraint.activate(settingsPanelDockedConstraints)
            settingsPanelDockedHeightConstraint?.constant =
                settingsPanelOpen ? min(panelContentHeight, 336) : 0
            // 番組情報の上端は、開いている間だけパネルの下端へ付ける。
            scrollTopToVideoConstraint?.isActive = !settingsPanelOpen
            scrollTopToPanelConstraint?.isActive = settingsPanelOpen
        }
    }

    /// 設定パネルの行を、今の状態で組み直す。
    private func refreshSettingsPanelRows() {
        settingsPanel.setRows(buildSettingsPanelRows())
        if settingsPanelOpen {
            applySettingsPanelPlacement()
        }
    }

    /// 設定パネルの中身。並びと受け口は従来の生放送画面と同一
    /// (画質・回線の区分・音声のみ・コメント表示・字幕表示・
    /// キャプチャの保存先と字幕・L字画面のクロップ)。
    private func buildSettingsPanelRows() -> [PlayerSettingsPanelView.Row] {
        let store = SettingsStore.shared
        let qualityRow = PlayerSettingsPanelView.Row(
            key: "quality", title: "画質", control: .value(
                text: SettingsStore.qualityDisplayName(
                    quality, dataSaverMode: store.dataSaverMode(media: .tv, profile: profile)),
                menu: makeQualityMenu()))
        let profileRow = PlayerSettingsPanelView.Row(
            key: "profile", title: "モバイル回線向け画質", control: .toggle(
                isOn: profile == .cellular,
                onChange: { [weak self] on in
                    guard let self, on != (self.profile == .cellular) else { return }
                    self.toggleProfile()
                    self.refreshSettingsPanelRows()
                }))
        let commentsRow = PlayerSettingsPanelView.Row(
            key: "comments", title: "実況コメント表示", control: .toggle(
                isOn: store.showComments,
                onChange: { [weak self] on in
                    guard let self, on != SettingsStore.shared.showComments else { return }
                    self.toggleComments()
                }))
        let captionsRow = PlayerSettingsPanelView.Row(
            key: "captions", title: "字幕表示", control: .toggle(
                isOn: store.showCaptions,
                onChange: { [weak self] on in
                    guard let self, on != SettingsStore.shared.showCaptions else { return }
                    self.toggleCaptions()
                }))
        // 音声のみはトグルではなくボタン。押すと音声のみが
        // 切り替わり、パネルは閉じる (録画側と同じ扱い)。
        // 音声のみの間は、行の右に状態を出す。
        let audioOnlyRow = PlayerSettingsPanelView.Row(
            key: "audioOnly", title: "音声のみ", control: .button(
                text: audioOnly ? "オン" : nil,
                handler: { [weak self] in
                    guard let self else { return }
                    self.toggleAudioOnly()
                    self.closeSettingsPanel()
                }))
        let captureSaveModeRow = PlayerSettingsPanelView.Row(
            key: "captureSaveMode", title: "キャプチャの保存先", control: .value(
                text: SyncedSettingsStore.shared.current.captureSaveMode.title,
                menu: makeCaptureSaveModeMenu()))
        let captureCaptionModeRow = PlayerSettingsPanelView.Row(
            key: "captureCaptionMode", title: "キャプチャの字幕", control: .value(
                text: SyncedSettingsStore.shared.current.captureCaptionMode.title,
                menu: makeCaptureCaptionModeMenu()))
        let lshapedCropRow = PlayerSettingsPanelView.Row(
            key: "lshapedCrop", title: "L字画面のクロップ", control: .disclosure(
                text: SettingsStore.shared.lshapedScreenCropEnabled ? "オン" : "オフ",
                handler: { [weak self] in self?.openCropPanel() }))
        // 1段目は画質・字幕表示・音声のみ・その他だけにし、
        // 残りは「その他」に括る (並び順は従来のまま保つ)。
        let moreRow = PlayerSettingsPanelView.Row(
            key: "more", title: "その他", control: .group(rows: [
                profileRow, commentsRow, captureSaveModeRow,
                captureCaptionModeRow, lshapedCropRow]))
        return [qualityRow, captionsRow, audioOnlyRow, moreRow]
    }

    /// キャプチャの保存先の選択肢 (同期設定 capture_save_mode)。
    /// アプリでは端末内にも必ず残るため、ここで変わるのは
    /// サーバーへも送るかどうか (従来の画面と同じ)。
    private func makeCaptureSaveModeMenu() -> UIMenu {
        let current = SyncedSettingsStore.shared.current.captureSaveMode
        return UIMenu(children: CaptureSaveMode.allCases.map { mode in
            UIAction(title: mode.title, state: mode == current ? .on : .off) { [weak self] _ in
                var settings = SyncedSettingsStore.shared.current
                settings.captureSaveMode = mode
                SyncedSettingsStore.shared.update(settings)
                self?.refreshSettingsPanelRows()
            }
        })
    }

    /// キャプチャの字幕の合成方法の選択肢 (同期設定
    /// capture_caption_mode。従来の画面と同じ)。
    private func makeCaptureCaptionModeMenu() -> UIMenu {
        let current = SyncedSettingsStore.shared.current.captureCaptionMode
        return UIMenu(children: CaptureCaptionMode.allCases.map { mode in
            UIAction(title: mode.title, state: mode == current ? .on : .off) { [weak self] _ in
                var settings = SyncedSettingsStore.shared.current
                settings.captureCaptionMode = mode
                SyncedSettingsStore.shared.update(settings)
                self?.refreshSettingsPanelRows()
            }
        })
    }

    /// 画質の選択肢のメニュー (従来の画面と同じ作り)。
    private func makeQualityMenu() -> UIMenu {
        // 選択肢の表示は設定画面と同じく、データ量と平均ビットレート
        // 付き。数値は現在の区分の通信節約モードの有無で切り替わる。
        let dataSaver = SettingsStore.shared.dataSaverMode(media: .tv, profile: profile)
        return UIMenu(children: SettingsStore.qualities.map { q in
            UIAction(title: SettingsStore.qualityDisplayName(q, dataSaverMode: dataSaver),
                     state: q == quality ? .on : .off) { [weak self] _ in
                self?.userSwitchQuality(q)
            }
        })
    }

    /// 利用者が画質を選んだときの切り替え。切り替えた画質は、現在の
    /// 区分の既定画質として設定へ書き戻す (次回も最後に選んだ画質で
    /// 始まるようにするため。従来の画面と同じ)。
    private func userSwitchQuality(_ newQuality: String) {
        guard newQuality != quality else { return }
        SettingsStore.shared.setStreamingQuality(newQuality, media: .tv, profile: profile)
        switchQuality(newQuality)
    }

    /// 画質を切り替えて、流れをつなぎ直す。止めている間の切り替えで
    /// 勝手に再開しないよう、つなぎ直す前に再生中だったかを控える。
    private func switchQuality(_ newQuality: String) {
        guard newQuality != quality else { return }
        pauseAfterStart = player?.timeControlStatus != .playing
        quality = newQuality
        stopPlayback()
        startPlayback()
        refreshSettingsPanelRows()
    }

    @objc private func toggleProfile() {
        switchProfile(to: profile == .cellular ? .wifi : .cellular)
    }

    /// 回線の区分を手で切り替える (従来の画面と同じ)。切り替えた
    /// 瞬間に選択を端末へ保存し、再生は切り替え後の区分の既定画質で
    /// つなぎ直す。
    private func switchProfile(to newProfile: PlaybackProfile) {
        guard newProfile != profile else { return }
        pauseAfterStart = player?.timeControlStatus != .playing
        profile = newProfile
        SettingsStore.shared.lastQualityProfileType = newProfile
        quality = SettingsStore.shared.streamingQuality(media: .tv, profile: newProfile)
        stopPlayback()
        startPlayback()
        refreshSettingsPanelRows()
    }

    /// 音声のみ: 映像の層だけを隠し、最小画質に切り替えて通信量を
    /// 抑える。切ると元の画質に戻す (録画の AVPlayer 経路と同じ
    /// 扱い)。操作の帯は映像の上に重なっているため、隠すのは
    /// 映像の描画だけにする (帯ごと隠すと、止める操作も
    /// できなくなる)。つなぎ直して層が作り直されても、隠した
    /// 状態は play の側で引き継ぐ。
    @objc private func toggleAudioOnly() {
        audioOnly.toggle()
        playerLayer?.isHidden = audioOnly
        if audioOnly {
            qualityBeforeAudioOnly = quality
            switchQuality(SettingsStore.audioOnlyQuality)
        } else {
            switchQuality(qualityBeforeAudioOnly
                ?? SettingsStore.shared.streamingQuality(media: .tv, profile: profile))
            qualityBeforeAudioOnly = nil
        }
        // 音声のみの間はコメントを流さず、戻したら再開する。
        applyCommentDisplayState()
        // 字幕も同じく、音声のみの間は出さず、戻したら再開する。
        applyCaptionDisplayState()
        // 小窓再生は映像の層を出す仕組みのため、音声のみの間は
        // 自動開始を止める (映像の無い小窓が出てしまわないように)。
        pipController?.canStartPictureInPictureAutomaticallyFromInline = !audioOnly
        // 撮影は映像が得られないため、ボタンの出し分けも合わせる。
        updateCaptureButton()
    }

    // MARK: - キャプチャ

    /// 撮影できる状態かどうか。音声のみ・データ放送・小窓再生の
    /// 間は映像が得られない (データ放送の間は字幕の置き場所も
    /// 変わる) ため対象外にする。撮影の間も再生は止めない
    /// (従来の生放送画面と同じ条件に、録画の AVPlayer 経路の
    /// 小窓再生の除外を足したもの)。
    private var canCaptureVideo: Bool {
        guard !audioOnly, !isDataBroadcastActive, !captureController.isCapturing,
              !pipInProgress else { return false }
        return (player?.currentItem?.presentationSize.width ?? 0) > 0
    }

    private func updateCaptureButton() {
        let enabled = canCaptureVideo
        captureButton.isEnabled = enabled
        captureButton.alpha = enabled ? 1 : 0.35
    }

    /// 映像の上に知らせを出して、少し経ったら消す。
    private func showCaptureNotice(_ text: String) {
        captureNoticeLabel.text = text
        captureNoticeDismissWork?.cancel()
        UIView.animate(withDuration: 0.2) { self.captureNoticeView.alpha = 1 }
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.3) { self?.captureNoticeView.alpha = 0 }
        }
        captureNoticeDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    @objc private func captureVideo() {
        guard canCaptureVideo else { return }
        let capturedAt = Date()
        // 番組情報は放送中の番組から作る。番組が無い局では、
        // 局名だけを題名にして時刻は撮影時刻で受ける
        // (従来の生放送画面と同じ)。
        let metadata: CaptureMetadata
        if let program = channel.program_present {
            let position = program.startDate.map {
                max(0, capturedAt.timeIntervalSince($0))
            } ?? 0
            metadata = CaptureMetadata(
                capturedAt: capturedAt, playbackPosition: position,
                networkID: channel.network_id, serviceID: channel.service_id,
                eventID: nil, title: program.title,
                description: program.description,
                startTime: program.start_time, endTime: program.end_time,
                duration: program.duration ?? 0)
        } else {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let now = formatter.string(from: capturedAt)
            metadata = CaptureMetadata(
                capturedAt: capturedAt, playbackPosition: 0,
                networkID: channel.network_id, serviceID: channel.service_id,
                eventID: nil, title: channel.name, description: nil,
                startTime: now, endTime: now, duration: 0)
        }
        // 映像は再生中の項目から取り出す (録画の AVPlayer 経路と
        // 同じ取り出し口。VideoCaptureController が項目へ映像出力を
        // 一時的に付けて1コマを得る)。つなぎ直しで項目が替わって
        // いたら、結果は捨てる。
        let item = player?.currentItem
        let request = VideoCaptureController.Request(
            playerItem: item,
            caption: SettingsStore.shared.showCaptions
                ? captionEngine.currentCaptionImage : nil,
            superimpose: captionEngine.currentSuperimposeImage,
            metadata: metadata, capturedAt: capturedAt,
            channelName: channel.name,
            videoID: nil, filePosition: 0,
            isCurrent: { [weak self] in
                guard let self else { return false }
                return self.player?.currentItem === item
                    && !self.isDataBroadcastActive
                    && !self.pipInProgress
            })
        captureController.capture(request)
        updateCaptureButton()
    }

    // MARK: - データ放送

    /// リモコンの浮きボタンの出し分け。従来の画面と同じく、番組情報か
    /// チャンネルのパネルを開いているときだけ出す (コメントと
    /// Twitter のパネルを開いている間は出さない)。データ放送機能が
    /// オフのときは常に出さない。
    private func updateRemoteButtonVisibility() {
        let showsPanel = (openPanel == nil && !descriptionPanelOpen) || openPanel == .channel
        remoteFloatingButton.isHidden =
            !(SettingsStore.shared.dataBroadcastingEnabled && showsPanel)
    }

    /// 設定 (設定 → データ放送) の「データ放送機能を利用する」に
    /// 合わせて、入り口の出し分けと実行中の重ね合わせを切り替える。
    /// 画面に戻ってくるたびに確かめる (従来の画面と同じ)。
    private func refreshDataBroadcastAvailability() {
        let enabled = SettingsStore.shared.dataBroadcastingEnabled
        updateRemoteButtonVisibility()
        if !enabled {
            hideRemotePanelImmediately()
            if isDataBroadcastActive {
                stopDataBroadcast()
            }
        }
    }

    @objc private func hideRemotePanel() {
        guard let backdrop = remoteBackdrop, let panel = remotePanel, !panel.isHidden else { return }
        UIView.animate(withDuration: 0.2, animations: {
            backdrop.alpha = 0
            panel.alpha = 0
        }, completion: { _ in
            backdrop.isHidden = true
            panel.isHidden = true
        })
    }

    /// リモコンのパネルを、動きなしで隠す。
    private func hideRemotePanelImmediately() {
        guard let backdrop = remoteBackdrop, let panel = remotePanel else { return }
        backdrop.layer.removeAllAnimations()
        panel.layer.removeAllAnimations()
        backdrop.isHidden = true
        panel.isHidden = true
    }

    /// パネルの状態の見せ方を今の状態に合わせる。
    /// 始まっていて常駐文書まで開けていればキーをそのまま、
    /// それ以外は「データ」以外のキーを薄くして押せなくし、
    /// 読み込み中はぐるぐるを出す (従来の画面と同じ)。
    private func updateRemotePanelState() {
        let running = isDataBroadcastActive && dataBroadcastLoaded && !dataBroadcastStartFailed
        let loading = isDataBroadcastActive && !dataBroadcastLoaded && !dataBroadcastStartFailed
        for target in remoteDimmableViews {
            target.alpha = running ? 1 : 0.4
            target.isUserInteractionEnabled = running
        }
        // 読み込み中と、双方向の通信中はぐるぐるを出す (従来の画面は
        // 通信中もリモコンの読み込み表示にしている)。
        if loading || dataBroadcastNetworkBusy {
            remoteSpinner?.startAnimating()
        } else {
            remoteSpinner?.stopAnimating()
        }
    }

    /// 「データ」ボタン。まだ始まっていなければ材料の受け取りから
    /// 始めて、常駐文書が開けたところでデータボタンの合図 (20) を
    /// 送って中身の画面を開く。すでに開いているときの再押しは、
    /// 合図を送るだけにして文書側の作法に任せる (従来の画面と同じ)。
    @objc private func remoteDataKeyPressed() {
        if isDataBroadcastActive && dataBroadcastLoaded {
            dataBroadcastOverlay?.sendKey(20)
        } else if isDataBroadcastActive && !dataBroadcastStartFailed {
            // 読み込み中にもう一度押されたら、開けたところで送り直す。
            pendingDataKey = true
        } else {
            // まだ始まっていないか、開始が失敗したままのときは、
            // 作り直して開始する。
            if dataBroadcastOverlay != nil {
                stopDataBroadcast()
            }
            pendingDataKey = true
            startDataBroadcast()
        }
    }

    /// データ放送の重ね合わせを始める。透明な WebView を映像の真上に置き、
    /// 中のデータ放送ブラウザへ、材料の口 (アプリ内の中継経由) を渡す。
    /// 材料の口は、従来の画面が使うのと同じサーバー側の口
    /// (/api/streams/live/{channel}/{quality}/psi-archived-data) で、
    /// HLS の視聴で動いている同じ LiveStream のセッションから
    /// PSI/SI アーカイブデータが流れ続ける (本番で、HLS の
    /// セッション中にデータが届くことを確認済み)。そのため
    /// サーバー側の変更は要らない。
    private func startDataBroadcast() {
        guard let originURL = APIClient.shared.psiArchivedDataURL(
            displayChannelID: channel.display_channel_id,
            quality: quality,
            profile: profile
        ) else {
            messageLabel.text = "接続先が設定されていません。"
            pendingDataKey = false
            return
        }
        let overlay = DataBroadcastOverlay()
        // 知らせが、どの重ね合わせからのものか照合してから扱う。
        // 止めて間を置かずに始め直した場合、古い方の遅れた知らせが
        // 新しい方に効いてしまわないようにするため。
        overlay.onStatus = { [weak self, weak overlay] status in
            guard let self, self.dataBroadcastOverlay === overlay else { return }
            self.handleDataBroadcastStatus(status)
        }
        overlay.onVideoRect = { [weak self, weak overlay] rect in
            guard let self, self.dataBroadcastOverlay === overlay else { return }
            self.applyDataBroadcastVideoRect(rect)
        }
        dataBroadcastOverlay = overlay
        let webView = overlay.prepareWebView()
        videoArea.insertSubview(webView, aboveSubview: videoContentView)
        bmlConstraints = [
            webView.topAnchor.constraint(equalTo: videoArea.topAnchor),
            webView.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
        ]
        NSLayoutConstraint.activate(bmlConstraints)
        isDataBroadcastActive = true
        // データ放送の間はクロップを止める (文書側の画面と映像の
        // 位置がずれないように。従来の画面と同じ)。
        applyCropTransform()
        dataBroadcastLoaded = false
        dataBroadcastStartFailed = false
        // 開始の用意を待つ間も、リモコンの読み込み中の表示を出す。
        updateRemotePanelState()
        // 材料の口は映像と同じくアプリ内の中継を通す (外回線の合言葉が付く)。
        // 中継の URL の解決は非同期に行い、画面を止めずに待つ
        // (用意ができたら材料の受け取りを始める)。
        // 中継が使えないときは元の URL に落ちる (映像と同じ扱い)。
        StreamRelayServer.shared.relayURL(for: originURL) { [weak self, weak overlay] relayedURL in
            // 止める・始め直すが先に起きていたら、この開始は古いもの
            // として扱い、何もしない。
            guard let self, let overlay, self.dataBroadcastOverlay === overlay else { return }
            let psiURL = relayedURL ?? originURL
            // 双方向の通信先は、中継の向き先 (サーバー本体ではなく中継) を
            // 渡す。中継の URL の経路の先頭には推測できない値が入って
            // いるため、向き先にもその区切りまで含める (含めないと
            // 中継側の確認で断られる)。中継が使えず元の URL に落ちた
            // 場合は向き先を渡さない (その場合は通信は失敗の形になる)。
            var proxyBase: String? = nil
            if psiURL != originURL {
                proxyBase = StreamRelayServer.dataBroadcastProxyBase(for: psiURL)
            }
            let store = SettingsStore.shared
            let config = DataBroadcastOverlay.StartConfig(
                internetEnabled: store.dataBroadcastingInternetEnabled,
                zipCode: store.dataBroadcastingZipCode,
                prefecture: store.dataBroadcastingPrefecture,
                proxyBase: proxyBase,
                nvram: store.dataBroadcastingNvram
            )
            overlay.start(psiURL: psiURL, serviceID: self.channel.service_id, config: config)
            self.updateRemotePanelState()
        }
    }

    /// データ放送を止める。止めるのは、チャンネルを離れるときと、
    /// データ放送が無い局と分かったときだけ (「戻る」や「データ」の
    /// 再押しでは止めない。文書側の作法に任せる)。
    /// clearStatusMessage が false のときは、知らせ欄の文面を残す
    /// (「データ放送はありません」を消さないため)。
    private func stopDataBroadcast(clearStatusMessage: Bool = true) {
        guard isDataBroadcastActive || dataBroadcastOverlay != nil else { return }
        isDataBroadcastActive = false
        pendingDataKey = false
        dataBroadcastLoaded = false
        dataBroadcastStartFailed = false
        dataBroadcastNetworkBusy = false
        if clearStatusMessage, showingDataBroadcastStatus {
            messageLabel.text = nil
            showingDataBroadcastStatus = false
        }
        NSLayoutConstraint.deactivate(bmlConstraints)
        bmlConstraints = []
        dataBroadcastOverlay?.teardown()
        dataBroadcastOverlay = nil
        // データ放送を閉じたら、字幕は映像全体の表示に戻す。
        captionOverlayView.displayRectFractions = nil
        // 止めている間止めていたクロップを、設定どおりに戻す。
        applyCropTransform()
        updateRemotePanelState()
    }

    /// データ放送の文書が映像用に開けている穴に、字幕の重ね物を
    /// 合わせる。rect は映像の枠に対する割合の四角 (ページ側から
    /// 届く)。字幕と文字スーパーは穴の中だけに出し、データ放送の
    /// 画面の上には重ならないようにする。nil は指定なし
    /// (映像全体に戻す)。ほぼ全体を覆う穴も、全体表示と同じ
    /// として扱う (従来の画面と同じ)。
    private func applyDataBroadcastVideoRect(_ rect: CGRect?) {
        guard isDataBroadcastActive else { return }
        guard let rect, rect.width > 0.01, rect.height > 0.01 else {
            captionOverlayView.displayRectFractions = nil
            return
        }
        if rect.minX <= 0.005, rect.minY <= 0.005, rect.width >= 0.995, rect.height >= 0.995 {
            captionOverlayView.displayRectFractions = nil
            return
        }
        captionOverlayView.displayRectFractions = rect
    }

    /// リモコンのボタン。ボタンの tag に ARIB のキーコードが入っている。
    @objc private func dataBroadcastRemoteKey(_ sender: UIButton) {
        dataBroadcastOverlay?.sendKey(sender.tag)
    }

    /// ページ側から届く状態を、知らせ欄の文面に直す (従来の画面と同じ)。
    private func handleDataBroadcastStatus(_ status: String) {
        guard isDataBroadcastActive else { return }
        switch status {
        case "loading":
            messageLabel.text = "データ放送を読み込んでいます…"
            showingDataBroadcastStatus = true
        case "loaded":
            dataBroadcastLoaded = true
            dataBroadcastStartFailed = false
            // 「データ」を押して開始したときは、常駐文書が開けた
            // ところでデータボタンの合図を送り、中身の画面を開く。
            if pendingDataKey {
                pendingDataKey = false
                dataBroadcastOverlay?.sendKey(20)
            }
            if showingDataBroadcastStatus {
                messageLabel.text = nil
                showingDataBroadcastStatus = false
            }
        case "available":
            if showingDataBroadcastStatus {
                messageLabel.text = nil
                showingDataBroadcastStatus = false
            }
        case "unavailable":
            messageLabel.text = "このチャンネルにデータ放送はありません。"
            showingDataBroadcastStatus = true
            pendingDataKey = false
            // データ放送が無い局と分かったら、重ね合わせは止める
            // (知らせの文面は残す)。
            stopDataBroadcast(clearStatusMessage: false)
        case "netbusy":
            // 双方向の通信が始まった (ぐるぐるの表示だけに効く)。
            dataBroadcastNetworkBusy = true
        case "netidle":
            dataBroadcastNetworkBusy = false
        case "error":
            if dataBroadcastLoaded {
                // 読み込みが終わったあとに届いたエラーは、開始の失敗
                // ではない (材料の受け取りが途中で切れた場合や、文書側
                // から知らされる場合がある)。開始できているのに
                // 「開始できませんでした」とは出さず、別の文面にする。
                messageLabel.text = "データ放送でエラーが発生しました。"
                showingDataBroadcastStatus = true
            } else {
                messageLabel.text = "データ放送を開始できませんでした。"
                showingDataBroadcastStatus = true
                pendingDataKey = false
                dataBroadcastStartFailed = true
            }
        default:
            break
        }
        updateRemotePanelState()
    }

    /// リモコンのパネルを作る (従来の画面と全く同じ顔ぶれ・寸法)。
    /// 十字キーは円形、操作キーと数字キーの送る合図 (ARIB のキーコード)
    /// も従来の画面と同一。パネルと幕の置き場所は、作る時点では仮置きし、
    /// 出すたびに applyRemotePanelPlacement で決め直す (縦向きでは
    /// 映像の下、横向きでは右端)。
    /// 「データ」ボタンがデータ放送の入り口で、それ以外のキーは
    /// dataBroadcastRemoteKey がそのまま合図を送る。
    private func buildRemotePanel() {
        // パネルのボタン1つを作る (tag に ARIB のキーコードを入れる)。
        func makePanelButton(_ title: String, _ keyCode: Int, fontSize: CGFloat) -> RippleButton {
            let button = RippleButton()
            button.setTitle(title, for: .normal)
            button.setTitleColor(AppPalette.text, for: .normal)
            button.titleLabel?.font = .scaledSystemFont(ofSize: fontSize, weight: .bold)
            button.backgroundColor = AppPalette.panel
            button.layer.cornerRadius = 5
            button.tag = keyCode
            button.addTarget(self, action: #selector(dataBroadcastRemoteKey(_:)), for: .touchUpInside)
            return button
        }
        // 色ボタンは従来の画面と同じ色 (Web 版の色に寄せたもの)。
        func makeColorButton(_ title: String, _ keyCode: Int, _ color: UIColor) -> RippleButton {
            let button = makePanelButton(title, keyCode, fontSize: 15)
            button.backgroundColor = color
            button.setTitleColor(.white, for: .normal)
            return button
        }
        // 横1列の並びを作る (中身は同じ幅で広がる)。
        func makePanelRow(_ buttons: [UIView], height: CGFloat) -> UIStackView {
            let row = UIStackView(arrangedSubviews: buttons)
            row.axis = .horizontal
            row.spacing = 8
            row.distribution = .fillEqually
            row.translatesAutoresizingMaskIntoConstraints = false
            row.heightAnchor.constraint(equalToConstant: height).isActive = true
            return row
        }

        // 十字キー: 160x160 の円形の台に、矢印4つと中央の「決定」 (90x90)。
        let dPad = UIView()
        dPad.backgroundColor = AppPalette.panel
        dPad.layer.cornerRadius = 80
        dPad.clipsToBounds = true
        dPad.translatesAutoresizingMaskIntoConstraints = false
        func makeArrowButton(_ symbol: String, _ keyCode: Int) -> RippleButton {
            let button = RippleButton()
            button.setImage(
                UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .bold)),
                for: .normal
            )
            button.tintColor = AppPalette.text
            button.tag = keyCode
            button.addTarget(self, action: #selector(dataBroadcastRemoteKey(_:)), for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            return button
        }
        let upButton = makeArrowButton("chevron.up", 1)
        let downButton = makeArrowButton("chevron.down", 2)
        let leftButton = makeArrowButton("chevron.left", 3)
        let rightButton = makeArrowButton("chevron.right", 4)
        let selectButton = RippleButton()
        selectButton.setTitle("決定", for: .normal)
        selectButton.setTitleColor(AppPalette.text, for: .normal)
        selectButton.titleLabel?.font = .scaledSystemFont(ofSize: 14, weight: .bold)
        selectButton.backgroundColor = AppPalette.background
        selectButton.layer.cornerRadius = 45
        selectButton.tag = 18
        selectButton.addTarget(self, action: #selector(dataBroadcastRemoteKey(_:)), for: .touchUpInside)
        selectButton.translatesAutoresizingMaskIntoConstraints = false
        for button in [upButton, downButton, leftButton, rightButton, selectButton] {
            dPad.addSubview(button)
        }
        NSLayoutConstraint.activate([
            dPad.widthAnchor.constraint(equalToConstant: 160),
            dPad.heightAnchor.constraint(equalToConstant: 160),
            upButton.topAnchor.constraint(equalTo: dPad.topAnchor),
            upButton.centerXAnchor.constraint(equalTo: dPad.centerXAnchor),
            upButton.widthAnchor.constraint(equalToConstant: 90),
            upButton.heightAnchor.constraint(equalToConstant: 35),
            downButton.bottomAnchor.constraint(equalTo: dPad.bottomAnchor),
            downButton.centerXAnchor.constraint(equalTo: dPad.centerXAnchor),
            downButton.widthAnchor.constraint(equalToConstant: 90),
            downButton.heightAnchor.constraint(equalToConstant: 35),
            leftButton.leadingAnchor.constraint(equalTo: dPad.leadingAnchor),
            leftButton.centerYAnchor.constraint(equalTo: dPad.centerYAnchor),
            leftButton.widthAnchor.constraint(equalToConstant: 35),
            leftButton.heightAnchor.constraint(equalToConstant: 90),
            rightButton.trailingAnchor.constraint(equalTo: dPad.trailingAnchor),
            rightButton.centerYAnchor.constraint(equalTo: dPad.centerYAnchor),
            rightButton.widthAnchor.constraint(equalToConstant: 35),
            rightButton.heightAnchor.constraint(equalToConstant: 90),
            selectButton.centerXAnchor.constraint(equalTo: dPad.centerXAnchor),
            selectButton.centerYAnchor.constraint(equalTo: dPad.centerYAnchor),
            selectButton.widthAnchor.constraint(equalToConstant: 90),
            selectButton.heightAnchor.constraint(equalToConstant: 90),
        ])

        // 「データ」ボタン: 従来の画面と同じ「d」のロゴを左に置く。
        let dataButton = RippleButton()
        dataButton.setTitle("データ", for: .normal)
        dataButton.setTitleColor(AppPalette.text, for: .normal)
        dataButton.titleLabel?.font = .scaledSystemFont(ofSize: 15, weight: .bold)
        dataButton.backgroundColor = AppPalette.panel
        dataButton.layer.cornerRadius = 5
        dataButton.tintColor = AppPalette.text
        dataButton.setImage(UIImage(named: "data_broadcast_d_logo"), for: .normal)
        dataButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: -4)
        dataButton.addTarget(self, action: #selector(remoteDataKeyPressed), for: .touchUpInside)
        // 「戻る」ボタン: 従来の画面と同じく、小さい矢印+文字。
        let backButton = RippleButton()
        backButton.setTitle("戻る", for: .normal)
        backButton.setTitleColor(AppPalette.text, for: .normal)
        backButton.titleLabel?.font = .scaledSystemFont(ofSize: 15, weight: .bold)
        backButton.backgroundColor = AppPalette.panel
        backButton.layer.cornerRadius = 5
        backButton.tintColor = AppPalette.text
        backButton.setImage(
            UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .bold)),
            for: .normal
        )
        backButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: -4)
        backButton.tag = 19
        backButton.addTarget(self, action: #selector(dataBroadcastRemoteKey(_:)), for: .touchUpInside)

        let controlRow1 = makePanelRow([dataButton, backButton], height: 35)
        let controlRow2 = makePanelRow([
            makeColorButton("青", 21, UIColor(red: 0x15 / 255, green: 0x65 / 255, blue: 0xC0 / 255, alpha: 1)),
            makeColorButton("赤", 22, UIColor(red: 0xC6 / 255, green: 0x28 / 255, blue: 0x28 / 255, alpha: 1)),
            makeColorButton("緑", 23, UIColor(red: 0x2E / 255, green: 0x7D / 255, blue: 0x32 / 255, alpha: 1)),
            makeColorButton("黄", 24, UIColor(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0x25 / 255, alpha: 1)),
        ], height: 35)
        for row in [controlRow1, controlRow2] {
            row.widthAnchor.constraint(equalToConstant: 200).isActive = true
        }

        // 数字キー (1〜12 を3列に並べる。送る合図は 6〜17)。
        let numberStack = UIStackView()
        numberStack.axis = .vertical
        numberStack.spacing = 8
        numberStack.translatesAutoresizingMaskIntoConstraints = false
        let numberTitles = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12"]
        for startIndex in stride(from: 0, to: numberTitles.count, by: 3) {
            let rowButtons = (0 ..< 3).map { offset in
                makePanelButton(numberTitles[startIndex + offset], 6 + startIndex + offset, fontSize: 26)
            }
            numberStack.addArrangedSubview(makePanelRow(rowButtons, height: 44))
        }
        numberStack.widthAnchor.constraint(equalToConstant: 200).isActive = true

        // データ放送の部分 (十字+操作キー)。読み込み中のぐるぐるは
        // この部分の真ん中に重ねる (従来の画面と同じ置き場所)。
        let broadcastSection = UIStackView(arrangedSubviews: [dPad, controlRow1, controlRow2])
        broadcastSection.axis = .vertical
        broadcastSection.alignment = .center
        broadcastSection.setCustomSpacing(12, after: dPad)
        broadcastSection.setCustomSpacing(8, after: controlRow1)
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = AppPalette.secondaryText
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        broadcastSection.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: broadcastSection.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: broadcastSection.centerYAnchor),
        ])
        remoteSpinner = spinner
        // 「データ」以外のキーは、始まっていない間と読み込み中は
        // 薄くして押せなくする。
        remoteDimmableViews = [dPad, backButton, controlRow2, numberStack]

        // パネルの中身 (縦の並び)。画面が低いときはパネルの中で滑らせる。
        let contentStack = UIStackView(arrangedSubviews: [broadcastSection, numberStack])
        contentStack.axis = .vertical
        contentStack.alignment = .center
        contentStack.setCustomSpacing(16, after: broadcastSection)
        contentStack.isLayoutMarginsRelativeArrangement = true
        contentStack.layoutMargins = UIEdgeInsets(top: 24, left: 16, bottom: 24, right: 16)
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        let panelScroll = UIScrollView()
        panelScroll.backgroundColor = .clear
        panelScroll.showsVerticalScrollIndicator = false
        panelScroll.translatesAutoresizingMaskIntoConstraints = false
        panelScroll.addSubview(contentStack)

        let panel = UIView()
        panel.backgroundColor = AppPalette.background
        panel.layer.cornerRadius = 8
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.35
        panel.layer.shadowRadius = 12
        panel.layer.shadowOffset = CGSize(width: 0, height: 6)
        panel.isHidden = true
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(panelScroll)

        // 閉じるボタン (パネルの右上、従来の画面と同じ)。
        let closeButton = RippleButton()
        closeButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .bold)),
            for: .normal
        )
        closeButton.tintColor = AppPalette.text
        closeButton.layer.cornerRadius = 18
        closeButton.addTarget(self, action: #selector(hideRemotePanel), for: .touchUpInside)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(closeButton)

        // 幕: 従来の画面と同じく、押すとパネルを閉じる。
        let backdrop = UIView()
        backdrop.backgroundColor = AppPalette.background.withAlphaComponent(0.5)
        backdrop.isHidden = true
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(hideRemotePanel)))

        view.addSubview(backdrop)
        view.addSubview(panel)
        // パネルの高さは従来の画面と同じ 514pt を目安にし、置き場所側の
        // 上限 (画面に収まる高さ) で縮む場合は中身を滑らせて見せる。
        // 幅は置き場所によらず 234pt で固定する。
        let panelHeight = panel.heightAnchor.constraint(equalToConstant: 514)
        panelHeight.priority = .defaultHigh
        panelHeight.isActive = true
        panel.widthAnchor.constraint(equalToConstant: 234).isActive = true
        NSLayoutConstraint.activate([
            panelScroll.topAnchor.constraint(equalTo: panel.topAnchor),
            panelScroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            panelScroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            panelScroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: panelScroll.contentLayoutGuide.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: panelScroll.contentLayoutGuide.bottomAnchor),
            contentStack.leadingAnchor.constraint(equalTo: panelScroll.contentLayoutGuide.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: panelScroll.contentLayoutGuide.trailingAnchor),
            contentStack.widthAnchor.constraint(equalTo: panelScroll.frameLayoutGuide.widthAnchor),
            closeButton.topAnchor.constraint(equalTo: panel.topAnchor, constant: 10),
            closeButton.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -10),
            closeButton.widthAnchor.constraint(equalToConstant: 36),
            closeButton.heightAnchor.constraint(equalToConstant: 36),
        ])
        remoteBackdrop = backdrop
        remotePanel = panel
        // パネルはドラッグで動かせるようにする。しぐさはパネルに付け、
        // 中身の滑らせはこのしぐさが不成立になるまで待つ (従来の画面と
        // 同じ作り)。ボタンの上で始まった指はドラッグにしない
        // (判定は gestureRecognizerShouldBegin 側)。
        let panelPan = UIPanGestureRecognizer(target: self, action: #selector(handleRemotePanelPan(_:)))
        panelPan.delegate = self
        panelPan.maximumNumberOfTouches = 1
        panel.addGestureRecognizer(panelPan)
        panelScroll.panGestureRecognizer.require(toFail: panelPan)
        remotePanelPanGesture = panelPan
        // 仮置き (縦向きの置き場所)。出すたびに決め直す。
        applyRemotePanelPlacement(host: view, mode: .belowVideo)
        updateRemotePanelState()
    }

    /// リモコンのパネルの置き場所の種類 (従来の画面と同じ)。
    /// - belowVideo: 縦向き。幕は映像の下の領域だけに敷き、
    ///   パネルは画面の下端に寄せる (映像には被せない)。
    /// - rightEdge: 横向き。幕は曇らせない (透明) で、
    ///   パネルは画面の右端に寄せる。
    private enum RemotePanelMode {
        case belowVideo
        case rightEdge
    }

    /// リモコンのパネルと幕の置き場所を決める。今までの置き場所の
    /// 決まりは外し、置き先のビューへ移してから新しい決まりを付ける。
    private func applyRemotePanelPlacement(host: UIView, mode: RemotePanelMode) {
        guard let backdrop = remoteBackdrop, let panel = remotePanel else { return }
        // 置き場所の種類が替わったら、ドラッグのずらしは既定へ戻す
        // (回転を挟んで出し直すときはこちらに来る)。
        // 同じ種類のまま閉じて開き直したときは、ずらしを保つ。
        if remotePanelDragMode != mode {
            remotePanelDragMode = mode
            remotePanelDragOffset = .zero
        }
        panel.transform = CGAffineTransform(
            translationX: remotePanelDragOffset.x,
            y: remotePanelDragOffset.y)
        NSLayoutConstraint.deactivate(remotePlacementConstraints)
        remotePlacementConstraints = []
        if backdrop.superview !== host {
            backdrop.removeFromSuperview()
            host.addSubview(backdrop)
        }
        if panel.superview !== host {
            panel.removeFromSuperview()
            host.addSubview(panel)
        }
        switch mode {
        case .belowVideo:
            backdrop.backgroundColor = AppPalette.background.withAlphaComponent(0.5)
            remotePlacementConstraints = [
                backdrop.topAnchor.constraint(equalTo: videoArea.bottomAnchor),
                backdrop.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                backdrop.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                backdrop.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                panel.centerXAnchor.constraint(equalTo: host.centerXAnchor),
                panel.bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.bottomAnchor, constant: -12),
                panel.topAnchor.constraint(greaterThanOrEqualTo: videoArea.bottomAnchor, constant: 12),
            ]
        case .rightEdge:
            backdrop.backgroundColor = .clear
            remotePlacementConstraints = [
                backdrop.topAnchor.constraint(equalTo: host.topAnchor),
                backdrop.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                backdrop.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                backdrop.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                panel.trailingAnchor.constraint(equalTo: host.safeAreaLayoutGuide.trailingAnchor, constant: -12),
                panel.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                panel.topAnchor.constraint(greaterThanOrEqualTo: host.safeAreaLayoutGuide.topAnchor, constant: 12),
                panel.bottomAnchor.constraint(lessThanOrEqualTo: host.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            ]
        }
        NSLayoutConstraint.activate(remotePlacementConstraints)
    }

    /// リモコンのパネルのドラッグのずらしを既定へ戻す。
    private func resetRemotePanelDragOffset() {
        remotePanelDragOffset = .zero
        remotePanelDragMode = nil
        if let panel = remotePanel {
            panel.transform = .identity
        }
    }

    /// リモコンのパネルのドラッグ。置き場所の決まりはそのままに、
    /// 変形でずらして動かす (決め直しのときに変形も合わせて掛け直す
    /// ため、置き直しと競合しない)。パネル全体が画面の安全領域に
    /// 収まる範囲でだけ動かす (従来の画面と同じ)。
    @objc private func handleRemotePanelPan(_ gesture: UIPanGestureRecognizer) {
        guard let panel = remotePanel, let host = panel.superview else { return }
        switch gesture.state {
        case .began:
            remotePanelDragStartOffset = remotePanelDragOffset
        case .changed:
            let translation = gesture.translation(in: host)
            let candidate = CGPoint(
                x: remotePanelDragStartOffset.x + translation.x,
                y: remotePanelDragStartOffset.y + translation.y)
            remotePanelDragOffset = clampedRemotePanelDragOffset(candidate, panel: panel, host: host)
            panel.transform = CGAffineTransform(
                translationX: remotePanelDragOffset.x,
                y: remotePanelDragOffset.y)
        default:
            break
        }
    }

    /// ドラッグのずらしを、パネル全体が画面の安全領域に収まる範囲へ
    /// 丸める。パネルの中心と大きさは変形に依らないため、そこから
    /// ずらしを足した先の枠を出して収める。
    private func clampedRemotePanelDragOffset(_ offset: CGPoint, panel: UIView, host: UIView) -> CGPoint {
        let size = panel.bounds.size
        guard size.width > 0, size.height > 0 else { return offset }
        let area = host.safeAreaLayoutGuide.layoutFrame
        let centerX = panel.center.x + offset.x
        let centerY = panel.center.y + offset.y
        let minCenterX = area.minX + size.width / 2
        let maxCenterX = area.maxX - size.width / 2
        let minCenterY = area.minY + size.height / 2
        let maxCenterY = area.maxY - size.height / 2
        let clampedCenterX = minCenterX <= maxCenterX
            ? min(max(centerX, minCenterX), maxCenterX) : area.midX
        let clampedCenterY = minCenterY <= maxCenterY
            ? min(max(centerY, minCenterY), maxCenterY) : area.midY
        return CGPoint(x: clampedCenterX - panel.center.x, y: clampedCenterY - panel.center.y)
    }

    /// リモコンのパネルを出す。データ放送が始まっていなくても出せる
    /// (開始はパネルの「データ」ボタンから行うため)。
    /// 縦向きなら映像の下に、横向きなら右端に出す (従来の画面と同じ)。
    @objc private func showRemotePanel() {
        let landscape = view.bounds.width > view.bounds.height
        presentRemotePanel(mode: landscape ? .rightEdge : .belowVideo)
    }

    /// 指定の置き場所でリモコンのパネルを出す。
    private func presentRemotePanel(mode: RemotePanelMode) {
        guard let backdrop = remoteBackdrop, let panel = remotePanel else { return }
        applyRemotePanelPlacement(host: view, mode: mode)
        updateRemotePanelState()
        backdrop.isHidden = false
        panel.isHidden = false
        backdrop.alpha = 0
        panel.alpha = 0
        UIView.animate(withDuration: 0.2) {
            backdrop.alpha = 1
            panel.alpha = 1
        }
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
    /// リモコンのパネルのドラッグのため、指が触れ始めた場所を控える。
    /// 他のしぐさについては、今までどおり受け付ける (従来の画面と同じ)。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === remotePanelPanGesture, let panel = remotePanel {
            remotePanelDragTouchStart = touch.location(in: panel)
        }
        return true
    }

    /// チャンネルパネルの左右スワイプのしぐさが成立するかどうか。
    /// 横方向の動きのときだけ成立させ、縦スクロールを遅らせない
    /// (従来の画面と同じ判定の仕方)。
    /// リモコンのパネルのドラッグについては、ボタンの上で始まった指は
    /// 成立させない (ボタンと、パネルの中身の滑らせに任せる)。
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let pan = gestureRecognizer as? UIPanGestureRecognizer,
           pan === remotePanelPanGesture {
            guard let panel = remotePanel,
                  let start = remotePanelDragTouchStart,
                  let hit = panel.hitTest(start, with: nil) else { return true }
            var view: UIView? = hit
            while let current = view, current !== panel {
                if current is UIControl { return false }
                view = current.superview
            }
            return true
        }
        if let pan = gestureRecognizer as? UIPanGestureRecognizer,
           pan === fullscreenSwipePan {
            // 全画面のスワイプ: 向きがはっきり勝つときだけ受ける
            // (通常表示の下向きは、小さい窓への引き下げが使う)。
            // 向きの判定は、速さが出ていれば速さ、無ければ移動量
            // で行う。速さだけを見ると、ゆっくり動き出す指は
            // 最初の一判定で落ちて、その触り全体が反応しなく
            // なる (実機で何度も試すことになっていた一因)。
            let velocity = pan.velocity(in: view)
            let translation = pan.translation(in: view)
            let useVelocity = abs(velocity.x) > 1 || abs(velocity.y) > 1
            let dx = useVelocity ? velocity.x : translation.x
            let dy = useVelocity ? velocity.y : translation.y
            if isFullscreen {
                return dy > 0 && dy > abs(dx) * 1.1
            }
            return dy < 0 && -dy > abs(dx) * 1.1
        }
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
    /// 映像の層が報告する映像の範囲を使う。
    /// まだ再生が始まっていないなどで取れないときは、映像の枠で
    /// 代用する。
    var miniPlayerPictureRect: CGRect {
        if let playerLayer, videoContentView.superview != nil {
            let rect = playerLayer.videoRect
            if rect.width > 1, rect.height > 1 {
                return videoContentView.convert(rect, to: view)
            }
        }
        return videoArea.frame
    }

    /// 全画面かどうか (この画面の中の状態で持つ)。
    var miniPlayerIsFullscreen: Bool { isFullscreen }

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
        applyControlsVisibility()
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

// MARK: - 小窓再生 (PiP) の受け口

extension LiveHLSPlayerViewController: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        pipInProgress = true
        // 小窓再生の間は撮影できないため、ボタンの出し分けも合わせる。
        updateCaptureButton()
    }

    func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        pipInProgress = false
        updateCaptureButton()
        // 小窓再生の最中に画面を離れていて、画面へ戻る形で終わら
        // なかった場合は、遅らせていた後片付けをここで行う
        // (録画と同じ扱い)。画面へ戻っていた場合は、戻す側で印を
        // 消してあるため、ここでは何もしない。
        if leftScreenDuringPiP {
            leftScreenDuringPiP = false
            Self.retainedForPiP = nil
            stopPlayback()
            commentSession?.stop()
            commentSession = nil
            commentOverlay.stop()
        }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        pipInProgress = false
        updateCaptureButton()
        messageLabel.text = "小窓再生を開始できませんでした。"
    }

    /// 小窓から画面へ戻す操作があったときの受け口。
    /// 画面がそのまま残っていればそのまま戻し、最中に離れて
    /// 画面の積み重ねから外れていた場合は、表示中のタブへ
    /// この画面を押し込んでから戻す (録画と同じ考え方)。
    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        if let navigation = navigationController, view.window != nil {
            // 別の画面に覆われていたら、この画面まで戻してから知らせる。
            if navigation.topViewController !== self {
                navigation.popToViewController(self, animated: false)
            }
            leftScreenDuringPiP = false
            Self.retainedForPiP = nil
            completionHandler(true)
            return
        }
        guard let navigation = topNavigationControllerForPiPRestore() else {
            completionHandler(false)
            return
        }
        leftScreenDuringPiP = false
        Self.retainedForPiP = nil
        navigation.pushViewController(self, animated: false)
        completionHandler(true)
    }

    /// 小窓から画面へ戻すときに、この画面を押し込む先。
    /// 表示中のタブの画面の積み重ねを使う (録画と同じ)。
    private func topNavigationControllerForPiPRestore() -> UINavigationController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        guard let root = window?.rootViewController else { return nil }
        if let tabBar = root as? MainTabBarController {
            return tabBar.selectedTabViewController
        }
        if let navigation = root as? UINavigationController {
            return navigation
        }
        return root.navigationController
    }
}

/// 映像の層 (AVPlayerLayer) を持つ土台のビュー。
/// 層は常にビューの大きさに合わせる。
final class PlayerLayerHostView: UIView {
    /// 表示中の映像の層。差し替えると、古い層は外れる。
    var playerLayer: AVPlayerLayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let playerLayer {
                layer.addSublayer(playerLayer)
                setNeedsLayout()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer?.frame = bounds
    }
}
