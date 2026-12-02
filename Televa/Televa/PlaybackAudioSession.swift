import AVFoundation
import UIKit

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

    private init() {}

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
}
