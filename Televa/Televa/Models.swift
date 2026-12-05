import CoreGraphics
import Foundation

/// 1件だけ読み解けなかった要素を、値なしとして受けるための包み。
/// 一覧系の応答で使う。1件の形が想定と違っても、その1件だけを
/// 飛ばして一覧全体は表示できるようにするため。
private struct FailableElement<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try? container.decode(T.self)
    }
}

private extension KeyedDecodingContainer {
    /// 指定したキーの配列を、読み解けなかった要素だけ飛ばして読む。
    /// キー自体が無い・null の場合は空にする。項目そのものが配列
    /// でない形 (文字列やオブジェクトなど) で来た場合も、その項目
    /// だけを空として扱い、応答全体の読み解きは続ける (全体を
    /// 失敗させると、正常な他の部分まで捨てられて画面が空になる)。
    func decodeLossyArray<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> [T] {
        let elements: [FailableElement<T>]?
        do {
            elements = try decodeIfPresent([FailableElement<T>].self, forKey: key)
        } catch {
            return []
        }
        return (elements ?? []).compactMap(\.value)
    }
}

/// CM 区間 (サーバーの番組データに含まれる cm_sections の1要素)。
struct CMSection: Codable, Equatable {
    let start_time: Double
    let end_time: Double
}

/// サムネイル情報 (サーバーの番組データに含まれる thumbnail_info)。
/// シーク中のプレビューで使うタイル画像の材料。
struct ThumbnailInfo: Codable {
    let version: Int?
    let tile: ThumbnailTileInfo?
}

/// タイル画像 (シークバー用サムネイルを並べた1枚絵) の寸法情報。
/// 絵そのものは GET /api/videos/{id}/thumbnail/tiled で取る。
/// interval_sec ごとに1枚、左上から横方向に column_count 枚ずつ並んでいる。
struct ThumbnailTileInfo: Codable {
    let format: String?
    let image_width: Int
    let image_height: Int
    let tile_width: Int
    let tile_height: Int
    let total_tiles: Int
    let column_count: Int
    let row_count: Int
    let interval_sec: Double
}

extension ThumbnailTileInfo {
    /// 寸法と間隔が、タイルの計算に使える範囲に収まっているか。
    /// サーバーから来た値には極端な大きさや有限でない値があり得て、
    /// そのまま計算に使うと整数への変換や掛け算で落ちるため、
    /// 使う前に確かめる。
    var isUsableForTiles: Bool {
        total_tiles > 0 && column_count > 0
            && tile_width > 0 && tile_height > 0
            && interval_sec.isFinite && interval_sec > 0
    }

    /// 再生位置 (秒) に対応するタイル番号。間隔が極端に小さい値でも
    /// 整数への変換で落ちないよう、割り算の結果を小さい数の段階で
    /// 確かめ、上限は整数へ直す前にかける。位置が使えない値なら nil。
    func tileIndex(at seconds: Double) -> Int? {
        guard isUsableForTiles, seconds.isFinite, seconds >= 0 else { return nil }
        let quotient = seconds / interval_sec
        guard quotient.isFinite else { return nil }
        // quotient がタイル数以上なら末尾のタイル。そうでなければ
        // quotient はタイル数 (整数) より小さいため、安全に整数へ直せる。
        if quotient >= Double(total_tiles) { return total_tiles - 1 }
        return Int(quotient)
    }

    /// タイル番号から、タイル画像の中の切り出し範囲を返す。
    /// 掛け算が整数の範囲を超える場合や、範囲が画像からはみ出す
    /// 場合は nil (切り出しをしない)。
    func cropRect(tileIndex: Int, imageWidth: Int, imageHeight: Int) -> CGRect? {
        guard tileIndex >= 0, tileIndex < total_tiles,
              column_count > 0, tile_width > 0, tile_height > 0
        else { return nil }
        let column = tileIndex % column_count
        let row = tileIndex / column_count
        let (x, xOverflow) = column.multipliedReportingOverflow(by: tile_width)
        let (y, yOverflow) = row.multipliedReportingOverflow(by: tile_height)
        guard !xOverflow, !yOverflow else { return nil }
        let (right, rightOverflow) = x.addingReportingOverflow(tile_width)
        let (bottom, bottomOverflow) = y.addingReportingOverflow(tile_height)
        guard !rightOverflow, !bottomOverflow,
              right <= imageWidth, bottom <= imageHeight
        else { return nil }
        return CGRect(x: x, y: y, width: tile_width, height: tile_height)
    }
}

struct RecordedVideoInfo: Codable {
    let id: Int
    let status: String  // "Recording" / "Recorded" など
    let duration: Double
    /// 録画ファイルの容量 (バイト)。サーバーの応答に含まれる値で、
    /// Web 版の録画ファイル情報やダウンロードの表示でも同じ値を使っている。
    /// 応答に無いことがあるため任意。
    let file_size: Int64?
    /// ファイルの場所と最終更新日時。録画ファイル情報の表示に使う
    /// (Web 版の同名ダイアログと同じ項目で、同じ応答に含まれる値)。
    /// 応答に無いことがあるため任意。
    let file_path: String?
    let file_modified_at: String?
    /// 映像と音声の情報。録画ファイル情報の表示に使う (Web 版と
    /// 同じ項目)。解析が済んでいない録画では値が無いことがある
    /// ため、すべて任意。
    let video_codec: String?
    let video_codec_profile: String?
    let video_resolution_width: Int?
    let video_resolution_height: Int?
    let video_frame_rate: Double?
    let video_scan_type: String?
    let primary_audio_codec: String?
    let primary_audio_channel: String?
    let primary_audio_sampling_rate: Int?
    let secondary_audio_codec: String?
    let secondary_audio_channel: String?
    let secondary_audio_sampling_rate: Int?
    let cm_sections: [CMSection]?
    /// 実際に録画された期間 (API が返す)。本番 Web 版カードの時刻表示はこちらを使う。
    let recording_start_time: String?
    let recording_end_time: String?
    /// サムネイル情報。解析が済んでいない録画や録画中は無い (null)。
    let thumbnail_info: ThumbnailInfo?

    var recordingStartDate: Date? { recording_start_time.flatMap(DateParser.parse) }
    var recordingEndDate: Date? { recording_end_time.flatMap(DateParser.parse) }
    var fileModifiedDate: Date? { file_modified_at.flatMap(DateParser.parse) }

    /// 容量の表示文 ("3.2 GB" など)。値が無い・0 のときは nil (出さない)。
    var fileSizeText: String? {
        guard let file_size, file_size > 0 else { return nil }
        return FileSizeFormat.text(bytes: file_size)
    }
}

/// 容量の表記。Web 版の formatBytes と同じく 1024 ごとに単位を
/// 切り替え (B / KB / MB / GB / TB)、小数1桁で出す (例: "3.2 GB")。
/// バイト単位のときだけ整数で出す。
enum FileSizeFormat {
    static func text(bytes: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var unitIndex = 0
        while value >= 1024 && unitIndex < units.count - 1 {
            value /= 1024
            unitIndex += 1
        }
        if unitIndex == 0 {
            return "\(bytes) B"
        }
        return String(format: "%.1f \(units[unitIndex])", value)
    }
}

struct ChannelInfo: Codable {
    let id: String
    let display_channel_id: String
    let name: String
    let type: String?
    /// チャンネル番号 ("101" など)。Web 版カードの「Ch: 101 局名」表示に使う。
    let channel_number: String?
    /// 伝送路の識別子。シリーズ予約 (キーワード自動予約) の条件を
    /// 組み立てるときに、番組のチャンネル側の値として使う。
    /// 応答に無いことがあるため任意。
    let transport_stream_id: Int?
}

