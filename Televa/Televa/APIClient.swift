import AVFoundation
import Foundation

extension Notification.Name {
    /// 表示用の視聴履歴の控え (録画カードの進捗バーの元) が更新された
    /// ときの通知。表示中のカードがバーをその場で出し直すために使う。
    static let watchedHistoryProgressDidChange = Notification.Name("WatchedHistoryProgressDidChange")
}

enum APIError: Error {
    case notConfigured
    case badStatus(Int)
    /// 送る内容を JSON の形にできなかった。送信自体を行っていない
    /// ため、サーバーへは届いていないことが明らかな失敗。
    case encodingFailed
    /// 応答の形が想定と違った (JSON の辞書でないなど)。
    case invalidResponse
    /// サーバー側で保護の仕組みが無効なため切り替えられない。
    case protectionUnavailable
    /// 削除しようとした録画予約が、サーバー側に既に無かった。
    /// 条件の削除に付いて予約も消えた場合や、他の端末で先に
    /// 削除された場合に返る。「消す」という目的自体は果たせて
    /// いるため、呼び出し側で成功とみなせるよう、文の失敗
    /// (message) とは分けて返す。
    case reservationNotFound
    /// サーバーからの応答内容をもとに作った、ユーザー向けの文が入っている失敗。
    case message(String)
    /// ログインの応答が返るまでの間に、接続先の変更・ログアウト・
    /// 別のログインがあり、この試行が古くなった (応答は保存しない)。
    case loginSuperseded
    /// 処理の途中でログインや接続先が変わり、この操作が古くなった。
    /// 応答が成功でも、結果は今のログインのものとして扱わない
    /// (アカウント編集の遅れて届いた応答が、別のアカウントの
    /// 端末内の資格情報を上書きしないため)。
    case staleSession

    /// 保護の切り替えに失敗した理由を、ユーザー向けの文にする。
    var protectionFailureMessage: String {
        switch self {
        case .badStatus(401):
            return "ログインの有効期限が切れています。設定タブでログインし直してください。"
        case .badStatus(409):
            return "録画中の番組は保護を切り替えられません。"
        case .protectionUnavailable:
            return "この録画では保護を切り替えられません。"
        default:
            return "保護を切り替えられませんでした。"
        }
    }

    /// ゴミ箱への移動に失敗した理由を、ユーザー向けの文にする。
    var moveToTrashFailureMessage: String {
        switch self {
        case .badStatus(401):
            return "ログインの有効期限が切れています。設定タブでログインし直してください。"
        case .badStatus(404):
            return "この録画は見つかりませんでした。一覧を更新してください。"
        case .badStatus(409):
            return "録画中の番組はゴミ箱に移動できません。"
        default:
            return "ゴミ箱に移動できませんでした。"
        }
    }

    /// ゴミ箱からの復元に失敗した理由を、ユーザー向けの文にする。
    var restoreFromTrashFailureMessage: String {
        switch self {
        case .badStatus(401):
            return "ログインの有効期限が切れています。設定タブでログインし直してください。"
        case .badStatus(404):
            return "この録画はすでにゴミ箱にありません。一覧を更新してください。"
        default:
            return "ゴミ箱から復元できませんでした。"
        }
    }

    /// 完全削除に失敗した理由を、ユーザー向けの文にする。
    var deleteVideoFailureMessage: String {
        switch self {
        case .badStatus(401):
            return "ログインの有効期限が切れています。設定タブでログインし直してください。"
        case .badStatus(404):
            return "この録画は見つかりませんでした。一覧を更新してください。"
        case .badStatus(409):
            return "録画中の番組は削除できません。録画が終わってから操作してください。"
        default:
            return "完全に削除できませんでした。"
        }
    }
}

/// KonomiTV サーバーへの通信をまとめたもの。
/// 認証方式が選ばれていれば、全リクエストにその方式のヘッダーを付ける。
final class APIClient {
    static let shared = APIClient()

