import Foundation

/// 端末内のキャプチャ置き場に残したキャプチャ1件分の控え。
/// 画像そのもの (JPEG) と並べて置き、キャプチャページの表示材料にする。
/// 番組情報は撮影時点のものをそのまま持つ (サーバーへ送った JPEG の
/// EXIF に入れたものと同じ内容)。
struct CaptureRecord: Codable, Equatable, Identifiable {
    /// 端末内で一意な印 (UUID)。
    var id: String
    /// 置き場の中の JPEG のファイル名。
    var fileName: String
    /// 撮影した日時。
    var capturedAt: Date
    /// 番組名 (生放送で番組が無いときは局名)。
    var title: String
    /// 番組の概要。無ければ空。
    var programDescription: String
    /// 局名。取れなかったときは空。
    var channelName: String
    /// 番組の開始・終了時刻 (サーバーから受けた文字列のまま)。
    var startTime: String
    var endTime: String
    /// 番組の長さ (秒)。
    var duration: Double
    /// 番組開始から数えた再生位置 (秒)。EXIF の
    /// captured_playback_position と同じ値で、情報表示に使う。
    var playbackPosition: Double
    /// 録画ファイルの先頭から数えた再生位置 (秒)。
    /// 「この場面から再生」で使う (録画のキャプチャだけ意味がある)。
    var filePosition: Double
    /// 字幕を合成した画像かどうか。
    var isCaptionComposited: Bool
    /// お気に入り (端末内だけの印。Web 版とは共有しない)。
    var isFavorite: Bool
    /// 元の録画の ID (録画のキャプチャだけ)。
    var videoID: Int?
    /// サーバーへも送ったかどうか。削除の確認で「サーバーへ送った分は
    /// アプリから消せない」ことを伝えるために使う。
    var uploadedToServer: Bool
    /// 画像の画素寸法とファイルの大きさ (情報表示用)。
    var pixelWidth: Int
    var pixelHeight: Int
    var fileSize: Int64
}

/// 端末内のキャプチャ置き場 (アプリの Application Support の中の
/// Captures フォルダ)。JPEG 本体と、控えの一覧 (index.json) を置く。
/// 撮影の保存・キャプチャページの読み出し・お気に入り・削除は
/// すべてここを通す。どのスレッドから呼ばれてもよいよう、
/// 中の状態は鍵で守る。
final class CaptureLibraryStore {
    static let shared = CaptureLibraryStore()

    private let lock = NSLock()
    private var records: [CaptureRecord] = []
    private var didLoad = false

    /// 置き場のフォルダ。用意できなければ nil (保存・表示ともできない)。
    private(set) var directory: URL?

    private init() {
        if let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first {
            let dir = base.appendingPathComponent("Captures", isDirectory: true)
            try? FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
            directory = dir
        }
    }

    private var indexURL: URL? { directory?.appendingPathComponent("index.json") }

    /// 控えの一覧を読み込む (最初の利用時に1回だけ)。
    private func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let indexURL, let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([CaptureRecord].self, from: data) {
            records = decoded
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
    }

    /// 全件を、撮影日時の新しい順で返す。
    func allRecords() -> [CaptureRecord] {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        return records.sorted { $0.capturedAt > $1.capturedAt }
    }

    /// 1件分の JPEG の置き場所。
    func fileURL(for record: CaptureRecord) -> URL? {
        directory?.appendingPathComponent(record.fileName)
    }

    /// 撮影した JPEG を置き場へ保存し、控えを足す。
    /// 同じファイル名が既にあれば、サーバー側と同じく末尾に
    /// -1, -2 と付けて上書きを避ける (実際に置いた名前を控えに残す)。
    /// 置けなければ nil。
    @discardableResult
    func add(jpeg: Data, desiredFileName: String, metadata: CaptureMetadata,
             capturedAt: Date, channelName: String, videoID: Int?, filePosition: Double,
             pixelWidth: Int, pixelHeight: Int) -> CaptureRecord? {
        guard let directory else { return nil }
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        var fileName = desiredFileName
        let baseName = (desiredFileName as NSString).deletingPathExtension
        let ext = (desiredFileName as NSString).pathExtension
        var count = 1
        while FileManager.default.fileExists(
            atPath: directory.appendingPathComponent(fileName).path) {
            fileName = ext.isEmpty ? "\(baseName)-\(count)" : "\(baseName)-\(count).\(ext)"
            count += 1
        }
        let url = directory.appendingPathComponent(fileName)
        do {
            try jpeg.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        let record = CaptureRecord(
            id: UUID().uuidString,
            fileName: fileName,
            capturedAt: capturedAt,
            title: metadata.title,
            programDescription: metadata.description,
            channelName: channelName,
            startTime: metadata.start_time,
            endTime: metadata.end_time,
            duration: metadata.duration,
            playbackPosition: metadata.captured_playback_position,
            filePosition: filePosition,
            isCaptionComposited: metadata.is_caption_composited,
            isFavorite: false,
            videoID: videoID,
            uploadedToServer: false,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            fileSize: Int64(jpeg.count))
        records.append(record)
        persistLocked()
        return record
    }

    /// サーバーへ送れた印を付ける。
    func markUploaded(id: String) {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].uploadedToServer = true
        persistLocked()
    }

    /// お気に入りを切り替える。切り替え後の状態を返す。
    @discardableResult
    func setFavorite(id: String, isFavorite: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return false }
        records[index].isFavorite = isFavorite
        persistLocked()
        return true
    }

    /// 端末内の写しを消す (JPEG 本体と控え)。
    /// サーバーへ送った分はここでは消えない (受け口が無いため)。
    func remove(id: String) {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let record = records.remove(at: index)
        if let url = fileURL(for: record) {
            try? FileManager.default.removeItem(at: url)
        }
        persistLocked()
    }
}