/// GET /api/videos の1件分。
struct RecordedProgram: Codable {
    let id: Int
    let recorded_video: RecordedVideoInfo
    let channel: ChannelInfo?
    let title: String
    /// 番組の説明文。Web 版カードの説明行に使う。
    let description: String?
    /// ジャンル (大分類・中分類)。再生画面の情報欄の印に使う (Web 版パネルと同じ材料)。
    let genres: [ProgramGenre]?
    /// 詳細情報 (見出し → 本文)。再生画面の情報欄の「お知らせ」「番組内容」
    /// などの節に使う (Web 版パネルと同じ材料)。
    let detail: [String: String]?
    /// 一部のみ録画された番組か。Web 版カードの状態表示に使う。
    let is_partially_recorded: Bool?
    let start_time: String
    let end_time: String
    let duration: Double
    /// 保護されているか。状態が取れないときは null。
    let is_protected: Bool?
    /// どこまで見たかの割合 (0.0〜1.0)。状態が無いときは null。
    let watched_ratio: Double?
    /// 録画開始マージン (秒)。番組の開始前に余分に録画されている長さ。
    /// 再開位置の下限 (マージン + 2秒) の計算に使う。取れないときは null。
    let recording_start_margin: Double?
    /// 番組の識別子 (ネットワーク・サービス・イベント)。
    /// 「次回を予約」の検索条件と「シリーズ予約」の条件の組み立てに使う。
    /// 取れないときは null。
    let network_id: Int?
    let service_id: Int?
    let event_id: Int?
    /// シリーズ名。次回検索とシリーズ予約のキーワードは、こちらが
    /// あればこちらを元にする (Web 版と同じ)。
    let series_title: String?
    /// シリーズの ID (Web 版の IRecordedProgram.series_id)。シリーズに
    /// 属していない録画では null。再生画面のシリーズタブが、同じ
    /// シリーズの録画を集めるために使う。
    let series_id: Int?
    /// 前の話の録画 ID (改造サーバーが単体取得の応答にだけ付ける)。
    /// 一覧の応答には無く、その場合は null。
    let previous_episode_id: Int?
    /// 次の話の録画 ID (改造サーバーが単体取得の応答にだけ付ける)。
    /// 一覧の応答には無く、その場合は null。
    let next_episode_id: Int?

    var recordingStartMargin: Double { recording_start_margin ?? 0 }

    var startDate: Date? { DateParser.parse(start_time) }
    var endDate: Date? { DateParser.parse(end_time) }
    var isRecording: Bool { recorded_video.status == "Recording" }
    var isPartiallyRecorded: Bool { is_partially_recorded == true }
    var cmSections: [CMSection] { recorded_video.cm_sections ?? [] }

    var isProtected: Bool { is_protected == true }

    /// 未視聴の判定 (Web 版の物差しに合わせる)。
    /// 録画が完了していて、見た割合が 0 のときだけ未視聴とする
    /// (少しでも再生が報告されていれば視聴済み扱い)。
    /// 割合が取れない (null) ときは状態不明として未視聴にはしない。
    var isUnwatched: Bool {
        guard recorded_video.status == "Recorded" else { return false }
        guard let ratio = watched_ratio else { return false }
        return ratio <= 0
    }

    /// チャプターの境目 (CM 区間の開始と終了) を時刻順に並べたもの。
    var chapterBoundaries: [Double] {
        var points = Set<Double>()
        for section in cmSections {
            points.insert(section.start_time)
            points.insert(section.end_time)
        }
        return points.sorted()
    }
}

struct RecordedProgramsResponse: Codable {
    let total: Int
    let recorded_programs: [RecordedProgram]

    private enum CodingKeys: String, CodingKey {
        case total, recorded_programs
    }

    init(total: Int, recorded_programs: [RecordedProgram]) {
        self.total = total
        self.recorded_programs = recorded_programs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 1件の形違いでページ全体を落とさないよう、読めなかった
        // 番組だけを飛ばす。
        recorded_programs = try container.decodeLossyArray(
            RecordedProgram.self, forKey: .recorded_programs)
        total = try container.decodeIfPresent(Int.self, forKey: .total)
            ?? recorded_programs.count
    }
}

/// しおり1件 (改造サーバーの GET /api/videos/{id}/bookmarks の要素)。
/// サーバー側 (世帯共有の保存先) が採番した ID と、再生位置 (秒)、
/// 表示名 (空のこともある)、作られた時刻 (UNIX 秒) でできている。
struct VideoBookmark: Decodable {
    let id: String
    let position: Double
    let label: String
    let created_at: Double
}

/// GET /api/videos/storage-status の応答 (ローカル改造の口)。
/// 録画ファイルが置かれているストレージの容量情報。
struct StorageStatus: Codable {
    /// ストレージの全体容量 (バイト)。
    let total_bytes: Int64
    /// ストレージの使用量 (バイト)。
    let used_bytes: Int64
    /// ストレージの空き容量 (バイト)。
    let free_bytes: Int64
    /// 録画ファイル自体の合計サイズ (バイト)。
    let recordings_bytes: Int64
}

/// GET /api/recorder/trash の応答 (ローカル改造の口)。
/// ゴミ箱に入っている録画の一覧と、保持期間 (日)。
struct TrashListResponse: Codable {
    let retention_days: Int
    let items: [TrashItem]
}

/// ゴミ箱内の録画1件分 (ローカル改造の口)。
/// program は通常の録画番組と同じ形で返る。
struct TrashItem: Codable {
    let program: RecordedProgram
    /// ゴミ箱へ移動した日時 (ISO 8601、UTC)。
    let trashed_at: String
    /// 完全に削除される予定の日時 (ISO 8601、UTC)。
    let purge_at: String

    var purgeDate: Date? { DateParser.parse(purge_at) }

    /// 完全に削除されるまでの残り日数 (Web 版の Trash.vue と同じ計算:
    /// 残り時間を日単位で切り上げ、負にはしない)。
    var remainingDays: Int {
        guard let purgeDate else { return 0 }
        let millis = purgeDate.timeIntervalSinceNow * 1000
        return max(0, Int(ceil(millis / (24 * 60 * 60 * 1000))))
    }
}

/// GET /api/videos/recording-results の応答 (ローカル改造の口)。
/// 予約録画の結果 (録れた・一部のみ・失敗) の一覧。新しい順で返る。
struct RecordingResultsResponse: Codable {
    let results: [RecordingResult]
}

/// 録画結果1件分 (ローカル改造の口)。
struct RecordingResult: Codable {
    /// 予約の ID。
    let reserve_id: Int
    /// 録画できた録画の ID。失敗したときは null。
    let recorded_id: Int?
    /// 番組名。
    let name: String
    /// チャンネル名。
    let channel_name: String
    /// 放送開始時刻 (UNIX 秒)。
    let start_at: Double
    /// 放送終了時刻 (UNIX 秒)。
    let end_at: Double
    /// 結果 ("success" / "partial" / "failed")。
    let status: String
    /// 実際の録画の長さ (秒)。失敗したときは null。
    let duration: Double?
    /// 受信の乱れの件数。数えられていないときは null。
    let error_count: Int?
    let drop_count: Int?
    let scrambling_count: Int?

    var startDate: Date { Date(timeIntervalSince1970: start_at) }
    var endDate: Date { Date(timeIntervalSince1970: end_at) }
}

/// GET /api/videos/{id}/delete-preview の応答 (ローカル改造の口)。
/// 完全削除の確認画面を出す前に、管理元と削除対象を確認するためのもの。
/// EPGStation が管理元の構成では、ここで受け取る確認用の合言葉
/// (confirmation_token) を削除のリクエストに付けないとサーバーが受け付けない。
struct RecordingDeletePreview: Codable {
    /// 削除の事前確認の仕組み自体が有効か。
    let enabled: Bool
    /// 確認用の合言葉。確認画面の寿命だけ保持する。
    let confirmation_token: String
    /// 削除の計画。管理元が EPGStation でない場合などは null。
    let plan: Plan?

    struct Plan: Codable {
        let video_id: Int
        let epgstation_id: Int
        let title: String
        let expires_at: Double
    }
}

/// GET / PUT /api/videos/{id}/protection の応答。
struct ProtectionState: Codable {
    /// 保護の仕組み自体が有効か (取れないときは nil)。
    let enabled: Bool?
    /// EPGStation 側の録画 ID。EPGStation 管理外の録画では null。
    let epgstation_id: Int?
    let is_protected: Bool?
}

/// POST /api/users/token の応答。
struct TokenResponse: Codable {
    let access_token: String
    let token_type: String
}

