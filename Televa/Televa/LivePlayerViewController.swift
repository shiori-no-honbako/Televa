import UIKit

#if canImport(VLCKit)
import VLCKit
#endif

/// 生放送の再生画面。サーバーは MPEG-TS の流しっぱなし形式しか出していないため、
/// AVPlayer ではなく VLCKit で再生する。
/// VLCKit が組み込まれていないビルドでは、その旨を表示するだけになる。
final class LivePlayerViewController: UIViewController, PlaybackScreen {
    private let channel: LiveChannel
    private var audioOnly = false
    /// 再生を始めるときに決めた回線の区分。この再生の間は固定する
    /// (途中で回線が変わっても画質は変えない)。ただし、再生画面での
    /// 手動切り替え (モバイル回線向け画質) のときだけ、その場で変える。
    private var profile: PlaybackProfile
    /// 再生中の画質。初期値は設定のテレビ側の画質 (そのときの回線の区分の値)。
    private var quality: String
    /// 画質の切り替えが完了した時点で設定へ書き戻すための控え (録画再生と同じ)。
    private var pendingQualityWriteBack: String?

    /// 映像の枠。描画先と操作の重ね物を兄弟として持つ。
    private let videoArea = UIView()
    private let videoView = UIView()
    /// 映像の下辺に重ねる操作帯 (グラデーション + 放送中の番組の時刻)。
    private let bottomGradient = GradientView(direction: .bottom)
    private let controlsContainer = UIView()
    /// 操作ボタンは共通部品の波紋つきボタン (押したときの反応)。
    private let playPauseButton = RippleButton()
    private let liveTimeLabel = UILabel()
    /// 映像の下の情報欄 (Web 版パネルに相当)。
    private let scrollView = UIScrollView()
    private let logoImageView = UIImageView()
    private let channelNumberLabel = UILabel()
    private let infoTitleLabel = UILabel()
    private let statusLabel = UILabel()
    /// チャンネルの塊の2行目に出す NEXT の行 (共通部品
    /// NextProgramRowView。一覧のタイルと流れる条件は同一)。
    private let nextProgramRow = NextProgramRowView()
    // 画質・モバイル回線向け画質・音声のみ再生は、本家と同じく
    // 設定パネルの中だけに置くため、情報欄のボタンとしては持たない。
    private let messageLabel = NoticeLabel()
    private var videoHeightConstraint: NSLayoutConstraint?
    // MARK: 全画面 (再生画面の中の状態)
    /// 全画面表示中かどうか。全画面は別の画面へ移らず、この画面のまま
    /// 向きとレイアウトを切り替えて行う (映像の枠も、データ放送・
    /// コメント・字幕の重ね物も、置き場所を変えない)。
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
    /// 通常表示で映像の領域を画面の上端 (安全領域) へ固定する決まり。
    /// 全画面へ移るときに外し、画面いっぱいの決まりへ切り替える。
    private var videoAreaTopConstraint: NSLayoutConstraint?
    /// 全画面で映像の領域を画面いっぱいに広げる決まり (通常は無効)。
    private var videoAreaFullscreenConstraints: [NSLayoutConstraint] = []
    /// 全画面の上部帯 (グラデーション + 終了ボタン + 局名)。
    /// 全画面のときだけ出す。
    private let fsTopGradient = GradientView(direction: .top)
    private let fsTopBar = UIStackView()
    /// 映像の右上に重ねて出す時計 (時:分:秒のみ)。出す範囲は端末の
    /// 設定「再生画面の時計を表示する範囲」で決まる。生放送では
    /// 放送時の時刻と現在時刻が同じため、常に現在時刻を出す
    /// (同期設定の「元の放送時刻を再生位置に合わせて表示」は
    /// 録画側だけに効く)。出し入れは操作帯と一緒に透明度で行い、
    /// 映像の左上の「⌄」とそろえる (setControlsVisible)。
    private let clockLabel = UILabel()
    private var clockTimer: Timer?
    private let fsNameLabel = UILabel()
    private let fsExitButton = RippleButton()
    /// 映像の右下に重ねる全画面ボタン (Web 版と同じ置き場所のアイコン)。
    /// 全画面の間は、元へ戻すアイコンに変える。
    private let fullscreenEnterButton = RippleButton()
    /// 操作帯の設定ボタン (歯車)。再生中の設定パネルを開く。
    private let settingsButton = RippleButton()
    /// 操作帯の再起動ボタン。本家と同じく、右側のボタンの並びの
    /// 一番左に置く。
    private let restartButton = RippleButton()
    /// ライブ同期ボタン (Web 版の「ライブストリームを同期する」)。
    /// この形式 (MPEG-TS) はシークできないため、流れを繋ぎ直して
    /// 先端から再開する。再起動の隣に置く。
    private let liveSyncButton = RippleButton()
    /// 操作帯の撮影ボタン (カメラ)。フォークと同じく、切り替えの
    /// 並びの先頭に置く。撮影の本体は VideoCaptureController。
    private let captureButton = RippleButton()
    private let captureController = VideoCaptureController()
    /// 撮影の結果・失敗を伝える知らせ (映像の上に少しだけ出す)。
    private let captureNoticeView = UIView()
    private let captureNoticeLabel = UILabel()
    private var captureNoticeDismissWork: DispatchWorkItem?
    // MARK: 再生中の設定パネル
    /// 再生中の設定を集めたパネル (録画再生と共通の部品)。
    /// 縦向きの通常画面では画面の下に寄せて重ね (後ろは暗い覆いで
    /// 薄暗くし、映像は上に出たまま)、横向きの通常画面では映像の
    /// 下に固定 (映像は覆わない)、全画面では映像へ重ねて出す。
    /// 開いている間も再生は続く。
    private let settingsPanel = PlayerSettingsPanelView()
    private var settingsPanelOpen = false
    private var settingsPanelDockedConstraints: [NSLayoutConstraint] = []
    private var settingsPanelOverlayConstraints: [NSLayoutConstraint] = []
    /// 縦向きの通常画面で、画面の下に寄せて重ねる決まり (本家の
    /// スマホ縦の形)。高さは中身に合わせ、上限は画面の 55%。
    private var settingsPanelBottomConstraints: [NSLayoutConstraint] = []
    /// 下に寄せる出し方でのパネルの高さ (中身に合わせ、上限は
    /// 画面の 55%)。
    private var settingsPanelBottomHeightConstraint: NSLayoutConstraint?
    /// 縦向きで設定を開いたときに、後ろの画面を薄暗くする覆い
    /// (本家の設定カバーと同じ、黒の半透明)。押すと設定を閉じる。
    /// 他の置き方では出さない。
    private let settingsCoverView = UIView()
    private var settingsPanelDockedHeightConstraint: NSLayoutConstraint?
    private var settingsPanelOverlayHeightConstraint: NSLayoutConstraint?
    /// 重ねの出し方 (全画面では中央のカード) でのパネルの幅。
    private var settingsPanelOverlayWidthConstraint: NSLayoutConstraint?
    /// パネル類の上端の決まり。固定の出し方では設定パネルの下端に
    /// 付け、下寄せと全画面では映像の下端に付ける (設定が
    /// パネル類を押し下げないように)。
    private var panelTopPanelConstraints: [NSLayoutConstraint] = []
    private var panelTopVideoConstraints: [NSLayoutConstraint] = []
    /// いま有効な通常画面の置き方が下寄せかどうか。回転で画面の
    /// 縦横が替わったときに、置き直しが要るかどうかの判定に使う。
    private var settingsPanelBottomApplied = false
    /// L字画面のクロップの調整パネル。設定パネルと同じ場所へ重ねて
    /// 出し、枠も設定パネル側の決まりに合わせる (下寄せのときも
    /// 同じ枠に重なって付いてくる)。
    private let cropPanel = LShapedScreenCropPanelView()
    private var cropPanelOpen = false
    /// リモコンの浮きボタンの下端の決まり。通常画面では情報欄の
    /// タブの上、全画面では操作の帯の上の右下で入れ替える。
    private var remoteButtonBottomNormalConstraint: NSLayoutConstraint?
    private var remoteButtonBottomFullscreenConstraint: NSLayoutConstraint?
    /// 全画面のまま画面を離れたときに、向きを戻す要求を出す先の控え。
    private weak var fullscreenWindowScene: UIWindowScene?
    /// 操作帯の出し入れ (録画再生と同じ作り)。
    private var controlsVisible = true
    private var hideTimer: Timer?
    /// フォアグラウンドへ戻った合図の受け口 (消去タイマーの仕掛け直し用)。
    private var foregroundObserver: NSObjectProtocol?
    /// 小さい窓へ移る「⌄」ボタン。映像の左上に重ねて出し、操作帯と
    /// 一緒に透明度で出し入れする (録画再生と同じ置き場所・扱い)。
    /// 小さい窓への受け口が無い開き方 (入れ物を介さない押し込み)
    /// では出さない。
    private let minimizeOverlayButton = UIButton(type: .system)
    /// 常駐の入れ物 (ミニプレーヤー) へ、再生・一時停止の状態が
    /// 変わったことを知らせるための受け口 (録画再生と同じ)。
    var miniPlayerPlayStateDidChange: (() -> Void)?
    /// 常駐の入れ物へ、小さい窓への切り替えを頼むための受け口。
    /// 入れ物側が用意する。「⌄」が押されたときに呼ぶ。
    var miniPlayerMinimizeRequested: (() -> Void)? {
        didSet { refreshMinimizeOverlayButton() }
    }
    /// 小さい窓の間かどうか。入れ物側が切り替えのたびに知らせる。
    var miniPlayerIsMiniAppearance = false
    /// 小さい窓へ移るときに隠した情報欄の元の出し分けの控え。
    private var miniPlayerOverlayHiddenStates: [(view: UIView, wasHidden: Bool)] = []

#if canImport(VLCKit)
    private var vlcPlayer: VLCMediaPlayer?
    /// VLCKit の状態の知らせの受け口 (プレイヤーごとに作る)。
    /// delegate は弱い参照のため、画面側で保持する。受け口が送り主の
    /// プレイヤーを控えていて、知らせはそこで照合してから扱う。
    private var vlcStateRelay: VLCStateRelay?
    /// 割り込み (通話など) が始まったときに再生中だったかどうか。
    /// 割り込みが終わったときの再開の判定に使う。
    private var streamInterruptedWhilePlaying = false
    /// 小窓再生 (PiP) の描き先と受け口。プレイヤーを作るたびに
    /// 用意し、後片付けで破棄する。
    private var vlcPiPDrawable: VLCPiPDrawable?
#endif
    /// 小窓再生の最中 (開始の合図から終了の合図まで) かどうか。
    private var pipInProgress = false
    /// 小窓再生の最中に画面を離れたかどうか。この場合は、再生を
    /// 壊さないよう、後片付けを小窓再生が終わるまで遅らせる
    /// (生放送 HLS の画面と同じ扱い)。
    private var leftScreenDuringPiP = false
    /// 小窓再生の最中に画面を離れた再生画面を、小窓再生が終わる
    /// まで保持しておく控え。
    private static var retainedForPiP: LivePlayerViewController?
    private var nowPlayingBegun = false
    /// 開始の見張り (録画側と同じ作り)。再生が始まったら止める。
    private var startWatchdog: Timer?
    private var didStartPlaying = false
    /// 放送の受信が止まったときの、自動のつなぎ直しの控え。
    /// 回数と間隔に上限を設け、再生が始まったら回数を消す。
    /// 止める・作り直す操作では stopStream 側で予約を取り消す。
    private var liveReconnectAttempts = 0
    private var liveReconnectWorkItem: DispatchWorkItem?
    /// 「止まった」の直前が一時停止だったかどうか。利用者が
    /// 止めている間に流れが切れても、勝手につなぎ直さないために使う。
    private var liveWasPausedBeforeStop = false
    private static let liveReconnectMaxAttempts = 3
    private static let liveReconnectDelay: TimeInterval = 5
    /// 配信の開始の世代。開始の用意 (中継の URL の解決) が非同期の
    /// ため、遅れて届いた用意が、新しい開始や停止より後から効かない
    /// ようにするために使う。
    private var streamStartGeneration = 0
    /// 開始の用意 (中継の URL の解決) を待っている間かどうか。
    private var streamStartInFlight = false
    /// 開始の用意を待つ間に、止める操作があったかどうか。画質の
    /// 切り替えなどは「開始してから止める」順で書かれているため、
    /// 開始が非同期になると、止める操作が再生部品の用意より先に
    /// 来ることがある。その場合は印を残し、開始のときに再生を
    /// 始めず、止めたままにするために使う。
    private var pendingStreamStartPause = false
    /// 開始の用意を待っている間の知らせ文。
    private static let startLoadingMessage = "読み込んでいます…"

    // MARK: - 字幕 (生放送)
    /// 字幕の本体 (録画と同じ部品)。生放送では、流れの中の時刻印の差を
    /// 再生位置に読み替えて蓄える (AribCaption.swift の ingestLivePackets)。
    private let captionEngine = CaptionDisplayEngine()
    /// 字幕の重ね物。映像の枠 (videoArea) の中に入れ、全画面でも
    /// 置き場所は変えず、枠が広がるのに合わせて広がる
    /// (データ放送の重ね合わせと同じ扱い)。
    private let captionOverlayView = CaptionOverlayView()
    /// 字幕表示のオン/オフ (操作帯の中。録画と同じ置き場所・同じ設定)。
    private let captionButton = RippleButton()
    /// 字幕の更新タイマー (0.25秒ごと)。再生部品の時計に合わせて字幕の
    /// 絵を進める。
    private var captionTimer: Timer?
    /// 字幕の位置合わせの基準 (この接続での最初の映像の時刻印)。
    /// 接続が替わって基準が変わったら、蓄えを作り直す。
    private var liveCaptionBasePTS: Int64?
    /// 字幕の時刻合わせの補正 (秒)。実機の確認でずれが無いことが
    /// 分かったため、0 のままで確定。
    private static let liveCaptionTimeOffset = 0.0

    // MARK: - パネル (番組情報/チャンネル/コメント/Twitter) と実況コメント
    /// パネルのタブ (本家と同じ4つ。値は利用者設定の保存名と同じ)。
    private enum PanelTab: String {
        case program = "Program"
        case channel = "Channel"
        case comment = "Comment"
        case twitter = "Twitter"
    }
    private var selectedPanelTab: PanelTab = .program
    /// この画面に実物があるタブ (本家の並び順どおり)。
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
    /// シートとしての提示はやめた (PlayerPanelContainerView の頭書き
    /// 参照)。普段は隠れている。
    private let panelContainer = PlayerPanelContainerView()
    /// 引き継いだパネルのシートを初回だけ自動で開くための印
    /// (録画側と同じ扱い)。
    private var didOpenInitialPanel = false
    /// Twitter パネルの中身 (録画側と共用の部品)。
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
    /// 一覧の左右スワイプで分類を切り替えるためのしぐさ (生放送一覧と
    /// 同じ考え方で、横の動きだけを拾う)。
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
    /// 一覧が新しいコメントへ追随するかどうか (手で遡っている間は切る)。
    private var commentFollow = true
    /// 実況コメントの土台 (2本の窓口の管理)。
    private var commentSession: LiveCommentSession?
    /// コメントを映像の上に流す重ね物 (録画と同じ描き手)。
    /// 映像の領域の中に置いたまま動かさず、全画面でも同じ場所で
    /// 流れ続ける。
    private let commentOverlay = JikkyoCommentOverlayView()
    /// コメント表示のオン/オフ (操作帯の中。録画と同じ置き場所・設定)。
    private let commentButton = RippleButton()
    /// 流れる表示の仮想の時計 (秒)。再生中だけ進む (止まっている間は
    /// コメントも止めるため)。liveCommentNow() で読む。
    private var liveCommentClockOffset: Double = 0
    private var liveCommentClockStart: Date?
    /// 流れる表示を遅らせる量 (秒)。映像の溜めの量 (低遅延の設定で
    /// 変わる) から startStream で決める。
    private var liveCommentDelaySeconds: Double = 4