    /// 認証の求め (Digest認証) への応答を受け持つ受け手。
    /// 受け手付きのセッションでも、通常の読み書きは今までどおり行える。
    private let authDelegate = ServerAuthSessionDelegate()

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config, delegate: authDelegate, delegateQueue: nil)
    }

    /// URL のパスやクエリへ埋め込む値を、区切りの記号 (? # / & = 等) が
    /// そのまま解釈されないよう逃がす。ID は通常、数字や英字だけだが、
    /// 想定外の値が来ても URL の形が壊れないようにするための守り。
    static func escapedURLComponent(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func url(forPath path: String) -> URL? {
        guard let base = SettingsStore.shared.baseURL else { return nil }
        guard let url = URL(string: base.absoluteString + path) else { return nil }
        // 認証方式が「URLパラメータ (合言葉)」のときは、ここで合言葉を
        // 付ける (API・画像・再生の URL はすべてこの口を通る)。
        return SettingsStore.shared.urlByApplyingAuthParameter(to: url)
    }

    private func request(forPath path: String, method: String = "GET", authorized: Bool = false) throws -> URLRequest {
        guard let url = url(forPath: path) else { throw APIError.notConfigured }
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (key, value) in SettingsStore.shared.serverAuthHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        // 管理者ログインが必要な口には、ログイン済みのときだけ Bearer トークンを付ける。
        // (Authorization は1つしか付けられないため、ログインが要る口では
        // こちらを優先する。Basic認証のヘッダーは他の口に付く。)
        if authorized, SettingsStore.shared.isLoggedIn {
            request.setValue("Bearer \(SettingsStore.shared.accessToken)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// 応答のステータスを確認する。要求を渡した呼び出しで 401 が
    /// 返り、その要求に Bearer トークンが付いていたら、断られた
    /// トークンを設定側へ知らせる (ログイン状態の表示を
    /// 「要ログインし直し」に変えるため)。サーバー前認証 (Basic 等)
    /// の 401 は、ログインのトークンとは無関係なため対象にしない。
    private func check(_ response: URLResponse, for request: URLRequest? = nil) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401, let request,
               let authorization = request.value(forHTTPHeaderField: "Authorization"),
               authorization.hasPrefix("Bearer ") {
                SettingsStore.shared.noteSessionRejected(
                    token: String(authorization.dropFirst("Bearer ".count)))
            }
            throw APIError.badStatus(http.statusCode)
        }
    }

    // MARK: - 録画一覧

    /// 30件ずつ。並び順はサーバー側の指定 (order = "desc" が新しい順、"asc" が古い順)。
    /// 検索の言葉があるときは、サーバー側の検索 (/api/videos/search) で
    /// ページごとに取る (Web 版の検索と同じ取り方)。言葉はクエリへ
    /// 埋めるため、区切りの記号を逃がしてから渡す。
    func fetchVideos(page: Int, order: String = "desc", searchQuery: String = "") async throws -> RecordedProgramsResponse {
        let path: String
        if searchQuery.isEmpty {
            path = "/api/videos?order=\(order)&page=\(page)"
        } else {
            path = "/api/videos/search?query=\(Self.escapedURLComponent(searchQuery))&order=\(order)&page=\(page)"
        }
        let request = try request(forPath: path)
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(RecordedProgramsResponse.self, from: data)
    }

    /// 視聴履歴用。order = "ids" で、渡した ID の並びを保ったまま
    /// ページ分だけ返る (Web 版の視聴履歴と同じ取り方)。
    /// ID は Web 版と同じく ids=1&ids=2&... の形で繰り返して渡す。
    func fetchVideos(page: Int, ids: [Int]) async throws -> RecordedProgramsResponse {
        try await fetchVideos(page: page, order: "ids", ids: ids)
    }

    /// ID を指定して録画番組を取る。order = "ids" のときは渡した ID の
    /// 並びを保ち、"desc" / "asc" のときは渡した ID の範囲内で録画日時の
    /// 順に並べ替えて返る (Web 版のマイリストと同じ取り方)。
    func fetchVideos(page: Int, order: String, ids: [Int]) async throws -> RecordedProgramsResponse {
        let idsQuery = ids.map { "ids=\($0)" }.joined(separator: "&")
        let request = try request(forPath: "/api/videos?order=\(order)&page=\(page)&\(idsQuery)")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(RecordedProgramsResponse.self, from: data)
    }

    /// 録画番組1件を単体で取得する。改造サーバーはこの応答にだけ
    /// 前の話・次の話の ID を付けるため、前後移動の確認に使う。
    /// 失敗時は nil。
    func fetchVideo(videoID: Int) async -> RecordedProgram? {
        guard let request = try? request(forPath: "/api/videos/\(videoID)") else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(RecordedProgram.self, from: data)
    }

    /// しおりの一覧を取得する (改造サーバー用。ログインは不要で世帯共有)。
    /// 失敗時は空の並びを返す (呼び出し側は「しおりなし」として扱う)。
    func fetchBookmarks(videoID: Int) async -> [VideoBookmark] {
        guard let request = try? request(forPath: "/api/videos/\(videoID)/bookmarks") else { return [] }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return [] }
        let bookmarks = (try? JSONDecoder().decode([VideoBookmark].self, from: data)) ?? []
        return bookmarks.sorted { $0.position < $1.position }
    }

    /// しおりを追加する (改造サーバー用。ログインは不要)。
    /// 成功時は作られたしおり、失敗時は nil を返す。
    func createBookmark(videoID: Int, position: Double, label: String) async -> VideoBookmark? {
        guard var request = try? request(forPath: "/api/videos/\(videoID)/bookmarks", method: "POST") else { return nil }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["position": position, "label": label]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(VideoBookmark.self, from: data)
    }

    /// しおりを削除する (改造サーバー用。ログインは不要)。
    /// 成功したら true を返す。
    func deleteBookmark(videoID: Int, bookmarkID: String) async -> Bool {
        guard let request = try? request(
            forPath: "/api/videos/\(videoID)/bookmarks/\(Self.escapedURLComponent(bookmarkID))", method: "DELETE")
        else { return false }
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }

    /// 録画ストレージの容量情報 (ローカル改造の口)。
    /// Web 版と同じく、取得に失敗した場合は表示自体を出さないため nil を返す。
    func fetchStorageStatus() async -> StorageStatus? {
        guard let request = try? request(forPath: "/api/videos/storage-status") else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(StorageStatus.self, from: data)
    }

    /// 録画の放送中に投稿されたニコニコ実況の過去ログコメントを取る (ログイン不要)。
    /// コメントが無い・取れない場合は表示自体を出さないため、失敗したら nil を返す
    /// (Web 版も取得できなければコメントなしで再生を続ける)。
    func fetchJikkyoComments(videoID: Int) async -> JikkyoCommentsResponse? {
        guard let request = try? request(forPath: "/api/videos/\(videoID)/jikkyo") else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(JikkyoCommentsResponse.self, from: data)
    }

    func fetchThumbnail(videoID: Int) async throws -> Data {
        let request = try request(forPath: "/api/videos/\(videoID)/thumbnail")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return data
    }

    // MARK: - 変換版 (オフライン再生)

    /// 変換版の状態を取る (GET /api/videos/{id}/conversion)。
    /// 素のサーバーにはこの口が無いため、その場合は失敗する
    /// (呼び出し側は「口が無い」と扱い、入口自体を出さない)。
    func fetchConversionStatus(videoID: Int) async throws -> ConversionStatus {
        let request = try request(forPath: "/api/videos/\(videoID)/conversion")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(ConversionStatus.self, from: data)
    }

    /// 変換を要求する (POST /api/videos/{id}/conversion)。
    /// 未変換なら順番待ちへ入り、変換中・完了なら現状が返る
    /// (何度呼んでも同じ結果)。録画中の録画ではサーバーが
    /// 409 を返す。
    func requestConversion(videoID: Int) async throws -> ConversionStatus {
        let request = try request(forPath: "/api/videos/\(videoID)/conversion", method: "POST", authorized: true)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        return try JSONDecoder().decode(ConversionStatus.self, from: data)
    }

    /// 字幕の副ファイル (字幕だけの小さな TS ファイル) を、そのままの
    /// 形で取る (GET /api/videos/{id}/converted-captions)。
    /// 中身の読み解きは端末内再生の側で行う (配信の字幕と同じ
    /// 取り出し方で、時刻印つきの包みとして取り出す)。
    /// 字幕が無い・取れない場合は nil (端末内再生は字幕なしで続ける)。
    func fetchConvertedCaptions(videoID: Int) async -> Data? {
        guard let request = try? request(forPath: "/api/videos/\(videoID)/converted-captions") else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    /// 実況コメントの応答を、そのままの JSON で取る (オフライン保存用)。
    /// 録画の実況コメントは放送時の過去ログで後から増えないため、
    /// ダウンロード時点の一式で確定する。取れなければ nil。
    func fetchJikkyoCommentsData(videoID: Int) async -> Data? {
        guard let request = try? request(forPath: "/api/videos/\(videoID)/jikkyo") else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    /// 変換版 MP4 のダウンロード用のリクエスト
    /// (GET /api/videos/{id}/converted-file)。
    /// 背景ダウンロードのセッションへ渡して使う。通常の通信と
    /// 同じく、サーバーの前に付く認証の頭情報を付けた直接の
    /// リクエストで、再生の中継は使わない。
    func convertedFileRequest(videoID: Int) throws -> URLRequest {
        try request(forPath: "/api/videos/\(videoID)/converted-file")
    }

    /// シーク中のプレビュー用のタイル画像 (サムネイルを並べた1枚絵) を取る。
    /// 録画中やタイル画像が無い録画ではサーバーが既定の画像を返すため、
    /// 絵の寸法が番組データのタイル情報と合うかは呼び出し側で確かめる。
    /// 取れなければプレビュー自体を出さないため、失敗したら nil を返す。
    func fetchTiledThumbnail(videoID: Int) async -> Data? {
        guard let request = try? request(forPath: "/api/videos/\(videoID)/thumbnail/tiled") else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    // MARK: - キャプチャ

    /// 撮影した JPEG をサーバーへ送る (POST /api/captures)。
    /// Web 版と同じ multipart (フィールド名 image) で、JPEG は
    /// 再圧縮せずそのまま送る。通常の API 通信と同じ組み立て
    /// (選択中のサーバー前認証を通す。再生用の中継は通さない)。
    /// サーバーは形式が JPEG/PNG であれば保存する。成功の
    /// ステータスは本家が 201、改造サーバーが 204 のことがあるため、
    /// 200 番台を成功とみなす (204 だけに限ると、本家では保存されて
    /// いるのに失敗と表示され、送り直しで重複する)。
    func uploadCapture(jpeg: Data, fileName: String) async throws {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func append(_ text: String) { body.append(Data(text.utf8)) }
        // ファイル名はアプリが作る名前だけだが、引用符や円記号が
        // 混ざると multipart の組み立てが壊れるため取り除く。
        let safeFileName = fileName
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "\\", with: "")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"image\"; filename=\"\(safeFileName)\"\r\n")
        append("Content-Type: image/jpeg\r\n\r\n")
        body.append(jpeg)
        append("\r\n--\(boundary)--\r\n")
        var request = try request(
            forPath: "/api/captures", method: "POST", authorized: false)
        request.setValue(
            "multipart/form-data; boundary=\(boundary)",
            forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 60
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.badStatus(http.statusCode)
        }
    }

    // MARK: - ログイン

    /// ログインの試行の通し番号。新しい試行のたびに進む。
    /// 応答が返るまでの間に別の試行が始まっていたら、古い試行の
    /// 応答は保存しない (遅れて届いた応答が、新しいログインを
    /// 上書きしてしまうため)。
    /// 番号の加算と読み取りは鍵で守る。同時に2つのログインが
    /// 走ると、守りがないと同じ番号を両方が掴んでしまい、古い
    /// 応答まで「最新の試行」として通ってしまうため。
    private var latestLoginAttempt = 0
    private let loginAttemptLock = NSLock()

    /// 次のログイン試行の番号を取り、最新の試行として記録する。
    private func nextLoginAttempt() -> Int {
        loginAttemptLock.lock()
        defer { loginAttemptLock.unlock() }
        latestLoginAttempt += 1
        return latestLoginAttempt
    }

    /// 渡された番号が、今も最新のログイン試行かどうか。
    private func isLatestLoginAttempt(_ attempt: Int) -> Bool {
        loginAttemptLock.lock()
        defer { loginAttemptLock.unlock() }
        return attempt == latestLoginAttempt
    }

    /// ユーザー名とパスワードでアクセストークンを取り、ログイン情報として保存する。
    /// トークンの口は OAuth2 形式 (フォーム送信) で、応答は JSON。
    func login(username: String, password: String) async throws {
        // 始めた時点の接続先・認証の世代・試行の番号を控える。
        // 応答が返るまでの間に接続先の変更 (前のログインの失効) や
        // ログアウト・別のログインがあったら、この応答は古い試行の
        // ものなので保存しない。保存してしまうと、接続先変更で
        // 消したはずのログインが復活してしまう。
        let store = SettingsStore.shared
        let baseURLAtStart = store.baseURL
        let generationAtStart = store.authGeneration
        let attempt = nextLoginAttempt()
        var request = try request(forPath: "/api/users/token", method: "POST")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = "username=\(Self.formEncode(username))&password=\(Self.formEncode(password))"
        request.httpBody = body.data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        try check(response)
        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard isLatestLoginAttempt(attempt),
              store.authGeneration == generationAtStart,
              store.baseURL == baseURLAtStart else {
            throw APIError.loginSuperseded
        }
        store.saveLogin(username: username, token: token.access_token)
        // まだ同期したことのない端末では、サーバーに保存済みの
        // 設定があればログインのついでに自動で取り込む (Web 版と同じ
        // 動き)。アプリだけで完結するため常時有効。
        Task { await SyncedSettingsStore.shared.adoptServerSettingsOnLogin() }
    }

    // MARK: - アカウント情報 (マイページ用)

    /// ログイン中のユーザー自身の情報を取る (ログイン必須)。
    func fetchCurrentUser() async throws -> UserInfo {
        let request = try request(forPath: "/api/users/me", authorized: true)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        return try JSONDecoder().decode(UserInfo.self, from: data)
    }

    /// ログイン中のユーザーのアイコン画像を取る (ログイン必須)。
    /// アイコン未設定でもサーバーは既定の画像を返す想定だが、失敗したら呼び出し側で placeholder 表示にする。
    func fetchCurrentUserIcon() async throws -> Data {
        let request = try request(forPath: "/api/users/me/icon", authorized: true)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        return data
    }

    /// ログイン中のユーザーの情報 (ユーザー名・パスワード) を更新する
    /// (ログイン必須)。渡した項目だけが更新される。ユーザー名が他の
    /// アカウントと重なる場合などはサーバーが 422 を返す。
    /// 始めた時点の認証の世代と接続先を控え、応答が返るまでの間に
    /// ログアウト・別のログイン・接続先の変更があったら、成功でも
    /// 古い操作として失敗 (staleSession) にする。呼び出し側は成功を
    /// 前提に、入力値を端末内の資格情報へ書き込むため、遅れて届いた
    /// 応答をそのまま成功として扱うと、別のアカウントの保存値が
    /// 前のアカウントの値で上書きされてしまう。
    func updateCurrentUser(username: String?, password: String?) async throws {
        let store = SettingsStore.shared
        let generationAtStart = store.authGeneration
        let baseURLAtStart = store.baseURL
        var body: [String: Any] = [:]
        if let username { body["username"] = username }
        if let password { body["password"] = password }
        var request = try request(forPath: "/api/users/me", method: "PUT", authorized: true)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, response) = try await session.data(for: request)
        try check(response, for: request)
        guard store.authGeneration == generationAtStart,
              store.baseURL == baseURLAtStart else {
            throw APIError.staleSession
        }
    }

    // MARK: - シリーズ

    /// シリーズ情報 (放送期間ごとの録画番組つき) を取得する
    /// (ログイン不要)。再生画面のシリーズタブが使う。
    /// 失敗時は nil。
    func fetchSeries(seriesID: Int) async -> SeriesInfo? {
        guard let request = try? request(forPath: "/api/series/\(seriesID)") else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(SeriesInfo.self, from: data)
    }

    /// シリーズの一覧をページごとに取得する (ログイン不要)。
    /// 並びは本家の Series.ts と同じく、既定は更新の新しい順 (desc)。
    /// 失敗時は nil (受け口の無いサーバーを含む)。
    func fetchSeriesList(page: Int, order: String = "desc") async -> SeriesListResponse? {
        guard let request = try? request(
            forPath: "/api/series?order=\(order)&page=\(page)") else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(SeriesListResponse.self, from: data)
    }

    /// シリーズを検索する (ログイン不要)。引数と既定値は本家の
    /// Series.ts に合わせる。失敗時は nil。
    func searchSeries(query: String, page: Int, order: String = "desc") async -> SeriesListResponse? {
        guard let request = try? request(
            forPath: "/api/series/search?query=\(Self.escapedURLComponent(query))&order=\(order)&page=\(page)")
        else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(SeriesListResponse.self, from: data)
    }

    // MARK: - Twitter 連携 (再生画面の Twitter タブ)

    /// Twitter の受け口は、サーバー側で画面の無いブラウザの用意や
    /// リトライが走ることがあるため、本家と同じく長めの待ち時間にする
    /// (読み取り・反応は 60 秒、投稿は本家が 10 分のところを
    /// アプリでは 180 秒に抑える)。
    private func twitterRequest(forPath path: String, method: String = "GET",
                                timeout: TimeInterval = 60) throws -> URLRequest {
        var request = try request(forPath: path, method: method, authorized: true)
        request.timeoutInterval = timeout
        return request
    }

    /// ホームタイムラインを取得する (ログイン必須)。
    /// cursorID / cursorType は前回の応答の目印 (無ければ先頭から)。
    func fetchTwitterTimeline(screenName: String, cursorID: String? = nil,
                              cursorType: String = "Top") async throws -> TimelineTweetsResult {
        var path = "/api/twitter/accounts/\(Self.escapedURLComponent(screenName))/timeline?cursor_type=\(cursorType)"
        if let cursorID {
            path += "&cursor_id=\(Self.escapedURLComponent(cursorID))"
        }
        let request = try twitterRequest(forPath: path)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        return try JSONDecoder().decode(TimelineTweetsResult.self, from: data)
    }

    /// ツイートを検索する (ログイン必須)。
    func searchTweets(screenName: String, query: String, cursorID: String? = nil,
                      cursorType: String = "Top") async throws -> TimelineTweetsResult {
        var path = "/api/twitter/accounts/\(Self.escapedURLComponent(screenName))/search"
            + "?query=\(Self.escapedURLComponent(query))&cursor_type=\(cursorType)"
        if let cursorID {
            path += "&cursor_id=\(Self.escapedURLComponent(cursorID))"
        }
        let request = try twitterRequest(forPath: path)
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(TimelineTweetsResult.self, from: data)
    }

    /// ツイートを投稿する (ログイン必須)。本文と、添付する
    /// キャプチャ画像 (JPEG、最大4枚) を multipart で送る (本家の
    /// 送信と同じ形)。結果は HTTP の成否ではなく応答の中身で返す
    /// (失敗でも detail に理由が入って返ることがあるため)。
    func postTweet(screenName: String, text: String, imageDatas: [Data]) async throws -> PostTweetResult {
        var request = try twitterRequest(
            forPath: "/api/twitter/accounts/\(Self.escapedURLComponent(screenName))/tweets",
            method: "POST", timeout: 180)
        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.multipartBody(
            boundary: boundary, textFieldName: "tweet", text: text,
            imageDatas: imageDatas)
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(PostTweetResult.self, from: data)
    }

    /// 投稿の multipart の中身を作る (本文の項目＋画像は最大4枚)。
    /// Twitter と Bluesky で本文の項目名だけが違う (tweet / post)。
    private static func multipartBody(boundary: String, textFieldName: String,
                                      text: String, imageDatas: [Data]) -> Data {
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"\(textFieldName)\"\r\n\r\n".data(using: .utf8)!)
        body.append("\(text)\r\n".data(using: .utf8)!)
        for (index, imageData) in imageDatas.prefix(4).enumerated() {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"images\"; filename=\"capture-\(index + 1).jpg\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
            body.append(imageData)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        return body
    }

    /// リツイート / いいねの実行と取り消し (ログイン必須)。
    /// kind は "retweet" か "favorite"、on で実行と取り消しを切り替える。
    func setTwitterReaction(screenName: String, tweetID: String,
                            kind: String, on: Bool) async throws -> TwitterAPIResult {
        let path = "/api/twitter/accounts/\(Self.escapedURLComponent(screenName))"
            + "/tweets/\(Self.escapedURLComponent(tweetID))/\(kind)"
        let request = try twitterRequest(forPath: path, method: on ? "PUT" : "DELETE")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(TwitterAPIResult.self, from: data)
    }

    /// サーバー内部のブラウザの停止を遅らせる合図 (ログイン必須)。
    /// 失敗しても利用者には見せない (本家も結果を表に出さない)。
    func keepAliveTwitter(screenName: String) async {
        guard let request = try? twitterRequest(
            forPath: "/api/twitter/accounts/\(Self.escapedURLComponent(screenName))/keep-alive",
            method: "POST", timeout: 15) else { return }
        _ = try? await session.data(for: request)
    }

    // MARK: - Bluesky 連携 (再生画面の Twitter タブ)

    /// Bluesky のホームタイムラインを取得する (ログイン必須)。
    /// 目印は前回の応答の Older のカーソル ID だけを渡す
    /// (Twitter のような種別は無い)。応答の形は Twitter と共通。
    func fetchBlueskyTimeline(handle: String, cursorID: String? = nil) async throws -> TimelineTweetsResult {
        var path = "/api/bluesky/accounts/\(Self.escapedURLComponent(handle))/timeline"
        if let cursorID {
            path += "?cursor_id=\(Self.escapedURLComponent(cursorID))"
        }
        let request = try twitterRequest(forPath: path)
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(TimelineTweetsResult.self, from: data)
    }

    /// Bluesky の投稿を検索する (ログイン必須)。検索の言葉は
    /// Twitter 検索用の付け足しをせず、そのまま渡す (本家と同じ)。
    func searchBlueskyPosts(handle: String, query: String, cursorID: String? = nil) async throws -> TimelineTweetsResult {
        var path = "/api/bluesky/accounts/\(Self.escapedURLComponent(handle))/search"
            + "?query=\(Self.escapedURLComponent(query))"
        if let cursorID {
            path += "&cursor_id=\(Self.escapedURLComponent(cursorID))"
        }
        let request = try twitterRequest(forPath: path)
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(TimelineTweetsResult.self, from: data)
    }

    /// Bluesky に投稿する (ログイン必須)。本文の項目名は post で、
    /// 画像は Twitter と同じ images (最大4枚)。サーバー側で画像の
    /// 変換とアップロードが走るため、本家と同じく 180 秒まで待つ。
    /// 結果の返し方は Twitter への投稿と同じ (PostTweetResult)。
    func postBlueskyPost(handle: String, text: String, imageDatas: [Data]) async throws -> PostTweetResult {
        var request = try twitterRequest(
            forPath: "/api/bluesky/accounts/\(Self.escapedURLComponent(handle))/posts",
            method: "POST", timeout: 180)
        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.multipartBody(
            boundary: boundary, textFieldName: "post", text: text,
            imageDatas: imageDatas)
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(PostTweetResult.self, from: data)
    }

    /// リポスト / いいねの実行と取り消し (ログイン必須)。
    /// kind は Twitter 側と合わせて "retweet" (リポスト) か
    /// "favorite" (いいね) で受け、受け口のパスの末尾は repost /
    /// like になる。対象の投稿は AT URI で指定する。AT URI は
    /// 区切り文字を含むため、まるごとエスケープして1つの部品と
    /// して渡す (本家の encodeURIComponent と同じ形)。
    func setBlueskyReaction(handle: String, postID: String,
                            kind: String, on: Bool) async throws -> TwitterAPIResult {
        let action = kind == "retweet" ? "repost" : "like"
        let path = "/api/bluesky/accounts/\(Self.escapedURLComponent(handle))"
            + "/posts/\(Self.escapedURLComponent(postID))/\(action)"
        let request = try twitterRequest(forPath: path, method: on ? "PUT" : "DELETE")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(TwitterAPIResult.self, from: data)
    }

    // MARK: - 利用者設定 (クライアント設定)

    /// サーバーに保存されている利用者設定を丸ごと取る (ログイン必須)。
    /// 中身は型で定義し直さず、JSON の辞書のまま返す。アプリが知らない
    /// キーを落とさないためで、書き戻しのときもこの辞書を土台にする。
    func fetchClientSettings() async throws -> [String: Any] {
        let request = try request(forPath: "/api/settings/client", authorized: true)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        let object = try JSONSerialization.jsonObject(with: data)
        guard let settings = object as? [String: Any] else {
            throw APIError.invalidResponse
        }
        return settings
    }

    /// 利用者設定を丸ごと送る (ログイン必須、成功は 204)。
    /// サーバーに保存されている分の last_synced_at より古い内容は
    /// 422 で拒否される。
    /// expectedAuthGeneration を渡すと、送信の応答が返るまでの間に
    /// 認証の世代が変わっていた場合、同期した時刻の控えは進めない
    /// (別のアカウントの同期として数えないため)。
    func updateClientSettings(
        _ settings: [String: Any], expectedAuthGeneration: Int? = nil
    ) async throws {
        var request = try request(forPath: "/api/settings/client", method: "PUT", authorized: true)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // 形にできない場合は送信前の失敗として分ける (送信したのに
        // 応答が無かった失敗と混ざると、届いていない変更まで
        // 「届いたかもしれない」扱いになってしまうため)。
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: settings)
        } catch {
            throw APIError.encodingFailed
        }
        let (_, response) = try await session.data(for: request)
        try check(response, for: request)
        // 送れた時点で、この端末はサーバーと同期したことになる
        // (ログイン時の自動取り込みの判定に使う端末側の控え)。
        if let expectedAuthGeneration,
           SettingsStore.shared.authGeneration != expectedAuthGeneration {
            return
        }
        if let syncedAt = (settings["last_synced_at"] as? NSNumber)?.doubleValue {
            SettingsStore.shared.lastSyncedAt = syncedAt
        }
    }

    /// 保存で送る last_synced_at の値。サーバーは、保存済みの値より
    /// 古い last_synced_at を 422 で断る。端末の時計が遅れていると、
    /// 取得した値より前の時刻を送ってしまい、取り直して送り直して
    /// も同じ 422 が続く。そのため、送る値は取得したサーバー側の
    /// 値より必ず後にする (時計が合っていれば今の時刻が勝つ)。
    static func nextSyncedAt(fetchedSettings: [String: Any]) -> Double {
        let serverValue =
            (fetchedSettings["last_synced_at"] as? NSNumber)?.doubleValue ?? 0
        return max(Date().timeIntervalSince1970, serverValue + 0.001)
    }

    private static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    // MARK: - 視聴状態・保護

    /// 再生位置をサーバーへ報告する。サーバーは到達した最大位置だけを残し、
    /// 一覧の見た割合 (watched_ratio) として全端末へ返す (認証なし)。
    /// 再生中の定期報告と、視聴済みにする操作の両方から使う。
    func reportWatched(videoID: Int, position: Double) async throws {
        var request = try request(forPath: "/api/videos/\(videoID)/watched", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["position": position])
        let (_, response) = try await session.data(for: request)
        try check(response)
    }

    /// 視聴済みにする。サーバーは到達した最大位置だけを残すので、
    /// 尺いっぱいの位置を送れば見た割合が 1.0 になる (認証なし)。
    func markWatched(videoID: Int, duration: Double) async throws {
        try await reportWatched(videoID: videoID, position: duration)
    }

    /// 録画のメタデータを再解析する (Web 版のカードのメニューの
    /// 「メタデータを再解析」と同じ受け口)。サーバーは再解析が
    /// すべて終わってから応答を返すため、数分かかる。待ち時間は
    /// Web 版と同じ 10 分に延ばす。
    func reanalyzeVideo(videoID: Int) async throws {
        var request = try request(
            forPath: "/api/videos/\(videoID)/reanalyze", method: "POST", authorized: true)
        request.timeoutInterval = 600
        let (_, response) = try await session.data(for: request)
        try check(response, for: request)
    }

    /// 現在の保護状態を取る (管理者ログイン必須)。
    func fetchProtection(videoID: Int) async throws -> ProtectionState {
        let request = try request(forPath: "/api/videos/\(videoID)/protection", authorized: true)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        return try JSONDecoder().decode(ProtectionState.self, from: data)
    }

    /// 切り替え中の録画 ID (同じ録画への切り替えが重なって、両方が同じ
    /// 現在値を読んでしまうのを防ぐ)。
    private var protectionTogglesInFlight: Set<Int> = []
    private let protectionToggleLock = NSLock()

    /// 同じ録画への保護まわりの操作の印を取る。実行中なら、
    /// 終わるまで少しずつ待つ。
    private func acquireProtectionSlot(videoID: Int) async throws {
        while true {
            protectionToggleLock.lock()
            let busy = protectionTogglesInFlight.contains(videoID)
            if !busy { protectionTogglesInFlight.insert(videoID) }
            protectionToggleLock.unlock()
            if !busy { return }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    private func releaseProtectionSlot(videoID: Int) {
        protectionToggleLock.lock()
        protectionTogglesInFlight.remove(videoID)
        protectionToggleLock.unlock()
    }

    /// 保護状態を切り替えて、切り替え後の状態を返す (管理者ログイン必須)。
    /// epgstation_id は取得した値をそのまま返す (管理外の録画では null)。
    func toggleProtection(videoID: Int) async throws -> Bool {
        // 同じ録画への切り替えが実行中なら、終わるまで待ってから
        // 現在値を取り直す (重なると2回切り替えても1回分しか変わらない)。
        try await acquireProtectionSlot(videoID: videoID)
        defer { releaseProtectionSlot(videoID: videoID) }
        let current = try await fetchProtection(videoID: videoID)
        if current.enabled == false {
            throw APIError.protectionUnavailable
        }
        let next = !(current.is_protected ?? false)
        var request = try request(forPath: "/api/videos/\(videoID)/protection", method: "PUT", authorized: true)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let epgstationID: Any = current.epgstation_id.map { $0 as Any } ?? NSNull()
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "epgstation_id": epgstationID,
            "is_protected": next,
        ])
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        let result = try JSONDecoder().decode(ProtectionState.self, from: data)
        return result.is_protected ?? next
    }

    /// 保護状態を指定した状態にする (管理者ログイン必須)。
    /// 切り替え (toggleProtection) と同じ受け口で、まとめて保護する
    /// ときのように目的の状態が決まっている場合に使う。
    /// すでに目的の状態なら通信しない。切り替えと同じく、
    /// 同じ録画への操作が重ならないよう印を取ってから行う
    /// (まとめて保護している最中の単体の切り替えと競合しないため)。
    func setProtection(videoID: Int, protected: Bool) async throws {
        try await acquireProtectionSlot(videoID: videoID)
        defer { releaseProtectionSlot(videoID: videoID) }
        let current = try await fetchProtection(videoID: videoID)
        if current.enabled == false {
            throw APIError.protectionUnavailable
        }
        if (current.is_protected ?? false) == protected {
            return
        }
        var request = try request(forPath: "/api/videos/\(videoID)/protection", method: "PUT", authorized: true)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let epgstationID: Any = current.epgstation_id.map { $0 as Any } ?? NSNull()
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "epgstation_id": epgstationID,
            "is_protected": protected,
        ])
        let (_, response) = try await session.data(for: request)
        try check(response, for: request)
    }

    // MARK: - ゴミ箱 (改造サーバー側の口。拡張オプションのトグルで使う)

    /// ゴミ箱の中身を取る (ログイン必須)。
    /// 並びはサーバー側で完全に削除される予定の早い順になっている。
    func fetchTrashList() async throws -> TrashListResponse {
        let request = try request(forPath: "/api/recorder/trash", authorized: true)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        return try JSONDecoder().decode(TrashListResponse.self, from: data)
    }

    /// 録画をゴミ箱へ移動する (管理者ログイン必須、成功は 204)。
    /// ファイルや録画情報は消えず、一覧や検索から隠れるだけ。
    /// 録画中の番組と、すでにゴミ箱に入っている録画は 409 で拒否される。
    func moveToTrash(videoID: Int) async throws {
        let request = try request(forPath: "/api/recorder/trash/\(videoID)", method: "POST", authorized: true)
        let (_, response) = try await session.data(for: request)
        try check(response, for: request)
    }

    /// 録画をゴミ箱から復元する (管理者ログイン必須、成功は 204)。
    /// ゴミ箱に入っていない録画は 404 で拒否される。
    func restoreFromTrash(videoID: Int) async throws {
        let request = try request(
            forPath: "/api/recorder/trash/\(videoID)/restore", method: "POST", authorized: true)
        let (_, response) = try await session.data(for: request)
        try check(response, for: request)
    }

    /// 完全削除の事前確認を取る (管理者ログイン必須)。
    /// 管理元と削除対象の確認で、応答の確認用の合言葉は削除のときに使う。
    func fetchDeletePreview(videoID: Int) async throws -> RecordingDeletePreview {
        let request = try request(forPath: "/api/videos/\(videoID)/delete-preview", authorized: true)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        return try JSONDecoder().decode(RecordingDeletePreview.self, from: data)
    }

    /// 録画を完全に削除する (管理者ログイン必須、成功は 204)。
    /// EPGStation が管理元の構成では、事前確認で受け取った合言葉を
    /// ヘッダーに付けないとサーバーが受け付けない (Web 版と同じ手順)。
    /// 戻り値は、Jellyfin の一覧更新が後回しになったかどうか
    /// (応答ヘッダー X-Recording-Sync が "JellyfinPending" のとき true)。
    func deleteVideo(videoID: Int, confirmationToken: String?) async throws -> Bool {
        var request = try request(forPath: "/api/videos/\(videoID)", method: "DELETE", authorized: true)
        if let confirmationToken {
            request.setValue(confirmationToken, forHTTPHeaderField: "X-Recording-Confirmation")
        }
        let (_, response) = try await session.data(for: request)
        try check(response, for: request)
        guard let http = response as? HTTPURLResponse else { return false }
        return http.value(forHTTPHeaderField: "X-Recording-Sync") == "JellyfinPending"
    }

    // MARK: - 録画結果 (改造サーバー側の口。拡張オプションのトグルで使う)

    /// 予約録画の結果の一覧を取る (新しい順)。
    /// サーバー側で予約・録画と照合して記録されているものが返る。
    func fetchRecordingResults() async throws -> [RecordingResult] {
        let request = try request(forPath: "/api/videos/recording-results")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(RecordingResultsResponse.self, from: data).results
    }

    // MARK: - 生放送のチャンネル一覧

    func fetchChannels() async throws -> LiveChannelsResponse {
        let request = try request(forPath: "/api/channels")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(LiveChannelsResponse.self, from: data)
    }

    /// 局ロゴの PNG を取る。ロゴが無い局では 404 になる。
    /// 窓口はチャンネル ID (id または display_channel_id) を受け付ける。
    func fetchChannelLogo(channelID: String) async throws -> Data {
        let encoded = Self.escapedURLComponent(channelID)
        let request = try request(forPath: "/api/channels/\(encoded)/logo")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return data
    }

    // MARK: - 生放送の実況コメント

    /// 実況コメントの接続先情報を取る。ログインしていると、ニコニコ
    /// アカウントとの連携の状態に応じた接続先も一緒に返る。
    func fetchJikkyoWebSocketInfo(channelID: String) async throws -> JikkyoWebSocketInfo {
        let encoded = Self.escapedURLComponent(channelID)
        let request = try request(forPath: "/api/channels/\(encoded)/jikkyo", authorized: true)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        return try JSONDecoder().decode(JikkyoWebSocketInfo.self, from: data)
    }

    // MARK: - ニコニコアカウントとの連携

    /// ニコニコアカウントと連携するための認証用の URL を取る
    /// (ログイン必須)。認証情報はサーバー側が持つため、アプリは
    /// この URL をブラウザで開くだけで、認証情報には触れない。
    func fetchNiconicoAuthURL() async throws -> String {
        let request = try request(forPath: "/api/niconico/auth", authorized: true)
        let (data, response) = try await session.data(for: request)
        try check(response, for: request)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let url = object["authorization_url"] as? String else {
            throw APIError.invalidResponse
        }
        return url
    }

    /// ニコニコアカウントとの連携を解除する (ログイン必須)。
    func logoutNiconico() async throws {
        let request = try request(forPath: "/api/niconico/logout", method: "DELETE", authorized: true)
        let (_, response) = try await session.data(for: request)
        try check(response, for: request)
    }

    // MARK: - 録画再生 (HLS)

    // 画質名はここで実際にサーバーへ渡す形に直す (区分ごとの設定に応じて
    // "-hevc" や "-24fps" が付く)。プレイリストと keep-alive で同じ形を使う
    // 必要があるため、変換はこの3つの窓口に集約してある。
    // 区分 (profile) は再生を始めるときに決めたものを呼び出し側が渡す
    // (再生の途中で回線が変わっても画質は変えないため)。

    func playlistURL(videoID: Int, quality: String, profile: PlaybackProfile, sessionID: String, fmp4: Bool = false) -> URL? {
        return url(forPath: playlistPath(videoID: videoID, quality: quality, profile: profile, sessionID: sessionID, fmp4: fmp4))
    }

    /// プレイリストの経路 (パス+クエリ) を組み立てる。
    /// fmp4 が true のときは、サーバーへ「fMP4 形式で出してほしい」
    /// という合図 (segment_format=fmp4) を付ける。対応できるサーバー・
    /// 録画では、初期化ファイルの行 (EXT-X-MAP) を含む fMP4 形式の
    /// プレイリストが返り、対応できない場合は従来のプレイリストが
    /// そのまま返る (合図は無視される)。
    private func playlistPath(videoID: Int, quality: String, profile: PlaybackProfile, sessionID: String, fmp4: Bool) -> String {
        let apiQuality = SettingsStore.shared.apiQuality(base: quality, media: .video, profile: profile)
        var path = "/api/streams/video/\(videoID)/\(apiQuality)/playlist?session_id=\(Self.escapedURLComponent(sessionID))"
        if fmp4 {
            path += "&segment_format=fmp4"
        }
        return path
    }

    /// プレイリストの中身を取りに行く (再生部品へ渡す前に、サーバーの
    /// 出し方を確かめるために使う)。通信は通常の口を通すため、認証は
    /// どの方式でも通常の通信と同じに付く。取れなかった場合や、応答が
    /// 正常でない場合は nil を返す。
    func fetchPlaylist(videoID: Int, quality: String, profile: PlaybackProfile, sessionID: String, fmp4: Bool) async -> String? {
        let path = playlistPath(videoID: videoID, quality: quality, profile: profile, sessionID: sessionID, fmp4: fmp4)
        guard let request = try? request(forPath: path) else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 再生中、定期的に呼んでセッションを維持する (サーバー側の分割ファイル生成を止めないため)。
    /// サーバーが受け付けたかどうかを返す。以前は結果を捨てていたため、
    /// セッションが切れても呼び出し側は気づけなかった。失敗が続いたら
    /// 切れたものとして扱えるよう、通信の失敗も応答のエラーも
    /// false として返す。
    func keepAlive(videoID: Int, quality: String, profile: PlaybackProfile, sessionID: String) async -> Bool {
        let apiQuality = SettingsStore.shared.apiQuality(base: quality, media: .video, profile: profile)
        guard let request = try? request(
            forPath: "/api/streams/video/\(videoID)/\(apiQuality)/keep-alive?session_id=\(Self.escapedURLComponent(sessionID))",
            method: "PUT"
        ) else { return false }
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }

    // MARK: - 番組表

    /// 番組表を取る。Web 版と同じく、種別を絞って 4:00 起点の1日分ずつ取る。
    /// 日時はタイムゾーン付きの ISO 8601 で渡す (Web 版の送信形式と同じ)。
    /// ピン留め中のチャンネルの ID を渡したときは、種別より優先して
    /// そのチャンネルだけの番組表が返る (Web 版の送信形式と同じ)。
    func fetchTimeTable(start: Date, end: Date, channelType: String?,
                        pinnedChannelIDs: [String]? = nil) async throws -> TimeTableResponse {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        formatter.timeZone = BroadcastTime.timeZone
        // "+" を空白と解釈されないよう、クエリの値は自前でエスケープする
        // (Web 版の URLSearchParams も "+" を %2B にする)。
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+")
        func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
        }
        var path = "/api/programs/timetable?start_time=\(escape(formatter.string(from: start)))"
            + "&end_time=\(escape(formatter.string(from: end)))"
        if let channelType {
            path += "&channel_type=\(escape(channelType))"
        }
        if let pinnedChannelIDs, !pinnedChannelIDs.isEmpty {
            path += "&pinned_channel_ids=\(escape(pinnedChannelIDs.joined(separator: ",")))"
        }
        let request = try request(forPath: path)
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(TimeTableResponse.self, from: data)
    }

    // MARK: - バージョン情報

    /// 接続中のサーバーの KonomiTV の版を取る。
    /// バージョン情報の取得口はログイン不要 (Web 版もログインなしで取っている)。
    /// 取れなかった場合は nil (呼び出し側で「取得できませんでした」の表示にする)。
    func fetchServerVersion() async -> String? {
        guard let request = try? request(forPath: "/api/version") else { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(ServerVersionResponse.self, from: data).version
    }

    // MARK: - 録画予約

    /// サーバーの土台 ('EDCB' か 'Mirakurun') を取る。
    /// サーバー設定の取得口はログイン不要。取れなかった場合は nil。
    /// 録画予約が使えるかどうかの判定はこの値で行う (Web 版と同じ)。
    func fetchServerBackend() async -> String? {
        if case .backend(let backend) = await fetchServerBackendResult() {
            return backend
        }
        return nil
    }

    /// 土台確認の結果。「取れた (値つき)」と「取れなかった」を分ける。
    /// 通信の失敗と「EDCB でない」を取り違えないよう、呼び出し側で
    /// 案内を出し分けるときはこちらを使う。
    enum ServerBackendResult {
        case backend(String)
        case unavailable
    }

    /// サーバーの土台を取り、通信の失敗や読み解きの失敗は
    /// 「取れなかった」として返す (値が無いことと区別する)。
    func fetchServerBackendResult() async -> ServerBackendResult {
        guard let request = try? request(forPath: "/api/settings/server") else {
            return .unavailable
        }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let backend = try? JSONDecoder().decode(
                ServerBackendResponse.self, from: data).general.backend else {
            return .unavailable
        }
        return .backend(backend)
    }

    /// 予約一覧を取る。
    func fetchReservations() async throws -> ReservationsResponse {
        let request = try request(forPath: "/api/recording/reservations")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(ReservationsResponse.self, from: data)
    }

    /// 予約1件を取り直す。
    func fetchReservation(id: Int) async throws -> Reservation {
        let request = try request(forPath: "/api/recording/reservations/\(id)")
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode(Reservation.self, from: data)
    }

    /// 既定の録画設定を取る (プリセットの id 0)。
    /// 取れなかった場合は失敗として返す。アプリ内の既定値で代用すると、
    /// 利用者の設定と違う保存先・優先度・録画方式で予約が作られてしまう
    /// ため、呼び出し側は失敗したら予約自体を作らないこと。
    /// プリセットの一覧は取れたが id 0 が無い場合も、代用できる設定が
    /// 無いため失敗として扱う。
    func fetchDefaultRecordSettings() async throws -> RecordSettings {
        let request = try request(forPath: "/api/recording/presets")
        let (data, response) = try await session.data(for: request)
        try check(response)
        let presets = try JSONDecoder().decode(RecordSettingsPresetsResponse.self, from: data)
        guard let preset = presets.presets.first(where: { $0.id == 0 }) else {
            throw APIError.invalidResponse
        }
        return preset.record_settings
    }

    /// 予約を追加する。失敗したら、サーバーの応答をもとにした文で失敗を返す
    /// (黙って成功扱いにしない)。
    func addReservation(programID: String, recordSettings: RecordSettings) async throws {
        var request = try request(forPath: "/api/recording/reservations", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            ReservationAddRequest(program_id: programID, record_settings: recordSettings))
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.message(Self.reservationFailureMessage(
                data: data, operation: .add))
        }
    }

    /// 予約の録画設定を送り直して、更新後の予約を返す。
    /// 有効/無効の切り替えは、設定一式の is_enabled だけを反転させて送る。
    func updateReservation(id: Int, recordSettings: RecordSettings) async throws -> Reservation {
        var request = try request(forPath: "/api/recording/reservations/\(id)", method: "PUT")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            ReservationUpdateRequest(record_settings: recordSettings))
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.message(Self.reservationFailureMessage(
                data: data, operation: .update))
        }
        return try JSONDecoder().decode(Reservation.self, from: data)
    }

    /// 予約を削除する。
    /// サーバー側にその予約が既に無い場合は reservationNotFound を返す
    /// (「見つかりませんでした」の文には直さない)。条件の削除に付いて
    /// 予約も一緒に消えるサーバーの動きや、他の端末での先行削除では、
    /// 予約は実際に消えているため、失敗の文で知らせると利用者が
    /// 消せていないと誤解する。成功とみなすかどうかは呼び出し側が決める。
    func deleteReservation(id: Int) async throws {
        let request = try request(forPath: "/api/recording/reservations/\(id)", method: "DELETE")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if Self.detailString(data: data) == "Specified reservation_id was not found" {
                throw APIError.reservationNotFound
            }
            throw APIError.message(Self.reservationFailureMessage(
                data: data, operation: .delete))
        }
    }

    /// 番組を検索する (「次回を予約」の候補探しに使う)。
    /// 失敗したら、サーバーの応答をもとにした文で失敗を返す。
    func searchPrograms(condition: ProgramSearchCondition) async throws -> ProgramSearchResponse {
        var request = try request(forPath: "/api/programs/search", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(condition)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.message(Self.programSearchFailureMessage(data: data))
        }
        return try JSONDecoder().decode(ProgramSearchResponse.self, from: data)
    }

    /// キーワード自動予約の条件の一覧を取る。
    func fetchReservationConditions() async throws -> ReservationConditionsResponse {
        let request = try request(forPath: "/api/recording/conditions")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.message(Self.reservationConditionFailureMessage(data: data, operation: .list))
        }
        return try JSONDecoder().decode(ReservationConditionsResponse.self, from: data)
    }

    /// キーワード自動予約の条件を追加する。
    func addReservationCondition(
        condition: ProgramSearchCondition, recordSettings: RecordSettings
    ) async throws {
        var request = try request(forPath: "/api/recording/conditions", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            ReservationConditionAddRequest(
                program_search_condition: condition, record_settings: recordSettings))
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.message(Self.reservationConditionFailureMessage(data: data, operation: .add))
        }
    }

    /// キーワード自動予約の条件を削除する。
    /// 条件を消しても、その条件で作られた予約は残る (サーバー側の仕様)。
    func deleteReservationCondition(id: Int) async throws {
        let request = try request(forPath: "/api/recording/conditions/\(id)", method: "DELETE")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.message(Self.reservationConditionFailureMessage(data: data, operation: .delete))
        }
    }

    /// 番組検索の失敗応答を、Web 版と同じ日本語の文に直す。
    private static func programSearchFailureMessage(data: Data) -> String {
        if detailString(data: data) == "This API is only available when the backend is EDCB" {
            return "番組検索機能は EDCB バックエンド選択時のみ利用できます。"
        }
        return "番組情報の検索に失敗しました。"
    }

    private enum ReservationConditionOperation {
        case list, add, delete
    }

    /// キーワード自動予約の条件まわりの失敗応答を、Web 版と同じ
    /// 日本語の文に直す。
    private static func reservationConditionFailureMessage(
        data: Data, operation: ReservationConditionOperation
    ) -> String {
        let detail = detailString(data: data)
        if detail == "This API is only available when the backend is EDCB" {
            return "キーワード自動予約機能は EDCB バックエンド選択時のみ利用できます。"
        }
        switch operation {
        case .list:
            if detail == "Failed to get the list of reserve conditions" {
                return "キーワード自動予約条件一覧の取得に失敗しました。"
            }
            return "キーワード自動予約条件一覧を取得できませんでした。"
        case .add:
            if detail == "Failed to register the reserve condition" {
                return "キーワード自動予約条件の登録に失敗しました。"
            }
            return "キーワード自動予約条件の追加に失敗しました。"
        case .delete:
            switch detail {
            case "Specified reservation_condition_id was not found":
                return "指定されたキーワード自動予約条件が見つかりませんでした。"
            case "Failed to delete the specified reserve condition":
                return "キーワード自動予約条件の削除に失敗しました。"
            default:
                return "キーワード自動予約条件の削除に失敗しました。"
            }
        }
    }

    /// 失敗応答の JSON から detail の文を取り出す (取れなければ nil)。
    private static func detailString(data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else { return nil }
        return dictionary["detail"] as? String
    }

    private enum ReservationOperation {
        case add, update, delete
    }

    /// サーバーの失敗応答 (detail の英語文) を、Web 版と同じ日本語の文に直す。
    private static func reservationFailureMessage(data: Data, operation: ReservationOperation) -> String {
        var detail: String?
        if let object = try? JSONSerialization.jsonObject(with: data),
           let dictionary = object as? [String: Any] {
            detail = dictionary["detail"] as? String
        }
        if detail == "This API is only available when the backend is EDCB" {
            return "録画予約機能は EDCB バックエンド選択時のみ利用できます。"
        }
        switch operation {
        case .add:
            switch detail {
            case "Specified program was not found":
                return "指定された番組が見つかりませんでした。"
            case "Specified channel was not found":
                return "指定されたチャンネルが見つかりませんでした。"
            case "Specified program duration is unknown":
                return "この番組は放送時間が未定のため、録画予約できません。"
            case "Program payload does not match channel":
                return "番組情報とチャンネル情報が一致しないため、録画予約できません。"
            case "Specified channel does not have transport_stream_id":
                return "チャンネル情報に TSID がないため、録画予約できません。"
            case "Specified program has already ended":
                return "すでに終了した番組のため、録画予約できません。"
            case "The same program_id is already reserved":
                return "この番組は既に録画予約されています。"
            default:
                return "録画予約の追加に失敗しました。"
            }
        case .update:
            if detail == "Specified reservation_id was not found" {
                return "指定された録画予約が見つかりませんでした。"
            }
            return "録画予約の更新に失敗しました。"
        case .delete:
            if detail == "Specified reservation_id was not found" {
                return "指定された録画予約が見つかりませんでした。"
            }
            return "録画予約の削除に失敗しました。"
        }
    }

    // MARK: - 生放送 (MPEG-TS)

    func liveStreamURL(displayChannelID: String, quality: String, profile: PlaybackProfile) -> URL? {
        let apiQuality = SettingsStore.shared.apiQuality(base: quality, media: .tv, profile: profile)
        return url(forPath: "/api/streams/live/\(Self.escapedURLComponent(displayChannelID))/\(apiQuality)/mpegts")
    }

    /// データ放送の材料 (PSI/SI アーカイブデータ) の口。
    /// 映像とは別の流れで、番組情報とデータ放送の中身だけが届き続ける。
    func psiArchivedDataURL(displayChannelID: String, quality: String, profile: PlaybackProfile) -> URL? {
        let apiQuality = SettingsStore.shared.apiQuality(base: quality, media: .tv, profile: profile)
        return url(forPath: "/api/streams/live/\(Self.escapedURLComponent(displayChannelID))/\(apiQuality)/psi-archived-data")
    }

    // MARK: - 生放送 (HLS、試作)

    /// 生放送 HLS のプレイリスト URL (試作)。
    /// 生放送を HLS で出せるサーバーでのみ使える。それ以外のサーバーでは
    /// 従来の MPEG-TS (liveStreamURL) を使う。
    func liveHLSPlaylistURL(displayChannelID: String, quality: String, profile: PlaybackProfile, sessionID: String) -> URL? {
        let apiQuality = SettingsStore.shared.apiQuality(base: quality, media: .tv, profile: profile)
        return url(forPath: "/api/streams/live/\(Self.escapedURLComponent(displayChannelID))/\(apiQuality)/playlist?session_id=\(Self.escapedURLComponent(sessionID))")
    }

    /// 生放送 HLS のセッション維持 (試作)。再生を止めている間も
    /// プレイリストを取り続けないとサーバー側が止まってしまうため、
    /// 再生画面が開いている間は定期的に呼ぶ。
    func liveHLSKeepAlive(displayChannelID: String, quality: String, profile: PlaybackProfile, sessionID: String) async -> Bool {
        let apiQuality = SettingsStore.shared.apiQuality(base: quality, media: .tv, profile: profile)
        guard let request = try? request(
            forPath: "/api/streams/live/\(Self.escapedURLComponent(displayChannelID))/\(apiQuality)/keep-alive?session_id=\(Self.escapedURLComponent(sessionID))",
            method: "PUT"
        ) else { return false }
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }

    /// 接続先のサーバーが生放送 HLS の口を持っているかを確かめる (試作)。
    /// プレイリストの経路へ OPTIONS を送り、経路自体があるかだけを見る。
    /// 再生もエンコードも始まらないため、視聴の邪魔にはならない。
    /// 返り値: true = 口がある (対応)、false = 口がない (未対応)、
    /// nil = 通信できず不明。
    func probeLiveHLSSupport(displayChannelID: String, quality: String, profile: PlaybackProfile) async -> Bool? {
        let apiQuality = SettingsStore.shared.apiQuality(base: quality, media: .tv, profile: profile)
        guard var request = try? request(
            forPath: "/api/streams/live/\(Self.escapedURLComponent(displayChannelID))/\(apiQuality)/playlist",
            method: "OPTIONS"
        ) else { return nil }
        // 確認は短い制限時間で打ち切る (結果は次回から効くため、
        // ここで長く待つ理由がない)。
        request.timeoutInterval = 3
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 {
            return false
        }
        if (200..<300).contains(http.statusCode) || http.statusCode == 405 {
            return true
        }
        return nil
    }

    // MARK: - AVPlayer 用

    /// AVPlayer の材料 (AVURLAsset) は、再生画面が直接作る。
    /// 認証方式が「なし」のときは元の URL で、それ以外のときは
    /// アプリ内の中継の URL で作る (avPlaybackRequiresRelay)。
    /// 以前はここで、AVURLAsset のオプションキーに認証ヘッダーを
    /// 載せて直接再生する材料を作っていたが、そのキーは Apple が
    /// サポート対象外と明言しているため、中継経由に一本化して
    /// 取り除いた (ここへ同じ作りを戻さないこと)。
}

