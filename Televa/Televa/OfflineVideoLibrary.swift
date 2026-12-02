import Foundation

extension Notification.Name {
    /// 端末内のオフライン動画の控えが変わったときの通知。
    /// マイページの件数表示や、一覧のカードの印を出し直すために使う。
    static let offlineLibraryDidChange = Notification.Name("OfflineLibraryDidChange")
}

/// 端末内にダウンロードした変換版1件分の控え。
/// MP4 本体・字幕・実況コメント・サムネイルと並べて置き、
/// オフラインの一覧・管理画面・端末内再生の材料にする。
/// 番組情報はダウンロード時点のものをそのまま持つため、
/// サーバーで元の録画が消えても端末内の分は独立に残る。
struct OfflineVideoRecord: Codable, Equatable, Identifiable {
    /// 録画 ID (サーバー側の番組 ID と同じ)。
    var videoID: Int
    var id: Int { videoID }
    /// 置き場の中の MP4 本体のファイル名。
    var videoFileName: String
    /// 字幕の副ファイル (字幕だけの TS) のファイル名。字幕が無い録画では nil。
    var captionsFileName: String?
    /// 実況コメントの副ファイル (JSON) のファイル名。無い録画では nil。
    var commentsFileName: String?
    /// サムネイル画像のファイル名。取れなかった録画では nil。
    var thumbnailFileName: String?
    /// 題名。
    var title: String
    /// 局の識別子と名前、チャンネル番号 (カード表示用)。
    var channelID: String?
    var channelName: String
    var channelNumber: String?
    /// 番組の開始・終了時刻 (サーバーから受けた文字列のまま)。
    var startTime: String
    var endTime: String
    /// 実際に録画された期間 (サーバーから受けた文字列のまま)。
    /// カードの時刻表示は、あればこちらを使う (通常の一覧と同じ)。
    var recordingStartTime: String?
    var recordingEndTime: String?
    /// 番組の概要。無ければ空。
    var programDescription: String
    /// 番組の長さ (秒)。
    var duration: Double
    /// CM 区間 (ダウンロード時に番組情報から写したもの)。
    var cmSections: [CMSection]
    /// 変換版の大きさ (バイト)。端末に置いた実物の大きさ。
    var fileSize: Int64
    /// ダウンロードした日時。
    var downloadedAt: Date
    /// 字幕の副ファイルがあるか。
    var hasCaptions: Bool
    /// サーバーの元のファイルのハッシュ。サーバー側で録画が
    /// 差し替わったかの判定材料 (今の番組情報の応答には含まれて
    /// いないため、当面は nil のまま持つ)。
    var fileHash: String?
    /// 最後に再生した位置 (秒) と、その更新日時。
    /// サーバーの同期済みの位置と比べて新しい方を使うための材料。
    var lastPosition: Double
    var lastPositionUpdatedAt: Date?
    /// ダウンロードしたときの接続先の識別子 (正規化済みの URL)。
    /// 録画 ID は接続先ごとに独立しているため、控えはこの識別子と
    /// 組で区別する。識別子を持たない旧い控え (この項目が nil) は、
    /// 読み込み時に今の接続先のものとして移行する。
    var serverIdentifier: String?

    /// 進捗の割合 (0.0〜1.0)。進捗バーの表示に使う。
    var watchedRatio: Double? {
        guard duration > 0, lastPosition > 0 else { return nil }
        return min(lastPosition / duration, 1)
    }

    /// 通常の録画カードや再生画面の材料として使える形へ組み立てる。
    /// サーバーから取れない項目 (ジャンル・詳細・前後の話など) は
    /// 空にし、端末内再生で出さない機能側がそれを見て隠す。
    func makeProgram() -> RecordedProgram {
        let video = RecordedVideoInfo(
            id: videoID,
            status: "Recorded",
            duration: duration,
            file_size: fileSize,
            file_path: nil,
            file_modified_at: nil,
            video_codec: "H.265",
            video_codec_profile: nil,
            video_resolution_width: nil,
            video_resolution_height: nil,
            video_frame_rate: nil,
            video_scan_type: nil,
            primary_audio_codec: nil,
            primary_audio_channel: nil,
            primary_audio_sampling_rate: nil,
            secondary_audio_codec: nil,
            secondary_audio_channel: nil,
            secondary_audio_sampling_rate: nil,
            cm_sections: cmSections,
            recording_start_time: recordingStartTime,
            recording_end_time: recordingEndTime,
            thumbnail_info: nil)
        let channel = ChannelInfo(
            id: channelID ?? "",
            display_channel_id: channelID ?? "",
            name: channelName,
            type: nil,
            channel_number: channelNumber,
            transport_stream_id: nil)
        return RecordedProgram(
            id: videoID,
            recorded_video: video,
            channel: channel,
            title: title,
            description: programDescription.isEmpty ? nil : programDescription,
            genres: nil,
            detail: nil,
            is_partially_recorded: false,
            start_time: startTime,
            end_time: endTime,
            duration: duration,
            is_protected: nil,
            watched_ratio: watchedRatio,
            recording_start_margin: nil,
            network_id: nil,
            service_id: nil,
            event_id: nil,
            series_title: nil,
            series_id: nil,
            previous_episode_id: nil,
            next_episode_id: nil)
    }
}