    // MARK: - データ放送 (重ね合わせ)
    /// リモコンの浮きボタン (情報欄の右下に浮かせ、押すとリモコンの
    /// パネルが出る。Web 版の浮きボタンと同じ置き場所)。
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
    /// リモコンのパネル (Web 版と同じ顔ぶれ) と、その後ろの幕。
    /// 置き場所は出すたびに決める (通常画面では映像の下、全画面では
    /// 右端) ため、置き場所の決まりは控えに分けて付け替える。
    private var remoteBackdrop: UIView?
    private var remotePanel: UIView?
    private var remotePlacementConstraints: [NSLayoutConstraint] = []
    /// リモコンのパネルをドラッグで動かした量 (置き場所の決まりからの
    /// ずらし)。置き場所の種類が替わるか、全画面の入り抜けか、回転で
    /// 既定へ戻す。同じ種類のまま閉じて開き直したときは保つ。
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
    /// (Web 版の使えない間の見せ方と同じ)。
    private var remoteDimmableViews: [UIView] = []
    /// 重ね合わせを映像の領域へ固定する決まり (制約) の控え。
    /// 止めるときに外すために持つ (置き場所自体は変えない)。
    private var bmlConstraints: [NSLayoutConstraint] = []

    init(channel: LiveChannel) {
        self.channel = channel
        // 回線の区分はこの時点で決める。手動切り替えの記憶があればそれを
        // 優先し、無ければ現在の回線から決める (Web 版の優先順位と同じ)。
        // 画質はテレビ側のその区分の値から始める。
        let profile = SettingsStore.shared.initialPlaybackProfile()
        self.profile = profile
        self.quality = SettingsStore.shared.streamingQuality(media: .tv, profile: profile)
        super.init(nibName: nil, bundle: nil)
        title = channel.name
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // 全画面の間だけ横向きに寄せる (別の画面へ移らないため、この画面
    // 自身が向きを申告する)。全画面でないときは今までどおり制限しない。
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        isFullscreen ? .landscape : super.supportedInterfaceOrientations
    }

    // 全画面の間は、操作類が消えているときだけステータスバーも隠す
    // (以前の全画面の画面と同じ扱い)。
    override var prefersStatusBarHidden: Bool {
        isFullscreen ? !controlsVisible : super.prefersStatusBarHidden
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        isFullscreen || super.prefersHomeIndicatorAutoHidden
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 再生は常に1つだけにそろえるのは、開く側 (常駐の入れ物が
        // 前の再生を片付けてから出す) が担う。この画面自身が
        // 入れ物の中で開かれる場合もあるため、ここでは片付けない。
        view.backgroundColor = AppPalette.background
        // 生放送の文字スーパーは、字幕の設定のテレビ側の項目に従う
        // (Web 版の生放送の扱いと同じ)。
        captionEngine.useTVSuperimposeSetting = true
        // パネルのタブは、前回開いていたものを引き継ぐ (利用者設定)。
        selectedPanelTab = PanelTab(
            rawValue: SyncedSettingsStore.shared.current.tvPanelActiveTab) ?? .program
        buildLayout()
        applyCaptionDisplayState()
        // 出し分けで隠れているパネルが引き継がれていたら、番組情報に
        // 倒す。引き継いだパネルは、画面が出た直後に初回だけ
        // 開く (viewDidAppear)。
        refreshPanelCards()
        // 実況コメントの流れる表示の用意 (録画と同じ描き手・同じ設定)。
        commentOverlay.positionProvider = { [weak self] in self?.liveCommentNow() ?? 0 }
        let synced = SyncedSettingsStore.shared.current
        commentOverlay.displayOpacity = SettingsStore.shared.commentOpacity
        commentOverlay.speedRate = synced.commentSpeedRate
        commentOverlay.fontSizeReference = synced.commentFontSize
        commentOverlay.unlimited = SettingsStore.shared.showCommentsUnlimited
        commentOverlay.setDisplayEnabled(SettingsStore.shared.showComments && !audioOnly)
        commentOverlay.start()
        // フォアグラウンドへ戻ったときも、消去タイマーを仕掛け直す
        // (ロック画面やコントロールセンターで操作して戻った場合は、
        // 画面の出入りの合図が来ないため。録画再生と同じ)。
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.scheduleHideControls()
            // 小窓再生の最中に戻ってきたら、映像を画面の中へ戻す。
            self.restorePiPToInlineIfNeeded()
        }
        startStream()
        // 実況コメントの接続は、画面が開ききってから始める
        // (startCommentSession は viewDidAppear 側。開く処理の最中に
        // 接続や一覧の更新が重なると、落ちる原因になりうるため)。
    }