/// 利用者設定の保存 (サーバーの設定を丸ごと取ってきて、自分の項目だけ
/// 直して、丸ごと送り返すやり方) を、1つずつ順番に行うための受け口。
/// 視聴履歴の保存・各種設定の保存・番組表の設定の保存が重なると、
/// 後から送った方が古い控えを土台にしていて、先の変更を黙って
/// 上書きしてしまうため、保存どうしはここで直列に並べる。
actor ClientSettingsSaveQueue {
    static let shared = ClientSettingsSaveQueue()

    private var lastTask: Task<Void, Never>?

    /// 処理を順番待ちの最後に足し、その処理が終わるまで待つ。
    func run(_ operation: @escaping @Sendable () async -> Void) async {
        let previous = lastTask
        let task = Task {
            await previous?.value
            await operation()
        }
        lastTask = task
        await task.value
    }
}

/// 直列化した保存処理の結果 (真偽値) を受け渡すための箱。
final class BoolResultBox: @unchecked Sendable {
    var value = false
}

/// Web 版と共通の視聴履歴 (利用者設定の watched_history) への読み書き。
///
/// 取得した利用者設定はキー単位でそのまま保持し、触るのは watched_history と
/// last_synced_at だけにする。アプリが知らないキーを落として送ると、その設定が
/// サーバー側から消えてしまうため (PUT は丸ごと差し替え)。
/// 失敗しても利用者には見せず、再生はそのまま続ける前提の作りにしてある。
final class WatchedHistorySync {

