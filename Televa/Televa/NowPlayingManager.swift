import MediaPlayer
import UIKit

/// ロック画面やコントロールセンターに出る「再生中」表示 (MPNowPlayingInfoCenter) と、
/// そちらからの操作 (MPRemoteCommandCenter) をまとめて扱う。
/// 再生画面 (録画・生放送) が再生を始めるときに所有権を取り、終わるときに手放す。
/// 操作は所有中の画面へそのまま渡すので、アプリ内の表示とずれない。
final class NowPlayingManager {
    static let shared = NowPlayingManager()

    /// 所有中の画面が受け付ける操作。録画だけが持つ操作は任意 (生放送は nil)。
    struct Handlers {
        var play: () -> Void
        var pause: () -> Void
        /// イヤホンのボタンなど、再生と停止が1つの操作になっているもの用。
        var togglePlayPause: () -> Void
        var skipForward: (() -> Void)?
        var skipBackward: (() -> Void)?
        var seekTo: ((Double) -> Void)?
        /// 車のナビやイヤホンの「次へ／前へ」。録画ではチャプター移動につなぐ。
        var nextChapter: (() -> Void)?
        var previousChapter: (() -> Void)?
    }

    /// 持ち主は弱い参照で持つ。番号 (ObjectIdentifier) で覚えると、
    /// 解放されたあとに同じ番号が別の画面へ使い回された場合に
    /// 取り違える可能性がわずかにあるため。
    private weak var owner: AnyObject?
    private var handlers: Handlers?
    private var artwork: MPMediaItemArtwork?

    /// 最後に「再生中」表示へ渡した録画再生の内容の控え。
    /// 0.5 秒ごとの呼び直しで内容が同じなら渡し直さない
    /// (その間の進みは、OS が再生速度から計算する)。
    private var lastRecordedInfo: (title: String, subtitle: String?,
                                    duration: Double, rate: Double,
                                    elapsed: Double, publishedAt: Date)?

    private init() {
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        center.playCommand.addTarget { [weak self] _ in
            self?.dispatch { $0.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.dispatch { $0.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.dispatch { $0.togglePlayPause() }
            return .success
        }
        center.skipForwardCommand.addTarget { [weak self] _ in
            self?.dispatch { $0.skipForward?() }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] _ in
            self?.dispatch { $0.skipBackward?() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let position = event.positionTime
            self?.dispatch { $0.seekTo?(position) }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.dispatch { $0.nextChapter?() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.dispatch { $0.previousChapter?() }
            return .success
        }
        updateCommandAvailability()
    }

    private func dispatch(_ action: @escaping (Handlers) -> Void) {
        // 受け口は呼び出し時点のものを控えて使う。メイン側の実行を
        // 待つ間に持ち主が入れ替わっていたら、操作が新しい画面へ
        // 届いてしまうため。持ち主が既に解放されていたら、
        // 残っている受け口へは届けない。
        guard owner != nil, let handlers else { return }
        DispatchQueue.main.async {
            action(handlers)
        }
    }

    // MARK: - 所有権

    /// 再生を始める画面が呼ぶ。前の所有者が残っていれば引き継ぐ。
    func begin(owner: AnyObject, handlers: Handlers) {
        self.owner = owner
        self.handlers = handlers
        artwork = nil
        lastRecordedInfo = nil
        // リモート操作のスキップ間隔は、録画再生の設定値に合わせておく
        // (実際の移動は所有中の画面の設定値どおりの処理で行われる)。
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: SettingsStore.shared.skipSeconds)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: SettingsStore.shared.skipSeconds)]
        updateCommandAvailability()
    }

    /// 再生を終える画面が呼ぶ。所有者でない画面から呼ばれても何もしない
    /// (録画と生放送を行き来したときに、新しい方の表示を消してしまわないため)。
    func end(owner: AnyObject) {
        guard self.owner === owner else { return }
        self.owner = nil
        handlers = nil
        artwork = nil
        lastRecordedInfo = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        updateCommandAvailability()
    }

    private func updateCommandAvailability() {
        let center = MPRemoteCommandCenter.shared()
        let active = handlers != nil
        center.playCommand.isEnabled = active
        center.pauseCommand.isEnabled = active
        center.togglePlayPauseCommand.isEnabled = active
        center.skipForwardCommand.isEnabled = handlers?.skipForward != nil
        center.skipBackwardCommand.isEnabled = handlers?.skipBackward != nil
        center.changePlaybackPositionCommand.isEnabled = handlers?.seekTo != nil
        center.nextTrackCommand.isEnabled = handlers?.nextChapter != nil
        center.previousTrackCommand.isEnabled = handlers?.previousChapter != nil
    }

    // MARK: - 表示の更新

    /// 録画再生の表示。位置と長さを持ち、再生の進行に合わせて呼び直す。
    func updateRecorded(owner: AnyObject, title: String, subtitle: String?, elapsed: Double, duration: Double, rate: Double) {
        guard self.owner === owner else { return }
        // 内容が前回と同じで、位置も再生速度からの計算どおりに
        // 進んでいるだけなら、渡し直さない (渡し直すと、その間の
        // 進みを OS が計算する仕組みが活きないため)。
        if let last = lastRecordedInfo,
           last.title == title, last.subtitle == subtitle,
           last.duration == duration, last.rate == rate {
            let expected = last.elapsed
                + rate * Date().timeIntervalSince(last.publishedAt)
            if abs(elapsed - expected) <= 2 {
                return
            }
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        if let subtitle {
            info[MPMediaItemPropertyArtist] = subtitle
        }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        lastRecordedInfo = (title: title, subtitle: subtitle,
                            duration: duration, rate: rate,
                            elapsed: elapsed, publishedAt: Date())
    }

    /// 生放送の表示。位置や長さは出さず、再生中かどうかだけを持つ。
    func updateLive(owner: AnyObject, title: String, subtitle: String?, isPlaying: Bool) {
        guard self.owner === owner else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyIsLiveStream: true,
        ]
        if let subtitle {
            info[MPMediaItemPropertyArtist] = subtitle
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// サムネイル画像をアートワークとして差し込む (録画用)。
    func setArtwork(owner: AnyObject, image: UIImage) {
        guard self.owner === owner else { return }
        let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        self.artwork = artwork
        if var info = MPNowPlayingInfoCenter.default().nowPlayingInfo {
            info[MPMediaItemPropertyArtwork] = artwork
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
        // 表示の控えは捨て、次の更新で渡し直させる (控えと実際の
        // 表示がずれたまま、更新が省かれ続けないように)。
        lastRecordedInfo = nil
    }
}