    /// 実況コメントの接続を始めたかどうか (1回だけ始める)。
    private var commentSessionStarted = false
    /// 画面を離れるときに再生とコメント接続を止めたかどうか。
    /// 戻ってきたときに再開するために使う。
    private var stoppedOnDisappear = false
    /// 離れる直前に再生中だったかどうか。戻ってきたときに、止めて
    /// いた場合は作り直したあとも止めたままにするため。
    private var wasPlayingBeforeStop = true

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if stoppedOnDisappear {
            // 上に重ねた画面 (ミュート設定など) から戻ってきたときは、
            // 離れるときに止めた再生と実況コメントを再開する。
            // コメントの接続は、止めた側を使い回さず新しく張り直す
            // (止めた側に残っている張り直しの予約と重ならないため)。
            stoppedOnDisappear = false
            commentOverlay.start()
            startStream()
            if !wasPlayingBeforeStop {
                pauseStream()
            }
            startCommentSession()
            return
        }
        // 引き継いだパネル (番組情報以外) は、初回だけシートで開く
        // (従来はタブが選択済みの状態で開いていた分の置き換え。
        // 録画側と同じ扱い)。全画面のときは開かない。
        if !didOpenInitialPanel {
            didOpenInitialPanel = true
            if selectedPanelTab != .program, openPanel == nil, !isFullscreen {
                applyPanelTab(selectedPanelTab, save: false)
            }
        }
        guard !commentSessionStarted else { return }
        commentSessionStarted = true
        startCommentSession()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 上の題名バー (ナビゲーションバー) は出さない (録画再生と
        // 同じ)。チャンネル名は下の番組情報にも出ているため重複に
        // なる。戻る・小さくする手段は、映像の左上の「⌄」にそろえる。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // 小窓再生の最中に離れて、再生を続けたまま戻ってきた
        // 場合は、離れた扱いの印と保持の控えだけ消す (再生は
        // 止めていないため、作り直しは要らない)。
        if leftScreenDuringPiP {
            leftScreenDuringPiP = false
            Self.retainedForPiP = nil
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
        // 別の画面から戻ってきたとき用に、消去タイマーを仕掛け直す
        // (録画再生と同じ。再生中でなければ判定で仕掛けられない)。
        scheduleHideControls()
        // 設定でデータ放送機能のオン/オフが変わっていたら、入り口の
        // 出し分けと実行中の重ね合わせに反映する。
        refreshDataBroadcastAvailability()
        // パネルのカードの出し分けを、設定の変更に追いつかせる。
        // 選択中のパネルが隠れたら、表示も番組情報に倒す。
        let selectedBeforeRefresh = selectedPanelTab
        refreshPanelCards()
        if selectedPanelTab != selectedBeforeRefresh {
            applyPanelTab(selectedPanelTab, save: false)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 隠していた題名バーを戻す (この画面の間だけ隠しているため。
        // 押し込んだ先の画面では戻るボタンが要る。録画再生と同じ)。
        navigationController?.setNavigationBarHidden(false, animated: animated)
        hideTimer?.invalidate()
        hideTimer = nil
        // 全画面のまま離れる場合は、向きを戻す要求の出し先を控えておく
        // (離れた後はこの画面の窓が無くなるため)。
        if isFullscreen {
            fullscreenWindowScene = view.window?.windowScene
        }
        // 再生を止めるのは、離れることが確定してから viewDidDisappear で
        // 行う (下のコメント参照)。ここでは軽い片付けだけ行う。
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // 全画面のまま画面を離れたときは、全画面へ入るときに出した
        // 横向きへの要求が残り続けるため、端末の向きへ戻す要求を出す
        // (全画面を閉じて離れる場合は、閉じる側ですでに済んでいる)。
        if isFullscreen {
            isFullscreen = false
            // 設定パネルの置き方とリモコンの浮きボタンの下端も、
            // 通常画面の形へ戻しておく。
            applySettingsPanelPlacement()
            remoteButtonBottomFullscreenConstraint?.isActive = false
            remoteButtonBottomNormalConstraint?.isActive = true
            navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            restoreOrientation(on: fullscreenWindowScene)
            fullscreenWindowScene = nil
        }
        // 離れることが確定してから止める。以前は viewWillDisappear
        // (切り替わりの先頭) で止めていて、VLC を止める呼び出しが先頭で
        // 走るため切り替わりごと固まり、スワイプを途中でやめた場合でも
        // 止まってしまっていた (録画再生と同じ直し)。
        hideRemotePanelImmediately()
        stopDataBroadcast()
        // 小窓再生の最中に離れた場合は、再生と実況コメントを
        // 止めずに画面を保持する (生放送 HLS の画面と同じ扱い)。
        // 小窓が戻す操作なしに終わったら、その時点で片付ける。
        if pipInProgress {
            leftScreenDuringPiP = true
            Self.retainedForPiP = self
            return
        }
        // 戻ってきたときに再開できるよう、止めることと、再生中だった
        // かどうかを控えておく。
        stoppedOnDisappear = true
#if canImport(VLCKit)
        wasPlayingBeforeStop = vlcPlayer?.isPlaying ?? false
#else
        wasPlayingBeforeStop = false
#endif
        // 実況コメントの接続と流れる表示も止める。
        commentSession?.stop()
        commentOverlay.stop()
        stopStream()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 映像の高さ: 幅なりの 16:9 が下の領域の最低限 (タブ 50pt +
        // パネル 120pt) を残して収まるならそのまま、収まらない
        // (主に横向き) なら収まる高さまで縮める。
        // 映像は VLC 側で全体が収まるように描かれるため、切れることはない。
        // 全画面の間は高さの決まり自体を外しているため、ここでは触らない。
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
        // 全画面で設定パネルを開いている間は、高さの上限 (画面の
        // 55%) を画面の大きさに追いつかせる (回転で高さが変わるため)。
        if isFullscreen, settingsPanelOpen,
           let heightConstraint = settingsPanelOverlayHeightConstraint {
            let target = min(panelContentHeight, view.bounds.height * 0.55)
            if abs(heightConstraint.constant - target) > 0.5 {
                heightConstraint.constant = target
            }
        }
        // 全画面でないときに縦向きと横向きを行き来したら、設定
        // パネルの置き方 (下寄せ/固定) も画面の形に合わせて
        // 決め直す。開いている間だけが対象 (閉じている間は、次に
        // 開くときに決め直される)。
        if !isFullscreen, settingsPanelOpen,
           settingsPanelUsesBottomPlacement != settingsPanelBottomApplied {
            applySettingsPanelPlacement()
        }
        // クロップの変形は枠の大きさで決まるため、配置のたびに
        // 掛け直す (回転や全画面の切り替えで大きさが変わるため)。
        applyCropTransform()
        // 画面の大きさが変わったら (回転)、リモコンのパネルの
        // ドラッグのずらしは既定へ戻す。
        if view.bounds.size != remotePanelLayoutSize {
            remotePanelLayoutSize = view.bounds.size
            if remotePanelDragOffset != .zero {
                resetRemotePanelDragOffset()
            }
        }
    }

    private func buildLayout() {
        // MARK: 映像まわり (映像 + 下辺に重ねる操作帯)
        videoArea.backgroundColor = .black
        videoArea.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoArea)

        videoView.backgroundColor = .black
        videoView.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(videoView)
        // 映像をタップしたら操作帯を出し入れする (Web 版と同じ作り)。
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleControls))
        videoView.addGestureRecognizer(tap)
        // 全画面のスワイプ (上へ引くと全画面、全画面で下へ引くと戻る)。
        fullscreenSwipePan.addTarget(self, action: #selector(handleFullscreenSwipe(_:)))
        fullscreenSwipePan.delegate = self
        fullscreenSwipePan.maximumNumberOfTouches = 1
        videoView.addGestureRecognizer(fullscreenSwipePan)

        // 再生・一時停止は下の帯から出し、映像の真ん中に置く
        // (本家 Web 版の中央の並びと同じ置き場所。生放送には少し戻る/
        // 少し進むの土台が無いため、真ん中に置くのはこの1つだけ)。
        // 絵は 36、当たり判定は 64x64。
        playPauseButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_pause", pointSize: 36, fallbackSystemName: "pause.fill"),
            for: .normal
        )
        playPauseButton.tintColor = .white
        playPauseButton.addTarget(self, action: #selector(togglePlayPause), for: .touchUpInside)
        playPauseButton.translatesAutoresizingMaskIntoConstraints = false

        // 操作帯には、放送中の番組の時刻 (左) と字幕・コメントの
        // 切り替え (右) を置く (Web 版の操作帯の並びに相当。
        // 字幕・コメントのボタンは録画と同じ顔ぶれ)。
        liveTimeLabel.text = channel.program_present.map { programTimeText($0) } ?? ""
        liveTimeLabel.textColor = AppPalette.text
        liveTimeLabel.font = .scaledSystemFont(ofSize: 13, weight: .medium)
        // 時刻は常に全文を出す。狭い画面ではボタンの箱の幅の方が
        // 譲る (録画の操作帯と同じ決まり)。
        liveTimeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        captionButton.addTarget(self, action: #selector(toggleCaptions), for: .touchUpInside)
        updateCaptionButton()
        commentButton.addTarget(self, action: #selector(toggleComments), for: .touchUpInside)
        updateCommentButton()
        // 全画面ボタンは、Web 版と同じく映像の右下 (操作帯の右端) に
        // 重ねるアイコンボタンにする。全画面の間は元へ戻すアイコンに
        // 変える (updateFullscreenEnterButton)。
        fullscreenEnterButton.addTarget(self, action: #selector(toggleFullscreen), for: .touchUpInside)
        updateFullscreenEnterButton()
        // 設定ボタン (歯車)。再生中の設定パネルを開く。
        settingsButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_setting", pointSize: 24,
                                        fallbackSystemName: "gearshape.fill"),
            for: .normal)
        settingsButton.tintColor = .white
        settingsButton.accessibilityLabel = "再生中の設定"
        settingsButton.addTarget(self, action: #selector(toggleSettingsPanel), for: .touchUpInside)
        // 再起動ボタン。本家 (PlayerController) は右側のボタンの
        // 並びの一番左へ足しているため、アプリでも並びの先頭に置く。
        restartButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_player_restart", pointSize: 24,
                                        fallbackSystemName: "arrow.clockwise"),
            for: .normal)
        restartButton.tintColor = .white
        restartButton.accessibilityLabel = "プレイヤーを再起動"
        restartButton.addTarget(self, action: #selector(restartPlayer), for: .touchUpInside)
        // ライブ同期ボタン。再起動の隣に置く (役割は、先端へ飛ぶこと)。
        liveSyncButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_player_live_sync", pointSize: 24,
                                        fallbackSystemName: "forward.end.fill"),
            for: .normal)
        liveSyncButton.tintColor = .white
        liveSyncButton.accessibilityLabel = "ライブ同期"
        liveSyncButton.addTarget(self, action: #selector(syncToLiveEdge), for: .touchUpInside)
        // 操作帯のボタンの箱は、本家 (DPlayer) と同じ 40pt 四方に
        // する (当たり判定もこの箱が担う)。絵は右側のボタン群の
        // 寸法 (24pt 相当) で各ボタンに設定する。箱同士の間隔は
        // 本家と同じく置かない (並び側の spacing 0)。
        // 狭い画面で時刻表示と場所を取り合うときは、時刻を潰さず
        // 箱の幅だけが譲るようにしておく (録画の操作帯と同じ決まり。
        // 通常は 40 のまま)。
        for button in [restartButton, liveSyncButton, captureButton, captionButton,
                       commentButton, settingsButton, fullscreenEnterButton] {
            let width = button.widthAnchor.constraint(equalToConstant: 40)
            width.priority = .defaultHigh
            width.isActive = true
            button.heightAnchor.constraint(equalToConstant: 40).isActive = true
        }
        // 撮影ボタン (カメラ)。切り替えの並びの先頭に置く。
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
        // 撮影の知らせの置き場所 (映像の上端寄り、操作の邪魔をしない)。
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
        let controlsRow = UIStackView(arrangedSubviews: [liveTimeLabel, UIView(), restartButton, liveSyncButton, captureButton, captionButton, commentButton, settingsButton, fullscreenEnterButton])
        controlsRow.axis = .horizontal
        // 本家はボタンの箱 (40pt) がそのまま並んで間隔を決める
        // ため、並び自体の間隔は置かない。
        controlsRow.spacing = 0
        controlsRow.alignment = .center
        controlsRow.translatesAutoresizingMaskIntoConstraints = false

        bottomGradient.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(bottomGradient)
        controlsContainer.translatesAutoresizingMaskIntoConstraints = false
        controlsContainer.addSubview(controlsRow)
        videoArea.addSubview(controlsContainer)
        // 真ん中の再生・一時停止は操作帯より上に置く (映像が低いときでも
        // 帯に触れて押せなくならないように)。
        videoArea.addSubview(playPauseButton)

        // 字幕の重ね物 (映像の上に重ねる。操作は受けない)。
        // 置き場所は変えないため、決まりは最初から有効にするだけ
        // (全画面では領域が広がるのに合わせて、そのまま広がる)。
        captionOverlayView.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(captionOverlayView)
        NSLayoutConstraint.activate([
            captionOverlayView.topAnchor.constraint(equalTo: videoArea.topAnchor),
            captionOverlayView.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            captionOverlayView.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            captionOverlayView.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
        ])

        // 実況コメントの流れる表示の重ね物 (映像の上に重ねる。
        // 操作は受けない)。字幕より下に置く (字幕が一番上)。
        commentOverlay.translatesAutoresizingMaskIntoConstraints = false
        videoArea.addSubview(commentOverlay)
        NSLayoutConstraint.activate([
            commentOverlay.topAnchor.constraint(equalTo: videoArea.topAnchor),
            commentOverlay.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            commentOverlay.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            commentOverlay.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
        ])
        // 字幕をコメントより上に戻す (この後ろに足した分だけ)。
        videoArea.bringSubviewToFront(captionOverlayView)

        // 全画面の上部帯 (終了ボタン + 局名)。全画面のときだけ出し、
        // 操作帯と一緒に透明度で出し入れする (setControlsVisible)。
        // 映像の領域の中で一番上に置く。
        fsExitButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)),
            for: .normal
        )
        fsExitButton.tintColor = .white
        fsExitButton.addTarget(self, action: #selector(exitFullscreen), for: .touchUpInside)
        fsExitButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            fsExitButton.widthAnchor.constraint(equalToConstant: 44),
            fsExitButton.heightAnchor.constraint(equalToConstant: 44),
        ])
        fsNameLabel.text = channel.name
        fsNameLabel.textColor = .white
        fsNameLabel.font = .scaledSystemFont(ofSize: 16, weight: .bold)
        fsNameLabel.numberOfLines = 1
        fsNameLabel.lineBreakMode = .byTruncatingTail
        fsNameLabel.shadowColor = UIColor.black.withAlphaComponent(0.6)
        fsNameLabel.shadowOffset = CGSize(width: 0, height: 1)
        fsTopGradient.translatesAutoresizingMaskIntoConstraints = false
        fsTopGradient.isHidden = true
        videoArea.addSubview(fsTopGradient)
        fsTopBar.axis = .horizontal
        fsTopBar.spacing = 12
        fsTopBar.alignment = .center
        fsTopBar.addArrangedSubview(fsExitButton)
        fsTopBar.addArrangedSubview(fsNameLabel)
        fsTopBar.translatesAutoresizingMaskIntoConstraints = false
        fsTopBar.isHidden = true
        videoArea.addSubview(fsTopBar)
        NSLayoutConstraint.activate([
            fsTopGradient.topAnchor.constraint(equalTo: videoArea.topAnchor),
            fsTopGradient.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            fsTopGradient.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
            fsTopGradient.heightAnchor.constraint(equalToConstant: 66),
            fsTopBar.topAnchor.constraint(equalTo: videoArea.safeAreaLayoutGuide.topAnchor, constant: 8),
            fsTopBar.leadingAnchor.constraint(equalTo: videoArea.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            fsTopBar.trailingAnchor.constraint(equalTo: videoArea.safeAreaLayoutGuide.trailingAnchor, constant: -12),
        ])

        // 小さい窓へ移る「⌄」ボタン。映像の左上に重ねて出す
        // (録画再生と同じ)。操作帯と一緒に透明度で出し入れし、
        // 小さい窓への受け口が無い開き方では出さない (出し分けは
        // refreshMinimizeOverlayButton)。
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

        // 時計は映像の右上に重ねて出す (操作の帯には入れない)。
        // 左上の「⌄」と高さをそろえ、出し入れも操作帯と一緒に
        // 透明度で行う (setControlsVisible)。文字の大きさと色は、
        // 帯の左端の番組時刻とそろえる。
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
        // 1秒ごとに表示を合わせる。
        updateClockLabel()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.updateClockLabel()
        }

        // MARK: 映像の下の情報欄 (Web 版パネル)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.backgroundColor = AppPalette.background
        view.addSubview(scrollView)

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
        // 以前は情報欄の先頭に独立した大きな行 (ロゴ 58x32 +
        // Ch 番号 16.5pt + 局名 18pt) だったが、録画側にそろえて
        // 題名の下の小さな行にした (2026-11-28 の決定)。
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

        // 放送中の番組の時刻は、操作の帯の左に出している
        // (局の並びの2行目は NEXT の行にした)。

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

        // 勢い・視聴数: 12.5pt、色は text-darken-1。
        var statusParts: [String] = []
        statusParts.append("勢い: \(channel.jikkyo_force.map(String.init) ?? "--") コメ/分")
        statusParts.append("視聴数: \(channel.viewer_count.map(String.init) ?? "--")")
        statusLabel.text = statusParts.joined(separator: "　")
        statusLabel.textColor = AppPalette.metaText
        statusLabel.font = .scaledSystemFont(ofSize: 12.5)
        statusLabel.numberOfLines = 0

        // 画質・モバイル回線向け画質・音声のみ再生は、本家と同じく
        // 設定パネル (歯車) の中だけに置き、情報欄にはボタンを出さない
        // (パネル側の行は buildSettingsPanelRows に同じ受け口がある)。

        // データ放送の重ね合わせ。入り口は情報欄の右下に浮かせた丸ボタン
        // (Web 版の浮きボタンと同じ: 48x48 の円、地は panel、余白 16)。
        // 押すとリモコンのパネルが出る。データ放送の開始はパネルの
        // 「データ」ボタンから行う (テレビで dボタンを押して開くのと
        // 同じ入り口)。パネル本体は buildRemotePanel() で作る。
        // データ放送は素のサーバーの機能なので、改造版サーバーの
        // 機能のトグルの対象にはしない。ただし設定 (設定 → データ放送)
        // でデータ放送機能がオフのときは、入り口自体を出さない。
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

        let infoStack = UIStackView(arrangedSubviews: [
            messageLabel, infoTitleLabel, broadcasterRow, statusLabel,
        ])
        infoStack.axis = .vertical
        infoStack.spacing = 12
        infoStack.isLayoutMarginsRelativeArrangement = true
        infoStack.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        // 並びは録画側と同じ考え方 (題名 → 局の並び (NEXT はその
        // 塊の中) → 勢い・視聴数 → パネルのカード)。情報欄に
        // 操作ボタンの行は置かない (画質などは設定パネルの中だけ、
        // という既存の決まりのまま)。
        infoStack.setCustomSpacing(10, after: infoTitleLabel)
        infoStack.setCustomSpacing(12, after: broadcasterRow)
        infoStack.setCustomSpacing(16, after: statusLabel)
        scrollView.addSubview(infoStack)

        // 映像の高さは viewDidLayoutSubviews で決める (16:9 と画面に収まる高さの小さい方)。
        let heightConstraint = videoArea.heightAnchor.constraint(equalToConstant: 200)
        videoHeightConstraint = heightConstraint

        // 映像の枠は置き場所を変えないため、決まりは最初から
        // 有効にするだけ (全画面では領域が広がるのに合わせて広がる)。
        NSLayoutConstraint.activate([
            videoView.topAnchor.constraint(equalTo: videoArea.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            videoView.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
        ])

        // MARK: パネルのカードと、チャンネル/コメントのパネル
        // チャンネル/コメント/Twitter のパネルは、番組情報の下の
        // カードからシートで開く形にしたため、通常はどの画面にも
        // 足さず、シートを開くときに中身として移す (録画側と同じ)。
        buildChannelPanel()
        buildCommentPanel()
        // Twitter パネルの中身 (録画側と共用の部品)。お知らせはこの
        // 画面のメッセージ表示へつなぐ。局タグの初期値のため、
        // 文脈には今のチャンネル名を渡す。
        twitterPanel.translatesAutoresizingMaskIntoConstraints = false
        twitterPanel.context = TwitterPanelView.Context(channelName: channel.name)
        twitterPanel.onNotice = { [weak self] text in
            self?.messageLabel.text = text
        }
        // 番組情報 (土台) の末尾に、パネルの入り口のカードを置く。
        buildPanelCarousel()
        infoStack.addArrangedSubview(panelCarousel)

        // 縦向きで設定を開いたときに後ろを薄暗くする覆い。設定
        // パネルより先に足し、パネルの下に重なるようにする。
        // 最初は隠しておき、下寄せの置き方で開いたときだけ出す。
        settingsCoverView.backgroundColor = UIColor(white: 0, alpha: 0.5)
        settingsCoverView.translatesAutoresizingMaskIntoConstraints = false
        settingsCoverView.isHidden = true
        settingsCoverView.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(settingsCoverTapped)))
        view.addSubview(settingsCoverView)
        NSLayoutConstraint.activate([
            settingsCoverView.topAnchor.constraint(equalTo: view.topAnchor),
            settingsCoverView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            settingsCoverView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            settingsCoverView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        // 再生中の設定パネル。リモコンの部品よりは下、パネル類よりは
        // 上に出るよう、この時点で画面へ足す。置き場所は3通り
        // (横向きの通常画面では映像の下へ固定、縦向きの通常画面では
        // 画面の下に寄せて重ね、全画面では映像へ重ねる浮き箱) を
        // 控えに持ち、開閉と画面の形に合わせて入れ替える
        // (applySettingsPanelPlacement)。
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
        let dockedHeight = settingsPanel.heightAnchor.constraint(equalToConstant: 0)
        settingsPanelDockedHeightConstraint = dockedHeight
        settingsPanelDockedConstraints = [
            settingsPanel.topAnchor.constraint(equalTo: videoArea.bottomAnchor),
            settingsPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            settingsPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dockedHeight,
        ]
        let overlayHeight = settingsPanel.heightAnchor.constraint(equalToConstant: 0)
        settingsPanelOverlayHeightConstraint = overlayHeight
        let overlayWidth = settingsPanel.widthAnchor.constraint(equalToConstant: 320)
        settingsPanelOverlayWidthConstraint = overlayWidth
        settingsPanelOverlayConstraints = [
            // 全画面では、手本 (YouTube の再生設定) に寄せて中央に
            // 置いたカードにする。以前の右端の細い箱 (幅 210pt) では
            // 項目名が途中で切れた。幅は置き直しのときに画面の幅から
            // 決める (上限 480pt、左右に 24pt ずつ空ける)。
            overlayWidth,
            settingsPanel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            settingsPanel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            settingsPanel.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            settingsPanel.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            overlayHeight,
        ]
        let bottomHeight = settingsPanel.heightAnchor.constraint(equalToConstant: 0)
        settingsPanelBottomHeightConstraint = bottomHeight
        settingsPanelBottomConstraints = [
            // 縦向きの下寄せは、本家のスマホ縦の形 (画面の下側に
            // 重なり、後ろは暗い覆い、映像は上に出たまま) に合わせ、
            // 左右いっぱい・下はセーフエリア分・高さは中身に合わせる。
            settingsPanel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            settingsPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            settingsPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomHeight,
        ]
        // 番組情報の上端は、固定の出し方では設定パネルの下端に
        // 付け、下寄せと全画面では映像の下端に付ける (チャンネル等の
        // パネルはシートの中に出るため、ここには含めない)。
        panelTopPanelConstraints = [
            scrollView.topAnchor.constraint(equalTo: settingsPanel.bottomAnchor),
        ]
        panelTopVideoConstraints = [
            scrollView.topAnchor.constraint(equalTo: videoArea.bottomAnchor),
        ]

        // L字画面のクロップの調整パネル。設定パネルと全く同じ枠に
        // 重ねて出す (枠の決まりは設定パネル側が持つ)。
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

        // 映像の領域の上端の決まりは控えに持ち、全画面へ移るときに
        // 画面いっぱいの決まり (下) へ切り替える。
        let areaTop = videoArea.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        videoAreaTopConstraint = areaTop
        videoAreaFullscreenConstraints = [
            videoArea.topAnchor.constraint(equalTo: view.topAnchor),
            videoArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]
        NSLayoutConstraint.activate([
            areaTop,
            videoArea.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            heightConstraint,
            bottomGradient.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            bottomGradient.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
            bottomGradient.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            // グラデーションの影は、本家のスマホ向けの値 (66pt)
            // まで。ぼかしは使わない。
            bottomGradient.heightAnchor.constraint(equalToConstant: 66),
            controlsContainer.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            controlsContainer.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
            controlsContainer.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            // 操作帯は本家 (DPlayer) と同じく 50pt + 下の余白 6pt。
            controlsContainer.heightAnchor.constraint(equalToConstant: 56),
            controlsRow.leadingAnchor.constraint(equalTo: controlsContainer.leadingAnchor, constant: 16),
            controlsRow.trailingAnchor.constraint(equalTo: controlsContainer.trailingAnchor, constant: -16),
            controlsRow.centerYAnchor.constraint(equalTo: controlsContainer.centerYAnchor),
            playPauseButton.centerXAnchor.constraint(equalTo: videoArea.centerXAnchor),
            playPauseButton.centerYAnchor.constraint(equalTo: videoArea.centerYAnchor),
            playPauseButton.widthAnchor.constraint(equalToConstant: 64),
            playPauseButton.heightAnchor.constraint(equalToConstant: 64),
            // 番組情報は、映像 (固定の出し方では開いた設定パネル) の
            // 下から画面の下端までの間を使う。上端の決まりは置き方に
            // 合わせて入れ替えるため、ここには入れない。
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            infoStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            infoStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            infoStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            infoStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            infoStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])

        // 設定パネルの固定の決まりは、閉じている間 (高さ 0) も有効に
        // しておく (パネル類の上端が設定パネルの下端に付くため)。
        // パネル類の上端も、最初は固定の出し方に合わせた決まりを
        // 有効にする (置き方が替わるたびに入れ替える)。
        NSLayoutConstraint.activate(settingsPanelDockedConstraints)
        NSLayoutConstraint.activate(panelTopPanelConstraints)

        // リモコンの浮きボタンは情報欄の右下に浮かせる (映像には重ねない)。
        // 通常画面では画面の下端の右下に置く (以前は下の帯のタブの
        // 上に置いていた。帯が無くなったため、下端からの距離で同じ
        // 位置に合わせている: 帯 50pt + 余白 16pt)。全画面では、
        // 映像の下端に重なる操作の帯 (高さ 56) の右端に全画面ボタンが
        // あるため、同じ右下に置くと重なって全画面ボタンが半分隠れて
        // しまう。帯の1段上 (帯の上端の 16 上) の右下に浮かせ、
        // 全画面の入り抜けで入れ替える。
        let remoteBottomNormal = remoteFloatingButton.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -66)
        remoteButtonBottomNormalConstraint = remoteBottomNormal
        let remoteBottomFullscreen = remoteFloatingButton.bottomAnchor.constraint(
            equalTo: controlsContainer.topAnchor, constant: -16)
        remoteButtonBottomFullscreenConstraint = remoteBottomFullscreen
        view.addSubview(remoteFloatingButton)
        NSLayoutConstraint.activate([
            remoteFloatingButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            remoteBottomNormal,
            remoteFloatingButton.widthAnchor.constraint(equalToConstant: 48),
            remoteFloatingButton.heightAnchor.constraint(equalToConstant: 48),
        ])

        // リモコンのパネルと幕は、開いたときに一番上へ来るよう最後に足す。
        buildRemotePanel()
    }

    /// 局ロゴを読み込む (取れなければ読み込み前の地のまま)。
    private func loadChannelLogo() {
        let channelID = channel.id
        Task { [weak self] in
            guard let data = try? await APIClient.shared.fetchChannelLogo(channelID: channelID),
                  let image = UIImage(data: data) else { return }
            self?.logoImageView.image = image
        }
    }

    /// 番組の時刻表示。操作帯の左に出すため、HLS の生放送画面と
    /// そろえて時刻だけの形にする (日付つきの形は、帯の幅では
    /// 狭い画面で見切れる。日付は情報エリアの局の行に出ている)。
    /// 開始と終了の時刻は落とさない。28 時間表記は hourMinute 側で
    /// 従来どおり効く。
    private func programTimeText(_ program: LiveProgram) -> String {
        guard let start = program.startDate, let end = program.endDate else {
            return program.timeRangeText
        }
        return "\(TimeFormat.hourMinute(start)) ～ \(TimeFormat.hourMinute(end))"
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
    /// 常に出す。追加パネル (Twitter) は、段階的な公開の解放が
    /// 済んだ端末でのみ出す。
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
    /// 番組情報に倒す (番組情報は常に出る)。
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
        updateRemoteButtonVisibility()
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

    /// パネルを、映像の下の領域を切り替えて開く。全画面の間と、
    /// 別の表示が重なっているときは開かない。
    private func presentPanel(for tab: PanelTab) {
        guard openPanel != tab, let content = panelContent(for: tab) else { return }
        guard !isFullscreen, presentedViewController == nil else { return }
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
        updateRemoteButtonVisibility()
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

    /// 開いているパネルを閉じ、番組情報に戻す。何も開いていない
    /// ときに呼ばれても、入れ物を畳んで情報欄を出すだけ (害はない)。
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

    /// リモコンの浮きボタンの出し分け。Web 版と同じく、番組情報か
    /// チャンネルのパネルを開いているときだけ出す (コメントと
    /// Twitter のシートを開いている間は出さない)。データ放送機能が
    /// オフのときは常に出さない。
    private func updateRemoteButtonVisibility() {
        let showsPanel = (openPanel == nil && !descriptionPanelOpen) || openPanel == .channel
        remoteFloatingButton.isHidden =
            !(SettingsStore.shared.dataBroadcastingEnabled && showsPanel)
    }

    // MARK: - チャンネルパネル

    private func buildChannelPanel() {
        // 画面には足さない。シートを開くときに中身として移す。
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
        // (生放送一覧と揃える)。しぐさは一覧に付け、縦スクロールは
        // このしぐさが不成立になるまで待つ (横のときだけ成立する
        // 判定は gestureRecognizerShouldBegin 側)。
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
    /// 取得済みの印は成功したときにだけ立てる。失敗しても取得済みに
    /// してしまうと、この画面を開いている間は二度と取り直せず、
    /// パネルが空のままになるため。取得中の重なりは別の印で防ぐ。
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

    /// 取得したチャンネルを、ピン留め + 放送の種類ごとの分類に組み直す
    /// (生放送一覧の画面と同じ並び・絞り込み)。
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
        // 表示中の分類はなるべく保つ。最初は、今見ているチャンネルの
        // 分類を出す。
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
    /// 帯を作り直して一覧を読み直し、先頭から出す (生放送一覧で
    /// ページを移ったときと同じ)。
    private func applyChannelGroupSelection(_ index: Int) {
        guard channelGroups.indices.contains(index) else { return }
        selectedChannelGroupIndex = index
        rebuildChannelCategoryChips()
        channelTableView.reloadData()
        channelTableView.contentOffset = CGPoint(
            x: 0, y: -channelTableView.adjustedContentInset.top)
        // 帯の中で、選んだ分類が見える位置まで寄せる。
        if channelCategoryStack.arrangedSubviews.indices.contains(index) {
            let chip = channelCategoryStack.arrangedSubviews[index]
            channelCategoryScrollView.scrollRectToVisible(
                chip.frame.insetBy(dx: -12, dy: 0), animated: true)
        }
    }

    /// 一覧の左右スワイプ。左へ払えば次の分類、右へ払えば前の分類で、
    /// 端ではそれ以上進まない (生放送一覧と同じ)。切り替えは、指を
    /// 離したときに移動量と勢いで決める。
    @objc private func handleChannelGroupSwipe(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended else { return }
        let translation = pan.translation(in: channelTableView)
        let velocity = pan.velocity(in: channelTableView)
        // ある程度の移動か勢いがあるときだけ切り替える
        // (触れただけで切り替わらないように)。
        guard abs(translation.x) > 40 || abs(velocity.x) > 300 else { return }
        // 向きは移動量を優先し、読み取れないときは速度で決める。
        let directionX = abs(translation.x) > 2 ? translation.x : velocity.x
        let step = directionX < 0 ? 1 : -1
        let target = selectedChannelGroupIndex + step
        guard channelGroups.indices.contains(target) else { return }
        applyChannelGroupSelection(target)
        // 新しい分類の一覧が、進む向きから滑り込んでくるように見せる
        // (生放送一覧のページ送りに寄せた動き)。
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
    /// チャンネルの再生画面に入れ替える (再生は作り直しになる)。
    private func switchChannel(to target: LiveChannel) {
        guard target.id != channel.id else { return }
        if AppEdition.tunerInUseEnabled, !target.isTunerViewable {
            setChannelStatus("チューナーに空きがないため、このチャンネルは視聴できません。録画中のチャンネルは視聴できます。")
            return
        }
        setChannelStatus(nil)
        let next = LivePlayerViewController(channel: target)
        guard let navigationController else { return }
        var stack = navigationController.viewControllers
        guard let index = stack.firstIndex(of: self) else { return }
        stack[index] = next
        navigationController.setViewControllers(stack, animated: false)
    }

    // MARK: - コメントパネル

    private func buildCommentPanel() {
        // 画面には足さない。シートを開くときに中身として移す。
        commentPanel.backgroundColor = AppPalette.background
        commentPanel.translatesAutoresizingMaskIntoConstraints = false

        // 見出しの行: 「コメント」 + ミュート設定への入口 (Web 版と同じ)。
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
        // コメントのシートを開いたまま設定へ重ねると戻り先が
        // 分かりにくくなるため、先にシートを閉じて番組情報へ
        // 戻してから進む。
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

    /// コメント一覧の空表示を、状態に合わせて出し分ける
    /// (Web 版コメントパネルの案内の文に合わせる)。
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
    /// 「送信後にフォームを閉じる」設定がオンなら、キーボードも閉じる。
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
    /// 投稿欄はパネルの中でキーボードの上へ持ち上げる (重なり分の
    /// 計算は従来と同じ)。パネル自体の置き場所はキーボードでは
    /// 変えない。
    @objc private func keyboardWillChangeFrame(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let constraint = commentFormBottomConstraint else { return }
        let overlap = max(
            0, view.bounds.height - frame.origin.y - view.safeAreaInsets.bottom)
        constraint.constant = -overlap
        UIView.animate(withDuration: 0.25) { self.commentPanel.layoutIfNeeded() }
    }

    /// コメント1件の操作 (Web 版のコメント一覧のドロップダウンと同じ顔ぶれ)。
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

    /// コメント本文を、そのままの完全一致のキーワードとしてミュートに足す
    /// (Web 版の「このコメントをミュート」と同じ)。
    private func muteComment(_ comment: LiveJikkyoComment) {
        var settings = SyncedSettingsStore.shared.current
        guard !settings.mutedCommentKeywords.contains(
            where: { $0.match == "exact" && $0.pattern == comment.text }) else { return }
        settings.mutedCommentKeywords.append(
            MutedCommentKeyword(match: "exact", pattern: comment.text))
        SyncedSettingsStore.shared.update(settings)
        showCommentStatus("このコメントをミュートしました。")
    }

    /// 投稿者の ID をミュートに足す (Web 版と同じ)。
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
            // 知らせは、番組情報パネルの知らせ欄とコメントパネルの
            // 両方に出す (開いているパネルで気付けるように)。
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
    /// 初回のまとめは一覧にだけ出す (Web 版と同じ)。
    private func receiveLiveComments(_ comments: [LiveJikkyoComment], isInitial: Bool) {
        var incoming = comments
        if isInitial {
            // 再接続などで初回のまとめが届いたとき、すでに一覧にある
            // コメントと重なる分は足さない。コメント番号があるものは
            // 番号で、番号が無いものは投稿者・時刻・本文の組み合わせで
            // 照合する。
            let knownIDs = Set(liveComments.map { $0.id }.filter { $0 != 0 })
            let knownKeys = Set(liveComments.map {
                "\($0.userID)|\($0.date.timeIntervalSince1970)|\($0.text)"
            })
            incoming = incoming.filter { comment in
                if comment.id != 0, knownIDs.contains(comment.id) { return false }
                return !knownKeys.contains(
                    "\(comment.userID)|\(comment.date.timeIntervalSince1970)|\(comment.text)")
            }
            // 初回のまとめの中どうしの重なりも落とす。
            var seenIDs = Set<Int>()
            var seenKeys = Set<String>()
            incoming = incoming.filter { comment in
                let key = "\(comment.userID)|\(comment.date.timeIntervalSince1970)|\(comment.text)"
                if comment.id != 0, !seenIDs.insert(comment.id).inserted { return false }
                return seenKeys.insert(key).inserted
            }
        }
        liveComments.append(contentsOf: incoming)
        // 一覧が際限なく伸びないよう、古い分から少しずつ落とす。
        if liveComments.count > 1200 {
            liveComments.removeFirst(liveComments.count - 1000)
        }
        if !isInitial {
            commentOverlay.appendComments(comments.map { $0.asJikkyoComment })
            commentOverlay.pruneSpawnedComments(before: liveCommentNow() - 30)
        }
        // 一覧の更新は、行を1つずつ足す形ではなく、まとめて読み直す形に
        // 統一する。行数の帳尻が合わないとアプリが落ちる事故が起きるため、
        // その余地自体を無くす (実機で生放送の再生画面へ入ると落ちる
        // 症状への守り)。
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
    /// (再生部品の状態変化の合図から呼ばれる)。
    private func updateCommentClock() {
#if canImport(VLCKit)
        let playing = vlcPlayer?.isPlaying ?? false
#else
        let playing = false
#endif
        if playing, liveCommentClockStart == nil {
            liveCommentClockStart = Date()
        } else if !playing, let start = liveCommentClockStart {
            liveCommentClockOffset += Date().timeIntervalSince(start)
            liveCommentClockStart = nil
        }
    }

    /// コメント表示の切り替え (録画と同じ。設定は端末に保存する)。
    @objc private func toggleComments() {
        SettingsStore.shared.showComments.toggle()
        updateCommentButton()
        applyCommentDisplayState()
        scheduleHideControls()
    }

    /// コメント切り替えボタンの見た目を、現在の設定に合わせる (録画と同じ)。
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

    /// コメントを流すかどうかを、重ね物へ反映する。
    /// 音声のみの間は映像が出ていないので、コメントも流さない (録画と同じ)。
    private func applyCommentDisplayState() {
        commentOverlay.setDisplayEnabled(SettingsStore.shared.showComments && !audioOnly)
    }

    // MARK: - 操作帯の出し入れ

    @objc private func toggleControls() {
        setControlsVisible(!controlsVisible)
        if controlsVisible {
            scheduleHideControls()
        }
    }

    deinit {
        clockTimer?.invalidate()
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
    }

    /// 時計の表示を今の状態に合わせる (1秒ごとにタイマーから呼ぶ)。
    /// 表示範囲の設定が生放送を含まないときは隠す。生放送では
    /// 放送時の時刻と現在時刻が同じため、常に現在時刻。
    /// 書式は時:分:秒のみ (年月日は出さない)。
    private func updateClockLabel() {
        let scope = SettingsStore.shared.playerClockScope
        clockLabel.isHidden = !(scope == .both || scope == .liveOnly)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        clockLabel.text = TimeFormat.apply28HourClock(formatter.string(from: Date()))
    }

    private func setControlsVisible(_ visible: Bool) {
        // 状態が変わるときだけ動かす。
        guard visible != controlsVisible else { return }
        controlsVisible = visible
        applyControlsVisibility()
        if isFullscreen {
            setNeedsStatusBarAppearanceUpdate()
        }
        if !visible {
            hideTimer?.invalidate()
            hideTimer = nil
        }
    }

    /// 操作の重ね物へ、いまの出し分けを反映する。小さい窓の間は、
    /// 操作帯の状態が「出す」でも重ね物は一切出さない (録画再生と
    /// 同じ扱い。小さい窓の操作は入れ物側の専用ボタンだけにする)。
    private func applyControlsVisibility() {
        let visible = controlsVisible && !miniPlayerIsMiniAppearance
        UIView.animate(withDuration: 0.25) {
            self.bottomGradient.alpha = visible ? 1 : 0
            self.controlsContainer.alpha = visible ? 1 : 0
            self.playPauseButton.alpha = visible ? 1 : 0
            // 全画面の上部帯も、操作帯と一緒に透明度で出し入れする
            // (全画面でないときは隠したままなので、透明度は効かない)。
            self.fsTopGradient.alpha = visible ? 1 : 0
            self.fsTopBar.alpha = visible ? 1 : 0
            // 映像の左上の「⌄」と右上の時計も、操作帯と一緒に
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

    /// 映像の左上の「⌄」の出し分け。出せるのは、小さい窓への
    /// 受け口があり、全画面でないときだけ (全画面では上部帯の
    /// 終了ボタンが左上にあるため、重ねない)。濃さと受け付けは
    /// 操作帯の出し分け (applyControlsVisibility) に合わせる。
    private func refreshMinimizeOverlayButton() {
        minimizeOverlayButton.isHidden = miniPlayerMinimizeRequested == nil || isFullscreen
        let shown = controlsVisible && !miniPlayerIsMiniAppearance
        minimizeOverlayButton.alpha = shown ? 1 : 0
        minimizeOverlayButton.isUserInteractionEnabled = shown
            && miniPlayerMinimizeRequested != nil && !isFullscreen
    }

    @objc private func minimizeOverlayTapped() {
        miniPlayerMinimizeRequested?()
    }

    /// 再生中だけ、しばらく触らなければ操作帯を消すタイマーを仕掛け直す。
    private func scheduleHideControls() {
        hideTimer?.invalidate()
        hideTimer = nil
#if canImport(VLCKit)
        guard vlcPlayer?.isPlaying ?? false else { return }
        hideTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            self?.setControlsVisible(false)
        }
#endif
    }

    // MARK: - 再生中の設定パネル

    /// いまの設定パネルが、縦向きの下寄せの置き方になるかどうか
    /// (全画面でなく、画面が縦長なとき)。
    private var settingsPanelUsesBottomPlacement: Bool {
        !isFullscreen && view.bounds.height >= view.bounds.width
    }

    /// 下寄せの閉じた位置へのずらし (パネルの高さ分だけ下へずらし、
    /// 画面の下端の外へ出す)。パネルの高さがまだ決まっていない
    /// ときは、高さの決まりの値から出す。
    private var settingsPanelBottomClosedOffset: CGFloat {
        if settingsPanel.bounds.height > 0 {
            return settingsPanel.bounds.height
        }
        if let constant = settingsPanelBottomHeightConstraint?.constant, constant > 0 {
            return constant
        }
        return view.bounds.height * 0.4
    }

    /// 後ろの暗い覆いが押されたとき (本家と同じく、設定を閉じる)。
    @objc private func settingsCoverTapped() {
        closeSettingsPanel()
    }

    /// 設定ボタンの受け口。開いていれば閉じ、閉じていれば開く。
    /// 開いている間も再生は背後で続く (画面遷移はしない)。
    /// クロップの調整パネルが出ている間は、両方まとめて閉じる。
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
        scheduleHideControls()
        if settingsPanelUsesBottomPlacement {
            // 下寄せは、本家と同じく下からせり上がる形で出し、
            // 後ろの暗い覆いは薄く出しながら重ねる。枠を先に
            // 確定させてから、閉じた位置のずらしを掛けて動かす
            // (クロップの調整パネルも同じ枠のため一緒に動く)。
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
            // 下寄せは下へ滑らせてから隠し、後ろの暗い覆いも
            // 一緒に薄く消す。滑り終わる前に開き直されたときは、
            // 隠す片付けをしない。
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
    /// いる間はそちら)。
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
    /// 表示) と映像の位置がずれないよう、クロップを止める。
    private func applyCropTransform() {
        let values = SettingsStore.shared.lshapedScreenCrop
        let effective = isDataBroadcastActive ? LShapedScreenCropValues.defaults : values
        effective.applyTransform(to: videoView)
        effective.applyTransform(to: captionOverlayView)
        effective.applyTransform(to: commentOverlay)
        videoArea.clipsToBounds = !effective.isIdentityTransform
    }

    /// 設定パネルの置き方を、画面の形に合わせて決め直す。
    /// 全画面では映像へ重ねて出す (映像を確認しながら操作できる
    /// よう、画面の下側へ寄せた浮きパネルにし、中身はスクロール
    /// できる)。右側はリモコンの浮きボタンの居場所を空けてある
    /// (置き場所の決まり側)。縦向きの通常画面では、本家のスマホ
    /// 縦の形に合わせ、画面の下に寄せて重ねる (高さは中身に合わせ、
    /// 後ろは暗い覆いで薄暗くし、映像は上に出たままにする。
    /// パネル類は映像の下に付けたまま動かさず、開いている間の
    /// スクロールの位置も保たれる)。横向きの通常画面では映像の下へ
    /// 固定する (映像は覆わず、パネル類がその分下がる)。
    private func applySettingsPanelPlacement() {
        if isFullscreen {
            settingsPanelBottomApplied = false
            NSLayoutConstraint.deactivate(settingsPanelDockedConstraints)
            NSLayoutConstraint.deactivate(settingsPanelBottomConstraints)
            NSLayoutConstraint.deactivate(panelTopVideoConstraints)
            NSLayoutConstraint.activate(panelTopPanelConstraints)
            // 下寄せのずらしが残っていると浮き箱の位置がずれるため、
            // 置き方が替わるときは戻す。暗い覆いは、開いている間だけ
            // 浮いたカードの後ろに敷く (下の if 側で出し分ける)。
            settingsPanel.transform = .identity
            cropPanel.transform = .identity
            settingsCoverView.alpha = 1
            // 中央のカードの形 (角丸 12pt、地は本家の設定箱と同じ
            // 半透明の黒)。クロップの調整パネルも同じ枠に重なる
            // ため、地を揃える。
            settingsPanel.layer.cornerRadius = 12
            settingsPanel.backgroundColor = PlayerSettingsPanelView.floatingBackgroundColor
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
            NSLayoutConstraint.deactivate(panelTopPanelConstraints)
            NSLayoutConstraint.activate(panelTopVideoConstraints)
            NSLayoutConstraint.activate(settingsPanelBottomConstraints)
            settingsPanelBottomHeightConstraint?.constant =
                min(panelContentHeight, view.bounds.height * 0.62)
            // 下寄せの地は、本家のスマホ縦の箱と同じテーマの
            // 背景色。角丸は付けない。クロップの調整パネルも
            // 同じ枠に重なるため、地を揃える。
            settingsPanel.layer.cornerRadius = 0
            settingsPanel.backgroundColor = AppPalette.background
            cropPanel.backgroundColor = AppPalette.background
            if settingsPanelOpen {
                // 暗い覆い・設定パネル・クロップの調整パネルの
                // 順に前面へ出す。リモコンの浮きボタンやパネルは
                // 覆いの下になり (縦向きではボタン自体は映像の
                // 領域にあって箱とは重ならない)、リモコンの
                // パネルを開いたまま設定を開いたときも設定が
                // 上になる。
                settingsCoverView.isHidden = false
                view.bringSubviewToFront(settingsCoverView)
                view.bringSubviewToFront(settingsPanel)
                view.bringSubviewToFront(cropPanel)
            }
        } else {
            settingsPanelBottomApplied = false
            NSLayoutConstraint.deactivate(settingsPanelOverlayConstraints)
            NSLayoutConstraint.deactivate(settingsPanelBottomConstraints)
            NSLayoutConstraint.deactivate(panelTopVideoConstraints)
            NSLayoutConstraint.activate(panelTopPanelConstraints)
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
        }
    }

    /// 設定パネルの行を、今の状態で組み直す。
    private func refreshSettingsPanelRows() {
        settingsPanel.setRows(buildSettingsPanelRows())
        if settingsPanelOpen {
            applySettingsPanelPlacement()
        }
    }

    /// 設定パネルの中身。番組情報パネルのボタン群と同じ受け口へ
    /// つなぎ、状態の持ち方は今までと変えない。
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
    /// サーバーへも送るかどうか。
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
    /// capture_caption_mode)。再生中の設定パネルからも確認・変更
    /// できるように置く。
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

    // MARK: - キャプチャ

    /// 撮影できる状態かどうか。音声のみ・データ放送の間は映像が
    /// 得られない (データ放送の間は字幕の置き場所も変わる) ため
    /// 対象外にする。撮影の間も再生は止めない。
    private var canCaptureVideo: Bool {
        guard !audioOnly, !isDataBroadcastActive, !captureController.isCapturing else {
            return false
        }
#if canImport(VLCKit)
        return vlcPlayer?.hasVideoOut == true
#else
        return false
#endif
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
        // (本家の「番組情報なし」の形)。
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
        let generation = streamStartGeneration
        var request = VideoCaptureController.Request(
            playerItem: nil,
            caption: SettingsStore.shared.showCaptions
                ? captionEngine.currentCaptionImage : nil,
            superimpose: captionEngine.currentSuperimposeImage,
            metadata: metadata, capturedAt: capturedAt,
            channelName: channel.name,
            videoID: nil, filePosition: 0,
            isCurrent: { [weak self] in
                guard let self else { return false }
                return self.streamStartGeneration == generation
                    && !self.isDataBroadcastActive
            })
#if canImport(VLCKit)
        request.vlcPlayer = vlcPlayer
#endif
        captureController.capture(request)
        updateCaptureButton()
    }

    private func startStream() {
        // 小窓再生の最中に離れたまま残っている前の再生画面が
        // あったら、先に片付ける (2つの再生が重ならないように
        // するため。録画再生と同じ扱い)。
        if let retained = Self.retainedForPiP, retained !== self {
            Self.retainedForPiP = nil
            retained.leftScreenDuringPiP = false
            retained.finishPiPDeferredCleanup()
        }
        PlayerViewController.cleanupRetainedForPiP()
#if canImport(VLCKit)
        guard let url = APIClient.shared.liveStreamURL(
            displayChannelID: channel.display_channel_id,
            quality: quality,
            profile: profile
        ) else {
            messageLabel.text = "接続先が設定されていません。"
            return
        }
        stopStream()
        streamStartGeneration += 1
        let generation = streamStartGeneration
        // 新しい開始が来たら、前の開始待ちへの「止める」印は引き継がない
        // (この開始の後に来た止める操作だけが、この開始に効く)。
        pendingStreamStartPause = false
        streamStartInFlight = true
        showStartLoadingMessage()
        // 中継の URL の解決は非同期に行い、画面を止めずに待つ
        // (用意ができたら再生を始める)。
        StreamRelayServer.shared.relayURL(for: url) { [weak self] relayedURL in
            guard let self, self.streamStartGeneration == generation else { return }
            self.streamStartInFlight = false
            self.clearStartLoadingMessage()
            // 中継が必須の構成 (認証方式が「なし」以外) では、中継の用意が
            // できていないときに直接再生へ落ちない (合言葉が届かず、どうせ
            // 弾かれるため)。失敗として知らせ、再生ボタンでやり直せる
            // ようにする (この場合は再生部品を作らないため、再生ボタンが
            // 始め直しの受け口になる)。
            if relayedURL == nil && SettingsStore.shared.vlcPlaybackRequiresRelay {
                self.pendingStreamStartPause = false
                self.messageLabel.text = "中継の用意ができず、再生を開始できませんでした。再生ボタンでもう一度お試しください。"
                return
            }
            self.beginStreamPlayback(originURL: url, relayedURL: relayedURL)
        }
#else
        messageLabel.text = "このビルドには生放送の再生部品 (VLCKit) が組み込まれていません。"
#endif
    }

    /// 中継の用意を待つ間、知らせ欄が空いていれば読み込み中を出す
    /// (実況コメントの知らせ等が出ているときは、そちらを優先する)。
    private func showStartLoadingMessage() {
        if (messageLabel.text ?? "").isEmpty {
            messageLabel.text = Self.startLoadingMessage
        }
    }

    /// 読み込み中の知らせを出していたら消す
    /// (他の知らせに替わっていたら触らない)。
    private func clearStartLoadingMessage() {
        if messageLabel.text == Self.startLoadingMessage {
            messageLabel.text = nil
        }
    }

#if canImport(VLCKit)
    /// 中継の URL が決まった後の、再生部品の用意と再生の開始
    /// (startStream から呼ばれる)。
    private func beginStreamPlayback(originURL url: URL, relayedURL: URL?) {
        let player = VLCMediaPlayer()
        // 描き先は、小窓再生 (PiP) の取り決めに沿った専用の
        // オブジェクトにする。映像自体は videoView の中へ
        // 描かれる。小窓再生の橋渡し (窓側の操作をこの画面の
        // 再生へ渡す) もここで用意する。生放送は長さが定まら
        // ないため、時刻と長さは 0 を返し、移動はできない
        // ものとして扱う。
        let pipDrawable = VLCPiPDrawable(hostView: videoView)
        // 小窓再生の自動開始は、音声のみの間だけ止める (映像の
        // 無い小窓が出てしまわないように)。
        pipDrawable.canAutoStartProvider = { [weak self] in self?.audioOnly == false }
        pipDrawable.timeProvider = { 0 }
        pipDrawable.durationProvider = { 0 }
        pipDrawable.playingProvider = { [weak self] in self?.vlcPlayer?.isPlaying ?? false }
        pipDrawable.seekableProvider = { false }
        pipDrawable.playAction = { [weak self] in self?.playStream() }
        pipDrawable.pauseAction = { [weak self] in self?.pauseStream() }
        pipDrawable.seekAction = { _, completion in completion() }
        pipDrawable.onStateChanged = { [weak self, weak pipDrawable] in
            guard let self, let pipDrawable,
                  self.vlcPiPDrawable === pipDrawable else { return }
            if pipDrawable.isPending || pipDrawable.isActive {
                self.pipInProgress = true
            }
        }
        pipDrawable.onRestoreInterface = { [weak self, weak pipDrawable] in
            guard let self, let pipDrawable,
                  self.vlcPiPDrawable === pipDrawable else { return }
            self.restoreFromVLCPiP()
        }
        pipDrawable.onStoppedAfterActive = { [weak self, weak pipDrawable] in
            guard let self, let pipDrawable,
                  self.vlcPiPDrawable === pipDrawable else { return }
            self.pipInProgress = false
            // 小窓再生の最中に画面を離れていて、画面へ戻る形で
            // 終わらなかった場合は、遅らせていた後片付けを
            // ここで行う (生放送 HLS の画面と同じ扱い)。
            if self.leftScreenDuringPiP {
                self.leftScreenDuringPiP = false
                Self.retainedForPiP = nil
                self.finishPiPDeferredCleanup()
                return
            }
            // 画面へ戻ってきたときは、小窓に入る前に再生中だった
            // なら再生が続くようにする。終了の処理に紛れた一時
            // 停止で止まってしまった場合は、ここで再生し直す。
            // 窓の中のボタンで利用者が止めた場合は、止めたまま
            // にする (描き先側の判定に従う)。流れが切れて止まった
            // 場合は、つなぎ直しの側の復旧に任せるため、ここでは
            // 触らない (一時停止の状態で止まっている場合だけが
            // 対象)。
            if pipDrawable.shouldResumeAfterStop,
               self.vlcPlayer?.state == .paused {
                self.playStream()
            }
        }
        pipDrawable.onStartFailed = { [weak self, weak pipDrawable] in
            guard let self, let pipDrawable,
                  self.vlcPiPDrawable === pipDrawable else { return }
            self.pipInProgress = false
            self.messageLabel.text = "小窓再生を開始できませんでした。"
            // 開始待ちの間に画面を離れていた場合は、保持を解いて
            // 後片付けする (小窓は始まらなかったため、終わりの
            // 知らせは来ない)。
            if self.leftScreenDuringPiP {
                self.leftScreenDuringPiP = false
                Self.retainedForPiP = nil
                self.finishPiPDeferredCleanup()
            }
        }
        vlcPiPDrawable = pipDrawable
        player.drawable = pipDrawable
        // 渡す URL は、アプリ内の中継 (StreamRelayServer) 経由にする。
        // VLCKit には再生の取りに行く処理へ任意のヘッダーを付ける公式の
        // 入口が無く、Cloudflare Access の合言葉が届かないため、外回線
        // では開始すらできない (0.25 で実機確認済み。録画の H.265 と
        // 同じ弱点で、直し方も同じ)。中継が合言葉付きで取りに行き、
        // 届いた分からそのまま流す。中継が必須でない構成で中継が
        // 使えないときは元の URL に落ちる。録画側の扱いに揃え、接続先が
        // 内・外どちらでも中継を通す (合言葉が未設定なら、中継は素通しになる)。
        // VLCKit 4 ではメディアの用意が失敗することがある形
        // (戻り値が任意型) に変わった。用意できなければ再生を
        // 始めず、失敗として知らせる (開始の見張りと同じ文言)。
        guard let media = VLCMedia(url: relayedURL ?? url) else {
            messageLabel.text = "再生を開始できませんでした。"
            return
        }
        // 受け取りの溜め (ネットワークキャッシュ) の量で、低遅延の設定を
        // 近づける。Web 版の低遅延は再生バッファを 0.9 秒 / 通常 4.0 秒に
        // 切り替える仕組みで、VLCKit には同じ仕組みが無いため、受け取りの
        // 溜めを 低遅延オン = 1000ms / オフ = 4000ms に切り替えて近づける。
        // 効き具合 (遅れの減り方と止まりやすさ) は実機確認が要る。
        let networkCaching = SettingsStore.shared.lowLatencyMode(profile: profile) ? 1000 : 4000
        // 実況コメントを流れる表示へ出すまでの遅れは、再生の溜めの量に
        // 合わせる (Web 版と同じ考え方)。
        liveCommentDelaySeconds = Double(networkCaching) / 1000
        media.addOption(":network-caching=\(networkCaching)")
        // 映像へのタップをマウスの左クリックとして扱い、再生/
        // 一時停止を切り替える再生部品側の仕様を止める (描画用の
        // ビューにタッチを受けさせない直しの保険。使う再生部品が
        // この指定を知らなければ、黙って無視されるだけ)。
        media.addOption(":mouse-pause-policy=disabled")
        if audioOnly {
            media.addOption(":no-video")
        }
        // 認証の合言葉は、メディアの指定では付けない。":http-header"
        // は libVLC の取りに行く部品に存在しない指定で、黙って
        // 無視される (中継の側のコメントに経緯がある)。合言葉は
        // 中継が付け、中継が必須でない構成では付ける合言葉自体が
        // 無いため、この経路で困ることはない。
        // 状態の知らせは、プレイヤーごとの受け口で受ける。受け口が
        // 送り主を控えているため、届いた知らせが今のプレイヤーの
        // ものかを照合してから扱える (止めた後の遅れた知らせが、
        // 作り直した後の再生に当たらないようにするため。録画側と
        // 同じ扱い)。
        let relay = VLCStateRelay(player: player) { [weak self] sender, state in
            guard let self, sender === self.vlcPlayer else { return }
            self.handleVLCStateChanged(state)
        }
        vlcStateRelay = relay
        player.delegate = relay
        player.media = media
        vlcPlayer = player
        // 再生を始めるので、音の仕組みを有効化する (有効化は
        // 起動時ではなく、再生を始めるときに行う)。
        PlaybackAudioSession.shared.activate()
        // 割り込み・出口の変更の受け先に、この画面を登録する
        // (VLC の経路は OS 側で面倒を見てもらえないため)。
        streamInterruptedWhilePlaying = false
        PlaybackAudioSession.shared.interruptionHandler = self
        // 開始の見張り: 30秒たっても再生が始まらなければ、その旨を表示する
        // (エラーの合図が来ないまま止まる場合でも無言にしないため。
        // 録画側と同じ30秒。生放送はサーバー側の用意に時間がかかることが
        // あるため、短すぎる見張りは避ける)。
        didStartPlaying = false
        startWatchdog?.invalidate()
        startWatchdog = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            guard let self, let vlcPlayer = self.vlcPlayer, !self.didStartPlaying else { return }
            if vlcPlayer.state != .playing && vlcPlayer.state != .paused {
                self.messageLabel.text = "再生を開始できませんでした。"
            }
        }
        // 開始の用意を待つ間に止める操作があった場合は、再生を始めず
        // 止めたままにする (画質の切り替えなどで、止めていたものを
        // つなぎ直したときの扱いを保つため)。
        let startPaused = pendingStreamStartPause
        pendingStreamStartPause = false
        if !startPaused {
            player.play()
        }
        beginNowPlaying()
        startLiveCaptions()
        if startPaused {
            pauseStream()
        }
    }
#endif

    private func stopStream() {
        // 開始の用意を待っている最中なら、その用意は無効にする
        // (遅れて届いても、止めた後に再生が始まらないように)。
        streamStartGeneration += 1
        streamStartInFlight = false
        pendingStreamStartPause = false
        startWatchdog?.invalidate()
        startWatchdog = nil
        // 自動のつなぎ直しの予約も取り消す (世代の更新でも無効に
        // なるが、こちらでも明示的に止める)。
        liveReconnectWorkItem?.cancel()
        liveReconnectWorkItem = nil
        // 字幕の抜き取り口と更新タイマーも止める (中継は他の再生と共用の
        // ため、残しておくと関係ない経路でも読み取りが続いてしまう)。
        StreamRelayServer.shared.setLiveCaptionTap(nil)
        captionTimer?.invalidate()
        captionTimer = nil
#if canImport(VLCKit)
        vlcStateRelay = nil
        // 小窓再生の描き先も破棄する (最中だった場合はここで
        // 終える)。小窓の最中に離れた画面の後片付けから呼ばれる
        // 場合は、終わりの知らせ側で印を消し終えている。
        if let oldDrawable = vlcPiPDrawable {
            let wasPiPInProgress = oldDrawable.isActive || oldDrawable.isPending
            oldDrawable.dispose()
            vlcPiPDrawable = nil
            if wasPiPInProgress {
                pipInProgress = false
            }
        }
        if let oldPlayer = vlcPlayer {
            vlcPlayer = nil
            // 状態の知らせの受け口は先に外す。受け口側でも送り主が
            // 今のプレイヤーかを照合しているが、止めた後の遅れた
            // 知らせは、ここで先に外しておくことで大半が届かなく
            // なる (録画再生と同じ扱い)。
            oldPlayer.delegate = nil
            // 止める呼び出しは、終わるまで呼び出し側の処理が返って
            // こない形のため、裏へ渡す (画面の切り替えや作り直しの
            // 最中で呼んでも、画面側が固まらないようにするため。
            // 録画再生と同じ扱い)。
            DispatchQueue.global(qos: .userInitiated).async {
                oldPlayer.stop()
            }
        }
#endif
        if nowPlayingBegun {
            NowPlayingManager.shared.end(owner: self)
            nowPlayingBegun = false
        }
        // 再生が終わるので、音の仕組みを無効化する (他のアプリへ
        // 再開してよいことを知らせる形)。画面ロックの抑止も戻す。
        PlaybackAudioSession.shared.deactivate()
        PlaybackAudioSession.shared.setVLCPlaybackKeepsScreenOn(false)
        // 割り込み・出口の変更の受け先も外す。
        if PlaybackAudioSession.shared.interruptionHandler === self {
            PlaybackAudioSession.shared.interruptionHandler = nil
        }
    }

    // MARK: - 小窓再生 (PiP)

    /// 小窓再生の最中にアプリへ戻ってきて、この画面が見えている
    /// ときは、小窓を終えて映像を画面の中へ戻す (録画再生と同じ
    /// 出入りの形。小窓再生はボタンではなく出入りが自動)。
    /// 別の画面が出ているときや、画面を離れたまま小窓再生が
    /// 続いているときは、小窓のままにする。
    private func restorePiPToInlineIfNeeded() {
        guard view.window != nil,
              navigationController?.topViewController === self
                || miniPlayerIsMiniAppearance else { return }
#if canImport(VLCKit)
        if let vlcPiPDrawable,
           vlcPiPDrawable.isActive || vlcPiPDrawable.isPending {
            // 終わりの知らせ側で、再生が止まったままにならない
            // ようにする既存の処理がそのまま働く。
            vlcPiPDrawable.stop()
        }
#endif
    }

    /// 小窓再生の最中に離れた画面の、遅らせていた後片付け。
    /// 小窓が戻す操作なしに終わったときと、別の再生画面が
    /// 再生を引き継ぐときに呼ぶ。
    private func finishPiPDeferredCleanup() {
        commentSession?.stop()
        commentOverlay.stop()
        stopStream()
    }

    /// 小窓再生の最中に離れたまま残っている生放送画面があれば
    /// 片付ける (別の再生画面が再生を始めるときに呼ぶ。
    /// 2つの再生を重ねないため)。
    static func cleanupRetainedForPiP() {
        guard let retained = retainedForPiP else { return }
        retainedForPiP = nil
        retained.leftScreenDuringPiP = false
        retained.finishPiPDeferredCleanup()
    }

    /// 小窓再生から画面へ戻すときの処理。
    /// 生放送 HLS の画面の戻す受け口と同じ考え方で、画面が
    /// そのまま残っていればそのまま戻し、最中に離れて画面の
    /// 積み重ねから外れていた場合は、表示中のタブへこの画面を
    /// 押し込んでから戻す。戻せたら、離れた扱いの印と保持の
    /// 控えを消す (再生はそのまま続く)。
    private func restoreFromVLCPiP() {
        if let navigation = navigationController, view.window != nil {
            if navigation.topViewController !== self {
                navigation.popToViewController(self, animated: false)
            }
            leftScreenDuringPiP = false
            Self.retainedForPiP = nil
            return
        }
        guard let navigation = topNavigationControllerForPiPRestore() else { return }
        leftScreenDuringPiP = false
        Self.retainedForPiP = nil
        navigation.pushViewController(self, animated: false)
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

    /// 放送の受信が止まったときの、自動のつなぎ直しを予約する。
    /// 上限 (3回) に達していたら、つなぎ直さず知らせだけにする。
    /// 予約は開始の世代で守られ、止める・作り直す操作
    /// (stopStream) でも取り消されるため、利用者の操作の後に
    /// 勝手に始まることはない。
    private func scheduleLiveReconnect() {
        guard liveReconnectAttempts < Self.liveReconnectMaxAttempts else {
            messageLabel.text = "放送の受信が止まりました。"
            return
        }
        liveReconnectAttempts += 1
        messageLabel.text = "放送の受信が止まりました。自動でつなぎ直します。"
        liveReconnectWorkItem?.cancel()
        let generation = streamStartGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.streamStartGeneration == generation else { return }
            self.liveReconnectWorkItem = nil
            self.startStream()
        }
        liveReconnectWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.liveReconnectDelay, execute: workItem)
    }

    // MARK: - 字幕 (生放送)

    /// 字幕の用意: 蓄えを空にし直し、アプリ内の中継へ生放送用の
    /// 抜き取り口を登録して、更新タイマーを回し始める
    /// (録画の H.265 経路と同じ作り)。
    private func startLiveCaptions() {
        captionEngine.resetForNewPlayback()
        liveCaptionBasePTS = nil
        let marker = "/api/streams/live/\(channel.display_channel_id)/"
        StreamRelayServer.shared.setLiveCaptionTap(StreamRelayServer.LiveCaptionTap(
            pathMarker: marker,
            onPackets: { [weak self] packets, firstVideoPTS, latestVideoPTS in
                DispatchQueue.main.async {
                    self?.ingestLiveCaptionPackets(
                        packets, firstVideoPTS: firstVideoPTS, latestVideoPTS: latestVideoPTS)
                }
            }))
        captionTimer?.invalidate()
        captionTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.refreshLiveCaptions()
        }
        applyCaptionDisplayState()
    }

    /// 中継から届いた字幕の包みを蓄える。接続が替わって基準の時刻印が
    /// 変わっていたら、蓄えを作り直してから受ける。
    private func ingestLiveCaptionPackets(
        _ packets: [TSID3Extractor.Packet], firstVideoPTS: Int64?, latestVideoPTS: Int64?
    ) {
        guard let firstVideoPTS else { return }
        if liveCaptionBasePTS != firstVideoPTS {
            captionEngine.resetForNewPlayback()
            liveCaptionBasePTS = firstVideoPTS
        }
        guard !packets.isEmpty else { return }
        captionEngine.ingestLivePackets(packets, firstVideoPTS: firstVideoPTS)
    }

    /// 再生部品の時計に合わせて字幕の絵を進める
    /// (0.25秒ごとのタイマーから呼ばれる)。
    private func refreshLiveCaptions() {
        let vlcSeconds = currentVLCTimeSeconds()
        if !captionOverlayView.isHidden {
            if captionEngine.update(position: vlcSeconds + Self.liveCaptionTimeOffset) {
                captionOverlayView.setImage(captionEngine.currentImage)
            }
            // 映像の描画側が字幕より上に重なることがあるため、通常画面
            // では字幕を映像の枠の中で一番上に保つ (録画と同じ扱い)。
            if captionOverlayView.superview === videoArea {
                videoArea.bringSubviewToFront(captionOverlayView)
            }
        }
    }

    /// 再生部品 (VLCKit) の時計 (秒)。取れないときは 0。
    private func currentVLCTimeSeconds() -> Double {
#if canImport(VLCKit)
        guard let vlcPlayer else { return 0 }
        let ms = vlcPlayer.time.intValue
        return ms > 0 ? Double(ms) / 1000 : 0
#else
        return 0
#endif
    }

    /// 字幕表示の切り替え (録画と同じ。設定は端末に保存する)。
    @objc private func toggleCaptions() {
        SettingsStore.shared.showCaptions.toggle()
        updateCaptionButton()
        applyCaptionDisplayState()
        scheduleHideControls()
    }

    /// 字幕切り替えボタンの見た目を、現在の設定に合わせる (録画と同じ)。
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

    /// 字幕を出すかどうかを、重ね物へ反映する。
    /// 音声のみの間は映像が出ていないので、字幕も出さない (録画と同じ)。
    private func applyCaptionDisplayState() {
        captionOverlayView.isHidden = !(SettingsStore.shared.showCaptions && !audioOnly)
        if !captionOverlayView.isHidden {
            refreshLiveCaptions()
        }
    }

    // MARK: - ロック画面の「再生中」表示

    /// ロック画面やコントロールセンターへの表示と、そちらからの操作の受け付けを始める。
    /// 生放送では位置や長さは出さず、再生・一時停止だけを受け付ける。
    private func beginNowPlaying() {
        if !nowPlayingBegun {
            NowPlayingManager.shared.begin(owner: self, handlers: .init(
                play: { [weak self] in
                    self?.playStream()
                },
                pause: { [weak self] in
                    self?.pauseStream()
                },
                togglePlayPause: { [weak self] in
                    self?.togglePlayPause()
                },
                skipForward: nil,
                skipBackward: nil,
                seekTo: nil,
                nextChapter: nil,
                previousChapter: nil
            ))
            nowPlayingBegun = true
        }
        updateNowPlaying()
    }

    private func updateNowPlaying() {
        guard nowPlayingBegun else { return }
        let playing: Bool = {
#if canImport(VLCKit)
            return vlcPlayer?.isPlaying ?? false
#else
            return false
#endif
        }()
        NowPlayingManager.shared.updateLive(
            owner: self,
            title: channel.name,
            subtitle: channel.program_present?.title,
            isPlaying: playing
        )
    }

    private func playStream() {
#if canImport(VLCKit)
        // 割り込みの後など、音の仕組みが無効に戻っている場合に
        // 備え、再生の再開でも有効化する。
        PlaybackAudioSession.shared.activate()
        // 明示的に再生する操作が来たら、開始待ちへの「止める」印は消す
        // (開始の用意ができたときに、そのまま再生が始まるように)。
        pendingStreamStartPause = false
        vlcPlayer?.play()
        playPauseButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_pause", pointSize: 36, fallbackSystemName: "pause.fill"),
            for: .normal
        )
        NowPlayingManager.shared.updateLive(
            owner: self, title: channel.name,
            subtitle: channel.program_present?.title, isPlaying: true
        )
#endif
    }

    private func pauseStream() {
#if canImport(VLCKit)
        // 開始の用意 (中継の URL の解決) を待っている間に止める操作が
        // 来たら、印を残す。再生部品がまだ無いのでここで止める対象は
        // まだ無く、開始のときに再生を始めないようにするために使う。
        if streamStartInFlight {
            pendingStreamStartPause = true
        }
        vlcPlayer?.pause()
        playPauseButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_play", pointSize: 36, fallbackSystemName: "play.fill"),
            for: .normal
        )
        NowPlayingManager.shared.updateLive(
            owner: self, title: channel.name,
            subtitle: channel.program_present?.title, isPlaying: false
        )
#endif
    }

    /// プレイヤーの再起動 (操作帯のボタン)。今の流れを作り直して
    /// 再生し直す。生放送側には設定パネルに再起動の項目が無いため、
    /// このボタンが唯一の入口になる。作り直しの経路は画質の
    /// 切り替えと同じ (startStream のやり直し) で、止めていた
    /// 場合は作り直した後も止めたままにする。知らせの文は
    /// 録画再生の再起動と同じ。
    @objc private func restartPlayer() {
        reconnectStream(notice: "プレイヤーを再起動しました。")
    }

    /// ライブ同期 (Web 版の「ライブストリームを同期する」)。
    /// この形式 (MPEG-TS) はシークできないため、流れを繋ぎ直して
    /// 先端から再開する (中身は再起動と共通。役割として独立した
    /// ボタンにする)。
    @objc private func syncToLiveEdge() {
        reconnectStream(notice: "ライブに同期しました。")
    }

    /// 流れを繋ぎ直す (再起動とライブ同期の共通の中身)。再生中
    /// だったかどうかは繋ぎ直しの前後で引き継ぐ。
    private func reconnectStream(notice: String) {
#if canImport(VLCKit)
        let wasPlaying = vlcPlayer?.isPlaying ?? false
#else
        let wasPlaying = false
#endif
        startStream()
        if wasPlaying {
            playPauseButton.setImage(
                UIImage.bundledTemplateIcon(named: "ic_dplayer_pause", pointSize: 36, fallbackSystemName: "pause.fill"),
                for: .normal
            )
        } else {
            pauseStream()
        }
        showCaptureNotice(notice)
        setControlsVisible(true)
        scheduleHideControls()
    }

    @objc private func togglePlayPause() {
#if canImport(VLCKit)
        guard let player = vlcPlayer else {
            // 再生部品が無い (中継の用意ができずに始められなかった等)
            // 場合は、再生ボタンで始め直す。
            startStream()
            return
        }
        if player.isPlaying {
            pauseStream()
        } else {
            playStream()
        }
        miniPlayerPlayStateDidChange?()
        scheduleHideControls()
#endif
    }

    private func makeQualityMenu() -> UIMenu {
        // 選択肢の表示は設定画面と同じく、データ量と平均ビットレート付き。
        // 数値は現在の区分の通信節約モードの有無で切り替わる。
        let dataSaver = SettingsStore.shared.dataSaverMode(media: .tv, profile: profile)
        return UIMenu(children: SettingsStore.qualities.map { q in
            UIAction(title: SettingsStore.qualityDisplayName(q, dataSaverMode: dataSaver),
                     state: q == quality ? .on : .off) { [weak self] _ in
                self?.userSwitchQuality(q)
            }
        })
    }

    /// 利用者が画質を選んだときの切り替え。切り替えた画質は、現在の区分の
    /// 既定画質として設定へ書き戻す (次回も最後に選んだ画質で始まるように
    /// するため。Web 版 (改造) の効き方と同じ)。書き戻しは切り替え開始時点と、
    /// 切り替えが完了して再生が始まった時点の両方で行う
    /// (本番 Web 版の追加の直しに合わせた)。音声のみの切り替えのような
    /// 内部の画質変更は、ここを通らないので書き戻しの対象にならない。
    private func userSwitchQuality(_ newQuality: String) {
        guard newQuality != quality else { return }
        SettingsStore.shared.setStreamingQuality(newQuality, media: .tv, profile: profile)
        pendingQualityWriteBack = newQuality
        switchQuality(newQuality)
    }

    @objc private func toggleProfile() {
        switchProfile(to: profile == .cellular ? .wifi : .cellular)
    }

    /// 画質プロファイルを手で切り替える (Web 版プレイヤーの設定パネルの
    /// 「モバイル回線向け画質」トグルと同じ)。切り替えた瞬間に選択を
    /// 端末へ保存し (last_quality_profile_type)、次に開くときも引き継ぐ。
    /// 再生は、切り替え後の区分の既定画質でつなぎ直す (再生中の画質は
    /// 引き継がない。Web 版の should_resume_quality: false と同じ)。
    /// 低遅延の効き方も区分ごとに違うため、つなぎ直しで一緒に切り替わる。
    private func switchProfile(to newProfile: PlaybackProfile) {
        guard newProfile != profile else { return }
        // 止めている間の切り替えで勝手に再開しないよう、つなぎ直す前に
        // 再生中だったかを控える (画質・音声のみの切り替えと同じ)。
#if canImport(VLCKit)
        let wasPlaying = vlcPlayer?.isPlaying ?? false
#else
        let wasPlaying = false
#endif
        profile = newProfile
        SettingsStore.shared.lastQualityProfileType = newProfile
        // 設定パネルを開いていれば、表示も追いつかせる。
        refreshSettingsPanelRows()
        // プロファイル切り替え自体は画質の変更ではないので、書き戻しの
        // 控えは持たない。
        pendingQualityWriteBack = nil
        quality = SettingsStore.shared.streamingQuality(media: .tv, profile: newProfile)
        startStream()
        if wasPlaying {
            playPauseButton.setImage(
                UIImage.bundledTemplateIcon(named: "ic_dplayer_pause", pointSize: 36, fallbackSystemName: "pause.fill"),
                for: .normal
            )
        } else {
            // 止めていた場合は、つなぎ直した後も止めたままにする。
            pauseStream()
        }
        messageLabel.text = newProfile == .cellular
            ? "モバイル回線向けの画質プロファイルに切り替えました。"
            : "Wi-Fi 回線向けの画質プロファイルに切り替えました。"
    }

    /// 画質の切り替え: VLC の読み込み先を新しい画質の流れに替えて再生し直す。
    /// 音声のみの最中でも、映像を止めたまま切り替わる (startStream が状態を見て付ける)。
    private func switchQuality(_ newQuality: String) {
        guard newQuality != quality else { return }
        // 止めている間の切り替えで勝手に再開しないよう、つなぎ直す前に
        // 再生中だったかを控える。
#if canImport(VLCKit)
        let wasPlaying = vlcPlayer?.isPlaying ?? false
#else
        let wasPlaying = false
#endif
        quality = newQuality
        startStream()
        if wasPlaying {
            playPauseButton.setImage(
                UIImage.bundledTemplateIcon(named: "ic_dplayer_pause", pointSize: 36, fallbackSystemName: "pause.fill"),
                for: .normal
            )
        } else {
            pauseStream()
        }
        // 設定パネルを開いていれば、値の表示も追いつかせる。
        refreshSettingsPanelRows()
    }

    /// 音声のみ: 映像の通り道を止めて繋ぎ直す (通信量も減る)。
    @objc private func toggleAudioOnly() {
        // 止めている間の切り替えで勝手に再開しないよう、つなぎ直す前に
        // 再生中だったかを控える (画質の切り替えと同じ)。
#if canImport(VLCKit)
        let wasPlaying = vlcPlayer?.isPlaying ?? false
#else
        let wasPlaying = false
#endif
        audioOnly.toggle()
        videoView.isHidden = audioOnly
        applyCaptionDisplayState()
        applyCommentDisplayState()
        startStream()
        if wasPlaying {
            playPauseButton.setImage(
                UIImage.bundledTemplateIcon(named: "ic_dplayer_pause", pointSize: 36, fallbackSystemName: "pause.fill"),
                for: .normal
            )
        } else {
            pauseStream()
        }
        // 設定パネルを開いていれば、トグルの表示も追いつかせる。
        refreshSettingsPanelRows()
    }

    // MARK: - データ放送 (重ね合わせ)

    /// リモコンのパネルを作る (Web 版の Remocon.vue と同じ顔ぶれ)。
    /// 十字キーは円形、操作キーと数字キーの送る合図 (ARIB のキーコード)
    /// は Web 版と同一。パネルと幕の置き場所は、作る時点では仮置きし、
    /// 出すたびに applyRemotePanelPlacement で決め直す (通常画面では
    /// 映像の下、全画面では右端)。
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
        // 色ボタンは Web 版の色 (Vuetify の blue-darken-3 など) に寄せる。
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

        // 「データ」ボタン: Web 版と同じ「d」のロゴを左に置く。
        // ロゴは Web 版の Remocon.vue に埋め込まれた SVG をそのまま
        // 素材化したもの (data_broadcast_d_logo)。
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
        // 「戻る」ボタン: Web 版と同じく、小さい矢印+文字。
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

        // 数字キー (Web 版は 1〜12 を3列に並べる。送る合図は 6〜17)。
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
        // この部分の真ん中に重ねる (Web 版と同じ置き場所)。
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

        // 閉じるボタン (パネルの右上、Web 版と同じ)。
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

        // 幕: 画面全体に薄くかぶさり、押すとパネルを閉じる (Web 版と同じ)。
        let backdrop = UIView()
        backdrop.backgroundColor = AppPalette.background.withAlphaComponent(0.5)
        backdrop.isHidden = true
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(hideRemotePanel)))

        view.addSubview(backdrop)
        view.addSubview(panel)
        // パネルの高さは Web 版と同じ 514pt を目安にし、置き場所側の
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
        // 中身の滑らせはこのしぐさが不成立になるまで待つ (チャンネル
        // パネルの左右スワイプと同じ作り)。ボタンの上で始まった指は
        // ドラッグにしない (判定は gestureRecognizerShouldBegin 側)。
        let panelPan = UIPanGestureRecognizer(target: self, action: #selector(handleRemotePanelPan(_:)))
        panelPan.delegate = self
        panelPan.maximumNumberOfTouches = 1
        panel.addGestureRecognizer(panelPan)
        panelScroll.panGestureRecognizer.require(toFail: panelPan)
        remotePanelPanGesture = panelPan
        // 仮置き (通常画面の置き場所)。出すたびに決め直す。
        applyRemotePanelPlacement(host: view, mode: .belowVideo)
        updateRemotePanelState()
    }

    /// リモコンのパネルの置き場所の種類。
    /// - belowVideo: 縦向きの通常画面。幕は映像の下の領域だけに敷き、
    ///   パネルは画面の下端に寄せる (映像には被せない)。
    /// - rightEdge: 全画面と、横向きの通常画面。幕は曇らせない (透明) で、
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
        // (回転や全画面の入り抜けを挟んで出し直すときはこちらに来る)。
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
    /// 収まる範囲でだけ動かす。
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
    /// 縦向きなら映像の下に、横向き (全画面を含む) なら右端に出す。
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

    /// リモコンのパネルを、動きなしで隠す。
    private func hideRemotePanelImmediately() {
        guard let backdrop = remoteBackdrop, let panel = remotePanel else { return }
        backdrop.layer.removeAllAnimations()
        panel.layer.removeAllAnimations()
        backdrop.isHidden = true
        panel.isHidden = true
    }

    /// 設定 (設定 → データ放送) の「データ放送機能を利用する」に
    /// 合わせて、入り口の出し分けと実行中の重ね合わせを切り替える。
    /// 画面に戻ってくるたびに確かめる。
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

    /// パネルの状態の見せ方を今の状態に合わせる。
    /// 始まっていて常駐文書まで開けていればキーをそのまま、
    /// それ以外は「データ」以外のキーを薄くして押せなくし、
    /// 読み込み中はぐるぐるを出す (Web 版の見せ方と同じ)。
    private func updateRemotePanelState() {
        let running = isDataBroadcastActive && dataBroadcastLoaded && !dataBroadcastStartFailed
        let loading = isDataBroadcastActive && !dataBroadcastLoaded && !dataBroadcastStartFailed
        for target in remoteDimmableViews {
            target.alpha = running ? 1 : 0.4
            target.isUserInteractionEnabled = running
        }
        // 読み込み中と、双方向の通信中はぐるぐるを出す (Web 版は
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
    /// 合図を送るだけにして文書側の作法に任せる (Web 版・テレビと同じ)。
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
        videoArea.insertSubview(webView, aboveSubview: videoView)
        bmlConstraints = [
            webView.topAnchor.constraint(equalTo: videoArea.topAnchor),
            webView.bottomAnchor.constraint(equalTo: videoArea.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: videoArea.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: videoArea.trailingAnchor),
        ]
        NSLayoutConstraint.activate(bmlConstraints)
        isDataBroadcastActive = true
        // データ放送の間はクロップを止める (文書側の画面と映像の
        // 位置がずれないように)。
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
    /// として扱う。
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

    /// ページ側から届く状態を、知らせ欄の文面に直す。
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

    // MARK: - 全画面 (再生画面の中の状態)

    /// 全画面ボタンの見た目を、全画面かどうかで切り替える
    /// (入るときは広げる矢印、戻すときは縮める矢印)。
    private func updateFullscreenEnterButton() {
        // 絵は本家の再生部品の全画面の絵で、入る・戻すとも同じ絵
        // (録画再生と同じ)。
        fullscreenEnterButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_full", pointSize: 24,
                                        fallbackSystemName: isFullscreen
                                            ? "arrow.down.right.and.arrow.up.left"
                                            : "arrow.up.left.and.arrow.down.right"),
            for: .normal)
        fullscreenEnterButton.tintColor = .white
        fullscreenEnterButton.accessibilityLabel = isFullscreen ? "全画面を終了する" : "全画面にする"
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
    /// 領域を画面いっぱいに広げ、パネルなどを隠し、横向きを要求
    /// する。映像の枠も、データ放送・コメント・字幕の重ね物も、
    /// 置き場所を変えないため、受信は途切れず、付け替えで操作が
    /// 固まることもない。
    private func enterFullscreen() {
#if canImport(VLCKit)
        guard vlcPlayer != nil else { return }
#endif
        guard !isFullscreen else { return }
        isFullscreen = true
        // 「⌄」は全画面では出さない (上部帯の終了ボタンと重なるため)。
        refreshMinimizeOverlayButton()
        // 開いていたリモコンのパネルは閉じる (置き場所が通常画面の
        // 前提のため。全画面では浮きボタンから出し直せる)。
        // ドラッグのずらしも既定へ戻す。
        hideRemotePanelImmediately()
        resetRemotePanelDragOffset()
        // 題名バーは通常画面でも隠しているため、全画面でも触らない
        // (録画再生と同じ)。
        // 開いているパネルは閉じる (全画面では土台だけにする)。
        closePanelIfNeeded()
        scrollView.isHidden = true
        videoAreaTopConstraint?.isActive = false
        videoHeightConstraint?.isActive = false
        NSLayoutConstraint.activate(videoAreaFullscreenConstraints)
        fsTopGradient.isHidden = false
        fsTopBar.isHidden = false
        // リモコンの浮きボタンは、全画面ではパネルの選択状態によらず
        // データ放送機能のオン/オフだけで出し分ける (以前の全画面と
        // 同じ扱い)。位置は操作の帯の上の右下で、操作類と一緒に
        // 出し入れされる (setControlsVisible)。
        remoteFloatingButton.isHidden = !SettingsStore.shared.dataBroadcastingEnabled
        // 浮きボタンの下端は、全画面では操作の帯の上の決まりへ切り替える。
        remoteButtonBottomNormalConstraint?.isActive = false
        remoteButtonBottomFullscreenConstraint?.isActive = true
        // 設定パネルが開いていれば、全画面の置き方 (映像への重ね) へ
        // 切り替える。
        applySettingsPanelPlacement()
        updateFullscreenEnterButton()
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

    /// 全画面を終え、通常の並びへ戻す。全画面で出していたリモコンの
    /// パネルは閉じる (以前の全画面を閉じるときと同じ扱い)。向きは、
    /// 端末の向きへ戻す要求を出す (入るときの横向きへの要求は、
    /// 戻す要求を出さないと残り続けるため)。
    @objc private func exitFullscreen() {
        guard isFullscreen else { return }
        isFullscreen = false
        // ドラッグのずらしも既定へ戻す。
        hideRemotePanelImmediately()
        resetRemotePanelDragOffset()
        // 題名バーは通常画面に戻っても出さない (この画面の間は
        // 隠したまま。録画再生と同じ)。
        // 土台の番組情報は常に出す (パネルは全画面へ入るときに
        // 閉じてある)。
        scrollView.isHidden = false
        NSLayoutConstraint.deactivate(videoAreaFullscreenConstraints)
        videoAreaTopConstraint?.isActive = true
        videoHeightConstraint?.isActive = true
        fsTopGradient.isHidden = true
        fsTopBar.isHidden = true
        // リモコンの浮きボタンの出し分けと透明度を、通常画面の
        // 扱いへ戻す。下端の決まりも通常画面 (画面の下端の右下) へ戻す。
        remoteFloatingButton.alpha = 1
        remoteFloatingButton.isUserInteractionEnabled = true
        remoteButtonBottomFullscreenConstraint?.isActive = false
        remoteButtonBottomNormalConstraint?.isActive = true
        updateRemoteButtonVisibility()
        // 設定パネルが開いていれば、通常画面の置き方 (縦向きでは
        // 下寄せ、横向きでは映像の下へ固定) へ戻す。
        applySettingsPanelPlacement()
        updateFullscreenEnterButton()
        // 「⌄」は通常画面に戻ったら出し直す。
        refreshMinimizeOverlayButton()
        setNeedsStatusBarAppearanceUpdate()
        restoreOrientationAfterFullscreen()
        view.setNeedsLayout()
    }

    private func refreshPlayPauseIcon() {
#if canImport(VLCKit)
        let playing = vlcPlayer?.isPlaying ?? false
        playPauseButton.setImage(
            UIImage.bundledTemplateIcon(
                named: playing ? "ic_dplayer_pause" : "ic_dplayer_play", pointSize: 36,
                fallbackSystemName: playing ? "pause.fill" : "play.fill"),
            for: .normal
        )
        // 止まっている間は操作帯を出したままにする (録画再生と同じ)。
        if !playing {
            setControlsVisible(true)
        } else {
            scheduleHideControls()
        }
#endif
    }
}

// MARK: - 常駐の入れ物 (ミニプレーヤー) からの読み取り口

extension LivePlayerViewController: MiniPlayerPlayable {
    /// 実際に映像が描かれている範囲 (自分の view の座標系)。
    /// VLC の描画先 (videoView) のうち、映像が描かれる子ビューの
    /// 枠を使う (録画再生の VLC 経路と同じ取り方)。取る手段が
    /// 無いときは描画先の枠で代用する。
    var miniPlayerPictureRect: CGRect {
        for subview in videoView.subviews {
            let rect = videoView.convert(subview.frame, to: view)
            if rect.width > 1, rect.height > 1 { return rect }
        }
        return videoView.convert(videoView.bounds, to: view)
    }

    /// 全画面の最中かどうか。
    var miniPlayerIsFullscreen: Bool { isFullscreen }

    /// いま再生中かどうか (小さい窓のボタンの絵の出し分け用)。
    var miniPlayerIsPlaying: Bool {
#if canImport(VLCKit)
        return vlcPlayer?.isPlaying ?? false
#else
        return false
#endif
    }

    /// 小さい窓の再生/一時停止ボタンから呼ばれる操作。
    /// 画面側の真ん中のボタンと同じ処理に集約する。
    func miniPlayerTogglePlayPause() {
        togglePlayPause()
    }

    /// 小さい窓へ移ったこと・広げた状態へ戻ったことを、入れ物側から
    /// 知らせる受け口 (録画再生と同じ扱い)。小さい窓の間は、
    /// 開いていたパネルを閉じ、情報欄を丸ごと隠し、操作の重ね物も
    /// 一切出さない。字幕とコメントの重ね物は対象外で、小さい窓
    /// でも従来どおり出す。
    func miniPlayerSetMiniAppearance(_ mini: Bool) {
        guard mini != miniPlayerIsMiniAppearance else { return }
        miniPlayerIsMiniAppearance = mini
        if mini {
            // パネルや設定が開いたまま小さい窓になると破綻するため、
            // 先に閉じる。選択中のパネルは番組情報へ戻す (保存は
            // しない。小窓化のたびに既定が書き換わらないように)。
            if openPanel != nil {
                selectedPanelTab = .program
                closePanelIfNeeded()
            }
            if settingsPanelOpen || cropPanelOpen {
                closeSettingsPanel()
            }
            hideRemotePanelImmediately()
            captureNoticeDismissWork?.cancel()
            captureNoticeDismissWork = nil
            captureNoticeView.alpha = 0
            // 情報欄は丸ごと隠す (切り取りの誤差が残っても、映像
            // より下の物は窓に入らない)。
            miniPlayerOverlayHiddenStates = [
                scrollView, remoteFloatingButton,
            ].map { (view: $0, wasHidden: $0.isHidden) }
            for entry in miniPlayerOverlayHiddenStates {
                entry.view.isHidden = true
            }
            // 操作の重ね物も、小さい窓の間は一切出さない (出し分け
            // の状態自体は変えず、反映だけ止める)。
            applyControlsVisibility()
        } else {
            for entry in miniPlayerOverlayHiddenStates {
                entry.view.isHidden = entry.wasHidden
            }
            miniPlayerOverlayHiddenStates = []
            applyControlsVisibility()
        }
    }
}

#if canImport(VLCKit)
// MARK: - 割り込み・出口の変更

extension LivePlayerViewController: PlaybackInterruptionHandling {
    /// イヤホンを抜くなどで音の出口の機器が外れたら、再生を
    /// 止める (スピーカーから急に音が出てしまわないように)。
    /// 止める経路は通常の一時停止と同じにし、ボタンの表示も
    /// そちらで合わせる。
    func playbackRouteDeviceBecameUnavailable() {
        if vlcPlayer?.isPlaying == true {
            pauseStream()
        }
    }

    /// 割り込み (通話など) が始まったら、再生中だった場合だけ
    /// 止めておく。割り込みが終わったときの再開の判定のために、
    /// 再生中だったかを控える。
    func playbackInterruptionBegan() {
        streamInterruptedWhilePlaying = vlcPlayer?.isPlaying ?? false
        if streamInterruptedWhilePlaying {
            pauseStream()
        }
    }

    /// 割り込みが終わったら、割り込みの前に再生していて、OS が
    /// 再開を勧めている場合だけ再生に戻す (再開の経路の中で、
    /// 音の仕組みも有効化し直される)。それ以外は止めたままに
    /// する。表示は一時停止の時点で実際の状態と合っている。
    func playbackInterruptionEnded(shouldResume: Bool) {
        let resume = streamInterruptedWhilePlaying && shouldResume
        streamInterruptedWhilePlaying = false
        if resume {
            playStream()
        }
    }
}

/// VLCKit の知らせの受け口 (プレイヤーごとに1つ作る)。
/// VLCKit 4 の知らせには送り主が付いてこないため、受け口が自分の
/// プレイヤーを控えておき、知らせと一緒に画面側へ渡す。画面側は
/// 今のプレイヤーと照合してから扱うため、古いプレイヤーの遅れた
/// 知らせが新しい再生に当たらなくなる。delegate は弱い参照のため、
/// 画面側がこの受け口を保持する。
/// 知らせは再生部品の鍵を持ったまま呼ばれるため、受け口の中では
/// 再生部品への問い合わせはせず、メイン側へ渡すだけにする。
private final class VLCStateRelay: NSObject, VLCMediaPlayerDelegate {
    weak var player: VLCMediaPlayer?
    private let onState: (VLCMediaPlayer, VLCMediaPlayerState) -> Void
    private let onBuffering: ((VLCMediaPlayer, Float) -> Void)?

    init(player: VLCMediaPlayer,
         onState: @escaping (VLCMediaPlayer, VLCMediaPlayerState) -> Void,
         onBuffering: ((VLCMediaPlayer, Float) -> Void)? = nil) {
        self.player = player
        self.onState = onState
        self.onBuffering = onBuffering
    }

    func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        guard let player else { return }
        let onState = self.onState
        DispatchQueue.main.async { onState(player, newState) }
    }

    func mediaPlayerBufferingChanged(_ progress: Float) {
        guard let player, let onBuffering else { return }
        DispatchQueue.main.async { onBuffering(player, progress) }
    }
}