    /// 視聴履歴の最大件数の既定値 (サーバー・Web 版の既定と同じ)。
    /// 取得した設定に video_watched_history_max_count があればそちらを使う。
    private static let defaultMaxCount = 50

    /// 同期が効く状態か (ログイン中かつ「設定をデバイス間で同期する」がオン)。
    static var isEnabled: Bool {
        SettingsStore.shared.isLoggedIn && SettingsStore.shared.syncSettings
    }

    /// 視聴履歴の番組 ID を、最後に見た順 (updated_at の新しい順) で返す。
    /// 視聴履歴の画面が一覧の元として使う (Web 版の視聴履歴と同じ並び)。
    /// 同期が効いていない・取得に失敗した場合は nil (呼び出し側で
    /// 案内や失敗の表示に分ける)。
    static func historyVideoIDs() async -> [Int]? {
        guard isEnabled else { return nil }
        // 読み取りの開始時点の認証と同期の状態を控え、応答が返って
        // きたときに照合する。取得の間に同期を切り替えたり、
        // アカウントが変わったりしていたら、その応答は今の状態の
        // ものではないため使わない (古い履歴が一覧に反映されないため)。
        let authGenerationAtStart = SettingsStore.shared.authGeneration
        let syncGenerationAtStart = SettingsStore.shared.syncGeneration
        guard let settings = try? await APIClient.shared.fetchClientSettings() else { return nil }
        guard isEnabled,
              SettingsStore.shared.authGeneration == authGenerationAtStart,
              SettingsStore.shared.syncGeneration == syncGenerationAtStart else { return nil }
        let history = historyArray(in: settings)
        let sorted = history.sorted {
            (($0["updated_at"] as? NSNumber)?.doubleValue ?? 0)
                > (($1["updated_at"] as? NSNumber)?.doubleValue ?? 0)
        }
        return sorted.compactMap { ($0["video_id"] as? NSNumber)?.intValue }
    }

