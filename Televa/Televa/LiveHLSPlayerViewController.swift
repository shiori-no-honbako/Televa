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

/// 生放送を HLS で再生する試作の画面。
/// AVPlayer で再生するため、PiP が標準の仕組みで効く。
/// チャンネルの切り替えやパネル類は持たず、再生だけの最小構成。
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
    private var didFallback = false

    /// 小さい窓へ移る「⌄」ボタン。映像の左上に重ねて出す (録画・
    /// VLC の画面と同じ置き場所)。AVPlayerViewController 自前の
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

    private let messageLabel: UILabel = {
        let label = UILabel()
        label.textColor = .white
        label.font = .systemFont(ofSize: 15)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    init(channel: LiveChannel) {
        self.channel = channel
        // 画質と回線の区分の決め方は、従来の再生画面と同じ。
        // ただし HLS の画面では、HEVC 系の画質を同じ段階の
        // H.264 系に振り替える (hlsQuality の説明参照)。
        let profile = SettingsStore.shared.initialPlaybackProfile()
        self.profile = profile
        self.quality = Self.hlsQuality(
            SettingsStore.shared.streamingQuality(media: .tv, profile: profile))
        super.init(nibName: nil, bundle: nil)
        title = channel.name
        hidesBottomBarWhenPushed = true
    }

    /// HLS の画面で使う画質を決める。HEVC 系 ("-hevc" 付き) の
    /// セグメントは、H.265 の映像を MPEG-TS に載せた形で、
    /// iPhone の HLS 再生では受け付けられない。そのため HEVC 系
    /// なら "-hevc" を外し、同じ段階の H.264 系で開く
    /// (例: "480p-hevc" → "480p")。"-24fps" の指定はそのまま
    /// 残す。従来の再生画面 (VLC) はこの振り替えを受けず、
    /// 今までどおりの画質で開く。
    private static func hlsQuality(_ quality: String) -> String {
        quality.replacingOccurrences(of: "-hevc", with: "")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 上の題名バー (ナビゲーションバー) は出さない (録画再生・
        // 従来の生放送画面と同じ)。チャンネル名は下の番組情報にも
        // 出ているため重複になる。戻る・小さくする手段は、映像の
        // 左上の「⌄」にそろえる。
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 隠していた題名バーを戻す (この画面の間だけ隠しているため)。
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 再生は常に1つだけにそろえるのは、開く側 (常駐の入れ物が
        // 前の再生を片付けてから出す) が担う。この画面自身が
        // 入れ物の中で開かれる場合もあるため、ここでは片付けない。
        view.backgroundColor = .black

        let playerViewController = AVPlayerViewController()
        playerViewController.allowsPictureInPicturePlayback = true
        playerViewController.canStartPictureInPictureAutomaticallyFromInline = true
        addChild(playerViewController)
        playerViewController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(playerViewController.view)
        NSLayoutConstraint.activate([
            playerViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            playerViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            playerViewController.view.topAnchor.constraint(equalTo: view.topAnchor),
            playerViewController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        playerViewController.didMove(toParent: self)
        self.playerViewController = playerViewController

        view.addSubview(messageLabel)
        NSLayoutConstraint.activate([
            messageLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            messageLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
        ])

        // 小さい窓へ移る「⌄」ボタン (映像の左上、録画・VLC の画面と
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
        view.addSubview(minimizeOverlayButton)
        NSLayoutConstraint.activate([
            minimizeOverlayButton.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            minimizeOverlayButton.leadingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            minimizeOverlayButton.widthAnchor.constraint(equalToConstant: 44),
            minimizeOverlayButton.heightAnchor.constraint(equalToConstant: 44),
        ])
        refreshMinimizeOverlayButton()

        startPlayback()
    }

    /// 映像の左上の「⌄」の出し分け。出せるのは、小さい窓への
    /// 受け口がある (入れ物の中で開かれている) ときだけ。
    private func refreshMinimizeOverlayButton() {
        minimizeOverlayButton.isHidden = miniPlayerMinimizeRequested == nil
            || miniPlayerIsMiniAppearance
    }

    @objc private func minimizeOverlayTapped() {
        miniPlayerMinimizeRequested?()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // この画面を離れるときだけ止める (別の画面を上に重ねた
        // ときは止めない)。
        if isMovingFromParent || isBeingDismissed {
            stopPlayback()
        }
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
        player?.pause()
        player = nil
        playerViewController?.player = nil
    }

    private func showMessage(_ text: String) {
        messageLabel.text = text
        messageLabel.isHidden = false
    }
}

// MARK: - 常駐の入れ物 (ミニプレーヤー) からの読み取り口

extension LiveHLSPlayerViewController: MiniPlayerPlayable {
    /// 実際に映像が描かれている範囲 (自分の view の座標系)。
    /// AVPlayerViewController が報告する映像の範囲を使う。
    /// まだ再生が始まっていないなどで取れないときは、画面全体で代用する。
    var miniPlayerPictureRect: CGRect {
        if let playerViewController, playerViewController.view.superview != nil {
            let rect = playerViewController.videoBounds
            if rect.width > 1, rect.height > 1 {
                return playerViewController.view.convert(rect, to: view)
            }
        }
        return view.bounds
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
    /// 知らせる受け口。小さい窓の間は知らせ文を隠し、「⌄」も畳む
    /// (中身への操作は入れ物側で止めている)。
    func miniPlayerSetMiniAppearance(_ mini: Bool) {
        guard mini != miniPlayerIsMiniAppearance else { return }
        miniPlayerIsMiniAppearance = mini
        if mini {
            messageLabel.isHidden = true
        }
        refreshMinimizeOverlayButton()
    }
}