extension LivePlayerViewController {
    /// VLC 側の状態変化 (再生開始・停止・終了など) に、画面内のボタンと
    /// ロック画面の表示を追随させる。
    /// 知らせは受け口 (VLCStateRelay) 経由で届き、送り主が今の
    /// プレイヤーであることは受け口側で照合済み。ここはメイン側で
    /// 呼ばれる。
    private func handleVLCStateChanged(_ newState: VLCMediaPlayerState) {
        // VLC の経路では、映像を再生している間は画面が自動で
        // 消えないようにする (一時停止・終了・音声のみの間は戻す)。
        PlaybackAudioSession.shared.setVLCPlaybackKeepsScreenOn(
            (newState == .playing || newState == .opening) && !audioOnly)
        // 小窓再生の窓側へ、再生の状態が変わったことを知らせ
        // 直す (窓側の表示が今の状態に追いつくように)。
        vlcPiPDrawable?.invalidatePlaybackState()
        // 一時停止の直後に「止まった」が届いたかどうかを控える
        // (利用者が止めている間に流れが切れた場合の扱い分けに使う)。
        if newState == .paused {
            liveWasPausedBeforeStop = true
        } else if newState == .playing {
            liveWasPausedBeforeStop = false
        }
        if newState == .error {
            // 失敗の表示は、開始前と開始後で分ける (録画側と同じ
            // 文言)。真っ黒のまま無言にはしない。
            if didStartPlaying {
                messageLabel.text = "再生中にエラーが発生し、再生が止まりました。"
            } else {
                messageLabel.text = "再生を開始できませんでした。"
            }
        } else if newState == .playing {
            // 再生が始まったので、開始の見張りは止める。
            didStartPlaying = true
            // 自動のつなぎ直しの回数も消す (切れては繋ぎ直す、を
            // 繰り返すたびに上限まで使えるようにするため)。
            liveReconnectAttempts = 0
            liveReconnectWorkItem?.cancel()
            liveReconnectWorkItem = nil
            // 再生が実際に始まった合図で、消去タイマーを必ず
            // 仕掛ける (録画再生と同じ。開いた直後は画面の
            // 出入りの時点ではまだ再生が始まっておらず、仕掛け
            // られないままになるため)。
            scheduleHideControls()
            startWatchdog?.invalidate()
            startWatchdog = nil
            // 失敗や切断の知らせを出していた場合は、始まったので消す。
            if ["再生を開始できませんでした。",
                "再生中にエラーが発生し、再生が止まりました。",
                "放送の受信が止まりました。",
                "放送の受信が止まりました。自動でつなぎ直します。"]
                .contains(messageLabel.text ?? "") {
                messageLabel.text = nil
            }
        } else if newState == .stopped {
            // 自分で止めた場合は delegate を先に外してあるため、
            // ここへ届く「止まった」は、受信が切れたものとして
            // 扱う (VLCKit 4 では、切れた場合にエラーを経由せず
            // この知らせだけが届く)。真っ黒のまま無言にせず、
            // 知らせたうえで自動でつなぎ直す。利用者が一時停止
            // している間に切れた場合は、つなぎ直さず知らせだけ
            // にする (勝手に再生を再開しないため)。
            if liveWasPausedBeforeStop {
                messageLabel.text = "放送の受信が止まりました。"
            } else {
                scheduleLiveReconnect()
            }
        }
        refreshPlayPauseIcon()
        miniPlayerPlayStateDidChange?()
        updateCaptureButton()
        updateCommentClock()
        updateNowPlaying()
        // 画質の切り替え後に再生が始まったら、切り替え完了時点の
        // 書き戻しを行う (開始時点で書き戻したのと同じ値を、
        // 完了の合図としてもう一度保存する)。
        if newState == .playing,
           let pending = pendingQualityWriteBack,
           pending == quality {
            SettingsStore.shared.setStreamingQuality(pending, media: .tv, profile: profile)
            pendingQualityWriteBack = nil
        }
    }
}