    /// 視聴履歴から1件を外す。成功したら true。
    /// 手順は syncPosition と同じ「送る直前に最新を取得 → watched_history の
    /// 該当項目だけ外す → last_synced_at を今に更新して PUT」で、
    /// 422 が返ったら1回だけ取り直してやり直す。既に履歴に無い場合は
    /// 「消えた状態」として成功扱いにする。
    static func removeEntry(videoID: Int) async -> Bool {
        // 他の設定保存と重なって互いを上書きしないよう、保存の順番待ちに並ぶ。
        // 認証の世代は、並ぶ前の (操作が起きた) 時点で確定させる。
        // 実行が始まってから読むと、待ちの間にログインが切り替わった
        // ときに、前のログインの削除を次のログインの世代として扱い、
        // 次のログインへ書き込んでしまうため。同期の世代も同じ理由で、
        // 操作時点で確定させる (待ちの間や取得の間に同期を切られたら、
        // この削除は送らない)。
        let generation = SettingsStore.shared.authGeneration
        let syncGeneration = SettingsStore.shared.syncGeneration
        let box = BoolResultBox()
        await ClientSettingsSaveQueue.shared.run {
            box.value = await Self.removeEntrySerial(
                videoID: videoID, expectedGeneration: generation,
                expectedSyncGeneration: syncGeneration)
        }
        if box.value {
            // 履歴から外れたことも、表示用の控えへ先に反映する
            // (他の一覧のバーが、取り直しを待たず追いつく)。
            WatchedHistoryProgressStore.shared.applyRemovedEntry(
                videoID: videoID, authGeneration: generation,
                syncGeneration: syncGeneration)
        }
        return box.value
    }