/// GET /api/users/me の応答のうち、マイページのアカウント表示と
/// ニコニコ連携の状態表示に使う項目 (Web 版の IUser に相当)。
/// ニコニコ側の項目は、連携していないときは null で返る。
struct UserInfo: Codable {
    let id: Int
    let name: String
    let is_admin: Bool
    /// 連携しているニコニコアカウントのユーザー ID (未連携なら nil)。
    let niconico_user_id: Int?
    /// 連携しているニコニコアカウントの名前 (未連携なら nil)。
    let niconico_user_name: String?
    /// 連携しているニコニコアカウントがプレミアム会員か (未連携なら nil)。
    let niconico_user_premium: Bool?
    /// 連携している Twitter アカウントの一覧 (Web 版の
    /// IUser.twitter_accounts)。再生画面の Twitter タブが使う。
    /// 応答に項目自体が無いサーバーでは nil (未対応として扱う)。
    let twitter_accounts: [TwitterAccountInfo]?
    /// 連携している Bluesky アカウントの一覧 (Web 版の
    /// IUser.bluesky_accounts)。Twitter タブで Twitter と並べて使う。
    /// 応答に項目自体が無いサーバーでは nil。
    let bluesky_accounts: [BlueskyAccountInfo]?
    /// Twitter アカウントと Bluesky アカウントの紐付けの一覧
    /// (Web 版の IUser.account_links)。紐付け済みの組は、Twitter
    /// タブで同時投稿できる1つの選択肢として扱う。
    /// 応答に項目自体が無いサーバーでは nil。
    let account_links: [AccountLinkInfo]?
}

/// 連携している Twitter アカウント1件分 (Web 版の ITwitterAccount)。
struct TwitterAccountInfo: Codable {
    let id: Int
    let name: String
    let screen_name: String
    let icon_url: String
}

/// 連携している Bluesky アカウント1件分 (Web 版の IBlueskyAccount)。
struct BlueskyAccountInfo: Codable {
    let id: Int
    let did: String
    let handle: String
    let name: String
    let icon_url: String
}

/// Twitter アカウントと Bluesky アカウントの紐付け1件分
/// (Web 版の IAccountLink)。紐付けた組は、Twitter タブでは
/// 同時投稿のできる1つのアカウントとして選ぶ。
struct AccountLinkInfo: Codable {
    let id: Int
    let twitter_account: TwitterAccountInfo
    let bluesky_account: BlueskyAccountInfo
}

/// GET /api/series/{シリーズID} の応答 (Web 版の ISeries)。
/// 放送期間ごとに、その期間の録画番組が入っている。
struct SeriesInfo: Codable {
    let id: Int
    let title: String
    let description: String?
    /// ジャンル (大分類・中分類)。応答に無いシリーズもあるため任意。
    let genres: [ProgramGenre]?
    let broadcast_periods: [SeriesBroadcastPeriod]
}

/// GET /api/series と /api/series/search の応答 (Web 版の ISeriesList)。
struct SeriesListResponse: Codable {
    let total: Int
    let series_list: [SeriesInfo]
}

/// シリーズの放送期間1つ分 (Web 版の ISeriesBroadcastPeriod)。
struct SeriesBroadcastPeriod: Codable {
    let channel: ChannelInfo?
    let start_date: String?
    let end_date: String?
    let recorded_programs: [RecordedProgram]
}

/// Twitter の受け口の共通の結果 (Web 版の ITwitterAPIResult)。
struct TwitterAPIResult: Codable {
    let is_success: Bool
    let detail: String
}

/// ツイート送信の結果 (Web 版の IPostTweetResult)。
struct PostTweetResult: Codable {
    let is_success: Bool
    let detail: String
    let tweet_url: String?
    let tweet_id: String?
    /// Bluesky 投稿の AT URI と CID (Twitter への投稿では nil)。
    let post_uri: String?
    let post_cid: String?
}

/// ツイートの投稿者 (Web 版の ITweetUser)。
struct TweetUser: Codable {
    /// 投稿元のサービス ("Twitter" か "Bluesky")。古いサーバーの
    /// 応答に無いことがあるため任意にする (無い場合は Twitter
    /// として扱う)。
    let source: String?
    let id: String
    let name: String
    let screen_name: String
    let icon_url: String
}

/// ツイート1件分 (Web 版の ITweet)。リツイートの場合は
/// retweeted_tweet に元のツイートが入り、本文や画像はそちらに出す
/// (Web 版の Tweet 表示と同じ考え方)。入れ子のツイートを自分自身で
/// 持つため、値型ではなくクラスにする (値型は自分自身を再帰的に
/// 保持できないため)。
final class Tweet: Codable {
    let id: String
    let created_at: String
    let user: TweetUser
    let text: String
    let image_urls: [String]?
    let movie_url: String?
    let retweet_count: Int
    let retweeted: Bool
    let favorite_count: Int
    let favorited: Bool
    let retweeted_tweet: Tweet?
    let quoted_tweet: Tweet?
    /// 投稿元のサービス ("Twitter" か "Bluesky")。混ぜて表示する
    /// 一覧で、反応の送り先を決めるのに使う。古いサーバーの応答に
    /// 無いことがあるため任意にする (無い場合は Twitter として扱う)。
    let source: String?

    init(id: String, created_at: String, user: TweetUser, text: String,
         image_urls: [String]?, movie_url: String?,
         retweet_count: Int, retweeted: Bool,
         favorite_count: Int, favorited: Bool,
         retweeted_tweet: Tweet?, quoted_tweet: Tweet?, source: String?) {
        self.id = id
        self.created_at = created_at
        self.user = user
        self.text = text
        self.image_urls = image_urls
        self.movie_url = movie_url
        self.retweet_count = retweet_count
        self.retweeted = retweeted
        self.favorite_count = favorite_count
        self.favorited = favorited
        self.retweeted_tweet = retweeted_tweet
        self.quoted_tweet = quoted_tweet
        self.source = source
    }

    /// 表示の本体 (リツイートなら元のツイート、それ以外は自分)。
    var displayed: Tweet { retweeted_tweet ?? self }

    /// リツイート・お気に入りの状態だけを差し替えた写しを返す
    /// (ボタンを押した時点の見た目の切り替え用)。対象は表示中の
    /// ツイート (リツイートなら元のツイート) 側で、数も増減させる。
    func withReaction(retweeted newRetweeted: Bool? = nil, favorited newFavorited: Bool? = nil) -> Tweet {
        if let inner = retweeted_tweet {
            return Tweet(
                id: id, created_at: created_at, user: user, text: text,
                image_urls: image_urls, movie_url: movie_url,
                retweet_count: retweet_count, retweeted: retweeted,
                favorite_count: favorite_count, favorited: favorited,
                retweeted_tweet: inner.withReaction(
                    retweeted: newRetweeted, favorited: newFavorited),
                quoted_tweet: quoted_tweet, source: source)
        }
        return Tweet(
            id: id, created_at: created_at, user: user, text: text,
            image_urls: image_urls, movie_url: movie_url,
            retweet_count: newRetweeted.map {
                $0 ? retweet_count + 1 : max(0, retweet_count - 1)
            } ?? retweet_count,
            retweeted: newRetweeted ?? retweeted,
            favorite_count: newFavorited.map {
                $0 ? favorite_count + 1 : max(0, favorite_count - 1)
            } ?? favorite_count,
            favorited: newFavorited ?? favorited,
            retweeted_tweet: nil, quoted_tweet: quoted_tweet, source: source)
    }

    /// 投稿時刻 (解釈できなければ nil)。
    var createdDate: Date? { DateParser.parse(created_at) }
}

/// タイムライン・検索の追加取得の目印 (Web 版の
/// ITimelineLoadMoreCursor)。
struct TimelineLoadMoreCursor: Codable {
    let cursor_type: String
    let cursor_id: String
}

/// タイムライン・検索の取得結果 (Web 版の ITimelineTweetsResult)。
struct TimelineTweetsResult: Codable {
    let is_success: Bool?
    let detail: String?
    let tweets: [Tweet]
    let newer_cursor_id: String?
    let load_more_cursors: [TimelineLoadMoreCursor]?
}

/// GET /api/channels/{チャンネルID}/jikkyo の応答。
/// 生放送の実況コメントの接続先 (視聴セッションとコメントセッションの
/// WebSocket の URL) をサーバーからもらうためのもの。
/// ニコニコ実況側の接続先は、ログインしていてニコニコアカウントと
/// 連携しているときだけ返る (それ以外は null)。
struct JikkyoWebSocketInfo: Codable {
    /// NX-Jikkyo の視聴セッションの URL。チャンネルがニコニコ実況に
    /// 対応していないときは null。
    let watch_session_url: String?
    /// ニコニコ実況の視聴セッションの URL (取得できなければ null)。
    let nicolive_watch_session_url: String?
    /// ニコニコ実況側の接続先を取得できなかった理由 (無ければ null)。
    let nicolive_watch_session_error: String?
    /// NX-Jikkyo のコメントセッションの URL。
    let comment_session_url: String?
    /// そのチャンネルが NX-Jikkyo 専用 (ニコニコ実況に無い) かどうか。
    let is_nxjikkyo_exclusive: Bool?
}