#endif

// MARK: - パネルの一覧 (チャンネル/コメント)

extension LivePlayerViewController: UITableViewDataSource, UITableViewDelegate {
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
            // 並びが組み直された直後など、行の対応が合わないときは
            // 無理に読まず、空の行を返す (落ちないための守り)。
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
        // 使い回しのセルをそのまま返すと前の行の表示が残るため、
        // 対応が合わないときは空のセルを返す。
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
        // 選局は次の回しへ回す。触れた処理の最中に今の画面を入れ替えると、
        // 一覧側の残りの処理が、壊れた後の画面や一覧に触れてしまい、
        // アプリが落ちる (実機で発生したため、この形に変えた)。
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

extension LivePlayerViewController: UIGestureRecognizerDelegate {
    /// リモコンのパネルのドラッグのため、指が触れ始めた場所を控える。
    /// 他のしぐさについては、今までどおり受け付ける。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === remotePanelPanGesture, let panel = remotePanel {
            remotePanelDragTouchStart = touch.location(in: panel)
        }
        return true
    }

    /// チャンネルパネルの左右スワイプのしぐさが成立するかどうか。
    /// 横方向の動きのときだけ true を返し、縦方向のときは false で
    /// 即座に不成立にすることで、縦スクロールが遅れずに始まるように
    /// する (生放送一覧と同じ判定の仕方)。向きの判定は、速度が出て
    /// いれば速度、無ければ移動量という具合に、1つのベクトルで
    /// そろえて行う。
    /// リモコンのパネルのドラッグについては、ボタンの上で始まった指は
    /// 成立させない (ボタンと、パネルの中身の滑らせに任せる)。
    /// ボタン以外の場所で始まった指は、動き始めた時点で成立し、
    /// ドラッグになる。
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