/// 端末内のオフライン動画の置き場 (アプリの Application Support の中の
/// OfflineVideos フォルダ)。MP4 本体と副ファイル、控えの一覧
/// (index.json) を置く。キャプチャ置き場 (CaptureLibrary) と同じ作りで、
/// どのスレッドから呼ばれてもよいよう、中の状態は鍵で守る。
final class OfflineVideoLibrary {
    static let shared = OfflineVideoLibrary()

    private let lock = NSLock()
    private var records: [OfflineVideoRecord] = []
    private var didLoad = false

    /// 置き場のフォルダ。用意できなければ nil (保存・表示ともできない)。
    private(set) var directory: URL?

    private init() {
        if let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first {
            let dir = base.appendingPathComponent("OfflineVideos", isDirectory: true)
            try? FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
            // 変換版はサーバーから取り直せるデータで、数 GB に
            // なるため、バックアップの対象から外す。
            Self.excludeFromBackup(dir)
            directory = dir
        }
    }

    /// ファイルやフォルダをバックアップの対象から外す。
    /// 置き場のフォルダ自体に付けるのが本筋で、置いた実物の
    /// ファイルにも念のため付ける。
    static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private var indexURL: URL? { directory?.appendingPathComponent("index.json") }

    /// 今の接続先の識別子。
    private var currentServerIdentifier: String {
        SettingsStore.shared.currentServerIdentifier
    }

    /// 控えが今の接続先のものかどうか。識別子が無い旧い控えは、
    /// 読み込み時の移行で今の接続先の印が付くため、ここでも
    /// 今の接続先のものとして扱う。
    private func belongsToCurrentServer(_ record: OfflineVideoRecord) -> Bool {
        (record.serverIdentifier ?? currentServerIdentifier) == currentServerIdentifier
    }

