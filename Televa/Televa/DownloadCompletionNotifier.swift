import UIKit
import UserNotifications

/// オフライン動画のダウンロードが終わったときに、端末の通知で
/// 知らせる部品。完了と失敗の両方を扱う。
/// 進み具合のパーセントは通知しない (アプリが裏に回ると、進み具合の
/// 連絡自体が届かなくなるため)。
/// 通知を押したら、マイページのタブへ切り替えてオフライン動画の
/// 一覧を開く。
final class DownloadCompletionNotifier: NSObject {
    static let shared = DownloadCompletionNotifier()

    /// 通知の userInfo に入れる行き先の印。
    private static let destinationKey = "DownloadNotificationDestination"
    private static let offlineVideosDestination = "offlineVideos"

    private override init() {
        super.init()
    }

    /// 通知センターの受け手として登録する (AppDelegate の起動処理
    /// から呼ぶ)。許可の要求はここでは行わない。
    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// 通知の許可を、まだ決まっていない場合にだけ求める。
    /// ダウンロードを始める操作のときに呼ぶ (アプリの起動時には
    /// 求めない)。許可が得られなくても、ダウンロード自体は
    /// 今までどおり進む。
    func requestAuthorizationIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
    }

    /// ダウンロードの完了を知らせる。本文は番組名。
    func notifyDownloadCompleted(videoID: Int, title: String) {
        post(identifier: "download-completed-\(videoID)",
             heading: "ダウンロードが完了しました", body: title)
    }

    /// ダウンロードの失敗を知らせる。本文は番組名。
    func notifyDownloadFailed(videoID: Int, title: String) {
        post(identifier: "download-failed-\(videoID)",
             heading: "ダウンロードに失敗しました", body: title)
    }

    private func post(identifier: String, heading: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            // 許可が得られていない場合は出さない。
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                break
            default:
                return
            }
            let content = UNMutableNotificationContent()
            content.title = heading
            content.body = body
            content.sound = .default
            content.userInfo = [Self.destinationKey: Self.offlineVideosDestination]
            let request = UNNotificationRequest(
                identifier: identifier, content: content, trigger: nil)
            center.add(request) { _ in }
        }
    }

    /// オフライン動画の一覧を開く。ルートがタブ画面でない場合
    /// (接続先の未設定など) は何もせず、アプリが開くところまでにする。
    private static func openOfflineVideos() {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        guard let tabController = window?.rootViewController as? MainTabBarController
        else { return }
        // マイページはタブ番号 4 (SceneDelegate の並び)。
        tabController.selectedIndex = 4
        guard let navigation = tabController.selectedTabViewController else { return }
        if navigation.topViewController is OfflineVideosViewController { return }
        navigation.popToRootViewController(animated: false)
        navigation.pushViewController(OfflineVideosViewController(), animated: true)
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension DownloadCompletionNotifier: UNUserNotificationCenterDelegate {
    /// アプリが前面にある間に届いた通知は、バナーと通知一覧だけに
    /// 出して、音は鳴らさない。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    /// 通知が押されたら、オフライン動画の一覧を開く。
    /// アプリが止まった状態から開かれた場合は、画面の組み立てが
    /// まだ済んでいないことがあるため、そのときは少し待って
    /// もう一度だけ試す。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        if (userInfo[Self.destinationKey] as? String) == Self.offlineVideosDestination {
            DispatchQueue.main.async {
                Self.openOfflineVideos()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    // 一覧が既に開いていれば、この呼び出しは何もしない。
                    Self.openOfflineVideos()
                }
            }
        }
        completionHandler()
    }
}