    private static func removeEntrySerial(
        videoID: Int, expectedGeneration: Int, expectedSyncGeneration: Int
    ) async -> Bool {
        guard isEnabled else { return false }
        // 順番待ちの間にログインが変わっていたら、前のログインの
        // 削除なので打ち切る。以後の照合も、操作時点の世代で行う。
        // 同期が切り替わっていた場合も打ち切る。
        let generation = expectedGeneration
        guard SettingsStore.shared.authGeneration == generation,
              SettingsStore.shared.syncGeneration == expectedSyncGeneration else { return false }
        for _ in 0..<2 {
            do {
                var settings = try await APIClient.shared.fetchClientSettings()
                guard SettingsStore.shared.authGeneration == generation,
                      SettingsStore.shared.syncGeneration == expectedSyncGeneration,
                      SettingsStore.shared.syncSettings,
                      SettingsStore.shared.isLoggedIn else { return false }
                // 履歴は生の配列のまま扱い、辞書の形の要素だけを
                // 対象にする (形の違う要素が1件あるだけで全体が
                // 空扱いになり、書き戻しで履歴が消えるのを防ぐ)。
                // 配列自体の形が違うときは、この回の書き込みをやめる。
                guard var history = rawHistoryArray(in: settings) else { return false }
                guard history.contains(where: {
                    (($0 as? [String: Any])?["video_id"] as? NSNumber)?.intValue == videoID
                }) else {
                    return true
                }
                history.removeAll {
                    (($0 as? [String: Any])?["video_id"] as? NSNumber)?.intValue == videoID
                }
                settings["watched_history"] = history
                settings["last_synced_at"] =
                    APIClient.nextSyncedAt(fetchedSettings: settings)
                try await APIClient.shared.updateClientSettings(
                    settings, expectedAuthGeneration: generation)
                return true
            } catch let APIError.badStatus(code) where code == 422 {
                continue  // 取り直して1回だけやり直す。
            } catch {
                return false
            }
        }
        return false
    }