struct LiveProgram: Codable {
    let title: String
    /// 番組の説明文。Web 版の生放送カードの説明行に使う。
    let description: String?
    let start_time: String
    let end_time: String
    /// 番組の長さ (秒)。Web 版の番組情報 (IProgram) にある項目。
    let duration: Double?

    var startDate: Date? { DateParser.parse(start_time) }
    var endDate: Date? { DateParser.parse(end_time) }

    /// "19:00〜20:54" の形の時刻範囲。日付が取れなければ空文字。
    var timeRangeText: String {
        guard let start = startDate, let end = endDate else { return "" }
        return "\(TimeFormat.hourMinute(start))〜\(TimeFormat.hourMinute(end))"
    }
}

struct LiveChannel: Codable {
    let id: String
    let display_channel_id: String
    let name: String
    let type: String
    /// チャンネル番号 ("021" など)。Web 版カードの「Ch: 021 局名」表示に使う。
    let channel_number: String?
    /// ニコニコ実況の勢い (コメント/分)。対応する実況が無い局では null。
    let jikkyo_force: Int?
    /// そのチャンネルを見ている人数。
    let viewer_count: Int?
    let is_display: Bool?
    let is_watchable: Bool?
    /// チューナーに空きがあって (または受信中で共有できて) 視聴できるか
    /// (ローカル改造のサーバーが付ける項目)。空きが無く受信中でもない
    /// チャンネルでは false になる。項目自体が無い応答 (通常のサーバー)
    /// では視聴できるものとして扱う。
    let is_tuner_viewable: Bool?

    /// チューナーの空き具合から見て視聴できるか。項目が無い場合は true。
    var isTunerViewable: Bool { is_tuner_viewable ?? true }
    /// チャンネルの識別子。自動予約の条件の画面で、条件のチャンネルを
    /// 名前に直すときの照合に使う。応答に無いことがあるため任意。
    let network_id: Int?
    let service_id: Int?
    let transport_stream_id: Int?
    let program_present: LiveProgram?
    /// 次の番組。API が返さない場合は nil (その場合は表示しない)。
    let program_following: LiveProgram?
}

/// GET /api/channels の応答 (放送種別ごとの辞書)。
struct LiveChannelsResponse: Codable {
    let GR: [LiveChannel]
    let BS: [LiveChannel]
    let CS: [LiveChannel]
    let CATV: [LiveChannel]
    let SKY: [LiveChannel]
    let BS4K: [LiveChannel]

    private enum CodingKeys: String, CodingKey {
        case GR, BS, CS, CATV, SKY, BS4K
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 種別のどれかが応答に無くても、また1局の形が違っても、
        // 一覧全体を落とさない (無い種別は空、読めなかった局は飛ばす)。
        GR = try container.decodeLossyArray(LiveChannel.self, forKey: .GR)
        BS = try container.decodeLossyArray(LiveChannel.self, forKey: .BS)
        CS = try container.decodeLossyArray(LiveChannel.self, forKey: .CS)
        CATV = try container.decodeLossyArray(LiveChannel.self, forKey: .CATV)
        SKY = try container.decodeLossyArray(LiveChannel.self, forKey: .SKY)
        BS4K = try container.decodeLossyArray(LiveChannel.self, forKey: .BS4K)
    }

    var groups: [(type: String, channels: [LiveChannel])] {
        [("GR", GR), ("BS", BS), ("CS", CS), ("CATV", CATV), ("SKY", SKY), ("BS4K", BS4K)]
            .filter { !$0.channels.isEmpty }
    }
}

/// 番組のジャンル (大分類・中分類)。番組表の色分けと通販判定に使う。
struct ProgramGenre: Codable {
    let major: String
    let middle: String
}

/// 番組表の各番組に付く予約情報 (バックエンドが EDCB のときだけ付く)。
struct TimeTableProgramReservation: Codable, Equatable {
    let id: Int
    /// "Reserved" (予約済み) / "Recording" (録画中) / "Disabled" (無効)。
    let status: String
    /// "Full" (全編可能) / "Partial" (一部のみ) / "Unavailable" (不可)。
    let recording_availability: String
}

/// 番組表の番組1件分。
struct TimeTableProgram: Codable {
    let id: String
    let channel_id: String
    let title: String
    let description: String?
    let start_time: String
    let end_time: String
    let duration: Double
    let genres: [ProgramGenre]?
    let reservation: TimeTableProgramReservation?
    // 番組詳細の表示に使う項目 (番組表・予約のどちらの応答にも入っている)。
    // 応答に無いことがあるため、すべて任意。
    let detail: [String: String]?
    let video_codec: String?
    let video_resolution: String?
    let primary_audio_type: String?
    let primary_audio_language: String?
    let primary_audio_sampling_rate: String?
    let secondary_audio_type: String?
    let secondary_audio_language: String?
    let secondary_audio_sampling_rate: String?
    let is_free: Bool?
    /// 番組の識別子 (ネットワーク・サービス・イベント)。
    /// 予約詳細から「シリーズ予約」の条件を組み立てるときに使う。
    /// 応答に無いことがあるため任意。
    let network_id: Int?
    let service_id: Int?
    let event_id: Int?

    var startDate: Date? { DateParser.parse(start_time) }
    var endDate: Date? { DateParser.parse(end_time) }

    /// 予約の要約だけを差し替えた写し。番組表が、予約の変更を
    /// 取り直しなしに手元のデータへ反映するために使う。
    func withReservation(_ reservation: TimeTableProgramReservation?) -> TimeTableProgram {
        TimeTableProgram(
            id: id, channel_id: channel_id, title: title,
            description: description, start_time: start_time,
            end_time: end_time, duration: duration, genres: genres,
            reservation: reservation, detail: detail,
            video_codec: video_codec, video_resolution: video_resolution,
            primary_audio_type: primary_audio_type,
            primary_audio_language: primary_audio_language,
            primary_audio_sampling_rate: primary_audio_sampling_rate,
            secondary_audio_type: secondary_audio_type,
            secondary_audio_language: secondary_audio_language,
            secondary_audio_sampling_rate: secondary_audio_sampling_rate,
            is_free: is_free, network_id: network_id,
            service_id: service_id, event_id: event_id)
    }

    /// ジャンル大分類 (先頭のジャンル)。色分けの元。
    var genreMajor: String? { genres?.first?.major }

    /// 通販番組か (Web 版の判定と同じく、中分類が「ショッピング・通販」)。
    var isShopping: Bool {
        genres?.contains { $0.middle == "ショッピング・通販" } ?? false
    }
}

/// 番組表のサブチャンネル分 (独立した列にならないサブチャンネル)。
struct TimeTableSubchannel: Codable {
    let channel: ChannelInfo
    let programs: [TimeTableProgram]

    private enum CodingKeys: String, CodingKey {
        case channel, programs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        channel = try container.decode(ChannelInfo.self, forKey: .channel)
        // 1番組の形違いで列全体を落とさないよう、読めなかった番組だけ飛ばす。
        programs = try container.decodeLossyArray(TimeTableProgram.self, forKey: .programs)
    }

    /// 予約の要約の書き換えなどで、デコード以外で組み立て直すための初期化。
    init(channel: ChannelInfo, programs: [TimeTableProgram]) {
        self.channel = channel
        self.programs = programs
    }
}

/// 番組表のチャンネル1列分。
struct TimeTableChannelEntry: Codable {
    let channel: ChannelInfo
    let programs: [TimeTableProgram]
    let subchannels: [TimeTableSubchannel]?

    private enum CodingKeys: String, CodingKey {
        case channel, programs, subchannels
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        channel = try container.decode(ChannelInfo.self, forKey: .channel)
        programs = try container.decodeLossyArray(TimeTableProgram.self, forKey: .programs)
        subchannels = try container.decodeLossyArray(
            TimeTableSubchannel.self, forKey: .subchannels)
    }

    /// 予約の要約の書き換えなどで、デコード以外で組み立て直すための初期化。
    init(channel: ChannelInfo, programs: [TimeTableProgram],
         subchannels: [TimeTableSubchannel]?) {
        self.channel = channel
        self.programs = programs
        self.subchannels = subchannels
    }
}

/// 番組データが存在する日時の範囲 (日付移動の上限・下限)。
struct TimeTableDateRange: Codable {
    let earliest: String
    let latest: String

    var earliestDate: Date? { DateParser.parse(earliest) }
    var latestDate: Date? { DateParser.parse(latest) }
}

