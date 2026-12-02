import AVFoundation
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // iOS の「設定」アプリ側で接続先が書き換えられていたら、
        // 前のサーバーのログインを失効させる (起動時の照合)。
        SettingsStore.shared.invalidateLoginIfConnectionChanged()
        // 音声のみ再生やバックグラウンド再生のために、再生用のオーディオセッションにしておく。
        // 失敗を握りつぶすと音声のみ再生などが動かない原因が追えないため、
        // 失敗したら記録に残す (利用者への表示はしない)。
        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.playback, mode: .moviePlayback)
            try audioSession.setActive(true)
        } catch {
            NSLog("音声の仕組みの初期設定に失敗しました: %@", error.localizedDescription)
        }
        // オフライン動画の背景ダウンロードが残っていれば、進み具合の
        // 表示へ戻す (完了は背景セッションの受け手が処理する)。
        OfflineDownloadManager.shared.restoreInProgressTasksIfNeeded()
        return true
    }

    /// 背景ダウンロードの続きでアプリが起こされたときの受け口。
    /// 完了の知らせはダウンロードの担当へ渡し、担当側の処理が
    /// すべて終わった時点で呼ばれる形にする。
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        OfflineDownloadManager.shared.backgroundCompletionHandler = completionHandler
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
}
