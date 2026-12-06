import Foundation
import UIKit

extension Notification.Name {
    /// オフライン動画のダウンロードの進み具合が変わったときの通知。
    /// 管理画面と、一覧のカードの印を出し直すために使う。
    static let offlineDownloadsDidChange = Notification.Name("OfflineDownloadsDidChange")
}

/// 変換・ダウンロードの進み具合 (録画 ID ごとに持つ)。
enum OfflineDownloadPhase: Equatable {
    /// 変換の順番待ち。
    case waitingConversion
    /// 変換中。progress はおよその ％ (分からないときは nil)。
    case converting(progress: Double?)
    /// ダウンロード中。fraction は 0.0〜1.0 (全体の大きさが
    /// 分からない間は 0 のまま)。
    case downloading(fraction: Double)
    /// 失敗。message は利用者向けの文。
    case failed(message: String)
}

/// ダウンロードの開始を相談した結果。
enum OfflinePrepareResult {
    /// 変換版が出来ている。大きさを確認してからダウンロードを始める。
    case readyToDownload(ConversionStatus)
    /// 変換を要求し (または変換中を検知し)、出来上がりを見張り始めた。
    /// 変換が終われば、そのまま自動でダウンロードを始める。
    case conversionInProgress
    /// 変換を要求したら即座に出来ていたため、確認なしで
    /// そのままダウンロードを始めた。
    case downloadingStarted
    /// 既に変換・ダウンロードが進んでいる。
    case alreadyInProgress
    /// 既にダウンロード済み。
    case alreadyDownloaded
    /// サーバーに変換の口が無い。
    case apiUnavailable
    /// 失敗 (利用者向けの文)。
    case failed(String)
}

/// オフライン動画の変換の見張りとダウンロードを担う部品。
/// 変換はサーバーの仕事で、アプリは状態を定期的に見に行く。
/// 本体のダウンロードは URLSession の背景ダウンロードを使い、
/// アプリを閉じても OS の仕組みで続く (再開も OS が行う)。
/// 状態は録画 ID ごとに持ち、変化は通知で知らせる。
final class OfflineDownloadManager: NSObject {
    static let shared = OfflineDownloadManager()

    /// サーバーに変換の口があるか。nil は未確認。
    /// 状態取得が一度でも成功すれば true、失敗すれば false。
    /// 入口 (メニューの「ダウンロード」) は、これが true のときだけ出す。
    private(set) var conversionAPIAvailable: Bool?

    private let lock = NSLock()
    private var phases: [Int: OfflineDownloadPhase] = [:]
    /// 最後に通知した進み具合 (録画 ID ごと)。通知を出すかの判断を、
    /// 直前の値ではなく前回通知した値と比べて行うために持つ。
    private var lastNotifiedPhases: [Int: OfflineDownloadPhase] = [:]
    private var pollTasks: [Int: Task<Void, Never>] = [:]
    private var downloadTasks: [Int: URLSessionDownloadTask] = [:]
    /// ダウンロードのバイト数の控え (受けた量・全体の量・開始時刻)。
    /// 管理画面の残り目安の計算に使う。
    private var downloadBytes: [Int: (received: Int64, expected: Int64, startedAt: Date)] = [:]
    /// ダウンロードの材料 (番組情報)。完了時に控えを作るために使う。
    /// アプリの再起動をまたいでも失わないよう、端末にも控える。
    private var pendingPrograms: [Int: RecordedProgram] = [:]
    /// 材料を用意したときの接続先の識別子。録画 ID は接続先ごとに
    /// 独立しているため、材料も接続先と組で扱う。識別子の控えが
    /// 無い旧い材料は、今の接続先のものとして扱う。
    private var pendingProgramServers: [Int: String] = [:]
    /// 失敗・取り消しで止まったダウンロードの続きの材料
    /// (OS が返す再開用データ)。端末に控え、次に始めるときに
    /// 途中から取り直せるようにする。
    private var resumeDataStore: [Int: Data] = [:]
    /// 続きの材料を控えたときの接続先の識別子。続きの材料には
    /// 最初の要求 (接続先と認証の情報) がそのまま入っているため、
    /// 別の接続先では使わない。
    private var resumeDataServers: [Int: String] = [:]
    private var didRestore = false
    /// 取り直し (resumeConversionWatchIfNeeded) が進んでいる録画 ID。
    /// 起動時の取り直し・取り消しの受け口・オフライン画面の
    /// 3か所から呼ばれるため、同じ録画の取り直しが重ならない
    /// ようにここで押さえる。
    private var reconcilingVideoIDs: Set<Int> = []

    /// 背景ダウンロードのセッション。認証の求めへの応答は、
    /// 通常の通信と同じ受け手 (ServerAuthChallengeResponder) へ回す。
    private lazy var backgroundSession: URLSession = {
        let config = URLSessionConfiguration.background(
            withIdentifier: "KonomiTVViewer.OfflineDownloads")
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /// 背景でアプリが起こされたときの完了の知らせ先 (AppDelegate から設定)。
    var backgroundCompletionHandler: (() -> Void)?

    private static let pendingProgramsDefaultsKey = "OfflineDownloadPendingPrograms"
    private static let pendingProgramServersDefaultsKey = "OfflineDownloadPendingProgramServers"
    private static let resumeDataDefaultsKey = "OfflineDownloadResumeData"
    private static let resumeDataServersDefaultsKey = "OfflineDownloadResumeDataServers"

    /// 置き場のファイル名に付ける、接続先ごとの短い印。
    /// 識別子 (URL) から FNV-1a で作る決定的な値で、同じ録画 ID
    /// でも接続先が違えばファイル名が重ならないようにする。
    private static func serverFileTag(for identifier: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in identifier.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    /// 接続先で区別した置き場のファイル名を作る。
    private static func scopedFileName(videoID: Int, identifier: String, suffix: String) -> String {
        "video-\(videoID)-\(serverFileTag(for: identifier))\(suffix)"
    }

    private override init() {
        super.init()
        restorePendingPrograms()
        restoreResumeData()
    }

    // MARK: - 状態の読み出し

    /// その録画の進み具合。何も進んでいなければ nil。
    func phase(for videoID: Int) -> OfflineDownloadPhase? {
        lock.lock()
        defer { lock.unlock() }
        return phases[videoID]
    }

    /// 進んでいる録画 ID の一覧 (管理画面の進行中の一覧用)。
    func activeVideoIDs() -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        return Array(phases.keys)
    }

    /// 進行中の録画の番組情報 (控えの材料)。管理画面の表示用。
    func pendingProgram(for videoID: Int) -> RecordedProgram? {
        lock.lock()
        defer { lock.unlock() }
        return pendingPrograms[videoID]
    }

    /// ダウンロードのバイト数と残り時間の目安 (管理画面の表示用)。
    /// 全体の大きさが分からない間は nil。
    func downloadDetail(for videoID: Int) -> (received: Int64, expected: Int64, remainingSeconds: Double?)? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = downloadBytes[videoID], entry.expected > 0 else { return nil }
        var remaining: Double?
        let elapsed = Date().timeIntervalSince(entry.startedAt)
        if entry.received > 0, elapsed > 1 {
            let rate = Double(entry.received) / elapsed
            if rate > 0 {
                remaining = Double(entry.expected - entry.received) / rate
            }
        }
        return (entry.received, entry.expected, remaining)
    }