    /// 視聴履歴に残っている前回の再生位置 (秒)。
    /// 同期が効いていない・履歴に無い・位置が取れない・取得に失敗した場合は nil
    /// (呼び出し側は今までの元データに落ちる)。
    static func lastPlaybackPosition(videoID: Int) async -> Double? {
        guard isEnabled else { return nil }
        // 読み取りの開始時点の認証と同期の状態を控え、応答が返って
        // きたときに照合する (historyVideoIDs と同じ理由。古い応答の
        // 位置が、切り替え後の再生位置に反映されないため)。
        let authGenerationAtStart = SettingsStore.shared.authGeneration
        let syncGenerationAtStart = SettingsStore.shared.syncGeneration
        guard let settings = try? await APIClient.shared.fetchClientSettings() else { return nil }
        guard isEnabled,
              SettingsStore.shared.authGeneration == authGenerationAtStart,
              SettingsStore.shared.syncGeneration == syncGenerationAtStart else { return nil }
        guard let index = entryIndex(in: settings, videoID: videoID) else { return nil }
        let history = historyArray(in: settings)
        return (history[index]["last_playback_position"] as? NSNumber)?.doubleValue
    }

    /// 視聴履歴に残っている前回の再生位置と、その更新日時 (UNIX 秒)。
    /// 端末内の控えの位置と比べて、新しい方を再開位置に使うための材料
    /// (オフライン再生の開始位置の判定)。取れなければ nil。
    static func lastPlaybackPositionWithUpdatedAt(
        videoID: Int
    ) async -> (position: Double, updatedAt: TimeInterval)? {
        guard isEnabled else { return nil }
        let authGenerationAtStart = SettingsStore.shared.authGeneration
        let syncGenerationAtStart = SettingsStore.shared.syncGeneration
        guard let settings = try? await APIClient.shared.fetchClientSettings() else { return nil }
        guard isEnabled,
              SettingsStore.shared.authGeneration == authGenerationAtStart,
              SettingsStore.shared.syncGeneration == syncGenerationAtStart else { return nil }
        guard let index = entryIndex(in: settings, videoID: videoID) else { return nil }
        let history = historyArray(in: settings)
        guard let position = (history[index]["last_playback_position"] as? NSNumber)?.doubleValue
        else { return nil }
        let updatedAt = (history[index]["updated_at"] as? NSNumber)?.doubleValue ?? 0
        return (position, updatedAt)
    }

    /// 再生位置を視聴履歴へ書き戻す。
    /// 手順は厳密に「送る直前に最新を取得 → watched_history の該当項目だけ
    /// 差し替え → last_synced_at を今に更新して PUT」。
    /// 422 (その間に Web 版などで先に更新された) が返ったら、1回だけ取り直して
    /// やり直す。それでも駄目なら、この回の更新は諦める。
    /// - registerIfNeeded: 履歴にまだ無い録画を新規登録してよいか。
    ///   Web 版は視聴画面を開いて30秒経ってから登録するので、呼び出し側が
    ///   経過時間を見て決める。登録時は最大件数を超える分を、最も古い
    ///   (created_at が最小の) ものから落とす (Web 版の動きと同じ)。
    static func syncPosition(videoID: Int, position: Double, registerIfNeeded: Bool) async {
        // 他の設定保存と重なって互いを上書きしないよう、保存の順番待ちに並ぶ。
        // 認証の世代は、並ぶ前の (操作が起きた) 時点で確定させる
        // (removeEntry と同じ理由)。同期の世代も同じく操作時点で
        // 確定させる (同期を切った後に、この更新が送られないため)。
        let generation = SettingsStore.shared.authGeneration
        let syncGeneration = SettingsStore.shared.syncGeneration
        await ClientSettingsSaveQueue.shared.run {
            await Self.syncPositionSerial(
                videoID: videoID, position: position, registerIfNeeded: registerIfNeeded,
                expectedGeneration: generation, expectedSyncGeneration: syncGeneration)
        }
    }

    private static func syncPositionSerial(
        videoID: Int, position: Double, registerIfNeeded: Bool, expectedGeneration: Int,
        expectedSyncGeneration: Int
    ) async {
        guard isEnabled else { return }
        // 順番待ちの間にログインが変わっていたら、前のログインの
        // 更新なので打ち切る。以後の照合も、操作時点の世代で行う。
        // 同期が切り替わっていた場合も打ち切る。
        let generation = expectedGeneration
        guard SettingsStore.shared.authGeneration == generation,
              SettingsStore.shared.syncGeneration == expectedSyncGeneration else { return }
        // 1回だけやり直す (初回 + 再試行1回)。
        for _ in 0..<2 {
            do {
                var settings = try await APIClient.shared.fetchClientSettings()
                guard SettingsStore.shared.authGeneration == generation,
                      SettingsStore.shared.syncGeneration == expectedSyncGeneration,
                      SettingsStore.shared.syncSettings,
                      SettingsStore.shared.isLoggedIn else { return }
                // 履歴は生の配列のまま扱い、辞書の形の要素だけを
                // 対象にする (形の違う要素はそのまま残す)。
                // 配列自体の形が違うときは、この回の書き込みをやめる。
                guard var history = rawHistoryArray(in: settings) else { return }
                let now = Date().timeIntervalSince1970
                if let index = history.firstIndex(where: {
                    (($0 as? [String: Any])?["video_id"] as? NSNumber)?.intValue == videoID
                }), var entry = history[index] as? [String: Any] {
                    entry["last_playback_position"] = position
                    entry["updated_at"] = now
                    history[index] = entry
                } else if registerIfNeeded {
                    let maxCount = (settings["video_watched_history_max_count"] as? NSNumber)?.intValue
                        ?? defaultMaxCount
                    // 上限が 0 のときは追加しない (空の履歴に1件増えてしまう)。
                    guard maxCount > 0 else { return }
                    // 上限まで戻るよう、はみ出しの分だけ古いものから落とす
                    // (1件だけ落とすと、はみ出しが大きいときに上限へ戻らない)。
                    // 落とす対象は辞書の形の要素だけ (形の違う要素は残す)。
                    while history.count >= maxCount {
                        var oldestIndex: Int?
                        var oldestCreated = Double.greatestFiniteMagnitude
                        for i in history.indices {
                            guard let entry = history[i] as? [String: Any] else { continue }
                            let created = (entry["created_at"] as? NSNumber)?.doubleValue ?? 0
                            if created < oldestCreated {
                                oldestCreated = created
                                oldestIndex = i
                            }
                        }
                        guard let index = oldestIndex else { break }
                        history.remove(at: index)
                    }
                    history.append([
                        "video_id": videoID,
                        "last_playback_position": position,
                        "created_at": now,
                        "updated_at": now,
                    ])
                } else {
                    // 触る項目が無いので送らない (last_synced_at も進めない)。
                    return
                }
                settings["watched_history"] = history
                settings["last_synced_at"] =
                    APIClient.nextSyncedAt(fetchedSettings: settings)
                try await APIClient.shared.updateClientSettings(
                    settings, expectedAuthGeneration: generation)
                // 書き戻せた位置は、表示用の控えへも先に反映する
                // (一覧へ戻ったときに、取り直しを待たずバーが追いつく)。
                WatchedHistoryProgressStore.shared.applyWrittenPosition(
                    videoID: videoID, position: position,
                    authGeneration: generation, syncGeneration: expectedSyncGeneration)
                return
            } catch let APIError.badStatus(code) where code == 422 {
                continue  // 取り直して1回だけやり直す。
            } catch {
                return  // それ以外の失敗は、この回の更新を諦める。
            }
        }
    }

