import Foundation
import Network

/// 現在の接続がモバイル回線かどうかを見張る部品。
///
/// 使い方: 再生を始めるときに `SettingsStore.initialPlaybackProfile()` 経由で
/// 読み、その再生で使う画質の区分 (Wi-Fi 回線時 / モバイル回線時) を決める
/// (手動切り替えの記憶があれば、そちらが優先される)。
/// 再生の途中で回線が切り替わっても、再生中の画質は変えない
/// (録画再生はサーバー側のセッションと画質がひも付いていて、途中で画質だけ
/// 変える要求はエラーになるため。切り替わった回線は次に再生を始めるときから効く)。
/// これは Web 版の動き (画質の区分はプレイヤーを作るときに決まる) と同じ。
final class NetworkMonitor {
    static let shared = NetworkMonitor()

    private let monitor = NWPathMonitor()
    /// 読み書きの同期用 (書き込みは見張り用のキューから、読み取りは
    /// 主にメインスレッドから行われるため)。
    private let stateLock = NSLock()
    private var storedIsCellular = false
    /// モバイル回線でつながっているか。経路がまだ取れていない間は false
    /// (Wi-Fi 扱い。Web 版でも判定できない環境は Wi-Fi 扱い)。
    var isCellular: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return storedIsCellular
    }

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            // 判定は「経路の費用」で行う。VPN を使うと経路の
            // 種別が utun になり、cellular かどうかでは判定できず、
            // VPN の下がモバイル回線でも Wi-Fi 側に倒れてしまう
            // ため。isExpensive はモバイル回線やテザリングの経路で
            // 真になり、VPN の下の回線の性質も引き継がれる。
            // isConstrained (低データモード) も、通信を抑える側
            // として同じ扱いにする。
            guard let self else { return }
            self.stateLock.lock()
            self.storedIsCellular = path.isExpensive || path.isConstrained
            self.stateLock.unlock()
        }
        monitor.start(queue: DispatchQueue(
            label: "jp.tatsuya0902.konomitv.viewer.network-monitor"))
    }

    /// いま再生を始めるときに使う回線の区分。
    var currentProfile: PlaybackProfile {
        isCellular ? .cellular : .wifi
    }
}