    private func setPhase(_ phase: OfflineDownloadPhase?, for videoID: Int) {
        lock.lock()
        if let phase {
            phases[videoID] = phase
        } else {
            phases[videoID] = nil
        }
        let lastNotified = lastNotifiedPhases[videoID]
        lock.unlock()
        // 通知は、前回通知した値から十分に進んだときだけ出す
        // (背景ダウンロードの書き込みは頻繁に届くため、そのたびに
        // 一覧を出し直すと負担になる)。直前の値と比べると、細かい
        // 刻みで届く間は差が毎回小さくなって通知が止まってしまう
        // ため、前回通知した値と比べる。状態そのものは控えてある。
        let shouldNotify: Bool
        switch (lastNotified, phase) {
        case (nil, nil):
            shouldNotify = false
        case (nil, .some), (.some, nil):
            shouldNotify = true
        case let (.some(old), .some(new)):
            switch (old, new) {
            case (.downloading(let a), .downloading(let b)):
                shouldNotify = abs(a - b) >= 0.01 || (a < 1 && b >= 1)
            case (.converting(let a), .converting(let b)):
                switch (a, b) {
                case (nil, nil):
                    shouldNotify = false
                case (nil, .some), (.some, nil):
                    shouldNotify = true
                case let (.some(x), .some(y)):
                    shouldNotify = abs(x - y) >= 1
                }
            default:
                shouldNotify = old != new
            }
        }
        guard shouldNotify else { return }
        lock.lock()
        if let phase {
            lastNotifiedPhases[videoID] = phase
        } else {
            lastNotifiedPhases[videoID] = nil
        }
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .offlineDownloadsDidChange, object: nil)
        }
    }

    // MARK: - 口の有無の判定

    /// 変換の口があるかを、実在する録画 ID で状態取得を試して判定する。
    /// 結果は控えておき、入口の出し分けに使う。
    func probeAPIAvailability(videoID: Int) async {
        if conversionAPIAvailable == true { return }
        do {
            _ = try await APIClient.shared.fetchConversionStatus(videoID: videoID)
            conversionAPIAvailable = true
        } catch {
            // 口が無いサーバーでは、変換の口への問い合わせが
            // 404・405 で失敗する。それ以外 (通信そのものの失敗や
            // 500 など) では口が無いと決めず、判定を変えない
            // (一度の通信失敗で入口が消えてしまわないように)。
            if case APIError.badStatus(let code) = error, code == 404 || code == 405 {
                if conversionAPIAvailable == nil {
                    conversionAPIAvailable = false
                }
            }
        }
    }

    // MARK: - ダウンロードの開始

    /// ダウンロードの開始を相談する。変換版が出来ていれば
    /// readyToDownload を返し、呼び出し側が大きさを確認してから
    /// startFileDownload を呼ぶ。変換がまだなら、変換を要求して
    /// 見張りを始め、出来上がり次第そのままダウンロードへ進む。
    func prepareDownload(program: RecordedProgram) async -> OfflinePrepareResult {
        let videoID = program.id
        if OfflineVideoLibrary.shared.contains(videoID: videoID) {
            return .alreadyDownloaded
        }
        // 何か進んでいるものは始め直さない。ただし失敗した状態は、
        // カードのメニューの「再試行」から始め直せるようにする
        // (失敗の表示だけ消して、状態の相談から進める)。
        if let currentPhase = phase(for: videoID) {
            guard case .failed = currentPhase else {
                return .alreadyInProgress
            }
            setPhase(nil, for: videoID)
        }
        storePendingProgram(program)
        let status: ConversionStatus
        do {
            status = try await APIClient.shared.fetchConversionStatus(videoID: videoID)
            conversionAPIAvailable = true
        } catch {
            if case APIError.badStatus(let code) = error, code == 404 || code == 405 {
                // 変換の口が無いサーバー。
                conversionAPIAvailable = false
                clearPendingProgram(videoID: videoID)
                return .apiUnavailable
            }
            // それ以外は通信の失敗として扱う。入口の判定は変えず、
            // 材料も残して、失敗の表示にする (カードのメニュー
            // からやり直せる)。
            setPhase(.failed(message: "通信に失敗しました。"), for: videoID)
            return .failed("通信に失敗しました。")
        }
        switch status.state {
        case .ready:
            return .readyToDownload(status)
        case .queued:
            setPhase(.waitingConversion, for: videoID)
            startPolling(videoID: videoID)
            return .conversionInProgress
        case .converting:
            setPhase(.converting(progress: status.progress), for: videoID)
            startPolling(videoID: videoID)
            return .conversionInProgress
        case .failed:
            // 前回の失敗は、要求し直せば再変換になる。
            return await requestConversionAndPoll(program: program)
        case .none, .unknown:
            return await requestConversionAndPoll(program: program)
        }
    }

    /// 変換を要求して見張りを始める。
    private func requestConversionAndPoll(program: RecordedProgram) async -> OfflinePrepareResult {
        let videoID = program.id
        do {
            let status = try await APIClient.shared.requestConversion(videoID: videoID)
            conversionAPIAvailable = true
            switch status.state {
            case .ready:
                // 要求と同時に出来ていた場合は、確認なしでそのまま
                // ダウンロードへ進む (大きさは状態に含まれない
                // ことがあるため、ここでは確認を挟まない)。
                startFileDownload(program: program, status: status)
                return .downloadingStarted
            case .failed:
                let message = status.failureReason ?? "変換に失敗しました。"
                setPhase(.failed(message: message), for: videoID)
                return .failed(message)
            default:
                setPhase(status.state == .converting
                         ? .converting(progress: status.progress) : .waitingConversion,
                         for: videoID)
                startPolling(videoID: videoID)
                return .conversionInProgress
            }
        } catch let error as APIError {
            if case .badStatus(409) = error {
                setPhase(.failed(message: "録画中の番組は変換できません。録画が終わってからお試しください。"), for: videoID)
                return .failed("録画中の番組は変換できません。")
            }
            setPhase(.failed(message: "変換を要求できませんでした。"), for: videoID)
            return .failed("変換を要求できませんでした。")
        } catch {
            setPhase(.failed(message: "変換を要求できませんでした。"), for: videoID)
            return .failed("変換を要求できませんでした。")
        }
    }

    /// 変換版本体のダウンロードを始める (背景ダウンロード)。
    /// 開始前に端末の空きを確認し、足りなければ始めない。
    func startFileDownload(program: RecordedProgram, status: ConversionStatus?) {
        let videoID = program.id
        storePendingProgram(program)
        if let fileSize = status?.fileSize, fileSize > 0,
           let free = OfflineVideoLibrary.freeDiskSpaceBytes(), free < fileSize {
            setPhase(.failed(message: "端末の空き容量が足りません。"), for: videoID)
            return
        }
        // 前回、失敗や取り消しで止まった続きの材料があれば、
        // 最初からではなく途中から取り直す。ただし、続きの材料は
        // 用意したときの接続先でしか使えない (最初の要求がそのまま
        // 入っているため)。別の接続先の材料は捨てて、最初から取る。
        let savedResumeData = resumeData(for: videoID)
        let task: URLSessionDownloadTask
        if let resumeData = savedResumeData,
           resumeServerIdentifier(for: videoID)
               == SettingsStore.shared.currentServerIdentifier {
            task = backgroundSession.downloadTask(withResumeData: resumeData)
        } else {
            if savedResumeData != nil {
                storeResumeData(nil, for: videoID)
            }
            guard let request = try? APIClient.shared.convertedFileRequest(videoID: videoID) else {
                setPhase(.failed(message: "接続先が設定されていません。"), for: videoID)
                return
            }
            task = backgroundSession.downloadTask(with: request)
        }
        task.taskDescription = String(videoID)
        lock.lock()
        downloadTasks[videoID] = task
        downloadBytes[videoID] = (received: 0, expected: status?.fileSize ?? 0, startedAt: Date())
        lock.unlock()
        setPhase(.downloading(fraction: 0), for: videoID)
        task.resume()
    }

    /// 取り消し。変換の見張りも、ダウンロードも止める。
    /// サーバー側の変換そのものは止められない (サーバーの仕事のため)。
    func cancel(videoID: Int) {
        lock.lock()
        let poll = pollTasks[videoID]
        pollTasks[videoID] = nil
        let task = downloadTasks[videoID]
        downloadTasks[videoID] = nil
        downloadBytes[videoID] = nil
        lock.unlock()
        poll?.cancel()
        if let task {
            // 取り消しでも、途中まで取れた分は続きの材料として
            // 残す (次に始めるときに途中から取り直せる)。
            // その間に同じ録画のダウンロードが始まっていたら、
            // そちらが進んでいるので材料は残さない。
            task.cancel(byProducingResumeData: { [weak self] data in
                guard let self, let data else { return }
                self.lock.lock()
                let hasActiveTask = self.downloadTasks[videoID] != nil
                self.lock.unlock()
                if !hasActiveTask {
                    self.storeResumeData(data, for: videoID)
                }
            })
        }
        clearPendingProgram(videoID: videoID)
        setPhase(nil, for: videoID)
    }

    /// 失敗した分のやり直し。材料 (番組情報) が残っていれば、
    /// 開始の相談からやり直す。変換が既に出来ている場合は、
    /// 大きさの確認は済んでいるものとして、そのままダウンロードを
    /// 始める (相談の結果を捨てると、ダウンロードの失敗では
    /// 再試行しても何も始まらなくなってしまうため)。
    func retry(videoID: Int) {
        // やり直しもダウンロードを始める操作なので、この時点で
        // 通知の許可を (まだ決まっていなければ) 求める。
        DownloadCompletionNotifier.shared.requestAuthorizationIfNeeded()
        guard let program = pendingProgram(for: videoID) else { return }
        // 別の接続先で用意した材料は、今の接続先ではやり直せない
        // (同じ録画 ID が別の番組を指すため)。材料は片付ける。
        if pendingServerIdentifier(for: videoID)
            != SettingsStore.shared.currentServerIdentifier {
            storeResumeData(nil, for: videoID)
            clearPendingProgram(videoID: videoID)
            setPhase(nil, for: videoID)
            return
        }
        setPhase(nil, for: videoID)
        Task { [weak self] in
            guard let self else { return }
            let result = await self.prepareDownload(program: program)
            if case .readyToDownload(let status) = result {
                self.startFileDownload(program: program, status: status)
            }
        }
    }

    // MARK: - 変換の見張り

    private func startPolling(videoID: Int) {
        // 「すでに見張っているか」の確認と登録は、同じ鍵の区間で
        // 行う (区間を分けると、まれに見張りが2本立つ)。
        // 作る処理の最初の動きは5秒の待ちで、鍵を取りに来る
        // 動きはその後になるため、鍵を持ったまま作ってよい。
        lock.lock()
        defer { lock.unlock() }
        if pollTasks[videoID] != nil {
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            var failureCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { return }
                do {
                    let status = try await APIClient.shared.fetchConversionStatus(videoID: videoID)
                    failureCount = 0
                    switch status.state {
                    case .ready:
                        self.stopPolling(videoID: videoID)
                        if let program = self.pendingProgram(for: videoID) {
                            self.startFileDownload(program: program, status: status)
                        } else {
                            self.setPhase(nil, for: videoID)
                        }
                        return
                    case .failed:
                        self.stopPolling(videoID: videoID)
                        self.setPhase(.failed(
                            message: status.failureReason ?? "変換に失敗しました。"),
                            for: videoID)
                        return
                    case .queued:
                        self.setPhase(.waitingConversion, for: videoID)
                    case .converting:
                        self.setPhase(.converting(progress: status.progress), for: videoID)
                    case .none, .unknown:
                        break
                    }
                } catch {
                    // 通信が一時的に失敗しても見張りは続ける
                    // (間隔は少し開ける)。
                    failureCount += 1
                    if failureCount >= 3 {
                        try? await Task.sleep(nanoseconds: 10_000_000_000)
                    }
                }
            }
        }
        pollTasks[videoID] = task
    }

    private func stopPolling(videoID: Int) {
        lock.lock()
        let task = pollTasks[videoID]
        pollTasks[videoID] = nil
        lock.unlock()
        task?.cancel()
    }

    // MARK: - 材料 (番組情報) の控え

    private func storePendingProgram(_ program: RecordedProgram) {
        lock.lock()
        pendingPrograms[program.id] = program
        pendingProgramServers[program.id] = SettingsStore.shared.currentServerIdentifier
        lock.unlock()
        persistPendingPrograms()
    }

    private func clearPendingProgram(videoID: Int) {
        lock.lock()
        pendingPrograms[videoID] = nil
        pendingProgramServers[videoID] = nil
        lock.unlock()
        persistPendingPrograms()
    }

    /// 材料を用意したときの接続先の識別子。控えが無い旧い材料は、
    /// 今の接続先のものとして扱う。
    private func pendingServerIdentifier(for videoID: Int) -> String {
        lock.lock()
        defer { lock.unlock() }
        return pendingProgramServers[videoID]
            ?? SettingsStore.shared.currentServerIdentifier
    }

    private func persistPendingPrograms() {
        lock.lock()
        let snapshot = pendingPrograms
        let serverSnapshot = pendingProgramServers
        lock.unlock()
        var stored: [String: Data] = [:]
        let encoder = JSONEncoder()
        for (videoID, program) in snapshot {
            if let data = try? encoder.encode(program) {
                stored[String(videoID)] = data
            }
        }
        UserDefaults.standard.set(stored, forKey: Self.pendingProgramsDefaultsKey)
        var storedServers: [String: String] = [:]
        for (videoID, identifier) in serverSnapshot {
            storedServers[String(videoID)] = identifier
        }
        UserDefaults.standard.set(
            storedServers, forKey: Self.pendingProgramServersDefaultsKey)
    }

    private func restorePendingPrograms() {
        if let storedServers = UserDefaults.standard.dictionary(
            forKey: Self.pendingProgramServersDefaultsKey) as? [String: String] {
            var restoredServers: [Int: String] = [:]
            for (key, identifier) in storedServers {
                if let videoID = Int(key) {
                    restoredServers[videoID] = identifier
                }
            }
            lock.lock()
            pendingProgramServers = restoredServers
            lock.unlock()
        }
        guard let stored = UserDefaults.standard.dictionary(
            forKey: Self.pendingProgramsDefaultsKey) as? [String: Data] else { return }
        let decoder = JSONDecoder()
        var restored: [Int: RecordedProgram] = [:]
        for (key, data) in stored {
            if let videoID = Int(key),
               let program = try? decoder.decode(RecordedProgram.self, from: data) {
                restored[videoID] = program
            }
        }
        lock.lock()
        pendingPrograms = restored
        lock.unlock()
    }

    // MARK: - 続きの材料 (再開用データ) の控え

    private func resumeData(for videoID: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return resumeDataStore[videoID]
    }

    /// 続きの材料を控える。nil を渡すと捨てる。
    /// 終わったダウンロードの控え (タスクと進み具合の記録) を
    /// 片付ける。失敗の分岐でも残すと、進み具合の計算が古い
    /// 記録を使い続けてしまうため、終わった時点で必ず消す。
    private func clearFinishedDownloadBookkeeping(videoID: Int) {
        lock.lock()
        downloadTasks[videoID] = nil
        downloadBytes[videoID] = nil
        lock.unlock()
    }

    private func storeResumeData(_ data: Data?, for videoID: Int) {
        lock.lock()
        resumeDataStore[videoID] = data
        if data != nil {
            resumeDataServers[videoID] = SettingsStore.shared.currentServerIdentifier
        } else {
            resumeDataServers[videoID] = nil
        }
        lock.unlock()
        persistResumeData()
    }

    /// 続きの材料を控えたときの接続先の識別子。控えが無い旧い
    /// 材料は、今の接続先のものとして扱う。
    private func resumeServerIdentifier(for videoID: Int) -> String {
        lock.lock()
        defer { lock.unlock() }
        return resumeDataServers[videoID]
            ?? SettingsStore.shared.currentServerIdentifier
    }

    private func persistResumeData() {
        lock.lock()
        let snapshot = resumeDataStore
        let serverSnapshot = resumeDataServers
        lock.unlock()
        var stored: [String: Data] = [:]
        for (videoID, data) in snapshot {
            stored[String(videoID)] = data
        }
        UserDefaults.standard.set(stored, forKey: Self.resumeDataDefaultsKey)
        var storedServers: [String: String] = [:]
        for (videoID, identifier) in serverSnapshot {
            storedServers[String(videoID)] = identifier
        }
        UserDefaults.standard.set(
            storedServers, forKey: Self.resumeDataServersDefaultsKey)
    }

    private func restoreResumeData() {
        if let storedServers = UserDefaults.standard.dictionary(
            forKey: Self.resumeDataServersDefaultsKey) as? [String: String] {
            var restoredServers: [Int: String] = [:]
            for (key, identifier) in storedServers {
                if let videoID = Int(key) {
                    restoredServers[videoID] = identifier
                }
            }
            lock.lock()
            resumeDataServers = restoredServers
            lock.unlock()
        }
        guard let stored = UserDefaults.standard.dictionary(
            forKey: Self.resumeDataDefaultsKey) as? [String: Data] else { return }
        var restored: [Int: Data] = [:]
        for (key, data) in stored {
            if let videoID = Int(key) {
                restored[videoID] = data
            }
        }
        lock.lock()
        resumeDataStore = restored
        lock.unlock()
    }

    // MARK: - 背景ダウンロードの再開分の取り直し

    /// アプリの起動後、背景セッションに残っているダウンロードを
    /// 取り直し、進み具合の表示へ戻す。最初に状態を使うときに1回だけ行う。
    func restoreInProgressTasksIfNeeded() {
        lock.lock()
        guard !didRestore else {
            lock.unlock()
            return
        }
        didRestore = true
        lock.unlock()
        backgroundSession.getAllTasks { [weak self] tasks in
            guard let self else { return }
            var restoredDownloadIDs: Set<Int> = []
            for case let task as URLSessionDownloadTask in tasks {
                guard let description = task.taskDescription,
                      let videoID = Int(description) else { continue }
                // 終わった (終わりかけの) タスクは、生きている
                // ダウンロードとして取り込まない。利用者がアプリを
                // 強制終了すると、裏側のタスクはシステムに
                // 取り消されるが、再接続したセッションでは
                // 「取り消しのエラーを付けた終わったタスク」として
                // ここへ返ってくることがある。これを取り込むと、
                // 実タスクが無いのに「ダウンロード中」の表示だけが
                // 残り、終わりも失敗にもならず止まってしまう。
                if task.state == .completed || task.state == .canceling {
                    let taskError = task.error as NSError?
                    if taskError?.domain == NSURLErrorDomain,
                       taskError?.code == NSURLErrorCancelled {
                        // 取り消された分は実タスクが無いので、
                        // 取り込まず、材料からの取り直しに回す
                        // (取り直しの対象から外すため、
                        // restoredDownloadIDs へは入れない)。
                    } else {
                        // 正常に終わって仕上げ待ちの分と、エラーで
                        // 終わった分は、受け手側の完了処理が
                        // 仕上げ・失敗の確定を行うので、ここでは
                        // 触らず、取り直しの対象からも外す。
                        restoredDownloadIDs.insert(videoID)
                    }
                    continue
                }
                restoredDownloadIDs.insert(videoID)
                self.lock.lock()
                self.downloadTasks[videoID] = task
                self.downloadBytes[videoID] = (
                    received: task.countOfBytesReceived,
                    expected: task.countOfBytesExpectedToReceive,
                    startedAt: Date())
                self.lock.unlock()
                let fraction = task.countOfBytesExpectedToReceive > 0
                    ? Double(task.countOfBytesReceived) / Double(task.countOfBytesExpectedToReceive)
                    : 0
                self.setPhase(.downloading(fraction: fraction), for: videoID)
            }
            // 変換の見張りはメモリ上にしか無いため、アプリを
            // 閉じると消えてしまう。材料 (番組情報) が残っていて
            // ダウンロードのタスクが無い録画は、変換の状態を
            // 取り直して見張りを再開する。
            self.lock.lock()
            let pendingIDs = Array(self.pendingPrograms.keys)
            self.lock.unlock()
            for videoID in pendingIDs where !restoredDownloadIDs.contains(videoID) {
                self.resumeConversionWatchIfNeeded(videoID: videoID)
            }
        }
    }

    /// 材料 (番組情報) だけが残っていて実タスクが無い録画の
    /// 取り直しをかける。起動時の取り直しで状態を取り直せなかった
    /// 分 (通信が無い状態で開き直した場合など) を、オフライン画面を
    /// 開いたときに改めて取り直すために使う。取り直し自体の
    /// 重なり防止と、進んでいるものに触らない判断は、
    /// resumeConversionWatchIfNeeded 側で行う。
    func reconcilePendingDownloads() {
        lock.lock()
        let pendingIDs = Array(pendingPrograms.keys)
        lock.unlock()
        for videoID in pendingIDs {
            resumeConversionWatchIfNeeded(videoID: videoID)
        }
    }

    /// 再起動後の取り直し。変換の状態を取り直し、出来ていれば
    /// ダウンロードを始め、変換中なら見張りを再開し、失敗して
    /// いれば失敗の表示にする。サーバー側に状態が残っていなければ、
    /// 変換の要求からやり直す。ダウンロード中だった分は、変換が
    /// 出来ている状態で返ってくるため、そのままダウンロードの
    /// 始め直しになる (続きの材料が残っていれば途中から取る)。
    private func resumeConversionWatchIfNeeded(videoID: Int) {
        // 取り直しが既に進んでいる録画は、重ねて始めない
        // (呼ばれる場所が複数あるため)。
        lock.lock()
        if reconcilingVideoIDs.contains(videoID) {
            lock.unlock()
            return
        }
        reconcilingVideoIDs.insert(videoID)
        lock.unlock()
        // 同期の範囲で抜けるときは、取り直し中の一覧から外して戻る。
        func bail() {
            lock.lock()
            reconcilingVideoIDs.remove(videoID)
            lock.unlock()
        }
        // 既に何か進んでいる場合は触らない。
        if phase(for: videoID) != nil { bail(); return }
        // 別の接続先で用意した材料は、今の接続先では取り直さない
        // (同じ録画 ID が別の番組を指すため)。材料はそのまま残し、
        // 接続先を戻したときに改めて扱う。
        if pendingServerIdentifier(for: videoID)
            != SettingsStore.shared.currentServerIdentifier {
            bail()
            return
        }
        // ダウンロード済みになっていたら、残っていた材料は片付ける。
        if OfflineVideoLibrary.shared.contains(videoID: videoID) {
            clearPendingProgram(videoID: videoID)
            bail()
            return
        }
        guard let program = pendingProgram(for: videoID) else { bail(); return }
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.reconcilingVideoIDs.remove(videoID)
                self.lock.unlock()
            }
            let status: ConversionStatus
            do {
                status = try await APIClient.shared.fetchConversionStatus(videoID: videoID)
                self.conversionAPIAvailable = true
            } catch {
                // 取り直せなかった場合は、材料だけ残して今回は
                // 見張らない (変換の口の有無の判定も変えない)。
                // 起動時やオフライン画面を開いたときに、改めて
                // 取り直しがかかる。
                return
            }
            // 待っている間に別の経路で進み始めていたら触らない。
            if self.phase(for: videoID) != nil { return }
            switch status.state {
            case .ready:
                self.startFileDownload(program: program, status: status)
            case .queued:
                self.setPhase(.waitingConversion, for: videoID)
                self.startPolling(videoID: videoID)
            case .converting:
                self.setPhase(.converting(progress: status.progress), for: videoID)
                self.startPolling(videoID: videoID)
            case .failed:
                self.setPhase(.failed(
                    message: status.failureReason ?? "変換に失敗しました。"),
                    for: videoID)
            case .none, .unknown:
                _ = await self.requestConversionAndPoll(program: program)
            }
        }
    }

    // MARK: - ダウンロード完了後の仕上げ

    /// 本体が端末に届いた後の仕上げ。置き場へ移し、字幕・実況
    /// コメント・サムネイルを副ファイルとして取り、控えを作る。
    /// 副ファイルが取れなくても、本体があればダウンロード済みに
    /// する (字幕・コメントは後からでも再生自体はできるため)。
    private func finishDownload(videoID: Int, movedFileURL: URL, fileSize: Int64) {
        Task { [weak self] in
            guard let self else { return }
            // 本体が届き切ったので、続きの材料はもう要らない。
            self.storeResumeData(nil, for: videoID)
            let library = OfflineVideoLibrary.shared
            let program = self.pendingProgram(for: videoID)
            // 副ファイルの名前と控えの識別子は、ダウンロードを
            // 用意したときの接続先に合わせる (完了までの間に
            // 接続先が変わっていても、材料を用意した側に付ける)。
            let identifier = self.pendingServerIdentifier(for: videoID)
            let captionsName = Self.scopedFileName(
                videoID: videoID, identifier: identifier, suffix: ".captions.ts")
            let commentsName = Self.scopedFileName(
                videoID: videoID, identifier: identifier, suffix: ".comments.json")
            let thumbnailName = Self.scopedFileName(
                videoID: videoID, identifier: identifier, suffix: ".thumbnail.jpg")
            var captionsFileName: String?
            var hasCaptions = false
            if let data = await APIClient.shared.fetchConvertedCaptions(videoID: videoID),
               !data.isEmpty,
               let url = library.fileURL(fileName: captionsName),
               (try? data.write(to: url, options: .atomic)) != nil {
                OfflineVideoLibrary.excludeFromBackup(url)
                captionsFileName = captionsName
                hasCaptions = true
            }
            var commentsFileName: String?
            if let data = await APIClient.shared.fetchJikkyoCommentsData(videoID: videoID),
               !data.isEmpty,
               let url = library.fileURL(fileName: commentsName),
               (try? data.write(to: url, options: .atomic)) != nil {
                OfflineVideoLibrary.excludeFromBackup(url)
                commentsFileName = commentsName
            }
            var thumbnailFileName: String?
            if let data = try? await APIClient.shared.fetchThumbnail(videoID: videoID),
               let url = library.fileURL(fileName: thumbnailName),
               (try? data.write(to: url, options: .atomic)) != nil {
                OfflineVideoLibrary.excludeFromBackup(url)
                thumbnailFileName = thumbnailName
            }
            let record: OfflineVideoRecord
            if let program {
                record = OfflineVideoRecord(
                    videoID: videoID,
                    videoFileName: movedFileURL.lastPathComponent,
                    captionsFileName: captionsFileName,
                    commentsFileName: commentsFileName,
                    thumbnailFileName: thumbnailFileName,
                    title: program.title,
                    channelID: program.channel?.id,
                    channelName: program.channel?.name ?? "",
                    channelNumber: program.channel?.channel_number,
                    startTime: program.start_time,
                    endTime: program.end_time,
                    recordingStartTime: program.recorded_video.recording_start_time,
                    recordingEndTime: program.recorded_video.recording_end_time,
                    programDescription: program.description ?? "",
                    duration: program.recorded_video.duration,
                    cmSections: program.cmSections,
                    fileSize: fileSize,
                    downloadedAt: Date(),
                    hasCaptions: hasCaptions,
                    fileHash: nil,
                    lastPosition: 0,
                    lastPositionUpdatedAt: nil,
                    serverIdentifier: identifier)
            } else {
                // 材料が失われていた場合の最低限の控え (本体が
                // 孤児にならないようにするため)。
                record = OfflineVideoRecord(
                    videoID: videoID,
                    videoFileName: movedFileURL.lastPathComponent,
                    captionsFileName: captionsFileName,
                    commentsFileName: commentsFileName,
                    thumbnailFileName: thumbnailFileName,
                    title: "録画 \(videoID)",
                    channelID: nil,
                    channelName: "",
                    channelNumber: nil,
                    startTime: "",
                    endTime: "",
                    recordingStartTime: nil,
                    recordingEndTime: nil,
                    programDescription: "",
                    duration: 0,
                    cmSections: [],
                    fileSize: fileSize,
                    downloadedAt: Date(),
                    hasCaptions: hasCaptions,
                    fileHash: nil,
                    lastPosition: 0,
                    lastPositionUpdatedAt: nil,
                    serverIdentifier: identifier)
            }
            library.upsert(record)
            self.clearPendingProgram(videoID: videoID)
            self.lock.lock()
            self.downloadTasks[videoID] = nil
            self.downloadBytes[videoID] = nil
            self.lock.unlock()
            self.setPhase(nil, for: videoID)
            // 控えが作れた時点でダウンロードの完了とし、端末の
            // 通知でも知らせる (アプリが裏に回っている間に終わった
            // 場合に、画面を開かなくても分かるように)。
            DownloadCompletionNotifier.shared.notifyDownloadCompleted(
                videoID: videoID, title: record.title)
        }
    }

    /// ダウンロードの失敗を、端末の通知でも知らせる (画面側の
    /// 失敗の表示と併せて出す)。番組名は材料の控えから取る。
    private func notifyDownloadFailed(videoID: Int) {
        let title = pendingProgram(for: videoID)?.title ?? "録画 \(videoID)"
        DownloadCompletionNotifier.shared.notifyDownloadFailed(
            videoID: videoID, title: title)
    }
}