extension LivePlayerViewController: UITextFieldDelegate {
    /// 送信キーでもコメントを送る。
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === commentTextField {
            sendCommentTapped()
        }
        return true
    }
}

/// 生放送のコメント一覧の1行 (本文 + 時刻 + 操作ボタン)。
/// 自分の投稿は、地の色を変えて目印にする。
final class LiveCommentListCell: UITableViewCell {
    static let reuseID = "LiveCommentListCell"

    var onMenu: (() -> Void)?

    private let bodyLabel = UILabel()
    private let timeLabel = UILabel()
    private let menuButton = RippleButton()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none

        bodyLabel.textColor = AppPalette.text
        bodyLabel.font = .scaledSystemFont(ofSize: 13)
        bodyLabel.numberOfLines = 0
        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bodyLabel)

        timeLabel.textColor = AppPalette.metaText
        timeLabel.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(timeLabel)

        menuButton.setImage(
            UIImage(systemName: "ellipsis",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 14)),
            for: .normal)
        menuButton.tintColor = AppPalette.metaText
        menuButton.addTarget(self, action: #selector(menuTapped), for: .touchUpInside)
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(menuButton)

        NSLayoutConstraint.activate([
            bodyLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            bodyLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
            bodyLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            timeLabel.centerYAnchor.constraint(equalTo: bodyLabel.centerYAnchor),
            timeLabel.leadingAnchor.constraint(equalTo: bodyLabel.trailingAnchor, constant: 10),
            menuButton.centerYAnchor.constraint(equalTo: bodyLabel.centerYAnchor),
            menuButton.leadingAnchor.constraint(equalTo: timeLabel.trailingAnchor, constant: 4),
            menuButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            menuButton.widthAnchor.constraint(equalToConstant: 32),
            menuButton.heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(with comment: LiveJikkyoComment) {
        bodyLabel.text = comment.text
        timeLabel.text = comment.timeText
        contentView.backgroundColor = comment.myPost
            ? AppPalette.panel.withAlphaComponent(0.6) : .clear
    }

    @objc private func menuTapped() {
        onMenu?()
    }
}
