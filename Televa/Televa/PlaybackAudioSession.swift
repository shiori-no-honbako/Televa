import AVFoundation
import UIKit

/// 再生中の割り込み (通話など) と、音の出口の変更 (イヤホンを
/// 抜くなど) への対応の受け口。VLC の経路は OS 側で面倒を
/// 見てもらえないため、再生中の画面が自分で受ける。
/// AVPlayer の経路は OS 側で対応するため、受け口は VLC の
/// 経路で再生している間だけ登録される。
protocol PlaybackInterruptionHandling: AnyObject {
    /// 音の出口の機器が外れた (イヤホンを抜いたなど)。
    func playbackRouteDeviceBecameUnavailable()
    /// 割り込みが始まった (通話の着信など)。
    func playbackInterruptionBegan()
    /// 割り込みが終わった。shouldResume は、OS が再開を
    /// 勧めているかどうか。
    func playbackInterruptionEnded(shouldResume: Bool)
}

/// 再生に使う音の仕組み (オーディオセッション) の用意と、
/// 有効化・無効化をまとめる担当。
///
/// 起動時は種類 (カテゴリ) の設定だけにし、有効化は再生を
/// 始める直前に行う。アプリを開いただけで有効化すると、
/// 他のアプリの音楽やポッドキャストが止まってしまうため。
/// 再生を終えたら、他のアプリへ再開してよいことを知らせる
/// 形で無効化する。有効化・無効化の置き場は再生画面ごとに
/// 開始・終了の経路へ集約し、ここへ一本化する。
final class PlaybackAudioSession {
    static let shared = PlaybackAudioSession()

    /// VLC の経路で再生中の画面 (割り込み・出口の変更の受け先)。
    /// 同時に再生するのは1つだけの前提で、弱い参照で持つ
    /// (画面が消えたら自然に外れる)。
    weak var interruptionHandler: PlaybackInterruptionHandling?

    private init() {
        // 割り込みと出口の変更は、再生中かどうかによらず受けて
        // おき、届いた時点で登録されている受け先へ振り分ける。
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification, object: nil)
        center.addObserver(
            self, selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification, object: nil)
    }

    /// 起動時の用意。種類の設定だけを行い、有効化はしない
    /// (有効化は再生を始めるとき)。
    /// 失敗を握りつぶすと音声のみ再生などが動かない原因が
    /// 追えないため、失敗したら記録に残す (利用者への表示はしない)。
    func configureCategory() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        } catch {
            NSLog("音声の仕組みの初期設定に失敗しました: %@", error.localizedDescription)
        }
    }

    /// 再生を始める直前の有効化。種類の設定もあわせて行う
    /// (割り込みの後などで、種類が戻っている場合に備える)。
    func activate() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            NSLog("音声の仕組みの有効化に失敗しました: %@", error.localizedDescription)
        }
    }

    /// 再生を終えたときの無効化。他のアプリへ、再開してよい
    /// ことを知らせる形にする。
    func deactivate() {
        do {
            try AVAudioSession.sharedInstance().setActive(
                false, options: .notifyOthersOnDeactivation)
        } catch {
            NSLog("音声の仕組みの無効化に失敗しました: %@", error.localizedDescription)
        }
    }

    /// VLC の経路で映像を再生している間だけ、画面が自動で
    /// 消えないようにする。VLC には AVPlayer のような OS 側の
    /// 面倒見が無いため、再生状態に合わせてこちらで出し入れ
    /// する。AVPlayer の経路では呼ばない。
    func setVLCPlaybackKeepsScreenOn(_ keepsOn: Bool) {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = keepsOn
        }
    }

    /// 音の出口の変更。機器が外れたときだけ、受け先へ渡す
    /// (スピーカーから急に音が出てしまわないようにするため)。
    @objc private func handleRouteChange(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
              reason == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async { [weak self] in
            self?.interruptionHandler?.playbackRouteDeviceBecameUnavailable()
        }
    }

    /// 割り込み (通話など) の始まりと終わりを受け先へ渡す。
    /// 終わりのときは、OS が再開を勧めているかも一緒に渡す
    /// (再開するかどうかと、そのときの有効化は受け先が決める)。
    @objc private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            DispatchQueue.main.async { [weak self] in
                self?.interruptionHandler?.playbackInterruptionBegan()
            }
        case .ended:
            let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(
                rawValue: optionsRaw).contains(.shouldResume)
            DispatchQueue.main.async { [weak self] in
                self?.interruptionHandler?.playbackInterruptionEnded(shouldResume: shouldResume)
            }
        @unknown default:
            break
        }
    }
}
