import Foundation

/// 再生まわりの診断の記録 (録画再生の VLC 経路と、AVPlayer 経路の
/// 開始まわり)。
///
/// 再生で起きた出来事 (開始、状態の移り変わり、読み込み
/// 具合、映像出力の有無、移動の前後、表示の大きさの合わせ直し、
/// 書き戻しの関門の開閉、作り直し) を、端末内のファイルへ時系列
/// で残す。再生部品の返す長さや位置がおかしくなる事故と、開始で
/// 「再生待ち」のまま固まる事故の切り分けに使う材料で、利用者が
/// 設定の「アプリに関する情報」にある入口から共有して送れる
/// ようにしてある。AVPlayer 経路では、開始の記録 (route=av) と
/// 再生状態の移り変わり (avState)、開始の見張りの立て直し
/// (avStartKick) を残す。世代番号は経路ごとに数えるため、開始の
/// 行 (route=...) で経路を見分ける。
///
/// 記録には秘密の値を書かない。中継の URL には、照合用の推測
/// できない値と合言葉が含まれているため、URL はそのまま残さず、
/// 経路の種類 (中継の有無) 程度にとどめる。サーバーのアドレスや
/// 合言葉類も書かない。
///
/// 書き込みは専用の直列キューで行い、呼び出し側は待たない
/// (記録のために再生の動きを止めたり待たせたりしないため)。
/// ファイルは上限の大きさを決めてあり、超えたら古い再生の分から
/// 落とす。
final class PlaybackDiagnostics {
    static let shared = PlaybackDiagnostics()

    /// 記録ファイルの上限 (バイト)。新しい再生の開始時に点検し、
    /// 超えていたら古い再生 (session) の分から落として、残す
    /// 目安まで縮める。
    private static let maxFileBytes = 1_000_000
    private static let trimmedTargetBytes = 500_000
    /// 再生の区切りの印 (縮めるときは、この境目で切る)。
    private static let sessionMarker = "--- session"

    private let queue = DispatchQueue(label: "jp.shioriya.televa.playback-diagnostics")
    /// 時刻の書式 (ミリ秒まで)。使うのは専用キューからのだけ。
    private let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        return formatter
    }()
    /// 今のプレイヤーの世代番号 (beginSession で受け取る)。
    private var currentGeneration = 0
    /// 直近に記録した読み込み具合 (同じ値の繰り返しは記録しない)。
    private var lastBufferingLogged: Float?

    /// 記録ファイルの場所 (アプリの Application Support の中)。
    var fileURL: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("playback-diagnostics.log")
    }

    /// 秒の値を記録用の短い文字列にする (定まらない値は nan)。
    static func secondsText(_ value: Double) -> String {
        guard value.isFinite else { return "nan" }
        return String(format: "%.1f", value)
    }

    /// 新しいプレイヤーでの再生の開始を記録する。世代番号を
    /// 受け取り、区切りの行と開始の行を書く。あわせて、ファイル
    /// が上限を超えていたら古い分を落とす。
    func beginSession(generation: Int, detail: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.currentGeneration = generation
            self.lastBufferingLogged = nil
            self.trimIfNeeded()
            self.appendLine("\(Self.sessionMarker) gen=\(generation) \(self.timestamp())")
            self.appendLine(self.line(event: "start", detail: detail))
        }
    }

    /// 出来事を1行記録する。
    func log(_ event: String, _ detail: String = "") {
        queue.async { [weak self] in
            guard let self else { return }
            self.appendLine(self.line(event: event, detail: detail))
        }
    }

    /// 読み込み具合の知らせを記録する。同じ値 (小数2桁で見て) の
    /// 繰り返しは記録しない (知らせの回数が多いため)。
    func logBuffering(_ progress: Float) {
        queue.async { [weak self] in
            guard let self else { return }
            let rounded = (progress * 100).rounded() / 100
            if let last = self.lastBufferingLogged, last == rounded { return }
            self.lastBufferingLogged = rounded
            self.appendLine(self.line(
                event: "buffering", detail: String(format: "%.2f", rounded)))
        }
    }

    // MARK: - 裏側

    private func timestamp() -> String {
        timestampFormatter.string(from: Date())
    }

    private func line(event: String, detail: String) -> String {
        let base = "\(timestamp()) gen=\(currentGeneration) \(event)"
        return detail.isEmpty ? base : "\(base) \(detail)"
    }

    private func appendLine(_ text: String) {
        let url = fileURL
        let data = Data((text + "\n").utf8)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                // ファイルがまだ無い場合は、新規に作る。
                try data.write(to: url, options: .atomic)
            }
        } catch {
            // 記録できなくても、再生には影響させない。
        }
    }

    /// ファイルが上限を超えていたら、古い再生の分から落とす。
    /// 切る場所は再生の区切りの境目に合わせる (行の途中で切らない)。
    private func trimIfNeeded() {
        let url = fileURL
        guard let data = try? Data(contentsOf: url),
              data.count > Self.maxFileBytes,
              let text = String(data: data, encoding: .utf8) else { return }
        // 区切りの境目をすべて集める。
        var boundaries: [String.Index] = []
        var searchFrom = text.startIndex
        while let range = text.range(
            of: "\n" + Self.sessionMarker, range: searchFrom..<text.endIndex) {
            boundaries.append(range.lowerBound)
            searchFrom = range.upperBound
        }
        guard !boundaries.isEmpty else { return }
        // 古い方から見て、残す目安に収まる最初の境目を選ぶ
        // (どれも収まらない場合は、一番新しい再生の分だけ残す)。
        var keepFrom = boundaries[boundaries.count - 1]
        for boundary in boundaries {
            if text[boundary...].utf8.count <= Self.trimmedTargetBytes {
                keepFrom = boundary
                break
            }
        }
        var kept = String(text[keepFrom...])
        if kept.hasPrefix("\n") { kept.removeFirst() }
        let note = "\(Self.sessionMarker) note=older-entries-dropped \(timestamp())\n"
        try? Data((note + kept).utf8).write(to: url, options: .atomic)
    }
}
