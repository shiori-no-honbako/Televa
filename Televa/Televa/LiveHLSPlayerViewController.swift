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
        let profile = SettingsStore.shared.initialPlaybackProfile()
        self.profile = profile
        self.quality = SettingsStore.shared.streamingQuality(media: .tv, profile: profile)
        super.init(nibName: nil, bundle: nil)
        title = channel.name
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 再生は常に1つだけにそろえる (従来の再生画面と同じ片付け)。
        mainTabBarController?.closeMiniPlayerSession()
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

        startPlayback()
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