// MARK: - URLSessionDownloadDelegate

extension OfflineDownloadManager: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let description = downloadTask.taskDescription,
              let videoID = Int(description) else { return }
        // ダウンロードの完了は HTTP の成功を意味しない。サーバーが
        // エラーを返したとき (認証切れの 401、404、500 など) も
        // この受け口は呼ばれ、届いた中身はログイン画面やエラーの
        // 応答になってしまうため、ステータスが 200 番台でなければ
        // ファイルは移さず、失敗として扱う。
        guard let http = downloadTask.response as? HTTPURLResponse,
              (200 ..< 300).contains(http.statusCode) else {
            // エラーで終わった分も、タスクと進み具合の控えを
            // 片付ける。再開用のデータには古い要求 (認証の情報
            // 込み) が入っているため、401・403 を含め必ず捨てる。
            clearFinishedDownloadBookkeeping(videoID: videoID)
            storeResumeData(nil, for: videoID)
            setPhase(.failed(message: "サーバーからエラーの応答が返りました。"), for: videoID)
            notifyDownloadFailed(videoID: videoID)
            return
        }
        // 届いたファイルは、この呼び出しが終わると消されるため、
        // その場で置き場へ移す。ファイル名は、ダウンロードを
        // 用意したときの接続先で区別する (別の接続先の同じ録画 ID
        // のファイルと重ならないように)。
        let library = OfflineVideoLibrary.shared
        let destinationName = Self.scopedFileName(
            videoID: videoID,
            identifier: pendingServerIdentifier(for: videoID),
            suffix: ".mp4")
        guard let destination = library.fileURL(fileName: destinationName) else {
            clearFinishedDownloadBookkeeping(videoID: videoID)
            setPhase(.failed(message: "保存先を用意できませんでした。"), for: videoID)
            notifyDownloadFailed(videoID: videoID)
            return
        }
        do {
            try Self.placeDownloadedFile(from: location, to: destination)
        } catch {
            clearFinishedDownloadBookkeeping(videoID: videoID)
            setPhase(.failed(message: "ダウンロードしたファイルを保存できませんでした。"), for: videoID)
            notifyDownloadFailed(videoID: videoID)
            return
        }
        let fileSize = (try? FileManager.default.attributesOfItem(
            atPath: destination.path))?[.size] as? NSNumber
        finishDownload(videoID: videoID, movedFileURL: destination,
                       fileSize: fileSize?.int64Value ?? 0)
    }

    /// 届いたファイルを置き場へ置く。同じ名前のファイルがすでにある
    /// 場合に、先に消してから移す形にはしない (移すのに失敗すると、
    /// 元の動画まで失われてしまうため)。届いた分をまず同じ置き場の
    /// 中の一時的な名前へ移し、元のファイルを退避してから、新しい
    /// 分を正しい名前へ移す。途中で失敗したら、退避した元の
    /// ファイルを戻す。
    private static func placeDownloadedFile(from location: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        let staged = directory.appendingPathComponent(destination.lastPathComponent + ".new")
        let backup = directory.appendingPathComponent(destination.lastPathComponent + ".old")
        // 前回の失敗で残っていた一時ファイルがあれば片付ける。
        if fileManager.fileExists(atPath: staged.path) {
            try fileManager.removeItem(at: staged)
        }
        try fileManager.moveItem(at: location, to: staged)
        guard fileManager.fileExists(atPath: destination.path) else {
            try fileManager.moveItem(at: staged, to: destination)
            // 置いた実物もバックアップの対象から外す (置き場の
            // フォルダ側にも付けてあるが、念のため)。
            OfflineVideoLibrary.excludeFromBackup(destination)
            return
        }
        if fileManager.fileExists(atPath: backup.path) {
            try fileManager.removeItem(at: backup)
        }
        try fileManager.moveItem(at: destination, to: backup)
        do {
            try fileManager.moveItem(at: staged, to: destination)
        } catch {
            // 新しい分を置けなかったら、元のファイルを戻す。
            try? fileManager.moveItem(at: backup, to: destination)
            throw error
        }
        try? fileManager.removeItem(at: backup)
        OfflineVideoLibrary.excludeFromBackup(destination)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let description = downloadTask.taskDescription,
              let videoID = Int(description) else { return }
        lock.lock()
        let startedAt = downloadBytes[videoID]?.startedAt ?? Date()
        downloadBytes[videoID] = (
            received: totalBytesWritten,
            expected: totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (downloadBytes[videoID]?.expected ?? 0),
            startedAt: startedAt)
        lock.unlock()
        let fraction = totalBytesExpectedToWrite > 0
            ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            : 0
        setPhase(.downloading(fraction: fraction), for: videoID)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard let error, let description = task.taskDescription,
              let videoID = Int(description) else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            // 取り消しで終わった分。利用者自身の取り消し
            // (cancel(videoID:)) では、材料は先に片付けられて
            // いる。材料が残っている取り消しは、利用者がアプリを
            // 強制終了したときなどに、システム側から止められた
            // 分なので、そのまま放置せず取り直しにかける
            // (放置すると、実タスクが無いのに「ダウンロード中」
            // のまま止まってしまう)。
            lock.lock()
            let trackedTask = downloadTasks[videoID]
            lock.unlock()
            if let trackedTask, trackedTask !== task {
                // 取り直し済みの新しいタスクが進んでいるので、
                // 古いタスクの取り消しでは触らない。
                return
            }
            if trackedTask != nil {
                // 止まったのが今持っているタスク自身なら、
                // 控えを片付けてから取り直す。
                lock.lock()
                downloadTasks[videoID] = nil
                downloadBytes[videoID] = nil
                lock.unlock()
            }
            guard pendingProgram(for: videoID) != nil else {
                // 材料が無い = 利用者の取り消し (または片付け
                // 済み)。今までどおり何もしない。
                return
            }
            // 続きの材料がエラーに付いていれば控える
            // (取り直しのときに途中から取るために使う)。
            if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                storeResumeData(resumeData, for: videoID)
            }
            resumeConversionWatchIfNeeded(videoID: videoID)
            return
        }
        lock.lock()
        downloadTasks[videoID] = nil
        downloadBytes[videoID] = nil
        lock.unlock()
        // 続きから取り直せる材料がエラーに付いていれば控える
        // (変換版は数 GB になるため、失敗のたびに最初からでは困る)。
        // 付いていなければ古い材料は捨てる (変換版が作り直されて
        // いた場合に、合わない材料で始めないため)。
        if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            storeResumeData(resumeData, for: videoID)
        } else {
            storeResumeData(nil, for: videoID)
        }
        setPhase(.failed(message: "ダウンロードに失敗しました。"), for: videoID)
        notifyDownloadFailed(videoID: videoID)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        ServerAuthChallengeResponder.respond(to: challenge, completionHandler: completionHandler)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { [weak self] in
            let handler = self?.backgroundCompletionHandler
            self?.backgroundCompletionHandler = nil
            handler?()
        }
    }
}