/// 番組表の表示範囲でチューナーが使われる区間1つ分
/// (ローカル改造のサーバーが付ける項目)。
/// 同じ物理チャンネルの重なる予約は1台分として数えられている。
struct TimeTableTunerBusyInterval: Codable {
    let start_time: String
    let end_time: String
    /// 同時に使われるチューナーの台数。
    let tuner_count: Int

    var startDate: Date? { DateParser.parse(start_time) }
    var endDate: Date? { DateParser.parse(end_time) }
}

/// GET /api/programs/timetable の応答。
struct TimeTableResponse: Codable {
    let channels: [TimeTableChannelEntry]
    let date_range: TimeTableDateRange
    /// チューナーの使用区間 (ローカル改造のサーバーだけが付ける)。
    /// 予約の取得に失敗したときなどは空で返る。通常のサーバーの応答には
    /// 項目自体が無いため任意にしている。
    let tuner_busy_intervals: [TimeTableTunerBusyInterval]?
    /// 接続先サーバーのチューナーの総数 (ローカル改造のサーバーが付ける)。
    /// 使用区間が「満杯」かどうかの判定に使う。サーバーが総数を
    /// 知らせてこないとき (通常のサーバー、取得失敗など) は nil で、
    /// その場合は満杯の塗りを出さない。
    let tuner_total_count: Int?

    private enum CodingKeys: String, CodingKey {
        case channels, date_range, tuner_busy_intervals, tuner_total_count
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 読めなかった列だけを飛ばし、番組表全体は表示できるようにする。
        channels = try container.decodeLossyArray(
            TimeTableChannelEntry.self, forKey: .channels)
        // 日付の範囲が無い応答でも番組表自体は出せるため、空で受ける
        // (日付が取れない扱いになり、移動の上限・下限だけ効かなくなる)。
        date_range = try container.decodeIfPresent(
            TimeTableDateRange.self, forKey: .date_range)
            ?? TimeTableDateRange(earliest: "", latest: "")
        tuner_busy_intervals = try container.decodeIfPresent(
            [TimeTableTunerBusyInterval].self, forKey: .tuner_busy_intervals)
        tuner_total_count = try container.decodeIfPresent(
            Int.self, forKey: .tuner_total_count)
    }
}

/// 放送の時刻を扱うための共通の物差し。放送は日本時間前提のため、
/// 表示用の Formatter と Calendar は Asia/Tokyo に固定する
/// (端末のタイムゾーンが日本以外でも、番組の時刻の表示と
/// 番組表の日の区切りがずれないように)。端末の現在時刻そのものを
/// 出す箇所 (プレイヤーの時計など、現地の時刻が正しいもの) は
/// 対象外で、そちらは端末のタイムゾーンのままにする。
enum BroadcastTime {
    static let timeZone = TimeZone(identifier: "Asia/Tokyo")!

    /// 放送用のカレンダー (グレゴリオ暦・日本時間・日本語)。
    static func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "ja_JP")
        return calendar
    }

    /// 放送時刻の表示用の Formatter を作る (日本時間に固定)。
    static func formatter(dateFormat: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = dateFormat
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.timeZone = timeZone
        return formatter
    }
}

enum DateParser {
    private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = BroadcastTime.timeZone
        return formatter
    }()
    private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = BroadcastTime.timeZone
        return formatter
    }()

    static func parse(_ string: String) -> Date? {
        withFraction.date(from: string) ?? plain.date(from: string)
    }
}

enum TimeFormat {
    /// 秒として扱える上限 (1週間)。録画の長さや再生位置として
    /// あり得ない大きさは、異常値として扱う。
    private static let maxValidSeconds: Double = 7 * 24 * 60 * 60

    /// 秒を整数の秒へ安全に直す (四捨五入)。有限でない・負・上限を
    /// 超える値は 0。サーバーから来た値には、有限だが Int に収まらない
    /// 巨大なものがあり得て、そのまま Int へ変換すると落ちるため、
    /// 変換の前に確かめる。
    static func safeSeconds(_ seconds: Double) -> Int {
        guard seconds.isFinite, seconds >= 0, seconds <= maxValidSeconds else { return 0 }
        return Int(seconds.rounded())
    }

    /// 秒を整数の秒へ安全に直す (切り捨て)。扱いは safeSeconds と同じ。
    static func safeSecondsTruncated(_ seconds: Double) -> Int {
        guard seconds.isFinite, seconds >= 0, seconds <= maxValidSeconds else { return 0 }
        return Int(seconds)
    }

