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
        // 音声のみ再生やバックグラウンド再生のために、再生用の
        // オーディオセッションの種類だけ用意しておく。有効化は
        // 再生を始めるときに行う (開いただけで有効化すると、
        // 他のアプリの音楽が止まってしまうため)。
        PlaybackAudioSession.shared.configureCategory()
        // オフライン動画の置き場に、控えに無いファイルが残って
        // いれば掃除する (本体を置いた直後にアプリが止められた
        // 場合の実物や、一時ファイルの残り)。
        OfflineVideoLibrary.shared.removeOrphanedFiles()
        // ダウンロードの完了・失敗を端末の通知で知らせる部品を
        // 登録しておく (許可の要求はここでは行わず、ダウンロードを
        // 始めるときに行う)。
        DownloadCompletionNotifier.shared.install()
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