    private static func historyArray(in settings: [String: Any]) -> [[String: Any]] {
        settings["watched_history"] as? [[String: Any]] ?? []
    }

    /// 視聴履歴の生の配列。キーが無いときは空の配列、キーはあるが
    /// 配列の形でないときは nil (書き込みをやめる合図)。
    /// 読み取り専用の用途は historyArray のままでよいが、書き戻す
    /// 用途ではこちらを使い、辞書でない要素を落とさない。
    private static func rawHistoryArray(in settings: [String: Any]) -> [Any]? {
        guard let value = settings["watched_history"] else { return [] }
        return value as? [Any]
    }

    private static func entryIndex(in settings: [String: Any], videoID: Int) -> Int? {
        historyArray(in: settings).firstIndex(where: {
            ($0["video_id"] as? NSNumber)?.intValue == videoID
        })
    }
}

/// 録画カードの進捗バーに出す「最後に再生した位置」の控え。
///
/// 割合の元は、設定同期の視聴履歴 (watched_history の
/// last_playback_position)。視聴履歴は素の KonomiTV サーバーでも
/// 同期されるため、改造版サーバーだけが出す watched_ratio が無い
/// 環境でもバーを出せる。取得は WatchedHistorySync の読み取りと
/// 同じく、開始時点の認証・同期の世代を控えて、返ってきたときに
/// 照合する。履歴への書き戻しが成功したときは、その項目だけを
/// 先に控えへ反映する (一覧へ戻ったときに、取り直しを待たず
/// バーが追いつく)。この考え方は、フォークで開発されている
/// ysnst さんの実装を参考に取り入れた。
final class WatchedHistoryProgressStore {

    static let shared = WatchedHistoryProgressStore()

    /// 控えがどの状態で取得・反映されたものか。アカウント・同期・
    /// 接続先のどれかが変わっていたら、控えは今の状態のものでは
    /// ないため使わない。
    private struct Context: Equatable {
        let authGeneration: Int
        let syncGeneration: Int
        let authConfigGeneration: Int
        let baseURLString: String?
    }

    private let lock = NSLock()
    private var context: Context?
    /// 番組 ID → 最後に再生した位置 (秒)。履歴に項目があっても
    /// 位置が取れないものは入れない (呼び出し側は従来の割合へ落ちる)。
    private var positions: [Int: Double] = [:]
    /// 取得中かどうかと、最後に取得できた時刻。取得が重なったり、
    /// 画面を開くたびに何度も取りに行ったりしないための控え。
    private var isFetching = false
    private var lastFetchedAt: Date?
    /// 控えの通し番号。書き戻しの反映があったら進め、取得の途中で
    /// 反映があった場合は、返ってきた古い内容で上書きしない。
    private var revision = 0

    private static func currentContext() -> Context {
        Context(
            authGeneration: SettingsStore.shared.authGeneration,
            syncGeneration: SettingsStore.shared.syncGeneration,
            authConfigGeneration: SettingsStore.shared.authConfigGeneration,
            baseURLString: SettingsStore.shared.baseURL?.absoluteString)
    }

    /// 進捗バーの割合 (履歴の位置 ÷ 録画の長さ)。
    /// 同期が効いていない・控えが今の状態のものでない・履歴に無い・
    /// 長さが取れないときは nil (呼び出し側は watched_ratio へ落ちる)。
    func ratio(videoID: Int, duration: Double) -> Double? {
        guard WatchedHistorySync.isEnabled,
              duration.isFinite, duration > 0 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard context == Self.currentContext(),
              let position = positions[videoID], position.isFinite else { return nil }
        // 割り算の前に端を判定し、極端な長さでも割合が範囲を出ないようにする。
        if position <= 0 { return 0 }
        if position >= duration { return 1 }
        return position / duration
    }

    /// 一覧の画面が開いたときに呼ぶ。履歴を取り直して控えを更新し、
    /// 割合が変わったら通知する。取得が既に走っているときと、
    /// 直前に取得できたときは取りに行かない。
    func refreshIfNeeded() {
        guard WatchedHistorySync.isEnabled else { return }
        lock.lock()
        if isFetching {
            lock.unlock()
            return
        }
        if let lastFetchedAt, Date().timeIntervalSince(lastFetchedAt) < 2 {
            lock.unlock()
            return
        }
        isFetching = true
        let fetchRevision = revision
        lock.unlock()
        // 読み取りの開始時点の状態を控え、応答が返ってきたときに
        // 照合する (WatchedHistorySync の読み取りと同じ理由。
        // 取得の間にアカウントや接続先が変わっていたら、その応答は
        // 今の状態のものではないため使わない)。
        let contextAtStart = Self.currentContext()
        Task {
            let settings = try? await APIClient.shared.fetchClientSettings()
            self.finishFetch(
                settings: settings, contextAtStart: contextAtStart,
                fetchRevision: fetchRevision)
        }
    }

    private func finishFetch(
        settings: [String: Any]?, contextAtStart: Context, fetchRevision: Int
    ) {
        var changed = false
        lock.lock()
        isFetching = false
        // 取得の間に書き戻しの反映があった (通し番号が進んだ) 場合は、
        // 返ってきた内容のほうが古いため使わない。取得に失敗した
        // ときも、今の控えを消さずそのままにする。
        if let settings,
           revision == fetchRevision,
           Self.currentContext() == contextAtStart {
            let parsed = Self.parsePositions(from: settings)
            if context != contextAtStart || positions != parsed {
                changed = true
            }
            context = contextAtStart
            positions = parsed
            lastFetchedAt = Date()
        }
        lock.unlock()
        if changed {
            NotificationCenter.default.post(
                name: .watchedHistoryProgressDidChange, object: nil)
        }
    }

    /// 視聴履歴への位置の書き戻しが成功した直後に呼ぶ
    /// (WatchedHistorySync から)。控えが書き戻しと同じ状態のもの
    /// なら、その項目だけ先に反映して通知する。控えがまだ無い
    /// 場合は、この書き戻しを種にして今の状態の控えとして持つ。
    func applyWrittenPosition(
        videoID: Int, position: Double, authGeneration: Int, syncGeneration: Int
    ) {
        guard position.isFinite else { return }
        var changed = false
        lock.lock()
        revision += 1
        // 書き戻しが確認した世代と今の世代が食い違う場合は、その間に
        // ログインや同期が切り替わっているため、控えへは触らない
        // (割合を出す側の照合でも、古い控えは使われない)。
        if SettingsStore.shared.authGeneration == authGeneration,
           SettingsStore.shared.syncGeneration == syncGeneration {
            let current = Self.currentContext()
            if context != current {
                context = current
                positions = [:]
            }
            if positions[videoID] != position {
                positions[videoID] = position
                changed = true
            }
        }
        lock.unlock()
        if changed {
            NotificationCenter.default.post(
                name: .watchedHistoryProgressDidChange, object: nil)
        }
    }

    /// 視聴履歴から1件外す書き戻しが成功した直後に呼ぶ
    /// (WatchedHistorySync から)。控えが今の状態のものなら、
    /// その項目だけ先に落として通知する。
    func applyRemovedEntry(videoID: Int, authGeneration: Int, syncGeneration: Int) {
        var changed = false
        lock.lock()
        revision += 1
        if SettingsStore.shared.authGeneration == authGeneration,
           SettingsStore.shared.syncGeneration == syncGeneration,
           context == Self.currentContext(),
           positions[videoID] != nil {
            positions[videoID] = nil
            changed = true
        }
        lock.unlock()
        if changed {
            NotificationCenter.default.post(
                name: .watchedHistoryProgressDidChange, object: nil)
        }
    }

    /// 利用者設定の watched_history から、番組 ID → 最後に再生した
    /// 位置を取り出す。要素ごとに形を確かめながら読むため、形の違う
    /// 要素が混ざっていても、他の番組の位置は消えない。同じ番組の
    /// 項目が複数ある場合は、updated_at の新しいほうを使う。
    private static func parsePositions(from settings: [String: Any]) -> [Int: Double] {
        var result: [Int: Double] = [:]
        var updatedAtByID: [Int: Double] = [:]
        for raw in settings["watched_history"] as? [Any] ?? [] {
            guard let entry = raw as? [String: Any],
                  let idNumber = entry["video_id"] as? NSNumber else { continue }
            let idValue = idNumber.doubleValue
            guard idValue.isFinite, idValue >= 0,
                  idValue < Double(Int.max),
                  idValue.rounded(.towardZero) == idValue else { continue }
            guard let positionNumber = entry["last_playback_position"] as? NSNumber,
                  positionNumber.doubleValue.isFinite else { continue }
            let updated = (entry["updated_at"] as? NSNumber)?.doubleValue ?? 0
            let updatedValue = updated.isFinite ? updated : 0
            let id = idNumber.intValue
            if let existing = updatedAtByID[id], existing > updatedValue { continue }
            updatedAtByID[id] = updatedValue
            result[id] = positionNumber.doubleValue
        }
        return result
    }
}