// MARK: - 画面側の共通部品

/// カードのメニューの「ダウンロード」の項目と、押したときの
/// 開始の流れ (変換の相談・大きさの確認・知らせ) をまとめたもの。
/// 録画一覧・マイリスト・視聴履歴・録画ホームと再生画面で共用する。
enum OfflineDownloadUI {
    /// カードのメニューへ足す「ダウンロード」の項目を作る。
    /// サーバーに変換の口が無い (または未確認の) ときと、録画中の
    /// 番組では nil を返し、項目自体を出さない。
    /// ダウンロード済み・進行中は、状態が分かる文言の押せない項目にする。
    static func menuElement(for program: RecordedProgram,
                            presenter: UIViewController) -> UIMenuElement? {
        // 拡張オプションの「オフライン再生」が入っていないときは、
        // 入口自体を出さない (ダウンロード済み・進行中の表示も含む)。
        guard AppEdition.offlineEnabled else { return nil }
        if program.isRecording { return nil }
        if OfflineVideoLibrary.shared.contains(videoID: program.id) {
            let action = UIAction(
                title: "ダウンロード済み",
                image: UIImage.cardMenuIcon(named: "ic_fluent_arrow_download_24_regular", fallbackSystemName: "arrow.down.circle.fill")) { _ in }
            action.attributes.insert(.disabled)
            return action
        }
        let manager = OfflineDownloadManager.shared
        if let phase = manager.phase(for: program.id) {
            let title: String
            switch phase {
            case .waitingConversion:
                title = "変換待ち…"
            case .converting(let progress):
                title = progress.map { "変換中… \(Int($0))%" } ?? "変換中…"
            case .downloading(let fraction):
                title = "ダウンロード中… \(Int(fraction * 100))%"
            case .failed:
                return UIAction(
                    title: "ダウンロード (再試行)",
                    image: UIImage.cardMenuIcon(named: "ic_fluent_arrow_download_24_regular", fallbackSystemName: "arrow.down.circle")
                ) { [weak presenter] _ in
                    guard let presenter else { return }
                    startDownloadFlow(program: program, presenter: presenter)
                }
            }
            let action = UIAction(
                title: title,
                image: UIImage.cardMenuIcon(named: "ic_fluent_arrow_download_24_regular", fallbackSystemName: "arrow.down.circle")) { _ in }
            action.attributes.insert(.disabled)
            return action
        }
        guard manager.conversionAPIAvailable == true else { return nil }
        return UIAction(
            title: "ダウンロード",
            image: UIImage.cardMenuIcon(named: "ic_fluent_arrow_download_24_regular", fallbackSystemName: "arrow.down.circle")
        ) { [weak presenter] _ in
            guard let presenter else { return }
            startDownloadFlow(program: program, presenter: presenter)
        }
    }