    /// 控えの一覧を読み込む (最初の利用時に1回だけ)。
    /// 識別子を持たない旧い控えは、今の接続先でダウンロードした
    /// ものとして移行する (この直しより前に置かれた控えは、
    /// その時点でつないでいた接続先のものしかあり得ないため)。
    /// 移行したら、その場で書き出して印を残す。
    private func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let indexURL, let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([OfflineVideoRecord].self, from: data) {
            records = decoded
            if records.contains(where: { $0.serverIdentifier == nil }) {
                let identifier = currentServerIdentifier
                for index in records.indices where records[index].serverIdentifier == nil {
                    records[index].serverIdentifier = identifier
                }
                persistLocked()
            }
        }
    }

    /// 控えの一覧を書き出す (呼び出し側で鍵を持っていること)。
    private func persistLocked() {
        guard let indexURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(records) {
            try? data.write(to: indexURL, options: .atomic)
        }
        // 変化の通知は、鍵を外した後に届くよう非同期で出す
        // (受け手がその場でこの置き場を読みに来ても止まらないように)。
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .offlineLibraryDidChange, object: nil)
        }
    }

    /// 今の接続先の控えを、ダウンロードした日時の新しい順で返す。
    /// 別の接続先の控えは、接続先を戻したときにそのまま使えるよう、
    /// 置き場には残したまま表には出さない。
    func allRecords() -> [OfflineVideoRecord] {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        return records
            .filter { belongsToCurrentServer($0) }
            .sorted { $0.downloadedAt > $1.downloadedAt }
    }

    /// 今の接続先での1件分の控えを返す。無ければ nil。
    func record(videoID: Int) -> OfflineVideoRecord? {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        return records.first {
            $0.videoID == videoID && belongsToCurrentServer($0)
        }
    }

    /// 今の接続先でダウンロード済みかどうか。
    func contains(videoID: Int) -> Bool {
        record(videoID: videoID) != nil
    }

    /// 件数と合計容量 (バイト)。どちらも今の接続先の控えだけを数える。
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        return records.filter { belongsToCurrentServer($0) }.count
    }

    var totalBytes: Int64 {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        return records
            .filter { belongsToCurrentServer($0) }
            .reduce(0) { $0 + $1.fileSize }
    }

    /// MP4 本体の置き場所。
    func videoURL(for record: OfflineVideoRecord) -> URL? {
        directory?.appendingPathComponent(record.videoFileName)
    }

    /// 字幕の副ファイルの置き場所。
    func captionsURL(for record: OfflineVideoRecord) -> URL? {
        guard let name = record.captionsFileName else { return nil }
        return directory?.appendingPathComponent(name)
    }

    /// 実況コメントの副ファイルの置き場所。
    func commentsURL(for record: OfflineVideoRecord) -> URL? {
        guard let name = record.commentsFileName else { return nil }
        return directory?.appendingPathComponent(name)
    }

    /// サムネイル画像の置き場所。
    func thumbnailURL(for record: OfflineVideoRecord) -> URL? {
        guard let name = record.thumbnailFileName else { return nil }
        return directory?.appendingPathComponent(name)
    }

    /// 置き場の中のファイル名から置き場所を作る (ダウンロードの
    /// 受け入れ側が、実物を置く場所を決めるために使う)。
    func fileURL(fileName: String) -> URL? {
        directory?.appendingPathComponent(fileName)
    }

    /// 控えを足す (同じ録画 ID・同じ接続先の控えが既にあれば
    /// 差し替える)。実物のファイルは呼び出し側が先に置いておくこと。
    func upsert(_ record: OfflineVideoRecord) {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        let identifier = record.serverIdentifier ?? currentServerIdentifier
        if let index = records.firstIndex(where: {
            $0.videoID == record.videoID
                && ($0.serverIdentifier ?? currentServerIdentifier) == identifier
        }) {
            let old = records[index]
            records[index] = record
            // 差し替えで使わなくなったファイル (本体・副ファイル) は消す。
            for name in [old.videoFileName, old.captionsFileName,
                         old.commentsFileName, old.thumbnailFileName]
            where name != nil && name != record.videoFileName
                && name != record.captionsFileName
                && name != record.commentsFileName && name != record.thumbnailFileName {
                if let name, let url = fileURL(fileName: name) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        } else {
            records.append(record)
        }
        persistLocked()
    }

    /// 最後に再生した位置を書き込む (端末内再生の随時の保存)。
    /// 位置が後戻りする書き込みは、更新日時の新しい方を優先する
    /// 決まりの材料として、そのまま受けて日時だけを見る。
    func updatePosition(videoID: Int, position: Double, updatedAt: Date) {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        guard let index = records.firstIndex(where: {
            $0.videoID == videoID && belongsToCurrentServer($0)
        }) else { return }
        records[index].lastPosition = position
        records[index].lastPositionUpdatedAt = updatedAt
        persistLocked()
    }

    /// 端末内の写しを消す (MP4 本体・副ファイル・控え)。
    /// 今の接続先の控えだけが対象。サーバーの録画・変換版には触らない。
    func remove(videoID: Int) {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        guard let index = records.firstIndex(where: {
            $0.videoID == videoID && belongsToCurrentServer($0)
        }) else { return }
        let record = records.remove(at: index)
        for name in [record.videoFileName, record.captionsFileName,
                     record.commentsFileName, record.thumbnailFileName] {
            if let name, let url = fileURL(fileName: name) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        persistLocked()
    }

    /// 今の接続先の控えをすべて消す。別の接続先の控えとファイルは
    /// 残す (接続先を戻せばそのまま使える)。
    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        let removed = records.filter { belongsToCurrentServer($0) }
        records = records.filter { !belongsToCurrentServer($0) }
        for record in removed {
            for name in [record.videoFileName, record.captionsFileName,
                         record.commentsFileName, record.thumbnailFileName] {
                if let name, let url = fileURL(fileName: name) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        persistLocked()
        // 控えに載っていないファイル (置き換え用の一時ファイル
        // など) も残さない。
        sweepOrphanedFilesLocked()
    }

    /// 置き場の中で、控えに無いファイルを消す。本体を置いた直後、
    /// 控えへ載せる前にアプリが止められた場合の実物や、置き換え用
    /// の一時ファイル (.new / .old) が、誰にも消されずに残る
    /// ことがあるため。起動時に呼ぶ。
    /// 控えの読み込みに失敗している (中身があるのに読めない) ときは、
    /// 実物まで消してしまわないよう何もしない。
    func removeOrphanedFiles() {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        guard let indexURL else { return }
        if records.isEmpty,
           let data = try? Data(contentsOf: indexURL), !data.isEmpty {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if (try? decoder.decode([OfflineVideoRecord].self, from: data)) == nil {
                return
            }
        }
        sweepOrphanedFilesLocked()
    }

    /// 控えに無いファイルを消す本体 (呼び出し側で鍵を持っていること)。
    private func sweepOrphanedFilesLocked() {
        guard let directory else { return }
        var known: Set<String> = ["index.json"]
        for record in records {
            for name in [record.videoFileName, record.captionsFileName,
                         record.commentsFileName, record.thumbnailFileName] {
                if let name { known.insert(name) }
            }
        }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for url in contents {
            if known.contains(url.lastPathComponent) { continue }
            let isDirectory = (try? url.resourceValues(
                forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDirectory { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// 端末の空き容量 (バイト)。取れなければ nil。
    static func freeDiskSpaceBytes() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? url.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage {
            return capacity
        }
        if let attributes = try? FileManager.default.attributesOfFileSystem(
            forPath: NSHomeDirectory()),
           let free = attributes[.systemFreeSize] as? NSNumber {
            return free.int64Value
        }
        return nil
    }
}

/// 字幕の副ファイルが JSON 形式だった場合の読み方 (読み分け用)。
/// 副ファイルの正は「字幕だけの小さな TS」で、通常は配信の字幕と
/// 同じ取り出し方 (TSID3Extractor) で読む。こちらは、TS として
/// 包みが取れなかった場合だけ使う。
/// 形は「再生位置 (秒) と ID3 の中身 (Base64) の組を並べたもの」を
/// 基本とし、外側が辞書で captions の下に並ぶ形も受けられる。
enum ConvertedCaptionsParser {
    /// (再生位置の秒, ID3 の中身) の並びを、位置の昇順で返す。
    /// 読めなかった要素は飛ばす。
    static func parse(_ data: Data) -> [(time: Double, payload: Data)] {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let entries: [[String: Any]]
        if let array = object as? [[String: Any]] {
            entries = array
        } else if let dict = object as? [String: Any],
                  let array = (dict["captions"] ?? dict["items"]) as? [[String: Any]] {
            entries = array
        } else {
            return []
        }
        var cues: [(time: Double, payload: Data)] = []
        for entry in entries {
            let time: Double?
            if let value = entry["time"] as? NSNumber {
                time = value.doubleValue
            } else if let value = entry["position"] as? NSNumber {
                time = value.doubleValue
            } else if let value = entry["pts"] as? NSNumber {
                // PTS (90kHz) で来た場合は秒へ直す。
                time = value.doubleValue / 90_000
            } else {
                time = nil
            }
            let base64 = (entry["data"] ?? entry["payload"] ?? entry["id3"]) as? String
            guard let time, let base64, let payload = Data(base64Encoded: base64) else { continue }
            cues.append((time: time, payload: payload))
        }
        return cues.sorted { $0.time < $1.time }
    }

    /// 字幕の包みの中身を取り出す。包みが字幕の中身そのもの
    /// (先頭 0x80/0x81 + 0xFF 0xF0) ならそのまま返し、ID3 の
    /// 包み (タグ全体) で来ていたら PRIV フレームの中身を
    /// 取り出して返す。どちらでもなければ、元のまま返す
    /// (字幕の本体側で形が合うものだけが使われる)。
    static func unwrapPayload(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        if bytes.count >= 3,
           (bytes[0] == 0x80 || bytes[0] == 0x81),
           bytes[1] == 0xFF, bytes[2] == 0xF0 {
            return data
        }
        // ID3v2 のタグ: 先頭10バイトがヘッダー (ID3・版・旗・大きさ)。
        guard bytes.count > 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33
        else { return data }
        let isV24 = bytes[3] == 4
        var offset = 10
        while offset + 10 <= bytes.count {
            let frameID = String(bytes: bytes[offset..<offset + 4], encoding: .ascii) ?? ""
            if frameID.isEmpty || frameID.hasPrefix("\0") { break }
            let sizeBytes = Array(bytes[offset + 4..<offset + 8])
            let frameSize: Int
            if isV24 {
                frameSize = sizeBytes.reduce(0) { ($0 << 7) | Int($1 & 0x7F) }
            } else {
                frameSize = sizeBytes.reduce(0) { ($0 << 8) | Int($1) }
            }
            let bodyStart = offset + 10
            guard frameSize >= 0, bodyStart + frameSize <= bytes.count else { break }
            if frameID == "PRIV" {
                // PRIV の中身は「宛先名 (0 終端) + 字幕の中身」。
                var cursor = bodyStart
                while cursor < bodyStart + frameSize, bytes[cursor] != 0 {
                    cursor += 1
                }
                let payloadStart = cursor + 1
                if payloadStart < bodyStart + frameSize {
                    return Data(bytes[payloadStart..<bodyStart + frameSize])
                }
                return data
            }
            offset = bodyStart + frameSize
        }
        return data
    }
}