    /// 秒を "1:23:45" / "23:45" の形にする。
    static func hms(_ seconds: Double) -> String {
        let total = safeSeconds(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    static func dateTime(_ date: Date?) -> String {
        guard let date else { return "" }
        let formatter = BroadcastTime.formatter(dateFormat: "M/d(E) HH:mm")
        return apply28HourClock(formatter.string(from: date))
    }

    /// 28 時間表記の置き換え (Web 版の Utils.apply28HourClock と同じ)。
    /// 設定が入っているときだけ、文字列の中の時刻表記について
    /// 0〜3 時台を 24〜27 時台に置き換える。日付を含む表記では、
    /// 日付 (と曜日) も 1 日前に直す。設定が切れているときは素通し。
    /// 置き換えに使う正規表現。時計や一覧の行ごとに呼ばれるため、
    /// 呼ぶたびに組み立てず、静的に作っておく (照合自体は
    /// スレッドに対して安全)。
    private static let dateTimeRegexWithWeekday: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(\d{4})/(\d{1,2})/(\d{1,2})(\s*)\((.)\)(\s+)(\d{1,2}):(\d{2})(?::(\d{2}))?"#)
    private static let dateTimeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(\d{4})/(\d{1,2})/(\d{1,2})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?"#)
    private static let monthDayRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(\d{1,2})/(\d{1,2})(\s*)\((.)\)(\s+)(\d{1,2}):(\d{2})(?::(\d{2}))?"#)
    private static let standaloneTimeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(^|[^0-9])(\d{1,2}):(\d{2})(?::(\d{2}))?"#)

    static func apply28HourClock(_ text: String) -> String {
        guard SyncedSettingsStore.shared.current.use28HourClock else { return text }
        var result = text
        // 1) yyyy/MM/dd (曜) HH:mm[:ss]
        result = shiftDateTime(in: result, regex: dateTimeRegexWithWeekday, hasWeekday: true)
        // 2) yyyy/MM/dd HH:mm[:ss]
        result = shiftDateTime(in: result, regex: dateTimeRegex, hasWeekday: false)
        // 3) M/d (曜) HH:mm[:ss] (年が無い形は月日だけを 1 日前に直す)
        result = shiftMonthDay(in: result)
        // 4) 単独の HH:mm[:ss]
        result = shiftStandaloneTime(in: result)
        return result
    }

    /// 日付つきの時刻表記を、日付を 1 日前に戻しつつ 0〜3 時台を
    /// 24〜27 時台に置き換える。数字の桁数は入力のまま保つ。
    private static func shiftDateTime(in text: String, regex: NSRegularExpression?, hasWeekday: Bool) -> String {
        guard let regex else { return text }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var result = text
        for match in matches.reversed() {
            func group(_ index: Int) -> String? {
                guard index < match.numberOfRanges,
                      let range = Range(match.range(at: index), in: result) else { return nil }
                return String(result[range])
            }
            let hourIndex = hasWeekday ? 7 : 4
            guard let year = group(1).flatMap(Int.init),
                  let month = group(2).flatMap(Int.init),
                  let day = group(3).flatMap(Int.init),
                  let hour = group(hourIndex).flatMap(Int.init),
                  let minute = group(hourIndex + 1),
                  hour <= 3,
                  let whole = Range(match.range, in: result) else { continue }
            let calendar = BroadcastTime.calendar()
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                  let previous = calendar.date(byAdding: .day, value: -1, to: date) else { continue }
            let pc = calendar.dateComponents([.year, .month, .day, .weekday], from: previous)
            let weekdays = ["日", "月", "火", "水", "木", "金", "土"]
            let weekday = weekdays[(pc.weekday ?? 1) - 1]
            let monthText = padded(pc.month ?? month, width: group(2)?.count ?? 2)
            let dayText = padded(pc.day ?? day, width: group(3)?.count ?? 2)
            let seconds = group(hourIndex + 2).map { ":\($0)" } ?? ""
            var replacement = "\(pc.year ?? year)/\(monthText)/\(dayText)"
            if hasWeekday {
                replacement += "\(group(4) ?? " " )(\(weekday))\(group(6) ?? " ")"
            } else {
                replacement += " "
            }
            replacement += "\(hour + 24):\(minute)\(seconds)"
            result.replaceSubrange(whole, with: replacement)
        }
        return result
    }

    /// 年の無い "M/d (曜) HH:mm[:ss]" の月日を 1 日前に直す。
    /// 年が分からないため、曜日は入力のままでは合わなくなるので、
    /// その年の同じ月日として曜日を取り直す。
    private static func shiftMonthDay(in text: String) -> String {
        guard let regex = monthDayRegex else { return text }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var result = text
        for match in matches.reversed() {
            func group(_ index: Int) -> String? {
                guard index < match.numberOfRanges,
                      let range = Range(match.range(at: index), in: result) else { return nil }
                return String(result[range])
            }
            guard let month = group(1).flatMap(Int.init),
                  let day = group(2).flatMap(Int.init),
                  let hour = group(6).flatMap(Int.init),
                  let minute = group(7),
                  hour <= 3,
                  let whole = Range(match.range, in: result) else { continue }
            let calendar = BroadcastTime.calendar()
            // 年の無い表記なので、いまの年・前年・翌年の候補のうち
            // 今日に一番近い日付を選ぶ (年末年始をまたぐ表示で年を
            // 取り違えないため)。2月29日のようにその年に無い日は、
            // 日付の組み立て結果が入力と一致しないため候補から外れる。
            let thisYear = calendar.component(.year, from: Date())
            let now = Date()
            var bestDate: Date?
            for candidateYear in [thisYear - 1, thisYear, thisYear + 1] {
                guard let candidate = calendar.date(
                    from: DateComponents(year: candidateYear, month: month, day: day))
                else { continue }
                let parts = calendar.dateComponents([.month, .day], from: candidate)
                guard parts.month == month, parts.day == day else { continue }
                if let current = bestDate,
                   abs(candidate.timeIntervalSince(now)) >= abs(current.timeIntervalSince(now)) {
                    continue
                }
                bestDate = candidate
            }
            guard let date = bestDate,
                  let previous = calendar.date(byAdding: .day, value: -1, to: date) else { continue }
            let pc = calendar.dateComponents([.month, .day, .weekday], from: previous)
            let weekdays = ["日", "月", "火", "水", "木", "金", "土"]
            let weekday = weekdays[(pc.weekday ?? 1) - 1]
            let seconds = group(8).map { ":\($0)" } ?? ""
            let replacement = "\(pc.month ?? month)/\(pc.day ?? day)\(group(3) ?? "")(\(weekday))\(group(5) ?? " ")\(hour + 24):\(minute)\(seconds)"
            result.replaceSubrange(whole, with: replacement)
        }
        return result
    }

    /// 日付を含まない単独の "HH:mm[:ss]" の 0〜3 時台を 24〜27 時台にする。
    private static func shiftStandaloneTime(in text: String) -> String {
        guard let regex = standaloneTimeRegex else { return text }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var result = text
        for match in matches.reversed() {
            func group(_ index: Int) -> String? {
                guard index < match.numberOfRanges,
                      let range = Range(match.range(at: index), in: result) else { return nil }
                return String(result[range])
            }
            guard let prefix = group(1),
                  let hourText = group(2),
                  let hour = Int(hourText),
                  let minute = group(3),
                  hour <= 3,
                  let whole = Range(match.range, in: result) else { continue }
            let seconds = group(4).map { ":\($0)" } ?? ""
            let hourDisplay = hourText.count == 1 ? "\(hour + 24)" : String(format: "%02d", hour + 24)
            result.replaceSubrange(whole, with: "\(prefix)\(hourDisplay):\(minute)\(seconds)")
        }
        return result
    }

    private static func padded(_ value: Int, width: Int) -> String {
        width == 1 ? "\(value)" : String(format: "%02d", value)
    }

    /// 分単位の長さの表記。小数第2位で四捨五入し、末尾の 0 は落とす
    /// (Web 版の数値表示に合わせる。例: 32.09 / 90 / 90.5)。
    static func minutesText(durationSeconds: Double) -> String {
        let minutes = (durationSeconds / 60 * 100).rounded() / 100
        var text = String(format: "%.2f", minutes)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Web 版 (本番) カードの時刻表示。ProgramUtils.getRecordingTimeShort と同じ形で
    /// "2026/11/22 (日) 21:00 ～ 23:00 (120分)" を返す。
    /// 開始・終了は録画期間が取れていればそちら、無ければ番組の放送時刻を渡す。
    /// 設定が入っていれば 28 時間表記の置き換えも行う (Web 版と同じ)。
    static func recordingTimeText(start: Date?, end: Date?, durationSeconds: Double) -> String {
        guard let start, let end else { return "" }
        let startFormatter = BroadcastTime.formatter(dateFormat: "yyyy/MM/dd (E) HH:mm")
        let endFormatter = BroadcastTime.formatter(dateFormat: "HH:mm")
        return apply28HourClock("\(startFormatter.string(from: start)) ～ \(endFormatter.string(from: end)) (\(minutesText(durationSeconds: durationSeconds))分)")
    }

    /// Web 版パネルの「録画期間」の表記。ProgramUtils.getRecordingTime と同じ形で
    /// "2026/11/18 (水) 00:19:57 ～ 00:52:03 (32.09分)" を返す (秒まで出す)。
    /// 長さは録画そのものの長さ (recorded_video.duration) を渡すこと。
    /// 設定が入っていれば 28 時間表記の置き換えも行う (Web 版と同じ)。
    static func recordingPeriodText(start: Date?, end: Date?, durationSeconds: Double) -> String {
        guard let start, let end else { return "" }
        let startFormatter = BroadcastTime.formatter(dateFormat: "yyyy/MM/dd (E) HH:mm:ss")
        let endFormatter = BroadcastTime.formatter(dateFormat: "HH:mm:ss")
        return apply28HourClock("\(startFormatter.string(from: start)) ～ \(endFormatter.string(from: end)) (\(minutesText(durationSeconds: durationSeconds))分)")
    }

    /// グリッド表示の要点用の短い日時。"11/25 (水) 22:00" の形。
    /// 設定が入っていれば 28 時間表記の置き換えも行う (他の表記と同じ)。
    static func shortDateTime(_ date: Date?) -> String {
        guard let date else { return "" }
        let formatter = BroadcastTime.formatter(dateFormat: "M/d (E) H:mm")
        return apply28HourClock(formatter.string(from: date))
    }

    /// 時刻を "19:00" の形にする。設定が入っていれば 28 時間表記にする。
    static func hourMinute(_ date: Date) -> String {
        let formatter = BroadcastTime.formatter(dateFormat: "H:mm")
        return apply28HourClock(formatter.string(from: date))
    }
}

// MARK: - 録画予約

/// 録画フォルダの指定 (サーバーの RecordSettings.recording_folders の要素)。
struct RecordingFolder: Codable {
    var recording_folder_path: String
    var recording_file_name_template: String?
    var is_oneseg_separate_recording_folder: Bool
}

/// 録画設定一式 (サーバーの RecordSettings)。
/// 有効/無効の切り替えは、この一式をそのまま送り返して is_enabled だけを
/// 反転させる (Web 版と同じやり方) ため、読み書きの両方が要る。
/// 応答に項目が欠けていた場合は Web 版の既定値で補う。
struct RecordSettings: Codable {
    var is_enabled: Bool
    var priority: Int
    var recording_folders: [RecordingFolder]
    var recording_start_margin: Int?
    var recording_end_margin: Int?
    var recording_mode: String
    var caption_recording_mode: String
    var data_broadcasting_recording_mode: String
    var post_recording_mode: String
    var post_recording_bat_file_path: String?
    var is_event_relay_follow_enabled: Bool
    var is_exact_recording_enabled: Bool
    var is_oneseg_separate_output_enabled: Bool
    var is_sequential_recording_in_single_file_enabled: Bool
    var forced_tuner_id: Int?

    /// Web 版の既定の録画設定。取得できた録画設定の中で、項目が
    /// 欠けていたときの予備としてだけ使う。プリセット自体が取れなかった
    /// ときの代用には使わない (その場合は予約を作らない)。
    static let webDefault = RecordSettings(
        is_enabled: true,
        priority: 2,
        recording_folders: [],
        recording_start_margin: nil,
        recording_end_margin: nil,
        recording_mode: "SpecifiedService",
        caption_recording_mode: "Default",
        data_broadcasting_recording_mode: "Default",
        post_recording_mode: "Default",
        post_recording_bat_file_path: nil,
        is_event_relay_follow_enabled: true,
        is_exact_recording_enabled: false,
        is_oneseg_separate_output_enabled: false,
        is_sequential_recording_in_single_file_enabled: false,
        forced_tuner_id: nil
    )

    private enum CodingKeys: String, CodingKey {
        case is_enabled, priority, recording_folders, recording_start_margin,
             recording_end_margin, recording_mode, caption_recording_mode,
             data_broadcasting_recording_mode, post_recording_mode,
             post_recording_bat_file_path, is_event_relay_follow_enabled,
             is_exact_recording_enabled, is_oneseg_separate_output_enabled,
             is_sequential_recording_in_single_file_enabled, forced_tuner_id
    }

    init(is_enabled: Bool, priority: Int, recording_folders: [RecordingFolder],
         recording_start_margin: Int?, recording_end_margin: Int?,
         recording_mode: String, caption_recording_mode: String,
         data_broadcasting_recording_mode: String, post_recording_mode: String,
         post_recording_bat_file_path: String?, is_event_relay_follow_enabled: Bool,
         is_exact_recording_enabled: Bool, is_oneseg_separate_output_enabled: Bool,
         is_sequential_recording_in_single_file_enabled: Bool, forced_tuner_id: Int?) {
        self.is_enabled = is_enabled
        self.priority = priority
        self.recording_folders = recording_folders
        self.recording_start_margin = recording_start_margin
        self.recording_end_margin = recording_end_margin
        self.recording_mode = recording_mode
        self.caption_recording_mode = caption_recording_mode
        self.data_broadcasting_recording_mode = data_broadcasting_recording_mode
        self.post_recording_mode = post_recording_mode
        self.post_recording_bat_file_path = post_recording_bat_file_path
        self.is_event_relay_follow_enabled = is_event_relay_follow_enabled
        self.is_exact_recording_enabled = is_exact_recording_enabled
        self.is_oneseg_separate_output_enabled = is_oneseg_separate_output_enabled
        self.is_sequential_recording_in_single_file_enabled = is_sequential_recording_in_single_file_enabled
        self.forced_tuner_id = forced_tuner_id
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = RecordSettings.webDefault
        is_enabled = try container.decodeIfPresent(Bool.self, forKey: .is_enabled) ?? fallback.is_enabled
        priority = try container.decodeIfPresent(Int.self, forKey: .priority) ?? fallback.priority
        recording_folders = try container.decodeIfPresent([RecordingFolder].self, forKey: .recording_folders) ?? fallback.recording_folders
        recording_start_margin = try container.decodeIfPresent(Int.self, forKey: .recording_start_margin)
        recording_end_margin = try container.decodeIfPresent(Int.self, forKey: .recording_end_margin)
        recording_mode = try container.decodeIfPresent(String.self, forKey: .recording_mode) ?? fallback.recording_mode
        caption_recording_mode = try container.decodeIfPresent(String.self, forKey: .caption_recording_mode) ?? fallback.caption_recording_mode
        data_broadcasting_recording_mode = try container.decodeIfPresent(String.self, forKey: .data_broadcasting_recording_mode) ?? fallback.data_broadcasting_recording_mode
        post_recording_mode = try container.decodeIfPresent(String.self, forKey: .post_recording_mode) ?? fallback.post_recording_mode
        post_recording_bat_file_path = try container.decodeIfPresent(String.self, forKey: .post_recording_bat_file_path)
        is_event_relay_follow_enabled = try container.decodeIfPresent(Bool.self, forKey: .is_event_relay_follow_enabled) ?? fallback.is_event_relay_follow_enabled
        is_exact_recording_enabled = try container.decodeIfPresent(Bool.self, forKey: .is_exact_recording_enabled) ?? fallback.is_exact_recording_enabled
        is_oneseg_separate_output_enabled = try container.decodeIfPresent(Bool.self, forKey: .is_oneseg_separate_output_enabled) ?? fallback.is_oneseg_separate_output_enabled
        is_sequential_recording_in_single_file_enabled = try container.decodeIfPresent(Bool.self, forKey: .is_sequential_recording_in_single_file_enabled) ?? fallback.is_sequential_recording_in_single_file_enabled
        forced_tuner_id = try container.decodeIfPresent(Int.self, forKey: .forced_tuner_id)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(is_enabled, forKey: .is_enabled)
        try container.encode(priority, forKey: .priority)
        try container.encode(recording_folders, forKey: .recording_folders)
        try container.encodeIfPresent(recording_start_margin, forKey: .recording_start_margin)
        try container.encodeIfPresent(recording_end_margin, forKey: .recording_end_margin)
        try container.encode(recording_mode, forKey: .recording_mode)
        try container.encode(caption_recording_mode, forKey: .caption_recording_mode)
        try container.encode(data_broadcasting_recording_mode, forKey: .data_broadcasting_recording_mode)
        try container.encode(post_recording_mode, forKey: .post_recording_mode)
        try container.encodeIfPresent(post_recording_bat_file_path, forKey: .post_recording_bat_file_path)
        try container.encode(is_event_relay_follow_enabled, forKey: .is_event_relay_follow_enabled)
        try container.encode(is_exact_recording_enabled, forKey: .is_exact_recording_enabled)
        try container.encode(is_oneseg_separate_output_enabled, forKey: .is_oneseg_separate_output_enabled)
        try container.encode(is_sequential_recording_in_single_file_enabled, forKey: .is_sequential_recording_in_single_file_enabled)
        try container.encodeIfPresent(forced_tuner_id, forKey: .forced_tuner_id)
    }
}

/// 録画予約1件 (サーバーの Reservation)。
/// recording_availability は 'Full' / 'Partial' / 'Unavailable'。
struct Reservation: Decodable {
    let id: Int
    let channel: ChannelInfo
    let program: TimeTableProgram
    let is_recording_in_progress: Bool
    let recording_availability: String
    let comment: String
    let scheduled_recording_file_name: String
    let estimated_recording_file_size: Int
    var record_settings: RecordSettings

    /// キーワード自動予約で作られた予約かどうか (Web 版と同じ判定:
    /// コメントに「EPG自動予約」が含まれる)。
    /// 手動予約には録画側に「無効」の状態が無いため、無効化できるのは
    /// キーワード自動予約で作られた予約だけ。
    var isKeywordAutoReservation: Bool { comment.contains("EPG自動予約") }

    /// 手動予約かどうか (キーワード自動予約でない予約)。
    /// 手動予約では有効/無効の切り替え自体を出さない。
    var isManualReservation: Bool { !isKeywordAutoReservation }
}

/// 予約一覧の応答。
struct ReservationsResponse: Decodable {
    let total: Int
    let reservations: [Reservation]

    private enum CodingKeys: String, CodingKey {
        case total, reservations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 1件の形違いで一覧全体を落とさないよう、読めなかった予約だけ飛ばす。
        reservations = try container.decodeLossyArray(Reservation.self, forKey: .reservations)
        total = try container.decodeIfPresent(Int.self, forKey: .total) ?? reservations.count
    }
}

/// 録画設定プリセット1件 (一覧のうち id が 0 のものが既定の録画設定)。
struct RecordSettingsPreset: Decodable {
    let id: Int
    let name: String
    let record_settings: RecordSettings
}

/// プリセット一覧の応答 (global_defaults は使わないので受けない)。
struct RecordSettingsPresetsResponse: Decodable {
    let presets: [RecordSettingsPreset]
}

/// バージョン情報の応答のうち、サーバーの版 (version) だけを読むための型。
/// 応答には最新の版や稼働環境なども含まれるが、表示に使うのは version のみ。
struct ServerVersionResponse: Decodable {
    let version: String
}

/// サーバー設定のうち、土台 (general.backend) だけを読むための型。
/// backend は 'EDCB' か 'Mirakurun'。
struct ServerBackendResponse: Decodable {
    struct General: Decodable {
        let backend: String
    }
    let general: General
}

/// 予約追加の送信内容。番組はサーバー側の番組表にあるため program_id だけでよい
/// (Web 版の番組詳細からの追加と同じ)。
struct ReservationAddRequest: Encodable {
    let program_id: String
    let record_settings: RecordSettings
}

/// 予約更新の送信内容。
struct ReservationUpdateRequest: Encodable {
    let record_settings: RecordSettings
}

/// 番組検索条件 (Web 版の IProgramSearchCondition と同じ形)。
/// 「次回を予約」の番組表検索と、キーワード自動予約の条件の両方で使う。
struct ProgramSearchCondition: Codable {
    var is_enabled: Bool
    var keyword: String
    var exclude_keyword: String
    var note: String
    var is_title_only: Bool
    var is_case_sensitive: Bool
    var is_fuzzy_search_enabled: Bool
    var is_regex_search_enabled: Bool
    var service_ranges: [ProgramSearchServiceRange]?
    var genre_ranges: [ProgramSearchGenreRange]?
    var is_exclude_genre_ranges: Bool
    var date_ranges: [ProgramSearchDateRange]?
    var is_exclude_date_ranges: Bool
    var duration_range_min: Int?
    var duration_range_max: Int?
    /// "All" / "FreeOnly" / "PaidOnly"。
    var broadcast_type: String
    /// "None" / "SameChannelOnly" / "AllChannels"。
    var duplicate_title_check_scope: String
    var duplicate_title_check_period_days: Int
}

/// 番組検索条件のチャンネル指定。
struct ProgramSearchServiceRange: Codable {
    let network_id: Int
    let transport_stream_id: Int
    let service_id: Int
}

/// 番組検索条件のジャンル指定。
struct ProgramSearchGenreRange: Codable {
    let major: String
    let middle: String
}

/// 番組検索条件の曜日・時刻指定。
struct ProgramSearchDateRange: Codable {
    let start_day_of_week: Int
    let start_hour: Int
    let start_minute: Int
    let end_day_of_week: Int
    let end_hour: Int
    let end_minute: Int
}

/// 番組検索 (POST /api/programs/search) の結果1件分。
/// 次回の放送の候補として使うため、番組 ID・題名・時刻・イベント ID だけ受ける。
struct SearchedProgram: Decodable {
    let id: String
    let title: String
    let start_time: String
    let end_time: String
    let event_id: Int?

    var startDate: Date? { DateParser.parse(start_time) }
}

/// 番組検索の応答。
struct ProgramSearchResponse: Decodable {
    let total: Int
    let programs: [SearchedProgram]
}

/// キーワード自動予約の条件1件 (GET /api/recording/conditions の要素)。
struct ReservationCondition: Decodable {
    let id: Int
    /// この条件でこれまでに追加された予約の件数。
    let reservation_count: Int
    let program_search_condition: ProgramSearchCondition
    let record_settings: RecordSettings
}

/// キーワード自動予約の条件一覧の応答。
struct ReservationConditionsResponse: Decodable {
    let total: Int
    let reservation_conditions: [ReservationCondition]
}

/// キーワード自動予約の条件の追加の送信内容。
struct ReservationConditionAddRequest: Encodable {
    let program_search_condition: ProgramSearchCondition
    let record_settings: RecordSettings
}

/// ニコニコ実況の過去ログコメント1件分 (GET /api/videos/{id}/jikkyo の1要素)。
/// time は録画の開始からの秒数 (再生位置とそのまま合う)。
/// type は位置 ("top" = 上に固定、"right" = 右から左へ流れる、"bottom" = 下に固定)、
/// size は大きさ ("big" / "medium" / "small")、color は "#RRGGBB" 形式。
struct JikkyoComment: Codable {
    let time: Double
    let type: String
    let size: String
    let color: String
    let author: String
    let text: String
}

/// 録画の過去ログコメントの応答一式。
/// チャンネル情報が無い録画などでは is_success が false で返る。
struct JikkyoCommentsResponse: Codable {
    let is_success: Bool
    let comments: [JikkyoComment]
    let detail: String

    private enum CodingKeys: String, CodingKey {
        case is_success, comments, detail
    }

    init(is_success: Bool, comments: [JikkyoComment], detail: String) {
        self.is_success = is_success
        self.comments = comments
        self.detail = detail
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        is_success = try container.decodeIfPresent(Bool.self, forKey: .is_success) ?? false
        // 1件の形違いでコメント全体を落とさないよう、読めなかった
        // コメントだけを飛ばす。
        comments = try container.decodeLossyArray(JikkyoComment.self, forKey: .comments)
        detail = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
    }
}

/// 変換版の状態 (GET /api/videos/{id}/conversion の応答。改造サーバーの口)。
/// 素のサーバーにはこの口が無いため、取得自体が失敗する。
/// 応答の項目名はサーバー実装に合わせて数通りの書き方を受けられる
/// ようにしてある (実サーバーの応答での確認が要る)。
struct ConversionStatus: Decodable {
    enum State {
        /// 変換版が無い (未要求)。
        case none
        /// 変換の順番待ち。
        case queued
        /// 変換中。
        case converting
        /// 変換版が出来ている。
        case ready
        /// 変換に失敗した。
        case failed
        /// 想定外の値 (状態としては扱わず、呼び出し側は「分からない」
        /// として入口を出さない判断に使える)。
        case unknown
    }

    let state: State
    /// 変換中のおよその進み具合 (0〜100 の ％)。変換中以外では
    /// 入らないことがある。
    let progress: Double?
    /// 変換版の大きさ (バイト)。出来ているときだけ入る。
    let fileSize: Int64?
    /// 変換版ができた日時 (サーバーの文字列のまま)。
    let convertedAt: String?
    /// 字幕の副ファイルがあるか。出来ているときだけ意味がある。
    let hasCaptions: Bool?
    /// 変換設定の版 ("v1" など)。
    let specVersion: String?
    /// 失敗の理由の概要。失敗のときだけ入る。
    let failureReason: String?

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        func string(forKeys keys: [String]) -> String? {
            for key in keys {
                do {
                    if let value = try container.decodeIfPresent(String.self, forKey: AnyKey(key)) {
                        return value
                    }
                } catch {
                    continue
                }
            }
            return nil
        }
        func double(forKeys keys: [String]) -> Double? {
            for key in keys {
                do {
                    if let value = try container.decodeIfPresent(Double.self, forKey: AnyKey(key)) {
                        return value
                    }
                } catch {
                    continue
                }
            }
            return nil
        }
        func int64(forKeys keys: [String]) -> Int64? {
            for key in keys {
                do {
                    if let value = try container.decodeIfPresent(Int64.self, forKey: AnyKey(key)) {
                        return value
                    }
                } catch {
                    continue
                }
            }
            return nil
        }
        func bool(forKeys keys: [String]) -> Bool? {
            for key in keys {
                do {
                    if let value = try container.decodeIfPresent(Bool.self, forKey: AnyKey(key)) {
                        return value
                    }
                } catch {
                    continue
                }
            }
            return nil
        }

        let rawState = string(forKeys: ["status", "state"])?.lowercased() ?? ""
        switch rawState {
        case "none", "not_converted", "not_started", "なし", "":
            state = .none
        case "queued", "waiting", "pending", "待ち":
            state = .queued
        case "converting", "processing", "running", "変換中":
            state = .converting
        case "ready", "completed", "complete", "done", "finished", "完了":
            state = .ready
        case "failed", "error", "失敗":
            state = .failed
        default:
            state = .unknown
        }
        // 進み具合は、仕様の正の形 (progress_percent) では ％
        // (0〜100) で来るため、そのまま受ける。progress の名で
        // 来た場合だけ、1 以下の値を割合 (0〜1) とみなして
        // ％ へ直す読み分けを残す。
        if let percent = double(forKeys: ["progress_percent"]) {
            progress = min(max(percent, 0), 100)
        } else if let rawProgress = double(forKeys: ["progress", "percent"]) {
            progress = rawProgress <= 1 ? rawProgress * 100 : min(rawProgress, 100)
        } else {
            progress = nil
        }
        fileSize = int64(forKeys: ["file_size", "size_bytes", "size"])
        convertedAt = string(forKeys: ["converted_at", "created_at", "generated_at"])
        hasCaptions = bool(forKeys: ["has_captions", "captions"])
        if let version = string(forKeys: ["spec_version", "conversion_version", "version"]) {
            specVersion = version
        } else if let versionNumber = int64(forKeys: ["spec_version", "conversion_version", "version"]) {
            specVersion = "v\(versionNumber)"
        } else {
            specVersion = nil
        }
        failureReason = string(forKeys: ["failure_reason", "error", "reason", "detail", "message"])
    }

    init(state: State, progress: Double? = nil, fileSize: Int64? = nil,
         convertedAt: String? = nil, hasCaptions: Bool? = nil,
         specVersion: String? = nil, failureReason: String? = nil) {
        self.state = state
        self.progress = progress
        self.fileSize = fileSize
        self.convertedAt = convertedAt
        self.hasCaptions = hasCaptions
        self.specVersion = specVersion
        self.failureReason = failureReason
    }
}