    /// ダウンロードの開始の流れ。変換版が出来ていれば、大きさを
    /// 表示して確認を取ってからダウンロードを始める。変換がまだ
    /// なら、変換を要求して見張りを始めた旨を知らせる (変換が
    /// 終われば自動でダウンロードが始まる)。
    static func startDownloadFlow(program: RecordedProgram, presenter: UIViewController) {
        // ダウンロードを始める操作なので、この時点で通知の許可を
        // (まだ決まっていなければ) 求める。許可が得られなくても、
        // ダウンロード自体は今までどおり進める。
        DownloadCompletionNotifier.shared.requestAuthorizationIfNeeded()
        Task { @MainActor in
            let result = await OfflineDownloadManager.shared.prepareDownload(program: program)
            switch result {
            case .readyToDownload(let status):
                let sizeText = status.fileSize.flatMap { $0 > 0 ? FileSizeFormat.text(bytes: $0) : nil }
                    ?? "大きさ不明"
                let alert = UIAlertController(
                    title: "ダウンロード",
                    message: "「\(program.title)」の変換版 (\(sizeText)) をダウンロードします。",
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
                alert.addAction(UIAlertAction(title: "ダウンロード", style: .default) { _ in
                    OfflineDownloadManager.shared.startFileDownload(
                        program: program, status: status)
                })
                presenter.present(alert, animated: true)
            case .conversionInProgress:
                showNotice(
                    presenter: presenter,
                    title: "変換を始めました",
                    message: "変換が終わると自動でダウンロードが始まります。アプリを閉じている間は進まないため、次にアプリを開いたときに続きから進みます。進み具合はこの画面とマイページの「オフライン動画」で見られます。")
            case .downloadingStarted:
                showNotice(
                    presenter: presenter,
                    title: "ダウンロードを始めました",
                    message: "変換版はすでに出来ていたため、そのままダウンロードを始めました。進み具合はこの画面とマイページの「オフライン動画」で見られます。")
            case .alreadyInProgress:
                showNotice(
                    presenter: presenter,
                    title: "すでに進んでいます",
                    message: "進み具合はこの画面とマイページの「オフライン動画」で見られます。")
            case .alreadyDownloaded:
                break
            case .apiUnavailable:
                showNotice(
                    presenter: presenter,
                    title: "ダウンロードできません",
                    message: "このサーバーには変換版の仕組みがありません。")
            case .failed(let message):
                showNotice(presenter: presenter, title: "ダウンロードできません", message: message)
            }
        }
    }

    private static func showNotice(presenter: UIViewController, title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presenter.present(alert, animated: true)
    }
}

/// ダウンロードの進み具合と端末内の控えの変化を観測する部品。
/// 画面側は保持するだけでよく、画面が破棄されれば観測も外れる。
final class OfflineChangeObserver {
    /// 変化があったときに呼ばれる処理 (メインスレッド)。
    var handler: (() -> Void)?
    private var tokens: [NSObjectProtocol] = []

    init() {
        for name in [Notification.Name.offlineDownloadsDidChange, .offlineLibraryDidChange] {
            tokens.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                self?.handler?()
            })
        }
    }

    deinit {
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

/// 進み具合の輪 (カードの印と管理画面で使う小さい円形の表示)。
/// 地の輪の上に、進んだ分だけアクセント色の弧を描く。
final class CircularProgressView: UIView {
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()

    /// 進み具合 (0.0〜1.0)。
    var fraction: Double = 0 {
        didSet { updateArc() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        for layer in [trackLayer, progressLayer] {
            layer.fillColor = UIColor.clear.cgColor
            layer.lineWidth = 2.5
            layer.lineCap = .round
        }
        trackLayer.strokeColor = UIColor.white.withAlphaComponent(0.35).cgColor
        progressLayer.strokeColor = UIColor.white.cgColor
        self.layer.addSublayer(trackLayer)
        self.layer.addSublayer(progressLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateArc()
    }

    private func updateArc() {
        let inset = trackLayer.lineWidth / 2 + 0.5
        let rect = bounds.insetBy(dx: inset, dy: inset)
        guard rect.width > 0, rect.height > 0 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = rect.width / 2
        let trackPath = UIBezierPath(
            arcCenter: center, radius: radius,
            startAngle: 0, endAngle: .pi * 2, clockwise: true)
        trackLayer.path = trackPath.cgPath
        trackLayer.frame = bounds
        let clamped = min(max(fraction, 0), 1)
        let progressPath = UIBezierPath(
            arcCenter: center, radius: radius,
            startAngle: -.pi / 2,
            endAngle: -.pi / 2 + .pi * 2 * CGFloat(clamped),
            clockwise: true)
        progressLayer.path = progressPath.cgPath
        progressLayer.frame = bounds
    }
}
