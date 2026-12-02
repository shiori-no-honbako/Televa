import CryptoKit
import Foundation
import Security

extension Notification.Name {
    /// 表示の大きさ (SettingsStore.uiScalePercent) が変わったときの通知。
    /// タブバー (MainTabBarController) と設定画面 (SettingsViewController)
    /// が受けて、表示を新しい大きさで組み直す。
    static let uiScaleDidChange = Notification.Name("ViewerUIScaleDidChange")
}

/// 機密な値 (パスワード、アクセストークン) の保存先。端末のキーチェーンを使う。
enum KeychainStore {
    private static let service = "jp.tatsuya0902.konomitv.viewer"

    /// 保存する項目の読み取り属性。「初回のロック解除の後は読める」
    /// にする。指定しない場合の既定は「ロック解除中だけ読める」で、
    /// 音声のみの背景再生や背景ダウンロードの最中に端末がロック
    /// されると、認証の値を読めずに通信が認証なしになってしまう
    /// ため、保存時には必ずこの属性を付ける。
    private static let accessibleAttribute: Any = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    static func string(forKey key: String) -> String? {
        var query = baseQuery(forKey: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 値を保存する。nil または空文字なら削除する。
    /// 戻り値は保存できたかどうか (呼び出し側で失敗に気づけるように)。
    @discardableResult
    static func setString(_ value: String?, forKey key: String) -> Bool {
        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else {
            let status = SecItemDelete(baseQuery(forKey: key) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let query = baseQuery(forKey: key)
        let status = SecItemUpdate(query as CFDictionary, [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessibleAttribute,
        ] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = accessibleAttribute
            return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    /// バイト列のまま保存する値 (ブラウザでログインの Cookie の控え、
    /// クライアント証明書のファイルの中身) の読み出し。
    static func data(forKey key: String) -> Data? {
        var query = baseQuery(forKey: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return data
    }

    /// バイト列を保存する。nil または空なら削除する。
    /// 戻り値は保存できたかどうか。
    @discardableResult
    static func setData(_ value: Data?, forKey key: String) -> Bool {
        guard let value, !value.isEmpty else {
            let status = SecItemDelete(baseQuery(forKey: key) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let query = baseQuery(forKey: key)
        let status = SecItemUpdate(query as CFDictionary, [
            kSecValueData as String: value,
            kSecAttrAccessible as String: accessibleAttribute,
        ] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = value
            attributes[kSecAttrAccessible as String] = accessibleAttribute
            return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    /// 保存済みの項目の読み取り属性を、新しい属性へ付け直す。
    /// 属性を指定せずに保存された旧い項目は既定の「ロック解除中だけ
    /// 読める」のまま残っているため、起動時にまとめて付け直す。
    /// 値そのものは変えない。項目が無いキーや付け直しに失敗した
    /// キーはそのままにする (起動を止めない)。
    static func migrateAccessibility(forKeys keys: [String]) {
        for key in keys {
            SecItemUpdate(baseQuery(forKey: key) as CFDictionary,
                          [kSecAttrAccessible as String: accessibleAttribute] as CFDictionary)
        }
    }

    private static func baseQuery(forKey key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }
}

/// 接続先サーバーへの認証方式。「このアプリの設定」のプルダウンで選ぶ。
/// 選ばれている方式のヘッダーだけが通信に付く (serverAuthHeaders)。
enum ServerAuthMethod: String {
    case none = "none"
    case cloudflareAccess = "cloudflare_access"
    case basic = "basic"
    case digest = "digest"
    case customHeader = "custom_header"
    case browserLogin = "browser_login"
    case clientCertificate = "client_certificate"
    case urlParameter = "url_parameter"

    /// プルダウンに出す名前。
    var displayName: String {
        switch self {
        case .none: return "なし"
        case .cloudflareAccess: return "Cloudflare Access (サービストークン)"
        case .basic: return "Basic認証"
        case .digest: return "Digest認証"
        case .customHeader: return "カスタムヘッダ"
        case .browserLogin: return "ブラウザでログイン"
        case .clientCertificate: return "クライアント証明書"
        case .urlParameter: return "URLパラメータ（合言葉）"
        }
    }
}

/// 再生の対象。Web 版の設定の分け方に対応する (テレビ = 生放送、ビデオ = 録画)。
enum PlaybackMedia {
    case tv
    case video
}

/// 回線の区分。Web 版の画質の分け方 (Wi-Fi 回線時 / モバイル回線時) に対応する。
/// 再生を始めるときに NetworkMonitor で判定し、その再生の間は固定する。
enum PlaybackProfile {
    case wifi
    case cellular
}

/// 接続先などの設定を UserDefaults に保存する。
/// キーは Settings.bundle (設定アプリ側の編集画面) と共用する。
/// パスワードとアクセストークンだけはキーチェーンに置く。
final class SettingsStore {
    static let shared = SettingsStore()

    private enum Key {
        static let url = "viewer_url"
        // ログインしたときの接続先 (正規化済みの文字列)。設定アプリ
        // 側で接続先だけが書き換えられていないかの照合に使う。
        static let loginBaseURL = "viewer_login_base_url"
        static let cfClientID = "viewer_cf_client_id"
        static let cfClientSecret = "viewer_cf_client_secret"
        static let authMethod = "viewer_auth_method"
        static let basicUsername = "viewer_basic_username"
        static let digestUsername = "viewer_digest_username"
        static let clientCertificateLabel = "viewer_client_cert_label"
        static let urlParameterName = "viewer_url_parameter_name"
        static let customHeaderName1 = "viewer_custom_header_name_1"
        static let customHeaderName2 = "viewer_custom_header_name_2"
        static let quality = "viewer_quality"
        static let dataSaverMode = "viewer_data_saver_mode"
        static let username = "viewer_username"
        // 画質・再生まわりの正式な設定 (Web 版のキー名に viewer_ を付けたもの)。
        static let tvQuality = "viewer_tv_streaming_quality"
        static let tvQualityCellular = "viewer_tv_streaming_quality_cellular"
        static let tvDataSaverMode = "viewer_tv_data_saver_mode"
        static let tvDataSaverModeCellular = "viewer_tv_data_saver_mode_cellular"
        static let tv24fpsMode = "viewer_tv_24fps_mode"
        static let tv24fpsModeCellular = "viewer_tv_24fps_mode_cellular"
        static let tvLowLatencyMode = "viewer_tv_low_latency_mode"
        static let tvLowLatencyModeCellular = "viewer_tv_low_latency_mode_cellular"
        static let lastQualityProfileType = "viewer_last_quality_profile_type"
        static let videoQuality = "viewer_video_streaming_quality"
        static let videoQualityCellular = "viewer_video_streaming_quality_cellular"
        static let videoDataSaverMode = "viewer_video_data_saver_mode"
        static let videoDataSaverModeCellular = "viewer_video_data_saver_mode_cellular"
        static let video24fpsMode = "viewer_video_24fps_mode"
        static let video24fpsModeCellular = "viewer_video_24fps_mode_cellular"
        static let playbackSettingsMigrated = "viewer_playback_settings_migrated"
        // 再生まわりの正式な設定 (Web 版のキー名に viewer_ を付けたもの。
        // 回線やテレビ/ビデオでは分かれない、録画再生だけの設定)。
        static let seekBackwardSeconds = "viewer_video_seek_backward_seconds"
        static let seekForwardSeconds = "viewer_video_seek_forward_seconds"
        // スキップ送り / 戻し (送りと戻しで同じ秒数の1項目に
        // まとめたもの)。旧キーは、値の引き継ぎのために残してある。
        static let skipSeconds = "viewer_video_skip_seconds"
        static let playbackRate = "viewer_video_playback_rate"
        static let repeatPlayback = "viewer_repeat_playback"
        static let lshapedScreenCropEnabled = "viewer_lshaped_screen_crop_enabled"
        static let lshapedScreenCropZoomLevel = "viewer_lshaped_screen_crop_zoom_level"
        static let lshapedScreenCropXPosition = "viewer_lshaped_screen_crop_x_position"
        static let lshapedScreenCropYPosition = "viewer_lshaped_screen_crop_y_position"
        static let lshapedScreenCropZoomOrigin = "viewer_lshaped_screen_crop_zoom_origin"
        static let cmAutoSkip = "viewer_video_cm_auto_skip"
        static let resumeRewindSeconds = "viewer_video_resume_rewind_seconds"
        // コメント (ニコニコ実況の過去ログ) を表示するか。Web 版の
        // dplayer-danmaku-show に相当し、Web 版と同じく端末ごとに持つ。
        static let showComments = "viewer_show_comments"
        // 字幕を表示するか。Web 版プレイヤーの操作帯にある字幕の切り替えに
        // 相当し、Web 版と同じく端末ごとに持つ。
        static let showCaptions = "viewer_show_captions"
        // 設定をデバイス間で同期するか (Web 版の sync_settings に相当する
        // アプリ側の値そのもの。同期される中身ではないので端末に置く)。
        static let syncSettings = "viewer_sync_settings"
        // この端末が最後に設定を同期した時刻 (ログイン時の自動取り込みの
        // 判定に使う、端末だけの控え)。
        static let lastSyncedAt = "viewer_last_synced_at"
        // サーバーへまだ送れていない設定の変更の控え (JSON データ)。
        // アプリを終了しても未送信の変更を失わないために置く。
        // アカウントと接続先の目印と一緒に保存し、認証の秘密
        // (トークンやパスワード) は含めない。
        static let unsentSyncedSettings = "viewer_unsent_synced_settings"
        static let unsentTimeTableSettings = "viewer_unsent_timetable_settings"
        // 同期の世代 (同期のオン・オフが切り替わるたびに進む通し番号)。
        // 再起動しても戻らないよう端末に残す。未送信の控えにも一緒に
        // 記録し、復元のときに世代が合わない控えは捨てる。
        static let syncGeneration = "viewer_sync_generation"
        // 番組表の表示設定 (Web 版の利用者設定と同じ項目名に viewer_ を
        // 付けたもの)。端末内の控えで、サーバーとの同期が入っているときは
        // TimeTableSettingsStore がサーバー側の値をここへ写し、変更時は
        // ここへ書いてからサーバーへも送る。
        static let timeTableChannelWidth = "viewer_timetable_channel_width"
        static let timeTableHourHeight = "viewer_timetable_hour_height"
        static let timeTableDimShoppingPrograms = "viewer_timetable_dim_shopping_programs"
        static let timeTableReservationHighlight = "viewer_timetable_reservation_highlight"
        static let timeTableGenreColors = "viewer_timetable_genre_colors"
        // 字幕・ニコニコ実況・全般のうち、サーバーに保存される利用者設定と
        // 共通の項目 (Web 版の項目名に viewer_ を付けたもの)。端末内の控えで、
        // サーバーとの同期が入っているときは SyncedSettingsStore がサーバー側の
        // 値をここへ写し、変更時はここへ書いてからサーバーへも送る
        // (番組表の表示設定と同じ作り)。
        static let captionFont = "viewer_caption_font"
        static let alwaysBorderCaptionText = "viewer_always_border_caption_text"
        static let specifyCaptionOpacity = "viewer_specify_caption_opacity"
        static let captionOpacity = "viewer_caption_opacity"
        static let tvShowSuperimpose = "viewer_tv_show_superimpose"
        static let videoShowSuperimpose = "viewer_video_show_superimpose"
        static let commentSpeedRate = "viewer_comment_speed_rate"
        static let commentFontSize = "viewer_comment_font_size"
        static let muteBigSizeComments = "viewer_mute_big_size_comments"
        static let muteFixedComments = "viewer_mute_fixed_comments"
        static let muteColoredComments = "viewer_mute_colored_comments"
        static let muteConsecutiveSameCharactersComments = "viewer_mute_consecutive_same_characters_comments"
        static let muteCommentKeywordsNormalize = "viewer_mute_comment_keywords_normalize_alphanumeric_width_case"
        static let mutedCommentKeywords = "viewer_muted_comment_keywords"
        static let mutedNiconicoUserIDs = "viewer_muted_niconico_user_ids"
        static let pinnedChannelIDs = "viewer_pinned_channel_ids"
        static let mylist = "viewer_mylist"
        static let savedTwitterHashtags = "viewer_saved_twitter_hashtags"
        static let videoWatchedHistoryMaxCount = "viewer_video_watched_history_max_count"
        static let videoPanelActiveTab = "viewer_video_panel_active_tab"
        // コメント表示のうち、Web 版でも端末ごとに持つ項目
        // (dplayer-danmaku-unlimited / dplayer-danmaku-opacity に相当)。
        static let showCommentsUnlimited = "viewer_show_comments_unlimited"
        static let showExcitementInFullscreen = "viewer_show_excitement_in_fullscreen"
        static let commentOpacity = "viewer_comment_opacity"
        // 表示の大きさ (Web 版うち改造の ui_scale に相当)。Web 版と同じく
        // 端末ごとに持つ設定で、デバイス間同期の対象にはしない。
        static let uiScale = "viewer_ui_scale"
        // ページ切り替え時に先頭へ移動するか (録画一覧などの番号付き
        // ページ送りの、切り替え後のスクロール位置の好み)。端末ごとに
        // 持つ設定で、デバイス間同期の対象にはしない。
        static let scrollToTopOnPageChange = "viewer_scroll_to_top_on_page_change"
        // 録画ホームを表示するか (録画タブの入口の出し分け)。端末ごとに
        // 持つ設定で、デバイス間同期の対象にはしない。
        static let showRecordedHome = "viewer_show_recorded_home"
        // 再生画面のパネルのタブの出し分け (タブごと)。端末ごとに持つ
        // 設定で、デバイス間同期の対象にはしない。どれも既定は表示。
        static let panelShowSeriesTab = "viewer_panel_show_series_tab"
        static let panelShowChannelTab = "viewer_panel_show_channel_tab"
        static let panelShowCommentTab = "viewer_panel_show_comment_tab"
        static let panelShowTwitterTab = "viewer_panel_show_twitter_tab"
        // 再生画面の操作の帯に出す時計の表示範囲。端末ごとに持つ
        // 設定で、デバイス間同期の対象にはしない。既定は両方。
        static let playerClockScope = "viewer_player_clock_scope"
        // Twitter タブで最後に選んだ連携アカウントのスクリーンネーム。
        // 端末ごとに持つ控えで、デバイス間同期の対象にはしない。
        static let twitterPanelScreenName = "viewer_twitter_panel_screen_name"
        // Twitter タブで最後に選んだアカウントの識別子
        // ("Twitter-{id}" / "Bluesky-{id}" / "Linked-{id}")。
        // 本家の selected_twitter_panel_account と同じ考え方で、
        // 端末ごとに持つ控えにする。上のスクリーンネームの控えは
        // 引き継ぎ用に残す。
        static let twitterPanelAccountKey = "viewer_twitter_panel_account_key"
        // 紐付けアカウントごとの送信先の控え。"Linked-{id}" をキーに
        // "both" / "twitter" / "bluesky" のどれかを入れる
        // (本家の twitter_panel_post_targets と同じ考え方)。
        static let twitterPanelPostTargets = "viewer_twitter_panel_post_targets"
        // 拡張オプションの区分の解放状態と、機能ごとのトグル。
        // どれも端末ごとに持つ設定で、デバイス間同期の対象にはしない。
        // customizedFeaturesEnabled は旧まとめトグルの値で、個別トグルへ
        // 引き継いだあとは読み書きしない (切り戻し用に残す)。
        static let customizedFeaturesEnabled = "viewer_customized_features_enabled"
        static let customizedFeaturesUnlocked = "viewer_customized_features_unlocked"
        static let customizedProtectionEnabled = "viewer_customized_protection_enabled"
        static let customizedTrashEnabled = "viewer_customized_trash_enabled"
        static let customizedEpisodesEnabled = "viewer_customized_episodes_enabled"
        static let customizedBookmarksScenesEnabled = "viewer_customized_bookmarks_scenes_enabled"
        static let customizedRecordingResultsEnabled = "viewer_customized_recording_results_enabled"
        static let customizedTunerInUseEnabled = "viewer_customized_tuner_in_use_enabled"
        static let customizedOfflineEnabled = "viewer_customized_offline_enabled"
        static let customizedFeaturesSplitDone = "viewer_customized_features_split_done"
        // 追加タブ (シリーズ・Twitter) の段階的な公開のための解放状態。
        // 端末ごとに持つ状態で、デバイス間同期の対象にはしない。
        static let extraPanelTabsUnlocked = "viewer_extra_panel_tabs_unlocked"
        // 合言葉側の「本家サーバーの環境を再現」トグル。端末ごとに
        // 持つ設定で、デバイス間同期の対象にはしない。既定はオフ。
        static let upstreamServerPlaybackEnabled = "viewer_upstream_server_playback_enabled"
        // データ放送の設定 (Web 版の設定 → データ放送の項目)。Web 版でも
        // どれもデバイス間同期の対象外 (端末ごとに持つ) のため、
        // こちらも端末にだけ置く。
        static let dataBroadcastingEnabled = "viewer_data_broadcasting_enabled"
        static let dataBroadcastingInternetEnabled = "viewer_data_broadcasting_internet_enabled"
        static let dataBroadcastingZipCode = "viewer_data_broadcasting_zip_code"
        static let dataBroadcastingPrefecture = "viewer_data_broadcasting_prefecture"
        // データ放送の保存データ (NVRAM) のアプリ側の控え。データ放送の
        // 画面 (WebView) の中の保存領域がアプリの再起動をまたいで残る
        // 保証が無いため、つなぎ (bml-main.js) が読み書きを写してきて、
        // ここに控える。キーが無い = まだ控えが無い (初回は画面側の
        // 保存領域から吸い上げる)。
        static let dataBroadcastingNvram = "viewer_data_broadcasting_nvram"
    }

    private enum KeychainKey {
        static let cfClientSecret = "cf_access_client_secret"
        static let password = "konomi_password"
        static let accessToken = "konomi_access_token"
        static let basicPassword = "basic_auth_password"
        static let digestPassword = "digest_auth_password"
        static let browserLoginCookies = "browser_login_cookies"
        static let clientCertificateP12 = "client_certificate_p12"
        static let clientCertificatePassphrase = "client_certificate_passphrase"
        static let customHeaderValue1 = "custom_header_value_1"
        static let customHeaderValue2 = "custom_header_value_2"
        static let urlParameterValue = "url_parameter_value"
    }

    private let defaults = UserDefaults.standard

    /// キーチェーンの文字列の控え (メモリ上)。isLoggedIn や
    /// 通信ごとの認証ヘッダーの組み立てなど、読むたびに
    /// SecItemCopyMatching を呼ぶのは重いため、最初に読んだ値を
    /// 控え、書き込むときに控えも合わせる。バイト列のまま保存
    /// する値 (Cookie・証明書) は対象外。
    private var keychainStringCache: [String: String] = [:]
    private let keychainCacheLock = NSLock()

    private func keychainString(forKey key: String) -> String {
        keychainCacheLock.lock()
        if let cached = keychainStringCache[key] {
            keychainCacheLock.unlock()
            return cached
        }
        keychainCacheLock.unlock()
        let value = KeychainStore.string(forKey: key) ?? ""
        keychainCacheLock.lock()
        keychainStringCache[key] = value
        keychainCacheLock.unlock()
        return value
    }

    private func setKeychainString(_ value: String, forKey key: String) {
        KeychainStore.setString(value, forKey: key)
        keychainCacheLock.lock()
        keychainStringCache[key] = value
        keychainCacheLock.unlock()
    }

    /// 保存領域の変化の受け手の控え (手放すと受け手が外れてしまうため)。
    private var defaultsChangeObserver: NSObjectProtocol?

    private init() {
        migratePlaybackSettingsIfNeeded()
        migrateCustomizedFeaturesIfNeeded()
        migrateCFClientSecretToKeychainIfNeeded()
        migrateKeychainAccessibility()
        // ログインのパスワードは保存しない方針にしたため、
        // 旧い版で保存されたものが残っていたら消す。
        deleteStoredLoginPassword()
        // iOS の「設定」アプリ (Settings.bundle) から接続先が
        // 書き換えられた場合に備え、保存領域の変化を受ける。
        // アプリの中での書き換えでも届くが、照合側はログイン時の
        // 接続先と実際に食い違うときだけ効くため、そのままでよい。
        defaultsChangeObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults, queue: .main
        ) { [weak self] _ in
            self?.invalidateLoginIfConnectionChanged()
        }
    }

    /// キーチェーンに保存済みの項目の読み取り属性を付け直す。
    /// 属性を指定せずに保存された旧い項目は、既定の「ロック解除中
    /// だけ読める」のままで、ロック中の背景再生・背景ダウンロード
    /// で認証の値を読めなかった。値そのものは変えず、属性だけを
    /// 新しい形 (初回のロック解除後は読める) に揃える。付け直しは
    /// 起動のたびに行っても結果は変わらない (冪等)。
    /// 保存済みのログインのパスワードを消す (パスワードは
    /// 保存しない方針のため。キーは、消すためだけに残す)。
    private func deleteStoredLoginPassword() {
        KeychainStore.setString(nil, forKey: KeychainKey.password)
    }

    private func migrateKeychainAccessibility() {
        KeychainStore.migrateAccessibility(forKeys: [
            KeychainKey.cfClientSecret,
            KeychainKey.accessToken,
            KeychainKey.basicPassword,
            KeychainKey.digestPassword,
            KeychainKey.browserLoginCookies,
            KeychainKey.clientCertificateP12,
            KeychainKey.clientCertificatePassphrase,
            KeychainKey.customHeaderValue1,
            KeychainKey.customHeaderValue2,
            KeychainKey.urlParameterValue,
        ])
    }

    /// Cloudflare Access の秘密の値を、通常の保存領域から
    /// キーチェーンへ移す。旧版で保存された値と、設定アプリ側で
    /// 書き込まれた値のどちらも、値が通常の保存領域に残っていれば
    /// そのまま引き継ぐ (利用者が入れ直す必要は無い)。移した後は
    /// 通常の保存領域からは消す。空文字が入っていた場合は
    /// 「消した」という意味として受け取り、キーチェーン側も消す。
    private func migrateCFClientSecretToKeychainIfNeeded() {
        guard let legacy = defaults.object(forKey: Key.cfClientSecret) as? String else {
            return
        }
        setKeychainString(legacy, forKey: KeychainKey.cfClientSecret)
        defaults.removeObject(forKey: Key.cfClientSecret)
    }

    /// 旧まとめトグルから、機能ごとの個別トグルへの引き継ぎ。
    /// 初回だけ行う。まとめトグルをオンにして
    /// 使ってきた端末では、個別トグルが全部オンの状態で引き継がれる
    /// (設定が消えたように見せないため)。旧キーは切り戻し用に残す。
    private func migrateCustomizedFeaturesIfNeeded() {
        guard !defaults.bool(forKey: Key.customizedFeaturesSplitDone) else { return }
        let wasEnabled = defaults.bool(forKey: Key.customizedFeaturesEnabled)
        defaults.set(wasEnabled, forKey: Key.customizedProtectionEnabled)
        defaults.set(wasEnabled, forKey: Key.customizedTrashEnabled)
        defaults.set(wasEnabled, forKey: Key.customizedEpisodesEnabled)
        defaults.set(wasEnabled, forKey: Key.customizedBookmarksScenesEnabled)
        defaults.set(wasEnabled, forKey: Key.customizedRecordingResultsEnabled)
        defaults.set(wasEnabled, forKey: Key.customizedTunerInUseEnabled)
        defaults.set(true, forKey: Key.customizedFeaturesSplitDone)
    }

    /// 旧「既定の画質」と旧通信節約トグル (仮版) から、正式な画質設定への引き継ぎ。
    /// 初回だけ行う。旧キーは切り戻し用に当面残す (読み書きはしなくなる)。
    /// - 旧「既定の画質」は、テレビ/ビデオの Wi-Fi 回線時の初期値にする
    ///   (Web 版の既定 1080p に寄せて勝手に上げることはしない)。
    /// - モバイル回線時の画質は Web 版の既定 (480p) から始める。
    /// - 旧通信節約トグルの値は、4つの通信節約すべてにそのまま写す
    ///   (オンにして使ってきた人の設定を移行で変えないため)。
    /// - 24fps は Web 版の既定どおりオフ (キーを作らず、読み取り側の既定で受ける)。
    private func migratePlaybackSettingsIfNeeded() {
        guard !defaults.bool(forKey: Key.playbackSettingsMigrated) else { return }
        let legacyQuality = quality
        let legacyDataSaver = dataSaverMode
        defaults.set(legacyQuality, forKey: Key.tvQuality)
        defaults.set(legacyQuality, forKey: Key.videoQuality)
        defaults.set("480p", forKey: Key.tvQualityCellular)
        defaults.set("480p", forKey: Key.videoQualityCellular)
        for key in [Key.tvDataSaverMode, Key.tvDataSaverModeCellular,
                    Key.videoDataSaverMode, Key.videoDataSaverModeCellular] {
            defaults.set(legacyDataSaver, forKey: key)
        }
        defaults.set(true, forKey: Key.playbackSettingsMigrated)
    }

    /// 選べる画質 (サーバー側の画質名)。
    /// 一覧に出すのは通常版 (H.264) のみ。H.265 / HEVC 版は、通信節約モードが
    /// オンのときに apiQuality(base:media:profile:) が裏で名前の末尾に
    /// "-hevc" を付けて要求する (サーバー側には全画質に HEVC 版がある)。
    static let qualities = ["1080p-60fps", "1080p", "810p", "720p", "540p", "480p", "360p", "240p"]
    static let defaultQuality = "720p"

    /// 画質の選択肢に出すデータ量と平均ビットレート (本家 Web 版の設定画面
    /// (Quality.vue の QUALITY_H264 / QUALITY_H265) の固定文字列そのまま)。
    /// 本家では計算式ではなく画質ごとに固定で持たれている値で、表示上の
    /// Mbps から GB/h を単純計算した値とはわずかにずれるものもあるため、
    /// ここでも文字列をそのまま写す。通信節約モード (H.265 / HEVC) の
    /// 有無で表が切り替わり、24fps モードは本家でも表示に影響しない。
    private static let qualityDataH264: [String: String] = [
        "1080p-60fps": "約4.50GB/h / 平均10.0Mbps",
        "1080p": "約4.50GB/h / 平均10.0Mbps",
        "810p": "約2.62GB/h / 平均5.8Mbps",
        "720p": "約2.18GB/h / 平均4.9Mbps",
        "540p": "約1.52GB/h / 平均3.4Mbps",
        "480p": "約1.06GB/h / 平均2.3Mbps",
        "360p": "約0.60GB/h / 平均1.3Mbps",
        "240p": "約0.35GB/h / 平均0.8Mbps",
    ]
    private static let qualityDataH265: [String: String] = [
        "1080p-60fps": "約1.80GB/h / 平均4.0Mbps",
        "1080p": "約1.37GB/h / 平均3.0Mbps",
        "810p": "約1.05GB/h / 平均2.3Mbps",
        "720p": "約0.82GB/h / 平均1.8Mbps",
        "540p": "約0.53GB/h / 平均1.2Mbps",
        "480p": "約0.46GB/h / 平均1.0Mbps",
        "360p": "約0.30GB/h / 平均0.7Mbps",
        "240p": "約0.20GB/h / 平均0.4Mbps",
    ]

    /// 画質の選択肢の表示名。本家 Web 版の設定画面と同じ
    /// 「480p (約0.46GB/h / 平均1.0Mbps)」の形で、1080p-60fps だけは
    /// 本家と同じく「1080p (60fps)」と出す。qualities に無い名前は
    /// そのまま返す。
    static func qualityDisplayName(_ base: String, dataSaverMode: Bool) -> String {
        let table = dataSaverMode ? qualityDataH265 : qualityDataH264
        guard let data = table[base] else { return base }
        let name = base == "1080p-60fps" ? "1080p (60fps)" : base
        return "\(name) (\(data))"
    }
    /// 音声のみ再生のときに使う最小画質 (映像も一緒に来るが一番軽い)。
    static let audioOnlyQuality = "240p"

    var rawURLString: String {
        get { defaults.string(forKey: Key.url) ?? "" }
        set {
            let oldValue = defaults.string(forKey: Key.url) ?? ""
            defaults.set(newValue, forKey: Key.url)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    var cfClientID: String {
        get { defaults.string(forKey: Key.cfClientID) ?? "" }
        set {
            let oldValue = defaults.string(forKey: Key.cfClientID) ?? ""
            defaults.set(newValue, forKey: Key.cfClientID)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    /// Cloudflare Access の秘密の値。他の合言葉と同じく
    /// キーチェーンに保存する (通常の保存領域には置かない)。
    /// 設定アプリ側で書き込まれた値が残っていたら、読む前に
    /// キーチェーンへ移してから返す (引き継ぎ)。
    var cfClientSecret: String {
        get {
            migrateCFClientSecretToKeychainIfNeeded()
            return keychainString(forKey: KeychainKey.cfClientSecret)
        }
        set {
            let oldValue = keychainString(forKey: KeychainKey.cfClientSecret)
            setKeychainString(newValue, forKey: KeychainKey.cfClientSecret)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    /// 旧「既定の画質」(仮版までの単一の画質設定)。正式な設定への引き継ぎ元
    /// としてだけ残し、実際の再生では streamingQuality(media:profile:) を使う。
    var quality: String {
        get {
            let q = defaults.string(forKey: Key.quality) ?? ""
            return Self.qualities.contains(q) ? q : Self.defaultQuality
        }
        set { defaults.set(newValue, forKey: Key.quality) }
    }

    /// 通信節約モード。オンのときは H.265 / HEVC の画質で受ける。
    /// Web 版でも端末ごとに持つ設定 (デバイス間同期の対象外) なので、
    /// このアプリでも端末ローカルに保存する。既定はオフ。
    /// これは仮版の単一トグルの保存先で、正式な設定への引き継ぎ元としてだけ残す。
    /// 実際の再生では下の区分ごとの設定 (dataSaverMode(media:profile:)) を使う。
    var dataSaverMode: Bool {
        get { defaults.bool(forKey: Key.dataSaverMode) }
        set { defaults.set(newValue, forKey: Key.dataSaverMode) }
    }

    // MARK: - 画質まわりの正式な設定 (テレビ/ビデオ × Wi-Fi/モバイル回線)

    private func qualityKey(media: PlaybackMedia, profile: PlaybackProfile) -> String {
        switch (media, profile) {
        case (.tv, .wifi): return Key.tvQuality
        case (.tv, .cellular): return Key.tvQualityCellular
        case (.video, .wifi): return Key.videoQuality
        case (.video, .cellular): return Key.videoQualityCellular
        }
    }

    private func dataSaverKey(media: PlaybackMedia, profile: PlaybackProfile) -> String {
        switch (media, profile) {
        case (.tv, .wifi): return Key.tvDataSaverMode
        case (.tv, .cellular): return Key.tvDataSaverModeCellular
        case (.video, .wifi): return Key.videoDataSaverMode
        case (.video, .cellular): return Key.videoDataSaverModeCellular
        }
    }

    private func lowLatencyKey(profile: PlaybackProfile) -> String {
        // 低遅延はテレビ (生放送) だけの項目 (ビデオ側には無い)。
        profile == .cellular ? Key.tvLowLatencyModeCellular : Key.tvLowLatencyMode
    }

    private func fps24Key(media: PlaybackMedia, profile: PlaybackProfile) -> String {
        switch (media, profile) {
        case (.tv, .wifi): return Key.tv24fpsMode
        case (.tv, .cellular): return Key.tv24fpsModeCellular
        case (.video, .wifi): return Key.video24fpsMode
        case (.video, .cellular): return Key.video24fpsModeCellular
        }
    }

    /// 区分ごとの画質 (サーバー側の画質名)。値が無い・不正なときの受け値は、
    /// Wi-Fi 回線時はアプリの既定画質、モバイル回線時は Web 版の既定 (480p)。
    func streamingQuality(media: PlaybackMedia, profile: PlaybackProfile) -> String {
        let q = defaults.string(forKey: qualityKey(media: media, profile: profile)) ?? ""
        if Self.qualities.contains(q) { return q }
        return profile == .cellular ? "480p" : Self.defaultQuality
    }

    func setStreamingQuality(_ value: String, media: PlaybackMedia, profile: PlaybackProfile) {
        defaults.set(value, forKey: qualityKey(media: media, profile: profile))
    }

    /// 区分ごとの通信節約モード。オンのときは H.265 / HEVC の画質で受ける。
    func dataSaverMode(media: PlaybackMedia, profile: PlaybackProfile) -> Bool {
        defaults.bool(forKey: dataSaverKey(media: media, profile: profile))
    }

    func setDataSaverMode(_ value: Bool, media: PlaybackMedia, profile: PlaybackProfile) {
        defaults.set(value, forKey: dataSaverKey(media: media, profile: profile))
    }

    /// 区分ごとの 24fps 化。オンのときは映像を 24fps 化して受ける。
    func fps24Mode(media: PlaybackMedia, profile: PlaybackProfile) -> Bool {
        defaults.bool(forKey: fps24Key(media: media, profile: profile))
    }

    func setFps24Mode(_ value: Bool, media: PlaybackMedia, profile: PlaybackProfile) {
        defaults.set(value, forKey: fps24Key(media: media, profile: profile))
    }

    /// テレビ (生放送) の低遅延。オンのときは受け取りの溜めを減らして、
    /// 放送との遅れを小さくする。既定値は Web 版と同じで、Wi-Fi 回線時は
    /// オン、モバイル回線時はオフ (キーが無いときはその値で受ける)。
    func lowLatencyMode(profile: PlaybackProfile) -> Bool {
        let key = lowLatencyKey(profile: profile)
        guard defaults.object(forKey: key) != nil else {
            return profile == .wifi
        }
        return defaults.bool(forKey: key)
    }

    func setLowLatencyMode(_ value: Bool, profile: PlaybackProfile) {
        defaults.set(value, forKey: lowLatencyKey(profile: profile))
    }

    /// 最後に手動で切り替えた画質の区分 (Web 版の last_quality_profile_type)。
    /// 保存する値は Web 版と同じ文字列 ('Wi-Fi' / 'Cellular') で、未指定は
    /// キー自体が無い状態 (nil)。書き込まれるのは、再生画面でプロファイルを
    /// 手で切り替えた瞬間だけ (画質の変更では書かない)。
    var lastQualityProfileType: PlaybackProfile? {
        get {
            switch defaults.string(forKey: Key.lastQualityProfileType) {
            case "Wi-Fi": return .wifi
            case "Cellular": return .cellular
            default: return nil
            }
        }
        set {
            switch newValue {
            case .wifi:
                defaults.set("Wi-Fi", forKey: Key.lastQualityProfileType)
            case .cellular:
                defaults.set("Cellular", forKey: Key.lastQualityProfileType)
            case nil:
                defaults.removeObject(forKey: Key.lastQualityProfileType)
            }
        }
    }

    /// 再生を始めるときに使う回線の区分を決める。優先順位は Web 版の
    /// プレイヤー作成時と同じで、手動切り替えの記憶 (lastQualityProfileType)
    /// があればそれを優先し、無ければ現在の回線から決める。
    /// (Web 版にはこの上に「同じ視聴画面の中での手動変更」がもう一段あるが、
    /// アプリでは再生画面がその単位なので、画面が持つ区分がそれにあたる。)
    func initialPlaybackProfile() -> PlaybackProfile {
        if let last = lastQualityProfileType { return last }
        return NetworkMonitor.shared.currentProfile
    }

    /// サーバーへ実際に渡す画質名を組み立てる。末尾の付け方と順番は Web 版と同じ:
    /// 画質名 → 通信節約がオンなら "-hevc" → 24fps がオンなら "-24fps"。
    /// ただし 1080p-60fps のときは 60fps を優先して "-24fps" を付けない
    /// (サーバー側でも同じ扱いで無効化される)。HEVC 10bit ("-10bit") は付けない。
    /// 対象は qualities にある画質だけ (それ以外はそのまま返す)。
    func apiQuality(base: String, media: PlaybackMedia, profile: PlaybackProfile) -> String {
        guard Self.qualities.contains(base) else { return base }
        var name = base
        if dataSaverMode(media: media, profile: profile) {
            name += "-hevc"
        }
        if fps24Mode(media: media, profile: profile), base != "1080p-60fps" {
            name += "-24fps"
        }
        return name
    }

    // MARK: - 再生まわりの正式な設定 (録画再生だけ・回線では分かれない)

    /// スキップ送り / 戻しの選択肢と既定値。以前は送りと戻しで
    /// 別の項目だったが、YouTube と同じ形 (ダブルタップシーク) に
    /// 合わせて、送りと戻しで同じ秒数を使う1項目にまとめた。
    /// 映像のダブルタップシークと、音声モードの ±秒数ボタンが、
    /// 両方向ともこの秒数で動く。
    static let skipChoices = [5, 10, 15, 20, 30, 60]
    static let defaultSkipSeconds = 10
    /// 再生速度の選択肢 (設定の「全般」のメニュー用)。Web 版 (改造) と同じ。
    static let playbackRateChoices: [Double] = [0.75, 1, 1.25, 1.5, 1.75, 2]
    static let defaultPlaybackRate = 1.0
    /// 再生速度の範囲と刻み。再生画面の速度カードが、この範囲を
    /// この刻みで選べる。範囲は、AVPlayer 経路 (HLS) と VLCKit
    /// 経路の両方で再生が続く範囲に収めてある (下限は AVPlayer の
    /// 低速再生の下限、上限は速度カードのプリセットの最大値)。
    static let playbackRateRange: ClosedRange<Double> = 0.5...3.0
    static let playbackRateStep = 0.05
    /// 速度カードのプリセット。
    static let playbackRatePresets: [Double] = [1.0, 1.25, 1.5, 2.0, 3.0]
    /// 再開時の巻き戻し秒数の選択肢と既定値。改造側の仕様確認済み。
    static let resumeRewindChoices = [0, 5, 10, 15, 30]
    static let defaultResumeRewindSeconds = 10

    /// スキップ送り / 戻しの秒数。
    /// 新しいキーが未保存の間は、旧「スキップ秒数 (戻し)」の
    /// 保存値を引き継ぐ (戻しの旧選択肢 5/10/15/30 は、新しい
    /// 選択肢にすべて含まれるため、そのまま使える)。
    var skipSeconds: Int {
        get {
            let value = defaults.integer(forKey: Key.skipSeconds)
            if Self.skipChoices.contains(value) { return value }
            let legacy = defaults.integer(forKey: Key.seekBackwardSeconds)
            if Self.skipChoices.contains(legacy) { return legacy }
            return Self.defaultSkipSeconds
        }
        set { defaults.set(newValue, forKey: Key.skipSeconds) }
    }

    /// 録画再生の再生速度 (前回の速度の記憶を兼ねる)。
    /// 再生を始めるときはこの速度で始め、再生中に変えたらその場でここへ書き戻す
    /// (Web 版 (改造) の効き方と同じ)。
    /// 保存値の判定は、速度カードで細かく選んだ値もそのまま
    /// 残せるよう、範囲と刻みで行う (従来の選択肢の値も、範囲と
    /// 刻みに合うため、そのまま引き継がれる)。
    var playbackRate: Double {
        get {
            let value = defaults.double(forKey: Key.playbackRate)
            return Self.snapPlaybackRate(value) ?? Self.defaultPlaybackRate
        }
        set { defaults.set(newValue, forKey: Key.playbackRate) }
    }

    /// 速度の値を、範囲内かつ刻みに合う値へ丸める。範囲外や
    /// 有限でない値は nil (保存値として扱わない)。
    static func snapPlaybackRate(_ value: Double) -> Double? {
        guard value.isFinite, playbackRateRange.contains(value) else { return nil }
        let snapped = (value / playbackRateStep).rounded() * playbackRateStep
        // 浮動小数の誤差を消すため、小数第2位までで丸める。
        return (snapped * 100).rounded() / 100
    }

    /// リピート再生 (録画再生の設定パネルのトグル)。オンのときは、
    /// 録画の終わりで先頭から再生し直す (Web 版プレイヤーの設定と
    /// 同じ置き方)。端末だけに保存し、同期の対象にしない。既定はオフ。
    var repeatPlayback: Bool {
        get { defaults.bool(forKey: Key.repeatPlayback) }
        set { defaults.set(newValue, forKey: Key.repeatPlayback) }
    }

    // MARK: - L字画面のクロップ (端末ごとの設定)

    /// L字画面のクロップ一式 (Web 版の lshaped_screen_crop_*)。
    /// Web 版ではこの5項目は同期の対象から外され (Web 版の
    /// 設定まわりで「同期無効」と明記)、端末ごとに持つ決まりの
    /// ため、こちらも端末だけに保存し、同期の対象にしない。
    /// 項目名・既定値 (無効・拡大率 100%・座標 0・起点は右下)・
    /// 範囲の丸めは Web 版と同一。

    /// L字画面のクロップを有効にするか。既定はオフ。
    var lshapedScreenCropEnabled: Bool {
        get { defaults.bool(forKey: Key.lshapedScreenCropEnabled) }
        set { defaults.set(newValue, forKey: Key.lshapedScreenCropEnabled) }
    }

    /// L字画面のクロップの拡大率 (%)。既定は 100 (キーが無いときは
    /// 100 で受ける)。読み取り時は 100〜200 へ丸める。
    var lshapedScreenCropZoomLevel: Int {
        get {
            guard defaults.object(forKey: Key.lshapedScreenCropZoomLevel) != nil else {
                return 100
            }
            return min(200, max(100, defaults.integer(forKey: Key.lshapedScreenCropZoomLevel)))
        }
        set { defaults.set(newValue, forKey: Key.lshapedScreenCropZoomLevel) }
    }

    /// L字画面のクロップのX座標 (%)。既定は 0。読み取り時は
    /// 0〜100 へ丸める。
    var lshapedScreenCropXPosition: Int {
        get { min(100, max(0, defaults.integer(forKey: Key.lshapedScreenCropXPosition))) }
        set { defaults.set(newValue, forKey: Key.lshapedScreenCropXPosition) }
    }

    /// L字画面のクロップのY座標 (%)。既定は 0。読み取り時は
    /// 0〜100 へ丸める。
    var lshapedScreenCropYPosition: Int {
        get { min(100, max(0, defaults.integer(forKey: Key.lshapedScreenCropYPosition))) }
        set { defaults.set(newValue, forKey: Key.lshapedScreenCropYPosition) }
    }

    /// L字画面のクロップの拡大起点 (型付き)。値が壊れていたら
    /// 本家の既定 (右下) に倒す。
    var lshapedScreenCropZoomOrigin: LShapedScreenCropZoomOrigin {
        get {
            guard let raw = defaults.string(forKey: Key.lshapedScreenCropZoomOrigin),
                  let origin = LShapedScreenCropZoomOrigin(rawValue: raw)
            else { return .bottomRight }
            return origin
        }
        set { defaults.set(newValue.rawValue, forKey: Key.lshapedScreenCropZoomOrigin) }
    }

    /// L字画面のクロップ一式 (表示と撮影で使う形)。読み書きとも、
    /// 個別の項目との間でそのまま写す。
    var lshapedScreenCrop: LShapedScreenCropValues {
        get {
            LShapedScreenCropValues(
                enabled: lshapedScreenCropEnabled,
                zoomLevel: lshapedScreenCropZoomLevel,
                xPosition: lshapedScreenCropXPosition,
                yPosition: lshapedScreenCropYPosition,
                zoomOrigin: lshapedScreenCropZoomOrigin)
        }
        set {
            lshapedScreenCropEnabled = newValue.enabled
            lshapedScreenCropZoomLevel = newValue.zoomLevel
            lshapedScreenCropXPosition = newValue.xPosition
            lshapedScreenCropYPosition = newValue.yPosition
            lshapedScreenCropZoomOrigin = newValue.zoomOrigin
        }
    }

    /// 再生速度の表示文 ("1倍" / "1.25倍" など)。
    static func playbackRateText(_ rate: Double) -> String {
        if rate == rate.rounded() {
            return "\(Int(rate))倍"
        }
        return "\(rate)倍"
    }

    /// CM自動スキップ。オンのとき、録画の再生中に CM 区間の開始を跨ぐと
    /// 自動で区間の終わりまで飛ばす。既定はオフ (改造側の仕様確認済み)。
    var cmAutoSkip: Bool {
        get { defaults.bool(forKey: Key.cmAutoSkip) }
        set { defaults.set(newValue, forKey: Key.cmAutoSkip) }
    }

    /// 再開時の巻き戻し秒数。前回見た位置から再開するとき、この秒数だけ
    /// 戻してから始める。0秒も正規の選択肢なので、未設定 (既定値で受ける)
    /// とはキーの有無で区別する。
    var resumeRewindSeconds: Int {
        get {
            guard defaults.object(forKey: Key.resumeRewindSeconds) != nil else {
                return Self.defaultResumeRewindSeconds
            }
            let value = defaults.integer(forKey: Key.resumeRewindSeconds)
            return Self.resumeRewindChoices.contains(value) ? value : Self.defaultResumeRewindSeconds
        }
        set { defaults.set(newValue, forKey: Key.resumeRewindSeconds) }
    }

    /// 録画再生でコメント (ニコニコ実況の過去ログ) を表示するか
    /// (Web 版の dplayer-danmaku-show に相当)。既定は Web 版と同じオン
    /// (キーが無いときはオンで受ける)。
    var showComments: Bool {
        get {
            guard defaults.object(forKey: Key.showComments) != nil else { return true }
            return defaults.bool(forKey: Key.showComments)
        }
        set { defaults.set(newValue, forKey: Key.showComments) }
    }

    /// 録画再生の全画面でも、シークバーの上に盛り上がりの波形を
    /// 出すか。設定の「ニコニコ実況」の表示の項目に置く専用スイッチで
    /// 切り替える。端末だけに保存し、同期の対象にしない。既定はオン
    /// (キーが無いときはオンで受ける)。
    var showExcitementInFullscreen: Bool {
        get {
            guard defaults.object(forKey: Key.showExcitementInFullscreen) != nil else { return true }
            return defaults.bool(forKey: Key.showExcitementInFullscreen)
        }
        set { defaults.set(newValue, forKey: Key.showExcitementInFullscreen) }
    }

    /// 録画再生で字幕を表示するか (Web 版プレイヤーの字幕の切り替えに相当)。
    /// Web 版では字幕は最初から出るのが既定のため、こちらも既定はオン
    /// (キーが無いときはオンで受ける)。
    var showCaptions: Bool {
        get {
            guard defaults.object(forKey: Key.showCaptions) != nil else { return true }
            return defaults.bool(forKey: Key.showCaptions)
        }
        set { defaults.set(newValue, forKey: Key.showCaptions) }
    }

    /// 設定をデバイス間で同期する (Web 版の sync_settings に相当)。
    /// オンで、サーバーに保存されている利用者設定 (視聴履歴など) を
    /// 取得・書き戻しして Web 版など他の端末と共通にする。
    /// 既定は Web 版と同じオフ (キーが無いときはオフで受ける)。
    /// 値が変わったら同期の世代も進める。同期を切った時点で、
    /// 送信待ちに残っている変更は世代が古くなるため送られなく
    /// なり、入れ直しても前の待ち分は復活しない。
    var syncSettings: Bool {
        get { defaults.bool(forKey: Key.syncSettings) }
        set {
            let oldValue = defaults.bool(forKey: Key.syncSettings)
            defaults.set(newValue, forKey: Key.syncSettings)
            if newValue != oldValue {
                syncGeneration += 1
                if !newValue {
                    // 同期を切った時点で、端末に残っている未送信の
                    // 控えもその場で消す (アプリがこのまま終了しても、
                    // 切ったはずの変更が残らないようにするため)。
                    unsentSyncedSettingsData = nil
                    unsentTimeTableSettingsData = nil
                }
            }
        }
    }

    /// 同期の世代。同期のオン・オフが切り替わるたびに進む。
    /// 設定の保存は、変更が起きた時点の世代を控えて持ち、実行時に
    /// 世代が変わっていたら、その保存は打ち切る (同期を切った後に
    /// 待ち行列に残っていた変更が送られてしまうのを防ぐ)。
    /// 再起動で 0 に戻ると、端末に残した未送信の控えの世代と
    /// 照合できなくなるため、世代そのものも端末に残す。
    private(set) var syncGeneration: Int {
        get { defaults.integer(forKey: Key.syncGeneration) }
        set { defaults.set(newValue, forKey: Key.syncGeneration) }
    }

    /// この端末が最後にサーバーと設定を同期した時刻 (UNIX 秒)。
    /// サーバーへ利用者設定を送れたときと、サーバーから取り込んだときに
    /// 更新される。0 のままなら、この端末ではまだ一度も同期していない
    /// という意味になる (Web 版の端末側の last_synced_at と同じ物差しで、
    /// ログイン時の自動取り込みの判定に使う)。端末だけに置く値で、
    /// サーバーへ送る利用者設定の中身ではない。
    var lastSyncedAt: Double {
        get { defaults.double(forKey: Key.lastSyncedAt) }
        set { defaults.set(newValue, forKey: Key.lastSyncedAt) }
    }

    /// サーバーへまだ送れていない共通設定の変更の控え (JSON データ)。
    /// 中身の組み立てと解釈は SyncedSettingsStore 側で行う。
    var unsentSyncedSettingsData: Data? {
        get { defaults.data(forKey: Key.unsentSyncedSettings) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Key.unsentSyncedSettings)
            } else {
                defaults.removeObject(forKey: Key.unsentSyncedSettings)
            }
        }
    }

    /// サーバーへまだ送れていない番組表の表示設定の変更の控え
    /// (JSON データ)。中身の組み立てと解釈は TimeTableSettingsStore
    /// 側で行う。
    var unsentTimeTableSettingsData: Data? {
        get { defaults.data(forKey: Key.unsentTimeTableSettings) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Key.unsentTimeTableSettings)
            } else {
                defaults.removeObject(forKey: Key.unsentTimeTableSettings)
            }
        }
    }

    /// 未送信の変更の控えが、どのアカウント・接続先のものかを示す目印。
    /// 接続先とユーザー名の組み合わせで、認証の秘密は含めない。
    /// 取り違えを防ぐため、控えの保存・復元の照合に使う。
    var unsentSettingsIdentity: String {
        Self.normalizeURLString(rawURLString) + "\n" + username
    }

    // MARK: - 番組表の表示設定 (端末内の控え)

    /// 番組表の表示幅・密度の選択肢 (Web 版の値の形そのまま)。
    static let timeTableSizeOptions = ["Wide", "Normal", "Narrow"]

    /// 各チャンネルの表示幅 (Web 版の timetable_channel_width)。
    /// 値が無い・不正なときは Web 版の既定 (標準) で受ける。
    var timeTableChannelWidth: String {
        get {
            let value = defaults.string(forKey: Key.timeTableChannelWidth) ?? ""
            return Self.timeTableSizeOptions.contains(value) ? value : "Normal"
        }
        set { defaults.set(newValue, forKey: Key.timeTableChannelWidth) }
    }

    /// 時間軸の表示密度 (Web 版の timetable_hour_height)。既定は標準。
    var timeTableHourHeight: String {
        get {
            let value = defaults.string(forKey: Key.timeTableHourHeight) ?? ""
            return Self.timeTableSizeOptions.contains(value) ? value : "Normal"
        }
        set { defaults.set(newValue, forKey: Key.timeTableHourHeight) }
    }

    /// ショッピング・通販番組を控えめに表示するか
    /// (Web 版の timetable_dim_shopping_programs)。既定は Web 版と同じ
    /// オンなので、キーが無いときはオンで受ける。
    var timeTableDimShoppingPrograms: Bool {
        get {
            guard defaults.object(forKey: Key.timeTableDimShoppingPrograms) != nil else {
                return true
            }
            return defaults.bool(forKey: Key.timeTableDimShoppingPrograms)
        }
        set { defaults.set(newValue, forKey: Key.timeTableDimShoppingPrograms) }
    }

    /// 番組表で、予約のある番組のセルの塗りとチューナーの使用帯を
    /// 出すか。拡張オプションのトグルからは外し、番組表の
    /// 表示設定の中の専用スイッチで切り替える (2026-11-24 の分類の
    /// 見直し)。端末だけに保存し、同期の対象にしない。既定はオン
    /// (キーが無いときはオンで受ける)。
    var timeTableReservationHighlightEnabled: Bool {
        get {
            guard defaults.object(forKey: Key.timeTableReservationHighlight) != nil else {
                return true
            }
            return defaults.bool(forKey: Key.timeTableReservationHighlight)
        }
        set { defaults.set(newValue, forKey: Key.timeTableReservationHighlight) }
    }

    /// ジャンル別のハイライト色 (Web 版の timetable_genre_colors)。
    /// ジャンル名 → 色名の辞書をそのまま端末に置く。保存が無いときは
    /// 空を返し、既定の割り当てへの置き換えは TimeTableDisplaySettings
    /// 側で行う。
    var timeTableGenreColors: [String: String] {
        get { defaults.dictionary(forKey: Key.timeTableGenreColors) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Key.timeTableGenreColors) }
    }

    // MARK: - 字幕・実況・全般の共通設定の端末内の控え
    //
    // ここは生の保存だけを担う。既定値の適用と、サーバーとの同期が
    // 入っているときの取り込み・送信は SyncedSettingsStore 側で行う
    // (番組表の表示設定で TimeTableSettingsStore が担っているのと同じ分担)。
    // キーが無いときは nil を返す形にし、既定値への置き換えは読み手に任せる。

    /// 生の文字列の控え。キーが無ければ nil。
    func syncedString(forKey key: String) -> String? {
        defaults.string(forKey: key)
    }

    func setSyncedString(_ value: String?, forKey key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    /// 生の真偽値の控え。キーが無ければ nil。
    func syncedBool(forKey key: String) -> Bool? {
        guard defaults.object(forKey: key) != nil else { return nil }
        return defaults.bool(forKey: key)
    }

    func setSyncedBool(_ value: Bool, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    /// 生の小数値の控え。キーが無ければ nil。
    func syncedDouble(forKey key: String) -> Double? {
        guard defaults.object(forKey: key) != nil else { return nil }
        return defaults.double(forKey: key)
    }

    func setSyncedDouble(_ value: Double, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    /// 生の整数値の控え。キーが無ければ nil。
    func syncedInt(forKey key: String) -> Int? {
        guard defaults.object(forKey: key) != nil else { return nil }
        return defaults.integer(forKey: key)
    }

    func setSyncedInt(_ value: Int, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    /// ミュートするコメントのキーワードの控え (Web 版の
    /// muted_comment_keywords と同じ形: match と pattern の組の配列を、
    /// JSON 文字列にして保存する)。
    var mutedCommentKeywordEntries: [[String: String]] {
        get {
            guard let raw = defaults.string(forKey: Key.mutedCommentKeywords),
                  let data = raw.data(using: .utf8),
                  let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: String]]
            else { return [] }
            return entries
        }
        set {
            if let data = try? JSONSerialization.data(withJSONObject: newValue),
               let raw = String(data: data, encoding: .utf8) {
                defaults.set(raw, forKey: Key.mutedCommentKeywords)
            }
        }
    }

    /// ミュートするニコニコユーザー ID の控え (Web 版の
    /// muted_niconico_user_ids と同じ文字列の配列)。
    var mutedNiconicoUserIDs: [String] {
        get { defaults.stringArray(forKey: Key.mutedNiconicoUserIDs) ?? [] }
        set { defaults.set(newValue, forKey: Key.mutedNiconicoUserIDs) }
    }

    /// ピン留め中のチャンネルの ID の控え (Web 版の pinned_channel_ids と
    /// 同じ文字列の配列、並びがそのまま表示順になる)。
    var pinnedChannelIDs: [String] {
        get { defaults.stringArray(forKey: Key.pinnedChannelIDs) ?? [] }
        set { defaults.set(newValue, forKey: Key.pinnedChannelIDs) }
    }

    /// ハッシュタグの保存リストの控え (Web 版の saved_twitter_hashtags と
    /// 同じ文字列の配列、並びがそのまま表示順になる)。
    var savedTwitterHashtags: [String] {
        get { defaults.stringArray(forKey: Key.savedTwitterHashtags) ?? [] }
        set { defaults.set(newValue, forKey: Key.savedTwitterHashtags) }
    }

    /// マイリストの控え (Web 版の mylist と同じ形: 種類・番号・追加した
    /// 時刻の組の配列を、JSON 文字列にして保存する)。
    var mylistEntries: [[String: Any]] {
        get {
            guard let raw = defaults.string(forKey: Key.mylist),
                  let data = raw.data(using: .utf8),
                  let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
            else { return [] }
            return entries
        }
        set {
            if let data = try? JSONSerialization.data(withJSONObject: newValue),
               let raw = String(data: data, encoding: .utf8) {
                defaults.set(raw, forKey: Key.mylist)
            }
        }
    }

    // MARK: - コメント表示の端末ごとの設定

    /// コメントを無制限に表示するか (Web 版の dplayer-danmaku-unlimited に
    /// 相当し、Web 版と同じく端末ごとに持つ)。オンのときは、流れる
    /// コメントの置き場所が空いていなくても重なりを許して出す。
    /// 既定は Web 版と同じオフ。
    var showCommentsUnlimited: Bool {
        get { defaults.bool(forKey: Key.showCommentsUnlimited) }
        set { defaults.set(newValue, forKey: Key.showCommentsUnlimited) }
    }

    /// 流れるコメントの不透明度 (Web 版の dplayer-danmaku-opacity に相当し、
    /// Web 版と同じく端末ごとに持つ)。既定は Web 版と同じ 0.5。
    var commentOpacity: Double {
        get {
            guard defaults.object(forKey: Key.commentOpacity) != nil else { return 0.5 }
            return min(1, max(0, defaults.double(forKey: Key.commentOpacity)))
        }
        set { defaults.set(newValue, forKey: Key.commentOpacity) }
    }

    // MARK: - 表示の大きさ (端末ごとの設定)

    /// 表示の大きさのプリセット (Web 版うち改造の ui_scale と同じ並び)。
    static let uiScalePresets = [80, 90, 100, 110]
    /// 表示の大きさの範囲 (Web 版と同じ 50% 〜 150%)。
    static let uiScaleRange = 50...150

    /// 表示の大きさ (パーセント)。画面全体の文字や共通部品の寸法に
    /// 倍率として効く (効き方は WebControls の UIScale 側)。
    /// Web 版の ui_scale と同じく端末ごとに持つ設定で、同期対象ではない。
    /// 既定は 100 (従来とまったく同じ表示)。範囲外の値は範囲内に丸める。
    /// 変更すると .uiScaleDidChange が通知され、タブバーや開き直した
    /// 画面から順に新しい大きさで組み直される。
    var uiScalePercent: Int {
        get {
            guard defaults.object(forKey: Key.uiScale) != nil else { return 100 }
            return min(Self.uiScaleRange.upperBound,
                       max(Self.uiScaleRange.lowerBound, defaults.integer(forKey: Key.uiScale)))
        }
        set {
            let clamped = min(Self.uiScaleRange.upperBound,
                              max(Self.uiScaleRange.lowerBound, newValue))
            guard clamped != uiScalePercent else { return }
            defaults.set(clamped, forKey: Key.uiScale)
            NotificationCenter.default.post(name: .uiScaleDidChange, object: nil)
        }
    }

    /// 表示の大きさの倍率 (100% で 1.0)。
    var uiScaleFactor: CGFloat {
        CGFloat(uiScalePercent) / 100
    }

    // MARK: - ページ送り (端末ごとの設定)

    /// ページ切り替え時に先頭へ移動するか。オンでは、録画一覧・
    /// 視聴履歴・マイリストでページを切り替えた後に、一覧全体の
    /// 先頭 (見出し部分を含む) へ移動する。オフでは、操作した
    /// ページ送りが画面内の同じ位置に残るよう、可能な範囲で
    /// スクロール位置を保つ。効くのはページ送りからの明示的な
    /// 切り替えだけで、画面復帰や自動更新には適用しない。
    /// 端末ごとに持つ設定で、同期対象ではない。既定はオン
    /// (従来の動き)。
    var scrollToTopOnPageChange: Bool {
        get { (defaults.object(forKey: Key.scrollToTopOnPageChange) as? Bool) ?? true }
        set { defaults.set(newValue, forKey: Key.scrollToTopOnPageChange) }
    }

    // MARK: - 録画ホーム (端末ごとの設定)

    /// 録画ホームを表示するか。オンでは、録画タブの入口が録画ホーム
    /// (新着の録画番組・マイリスト・視聴履歴の先頭を並べた画面) に
    /// なり、オフでは今までどおり録画番組一覧が直接開く。
    /// 端末ごとに持つ設定で、同期対象ではない。既定はオン。
    var showRecordedHome: Bool {
        get { (defaults.object(forKey: Key.showRecordedHome) as? Bool) ?? true }
        set { defaults.set(newValue, forKey: Key.showRecordedHome) }
    }

    // MARK: - 再生画面のパネルのタブの出し分け (端末ごとの設定)

    /// 再生画面のパネルのタブをタブごとに出すかどうか。本家の
    /// 4タブ (番組情報・シリーズ/チャンネル・コメント・Twitter) の
    /// うち、番組情報はパネルの土台として常に出し、それ以外を
    /// ここで切り替える。端末ごとに持つ設定で、同期対象ではない。
    /// どれも既定は表示 (キーが無いときはオンで受ける)。

    /// シリーズタブ (録画再生) を出すか。
    var panelShowSeriesTab: Bool {
        get {
            guard defaults.object(forKey: Key.panelShowSeriesTab) != nil else { return true }
            return defaults.bool(forKey: Key.panelShowSeriesTab)
        }
        set { defaults.set(newValue, forKey: Key.panelShowSeriesTab) }
    }

    /// チャンネルタブ (生放送) を出すか。
    var panelShowChannelTab: Bool {
        get {
            guard defaults.object(forKey: Key.panelShowChannelTab) != nil else { return true }
            return defaults.bool(forKey: Key.panelShowChannelTab)
        }
        set { defaults.set(newValue, forKey: Key.panelShowChannelTab) }
    }

    /// 再生画面の操作の帯に出す時計の表示範囲。
    enum PlayerClockScope: String, CaseIterable {
        case both
        case liveOnly
        case recordedOnly
        case none
    }

    /// 時計の表示範囲。キーが無いときは既定の「両方」で受ける。
    var playerClockScope: PlayerClockScope {
        get {
            guard let raw = defaults.string(forKey: Key.playerClockScope),
                  let scope = PlayerClockScope(rawValue: raw) else { return .both }
            return scope
        }
        set { defaults.set(newValue.rawValue, forKey: Key.playerClockScope) }
    }

    /// コメントタブ (録画再生・生放送の両方) を出すか。
    var panelShowCommentTab: Bool {
        get {
            guard defaults.object(forKey: Key.panelShowCommentTab) != nil else { return true }
            return defaults.bool(forKey: Key.panelShowCommentTab)
        }
        set { defaults.set(newValue, forKey: Key.panelShowCommentTab) }
    }

    /// Twitter タブ (録画再生・生放送の両方) を出すか。
    var panelShowTwitterTab: Bool {
        get {
            guard defaults.object(forKey: Key.panelShowTwitterTab) != nil else { return true }
            return defaults.bool(forKey: Key.panelShowTwitterTab)
        }
        set { defaults.set(newValue, forKey: Key.panelShowTwitterTab) }
    }

    /// 追加タブ (シリーズ・Twitter) の段階的な公開のための解放状態。
    /// 解放済みの端末では、この2つのタブと、その切り替えが常に出る。
    /// 解放は端末ごとに覚える。ただし、拡張オプションの全体トグル
    /// をオフにしたときは、合言葉側の切り替え全部と一緒にこの
    /// 解放も戻る (resetCustomizedFeatureToggles)。再び使うには、
    /// 合言葉を入れ直す。
    /// 正式に公開する許可が出たら、この解放の仕組みごと外し、
    /// 切り替えを常時表示に戻すこと。
    var extraPanelTabsUnlocked: Bool {
        get { defaults.bool(forKey: Key.extraPanelTabsUnlocked) }
        set { defaults.set(newValue, forKey: Key.extraPanelTabsUnlocked) }
    }

    /// 解放の照合に使う、固定の前置文字列。
    private static let extraPanelTabsPrefix = "extra-tabs."
    /// 解放の照合値 (前置文字列と入力から作る SHA-256 の16進表記)。
    /// 照合する入力そのものは、アプリの中に持たない。
    private static let extraPanelTabsUnlockHash =
        "8e76d1ea9f9c40c1b6738c40f22e59ad692f38264a50a285362ae84b2dd18116"

    /// 合言葉側の「本家サーバーの環境を再現」。オンの間は、サーバー
    /// 側の拡張機能 (生放送 HLS と、H.265 / HEVC 録画の fMP4 配信)
    /// を使わず、拡張機能のない本家サーバーと同じ再生経路にする
    /// (生放送は VLCKit の画面で開き、HEVC の録画は fMP4 で出せる
    /// かの確かめを飛ばして VLCKit の経路へ行く)。他の人の環境の
    /// 再生経路を再現して確かめるためのもので、通常の利用では
    /// 使わない。端末ごとに持つ設定で、同期対象ではない。
    /// 既定はオフ。
    var upstreamServerPlaybackEnabled: Bool {
        get { defaults.bool(forKey: Key.upstreamServerPlaybackEnabled) }
        set { defaults.set(newValue, forKey: Key.upstreamServerPlaybackEnabled) }
    }

    /// 入力が解放の条件に合えば、端末を解放済みにして true を返す。
    /// 合わなければ何も変えずに false を返す。
    func tryUnlockExtraPanelTabs(_ input: String) -> Bool {
        let digest = SHA256.hash(data: Data((Self.extraPanelTabsPrefix + input).utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        guard hex == Self.extraPanelTabsUnlockHash else { return false }
        extraPanelTabsUnlocked = true
        return true
    }

    /// Twitter タブで最後に選んだ連携アカウントのスクリーンネーム。
    /// 未選択なら nil。端末ごとに持つ控えで、同期対象ではない。
    var twitterPanelScreenName: String? {
        get { defaults.string(forKey: Key.twitterPanelScreenName) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Key.twitterPanelScreenName)
            } else {
                defaults.removeObject(forKey: Key.twitterPanelScreenName)
            }
        }
    }

    /// Twitter タブで最後に選んだアカウントの識別子
    /// ("Twitter-{id}" / "Bluesky-{id}" / "Linked-{id}")。
    /// 未選択なら nil。端末ごとに持つ控えで、同期対象ではない。
    /// 復元の優先順位はこの識別子が先で、スクリーンネームの控えは
    /// 旧い版からの引き継ぎ用に使う。
    var twitterPanelAccountKey: String? {
        get { defaults.string(forKey: Key.twitterPanelAccountKey) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Key.twitterPanelAccountKey)
            } else {
                defaults.removeObject(forKey: Key.twitterPanelAccountKey)
            }
        }
    }

    /// 紐付けアカウントごとの送信先の控え ("Linked-{id}" →
    /// "both" / "twitter" / "bluesky")。端末ごとに持つ控えで、
    /// 同期対象ではない。
    var twitterPanelPostTargets: [String: String] {
        get {
            defaults.dictionary(forKey: Key.twitterPanelPostTargets)
                as? [String: String] ?? [:]
        }
        set { defaults.set(newValue, forKey: Key.twitterPanelPostTargets) }
    }

    // MARK: - 拡張オプション (端末ごとの設定)

    /// 拡張オプションの機能ごとのトグル (録画の保護・ゴミ箱など、
    /// konomitv-customizations を適用したサーバーが持つ受け口を使う
    /// 機能)。端末ごとに持つ設定で、同期対象ではない。既定はどれも
    /// オフ。出し分けの参照は AppEdition 側。置き場所は「このアプリの
    /// 設定」の「拡張オプション」の行から入る専用画面で、
    /// その行自体は下の解放が済むまで設定画面に出ない。

    /// 録画の保護を使うかどうか。
    var customizedProtectionEnabled: Bool {
        get { defaults.bool(forKey: Key.customizedProtectionEnabled) }
        set { defaults.set(newValue, forKey: Key.customizedProtectionEnabled) }
    }

    /// ゴミ箱を使うかどうか。
    var customizedTrashEnabled: Bool {
        get { defaults.bool(forKey: Key.customizedTrashEnabled) }
        set { defaults.set(newValue, forKey: Key.customizedTrashEnabled) }
    }

    /// 前の話・次の話ボタンと、次の話の自動再生を使うかどうか。
    var customizedEpisodesEnabled: Bool {
        get { defaults.bool(forKey: Key.customizedEpisodesEnabled) }
        set { defaults.set(newValue, forKey: Key.customizedEpisodesEnabled) }
    }

    /// しおりと場面一覧を使うかどうか。
    var customizedBookmarksScenesEnabled: Bool {
        get { defaults.bool(forKey: Key.customizedBookmarksScenesEnabled) }
        set { defaults.set(newValue, forKey: Key.customizedBookmarksScenesEnabled) }
    }

    /// 録画結果一覧を使うかどうか。
    var customizedRecordingResultsEnabled: Bool {
        get { defaults.bool(forKey: Key.customizedRecordingResultsEnabled) }
        set { defaults.set(newValue, forKey: Key.customizedRecordingResultsEnabled) }
    }

    /// チューナー使用中のチャンネル表示を使うかどうか。
    var customizedTunerInUseEnabled: Bool {
        get { defaults.bool(forKey: Key.customizedTunerInUseEnabled) }
        set { defaults.set(newValue, forKey: Key.customizedTunerInUseEnabled) }
    }

    /// オフライン再生を使うかどうか。
    var customizedOfflineEnabled: Bool {
        get { defaults.bool(forKey: Key.customizedOfflineEnabled) }
        set { defaults.set(newValue, forKey: Key.customizedOfflineEnabled) }
    }

    /// 「拡張オプション」の区分が解放済みかどうか。全体の
    /// 有効・無効もこの状態と一体で、解放が戻ると機能も全部止まる。
    /// マイページの App version の行を7回タップすると解放される。
    /// 専用画面の全体トグル「拡張オプションを使用」をオフにすると
    /// 解放が戻り、個別トグルも全部オフになる。再び使うには解放を
    /// やり直し、個別トグルは全部オフの状態から始まる。
    /// 端末ごとに持つ状態で、同期対象ではない。
    var customizedServerFeaturesUnlocked: Bool {
        get { defaults.bool(forKey: Key.customizedFeaturesUnlocked) }
        set { defaults.set(newValue, forKey: Key.customizedFeaturesUnlocked) }
    }

    /// 個別トグルを全部オフにする。全体トグルをオフにしたときに
    /// 呼び、解放し直したときは全部オフの状態から始まるようにする。
    /// 合言葉側の切り替え (追加タブのシリーズ・Twitter と「本家
    /// サーバーの環境を再現」) も対象で、合言葉の解放状態も
    /// あわせて戻す。そのため、次に全体トグルをオンにしても、
    /// 合言葉を入れ直すまで合言葉側の区分は出てこない。
    func resetCustomizedFeatureToggles() {
        customizedProtectionEnabled = false
        customizedTrashEnabled = false
        customizedEpisodesEnabled = false
        customizedBookmarksScenesEnabled = false
        customizedRecordingResultsEnabled = false
        customizedTunerInUseEnabled = false
        customizedOfflineEnabled = false
        panelShowSeriesTab = false
        panelShowTwitterTab = false
        upstreamServerPlaybackEnabled = false
        extraPanelTabsUnlocked = false
    }

    // MARK: - データ放送 (端末ごとの設定)

    /// テレビをみるときにデータ放送機能を利用するか
    /// (Web 版の tv_show_data_broadcasting)。Web 版と同じく既定はオン
    /// (キーが無いときはオンで受ける)。オフのときは、生放送の再生画面に
    /// リモコンの入り口自体を出さない。
    var dataBroadcastingEnabled: Bool {
        get {
            guard defaults.object(forKey: Key.dataBroadcastingEnabled) != nil else { return true }
            return defaults.bool(forKey: Key.dataBroadcastingEnabled)
        }
        set { defaults.set(newValue, forKey: Key.dataBroadcastingEnabled) }
    }

    /// データ放送からのインターネットアクセス (双方向) を有効にするか
    /// (Web 版の enable_internet_access_from_data_broadcasting)。
    /// 既定は Web 版と同じオフ。オフのときは、データ放送の画面から
    /// ネット接続の受け口へ一切つながない。
    var dataBroadcastingInternetEnabled: Bool {
        get { defaults.bool(forKey: Key.dataBroadcastingInternetEnabled) }
        set { defaults.set(newValue, forKey: Key.dataBroadcastingInternetEnabled) }
    }

    /// お住まいの郵便番号 (「000-0000」の形で持つ。未設定は空)。
    /// Web 版はデータ放送の保存データへ直接書いているが、アプリでは
    /// 設定画面を開いた時点でデータ放送の画面が存在しないため、
    /// ここに値を持ち、データ放送を始めるときに保存データへ流し込む。
    var dataBroadcastingZipCode: String {
        get { defaults.string(forKey: Key.dataBroadcastingZipCode) ?? "" }
        set { defaults.set(newValue, forKey: Key.dataBroadcastingZipCode) }
    }

    /// お住まいの都道府県 (Web 版の選択肢の値の形「番号-0b地域コード」で
    /// 持つ。未設定は空)。郵便番号と同じく、データ放送を始めるときに
    /// 保存データへ流し込む。
    var dataBroadcastingPrefecture: String {
        get { defaults.string(forKey: Key.dataBroadcastingPrefecture) ?? "" }
        set { defaults.set(newValue, forKey: Key.dataBroadcastingPrefecture) }
    }

    /// データ放送の保存データ (NVRAM) のアプリ側の控え。
    /// 保存領域のキー → 値の辞書そのまま。nil は「まだ控えが無い」
    /// (初回の開始時に画面側から吸い上げる)。空の辞書は
    /// 「リセット済みで中身が無い」という意味になる。
    var dataBroadcastingNvram: [String: String]? {
        get { defaults.dictionary(forKey: Key.dataBroadcastingNvram) as? [String: String] }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Key.dataBroadcastingNvram)
            } else {
                defaults.removeObject(forKey: Key.dataBroadcastingNvram)
            }
        }
    }

    /// 前後の空白を取り除き、方式 (https:// 等) が無ければ https:// を補う。
    /// 末尾のスラッシュも取り除く (API のパスを後ろに足すため)。
    static func normalizeURLString(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        if !s.contains("://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// 正規化済みの接続先 URL。未設定・不正なら nil。
    var baseURL: URL? {
        let s = Self.normalizeURLString(rawURLString)
        guard !s.isEmpty else { return nil }
        return URL(string: s)
    }

    var isConfigured: Bool { baseURL != nil }

    /// 今の接続先を表す識別子 (正規化済みの URL 文字列そのまま)。
    /// オフライン動画の控えなど、端末内に残すものを接続先ごとに
    /// 区別するために使う。ログインの保存先の比べ方 (項目1の直し)
    /// と同じ正規化を使うため、表記の揺れでは別物にならない。
    var currentServerIdentifier: String {
        Self.normalizeURLString(rawURLString)
    }

    // MARK: - KonomiTV ログイン (保護の切り替えに必要)

    var username: String {
        get { defaults.string(forKey: Key.username) ?? "" }
        set { defaults.set(newValue, forKey: Key.username) }
    }

    /// ログインのパスワードは保存しない。実際の認証は
    /// アクセストークンで足り、パスワードの用途は入力欄への
    /// 事前入力だけだったため。旧い版で保存されたものは、
    /// 起動時とログアウトのときに消す (deleteStoredLoginPassword)。
    var accessToken: String {
        get { keychainString(forKey: KeychainKey.accessToken) }
        set { setKeychainString(newValue, forKey: KeychainKey.accessToken) }
    }

    var isLoggedIn: Bool { !accessToken.isEmpty }

    /// サーバーから 401 で断られたトークンの控えと、その鍵。
    private var rejectedToken: String?
    private let rejectedTokenLock = NSLock()

    /// ログイン済みのトークンがサーバーから断られた状態かどうか。
    /// 断られたトークンと今のトークンが一致している間だけ真で、
    /// 別のトークンでログインし直せば自然に解ける。
    var isSessionExpired: Bool {
        rejectedTokenLock.lock()
        defer { rejectedTokenLock.unlock() }
        guard let rejectedToken, !rejectedToken.isEmpty else { return false }
        return rejectedToken == accessToken
    }

    /// 401 を受けたときに、その要求に付いていたトークンを控える。
    func noteSessionRejected(token: String) {
        rejectedTokenLock.lock()
        rejectedToken = token
        rejectedTokenLock.unlock()
    }

    /// 世代の本体と、その鍵。世代はメインスレッド側で進み、
    /// 中継のキューや通信の受け手のキューから読まれるため、
    /// 読み書きは鍵で守る (守らないとデータ競合になる)。
    private var authGenerationValue = 0
    private var authConfigGenerationValue = 0
    private let generationLock = NSLock()

    /// 認証の世代。ログイン・ログアウトのたびに進む。同期の処理は
    /// 開始時点の世代を控え、途中で世代が変わっていたら、別の
    /// アカウントの処理になっているため打ち切る (取得は旧アカウント、
    /// 送信は新アカウント、という取り違えを防ぐ)。
    var authGeneration: Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        return authGenerationValue
    }

    /// 接続先と、その手前の認証まわりの設定の世代。接続先・認証方式・
    /// 資格情報・証明書・合言葉・ブラウザでログインの Cookie のどれかが
    /// 変わるたびに進む。アプリ内の中継が、元のサーバーへの接続の
    /// 使い回しを続けてよいかの判定に使う (認証が変わったら、古い
    /// 認証のまま張られた接続を使い回さないため)。
    /// 世代はただの通し番号で、秘密の値そのものは含まない (目印に
    /// 秘密の値を混ぜないため)。
    var authConfigGeneration: Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        return authConfigGenerationValue
    }

    private func advanceAuthGeneration() {
        generationLock.lock()
        authGenerationValue += 1
        generationLock.unlock()
    }

    /// 接続先・認証まわりの設定が変わったことを記録する (世代を進める)。
    /// 各設定の書き込み口から、値が実際に変わったときだけ呼ぶ。
    private func noteAuthConfigChanged() {
        generationLock.lock()
        authConfigGenerationValue += 1
        generationLock.unlock()
    }

    func saveLogin(username: String, token: String) {
        self.username = username
        self.accessToken = token
        // ログインしたときの接続先を控える。設定アプリ側で接続先
        // だけが書き換えられた場合に、前のサーバーのトークンを
        // 新しいサーバーへ送ってしまわないための照合用。
        defaults.set(Self.normalizeURLString(rawURLString), forKey: Key.loginBaseURL)
        advanceAuthGeneration()
    }

    /// ログアウトで消す、同期まわりの端末内の控えのキー一式。
    /// 字幕・実況・全般の共通設定の控えと、番組表の表示設定の控えが
    /// 対象 (番組表の予約の塗りのような端末だけの設定は対象外)。
    private static let syncedLocalKeys: [String] = [
        Key.captionFont, Key.alwaysBorderCaptionText, Key.specifyCaptionOpacity,
        Key.captionOpacity, Key.tvShowSuperimpose, Key.videoShowSuperimpose,
        Key.commentSpeedRate, Key.commentFontSize,
        Key.muteBigSizeComments, Key.muteFixedComments, Key.muteColoredComments,
        Key.muteConsecutiveSameCharactersComments, Key.muteCommentKeywordsNormalize,
        Key.mutedCommentKeywords, Key.mutedNiconicoUserIDs,
        Key.pinnedChannelIDs, Key.mylist, Key.videoWatchedHistoryMaxCount,
        Key.videoPanelActiveTab,
        "viewer_prefer_posting_to_nicolive",
        "viewer_close_comment_form_after_sending",
        "viewer_tv_panel_active_tab",
        "viewer_tv_channel_sort_by_jikkyo_force",
        "viewer_use_28hour_clock",
        "viewer_show_original_broadcast_time_during_playback",
        Key.timeTableChannelWidth, Key.timeTableHourHeight,
        Key.timeTableDimShoppingPrograms, Key.timeTableGenreColors,
    ]

    /// ログアウトする。ユーザー名は次回の入力の手間を減らすため残す
    /// (画面にもその旨の説明がある、意図した仕様)。
    /// あわせて、同期で端末に写された設定の控えと、最後に同期した
    /// 時刻も消す。残すと、別のアカウントで入ったときに前の
    /// アカウントの控えがそのまま表示され続けるため。消したあとは
    /// 控えを持つ側の今の値も、控えから読み直して既定値に戻す。
    func clearLogin() {
        accessToken = ""
        advanceAuthGeneration()
        deleteStoredLoginPassword()
        for key in Self.syncedLocalKeys {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: Key.lastSyncedAt)
        SyncedSettingsStore.shared.reloadFromLocalAfterLogout()
        TimeTableSettingsStore.shared.reloadFromLocalAfterLogout()
    }

    /// ログインしたときの接続先と、今の接続先が食い違っていたら
    /// ログインを消去する。アプリの中で接続先を変えた場合は、
    /// 保存の側 (設定画面) で失効まで済んでいる。一方、iOS の
    /// 「設定」アプリ (Settings.bundle) から書き換えられた場合は
    /// 保存の処理を通らないため、起動時と保存領域の変化のたびに
    /// ここで照合する。前のサーバーのトークンを、別のサーバーへ
    /// 送ってしまわないための守り。
    func invalidateLoginIfConnectionChanged() {
        let current = Self.normalizeURLString(rawURLString)
        guard let saved = defaults.string(forKey: Key.loginBaseURL) else {
            // 控えが無いのは、この仕組みより前にログインした端末。
            // 今の接続先を控えとして記録するだけにし、勝手に
            // ログアウトはしない (引き継ぎ)。
            if isLoggedIn {
                defaults.set(current, forKey: Key.loginBaseURL)
            }
            return
        }
        guard saved != current, isLoggedIn else { return }
        clearLogin()
        // 前の接続先で取り込んだ Cookie も残さない (アプリの中で
        // 接続先を変えた場合の扱いにそろえる)。認証まわりの世代も
        // 進め、古い接続を使い回している中継に作り直させる。
        clearBrowserLoginCookies()
        noteAuthConfigChanged()
    }

    /// Cloudflare Access のサービストークンが両方そろっていれば、付けるべきヘッダーを返す。
    var cfAccessHeaders: [String: String] {
        let id = cfClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = cfClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !secret.isEmpty else { return [:] }
        return [
            "CF-Access-Client-Id": id,
            "CF-Access-Client-Secret": secret,
        ]
    }

    // MARK: - 認証方式 (接続先サーバーへの認証)

    /// 選ばれている認証方式。端末ごとに保存する。
    /// 引き継ぎ: このキーがまだ無い端末は、Access の値が入っていれば
    /// 「Cloudflare Access」、入っていなければ「なし」で受ける
    /// (Access を設定済みの端末で、方式が勝手に外れたように見せないため)。
    var authMethod: ServerAuthMethod {
        get {
            if let raw = defaults.string(forKey: Key.authMethod),
               let method = ServerAuthMethod(rawValue: raw) {
                return method
            }
            let hasAccessValues = !cfClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !cfClientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return hasAccessValues ? .cloudflareAccess : .none
        }
        set {
            let oldValue = authMethod
            defaults.set(newValue.rawValue, forKey: Key.authMethod)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    /// Basic認証のユーザー名。
    var basicUsername: String {
        get { defaults.string(forKey: Key.basicUsername) ?? "" }
        set {
            let oldValue = defaults.string(forKey: Key.basicUsername) ?? ""
            defaults.set(newValue, forKey: Key.basicUsername)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    /// Basic認証のパスワードはキーチェーンに保存する (UserDefaults には置かない)。
    var basicPassword: String {
        get { keychainString(forKey: KeychainKey.basicPassword) }
        set {
            let oldValue = keychainString(forKey: KeychainKey.basicPassword)
            setKeychainString(newValue, forKey: KeychainKey.basicPassword)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    /// Digest認証のユーザー名。
    var digestUsername: String {
        get { defaults.string(forKey: Key.digestUsername) ?? "" }
        set {
            let oldValue = defaults.string(forKey: Key.digestUsername) ?? ""
            defaults.set(newValue, forKey: Key.digestUsername)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    /// Digest認証のパスワードはキーチェーンに保存する (UserDefaults には置かない)。
    /// Digest はサーバーからの求め (401) に応じて計算して返す方式なので、
    /// ヘッダーとしては用意せず、応答は ServerAuthChallengeResponder が行う。
    var digestPassword: String {
        get { keychainString(forKey: KeychainKey.digestPassword) }
        set {
            let oldValue = keychainString(forKey: KeychainKey.digestPassword)
            setKeychainString(newValue, forKey: KeychainKey.digestPassword)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    // MARK: - ブラウザでログイン (Cookie の引き継ぎ)

    /// Cookie を端末に控えるための形 (名前・値・宛先・期限)。
    private struct StoredCookie: Codable {
        var name: String
        var value: String
        var domain: String
        var path: String
        var expires: TimeInterval?
        var isSecure: Bool
    }

    /// Cookie の宛先 (ドメイン) が、接続先のホストに合うかどうか。
    /// 先頭の「.」付きの宛先は、その下位のホストにも合うものとして扱う。
    static func cookieDomain(_ domain: String, matchesHost host: String) -> Bool {
        let stripped = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        return host == stripped || host.hasSuffix("." + stripped)
    }

    /// ブラウザでログインで取り込んだ Cookie の控え。
    /// 合言葉と同じ扱いで、キーチェーンに保存する。
    var browserLoginCookies: [HTTPCookie] {
        get {
            guard let data = KeychainStore.data(forKey: KeychainKey.browserLoginCookies),
                  let stored = try? JSONDecoder().decode([StoredCookie].self, from: data) else {
                return []
            }
            return stored.compactMap { item in
                var properties: [HTTPCookiePropertyKey: Any] = [
                    .name: item.name,
                    .value: item.value,
                    .domain: item.domain,
                    .path: item.path,
                ]
                if let expires = item.expires {
                    properties[.expires] = Date(timeIntervalSince1970: expires)
                }
                if item.isSecure {
                    properties[.secure] = "TRUE"
                }
                return HTTPCookie(properties: properties)
            }
        }
        set {
            // 並べた形の控え同士で比べ、実際に変わったときだけ
            // 認証まわりの世代を進める (中継の接続の使い回しを
            // 捨てる合図にするため)。
            func signature(_ cookies: [HTTPCookie]) -> [String] {
                cookies.map {
                    "\($0.name)=\($0.value)@\($0.domain)\($0.path)"
                }
            }
            let changed = signature(browserLoginCookies) != signature(newValue)
            let stored = newValue.map { cookie in
                StoredCookie(name: cookie.name, value: cookie.value,
                             domain: cookie.domain, path: cookie.path,
                             expires: cookie.expiresDate?.timeIntervalSince1970,
                             isSecure: cookie.isSecure)
            }
            let data = try? JSONEncoder().encode(stored)
            KeychainStore.setData(data, forKey: KeychainKey.browserLoginCookies)
            if changed { noteAuthConfigChanged() }
        }
    }

    var hasBrowserLoginCookies: Bool { !browserLoginCookies.isEmpty }

    /// 取り込んだ Cookie を消す (ログアウトと、方式の変更のときに使う)。
    func clearBrowserLoginCookies() {
        let hadCookies = hasBrowserLoginCookies
        KeychainStore.setData(nil, forKey: KeychainKey.browserLoginCookies)
        if hadCookies { noteAuthConfigChanged() }
    }

    /// Cookie の送り先の絞り (path) が、送り先のパスに合うかどうか。
    /// 絞りが「/」なら全てに合う。それ以外は、パスが絞りと一致するか、
    /// 絞りの下の階層のときだけ合うものとする。
    static func cookiePath(_ cookiePath: String, matchesRequestPath requestPath: String) -> Bool {
        let path = cookiePath.isEmpty ? "/" : cookiePath
        if path == "/" { return true }
        if requestPath == path { return true }
        guard requestPath.hasPrefix(path) else { return false }
        return path.hasSuffix("/") || requestPath.dropFirst(path.count).hasPrefix("/")
    }

    /// 接続先へ送る Cookie ヘッダーの中身。宛先が接続先に合い、
    /// 期限の切れていない Cookie だけを並べる。あわせて、
    /// 「https のときだけ送る」印が付いた Cookie は接続先が
    /// https のときだけ送り、送り先の絞り (path) が付いた Cookie は
    /// 接続先のパスがその絞りに合うときだけ送る。
    /// 送るものが無ければ nil。
    var browserLoginCookieHeader: String? {
        guard let base = baseURL, let host = base.host else { return nil }
        let isSecureConnection = base.scheme?.lowercased() == "https"
        let requestPath = base.path.isEmpty ? "/" : base.path
        let now = Date()
        let pairs = browserLoginCookies.compactMap { cookie -> String? in
            guard Self.cookieDomain(cookie.domain, matchesHost: host) else { return nil }
            if cookie.isSecure, !isSecureConnection { return nil }
            guard Self.cookiePath(cookie.path, matchesRequestPath: requestPath) else {
                return nil
            }
            if let expires = cookie.expiresDate, expires <= now { return nil }
            return "\(cookie.name)=\(cookie.value)"
        }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    // MARK: - クライアント証明書

    /// 証明書ファイル (.p12) を読み解いた結果。
    struct ClientCertificateMaterial {
        let identity: SecIdentity
        let certificates: [SecCertificate]
        /// 証明書の持ち主の名前 (設定画面の表示用)。
        let label: String
    }

    /// 読み解いた証明書の控え (毎回の通信で読み解き直さないため)。
    /// 控えが指すファイルの中身が変わったら作り直す。
    private var cachedClientCertificate: ClientCertificateMaterial?
    private var cachedClientCertificateHash: Int?
    /// 証明書の控えは複数の処理から同時に触られうるため、読み書きを守る。
    private let clientCertificateLock = NSLock()

    /// 取り込んだ証明書の表示名。
    var clientCertificateLabel: String {
        get { defaults.string(forKey: Key.clientCertificateLabel) ?? "" }
        set { defaults.set(newValue, forKey: Key.clientCertificateLabel) }
    }

    var hasClientCertificate: Bool {
        KeychainStore.data(forKey: KeychainKey.clientCertificateP12) != nil
    }

    /// .p12 の中身とパスフレーズから、証明書一式を取り出す。
    private static func importPKCS12(_ data: Data, passphrase: String) -> ClientCertificateMaterial? {
        let options: [String: Any] = [kSecImportExportPassphrase as String: passphrase]
        var items: CFArray?
        guard SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess,
              let array = items as? [[String: Any]],
              let first = array.first,
              let rawIdentity = first[kSecImportItemIdentity as String] else {
            return nil
        }
        // 型の印を見てから取り出す (想定外の形の結果で落ちないため)。
        guard CFGetTypeID(rawIdentity as CFTypeRef) == SecIdentityGetTypeID() else {
            return nil
        }
        let identity = rawIdentity as! SecIdentity
        // 証明書の連なりは、型の印を見てから取り出す (CoreFoundation の
        // 型への条件付きの変換は、そのままでは通らないため)。
        let chain = (first[kSecImportItemCertChain as String] as? [Any])?
            .compactMap { value -> SecCertificate? in
                guard CFGetTypeID(value as CFTypeRef) == SecCertificateGetTypeID() else { return nil }
                return (value as! SecCertificate)
            } ?? []
        var label = ""
        if let leaf = chain.first,
           let summary = SecCertificateCopySubjectSummary(leaf) {
            label = summary as String
        }
        return ClientCertificateMaterial(identity: identity, certificates: chain, label: label)
    }

    /// 証明書ファイルを取り込む。読み解けたら、ファイルの中身と
    /// パスフレーズをキーチェーンに保存して true を返す。
    @discardableResult
    func importClientCertificate(p12Data: Data, passphrase: String) -> Bool {
        guard let material = Self.importPKCS12(p12Data, passphrase: passphrase) else { return false }
        KeychainStore.setData(p12Data, forKey: KeychainKey.clientCertificateP12)
        setKeychainString(passphrase, forKey: KeychainKey.clientCertificatePassphrase)
        clientCertificateLabel = material.label
        clientCertificateLock.lock()
        cachedClientCertificate = material
        cachedClientCertificateHash = p12Data.hashValue
        clientCertificateLock.unlock()
        // 証明書が入れ替わったので、認証まわりの世代を進める
        // (古い証明書で張られた接続を使い回さないため)。
        noteAuthConfigChanged()
        return true
    }

    /// 取り込んだ証明書を削除する。
    func removeClientCertificate() {
        let hadCertificate = hasClientCertificate
        KeychainStore.setData(nil, forKey: KeychainKey.clientCertificateP12)
        setKeychainString("", forKey: KeychainKey.clientCertificatePassphrase)
        clientCertificateLabel = ""
        clientCertificateLock.lock()
        cachedClientCertificate = nil
        cachedClientCertificateHash = nil
        clientCertificateLock.unlock()
        if hadCertificate { noteAuthConfigChanged() }
    }

    private func clientCertificateMaterial() -> ClientCertificateMaterial? {
        clientCertificateLock.lock()
        defer { clientCertificateLock.unlock() }
        guard let data = KeychainStore.data(forKey: KeychainKey.clientCertificateP12) else { return nil }
        if let cached = cachedClientCertificate, cachedClientCertificateHash == data.hashValue {
            return cached
        }
        let passphrase = keychainString(forKey: KeychainKey.clientCertificatePassphrase)
        guard let material = Self.importPKCS12(data, passphrase: passphrase) else { return nil }
        cachedClientCertificate = material
        cachedClientCertificateHash = data.hashValue
        return material
    }

    /// サーバーから証明書を求められたときに渡す資格情報。
    func clientCertificateCredential() -> URLCredential? {
        guard let material = clientCertificateMaterial() else { return nil }
        return URLCredential(identity: material.identity,
                             certificates: material.certificates.isEmpty ? nil : material.certificates,
                             persistence: .forSession)
    }

    /// カスタムヘッダの名前 (1組目・2組目)。自作のリバースプロキシ等で
    /// 独自の合言葉ヘッダを見ている環境向けで、名前は自由に決められる。
    var customHeaderName1: String {
        get { defaults.string(forKey: Key.customHeaderName1) ?? "" }
        set {
            let oldValue = defaults.string(forKey: Key.customHeaderName1) ?? ""
            defaults.set(newValue, forKey: Key.customHeaderName1)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    var customHeaderName2: String {
        get { defaults.string(forKey: Key.customHeaderName2) ?? "" }
        set {
            let oldValue = defaults.string(forKey: Key.customHeaderName2) ?? ""
            defaults.set(newValue, forKey: Key.customHeaderName2)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    /// カスタムヘッダの値は合言葉なので、パスワードと同じく
    /// キーチェーンに保存する (UserDefaults には置かない)。
    var customHeaderValue1: String {
        get { keychainString(forKey: KeychainKey.customHeaderValue1) }
        set {
            let oldValue = keychainString(forKey: KeychainKey.customHeaderValue1)
            setKeychainString(newValue, forKey: KeychainKey.customHeaderValue1)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    var customHeaderValue2: String {
        get { keychainString(forKey: KeychainKey.customHeaderValue2) }
        set {
            let oldValue = keychainString(forKey: KeychainKey.customHeaderValue2)
            setKeychainString(newValue, forKey: KeychainKey.customHeaderValue2)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    // MARK: - URLパラメータ (合言葉)

    /// 合言葉を付けるパラメータの名前。自作のリバースプロキシ等で
    /// URL のパラメータを見て認証している環境向け。名前は端末に保存する。
    var urlParameterName: String {
        get { defaults.string(forKey: Key.urlParameterName) ?? "" }
        set {
            let oldValue = defaults.string(forKey: Key.urlParameterName) ?? ""
            defaults.set(newValue, forKey: Key.urlParameterName)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    /// 合言葉の値は、パスワードと同じくキーチェーンに保存する
    /// (UserDefaults には置かない)。
    var urlParameterValue: String {
        get { keychainString(forKey: KeychainKey.urlParameterValue) }
        set {
            let oldValue = keychainString(forKey: KeychainKey.urlParameterValue)
            setKeychainString(newValue, forKey: KeychainKey.urlParameterValue)
            if newValue != oldValue { noteAuthConfigChanged() }
        }
    }

    /// 選ばれている方式が「URLパラメータ (合言葉)」のとき、接続先への
    /// URL に合言葉のパラメータを足して返す。それ以外の方式のとき、
    /// 名前と値がそろっていないときは、そのまま返す。
    /// すでに同じ名前のパラメータがある URL には二重に付けない
    /// (中継の取り分など、付いた URL がもう一度ここを通る経路があるため)。
    /// 既存のクエリは壊さないよう、エンコード済みの形のまま扱う。
    func urlByApplyingAuthParameter(to url: URL) -> URL {
        guard authMethod == .urlParameter else { return url }
        let name = urlParameterName.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = urlParameterValue
        guard !name.isEmpty, !value.isEmpty else { return url }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = components.percentEncodedQueryItems ?? []
        // 名前と値は、区切りの文字 (& や = など) が混ざっても壊れないよう、
        // そのまま使える文字以外をすべてエンコードしてから足す。
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let encodedName = name.addingPercentEncoding(withAllowedCharacters: unreserved),
              let encodedValue = value.addingPercentEncoding(withAllowedCharacters: unreserved) else {
            return url
        }
        // すでにあるパラメータの名前はエンコード済みの形で入っているため、
        // 両方の形と照らして二重付けを防ぐ。
        guard !items.contains(where: { $0.name == name || $0.name == encodedName }) else { return url }
        items.append(URLQueryItem(name: encodedName, value: encodedValue))
        components.percentEncodedQueryItems = items
        return components.url ?? url
    }

    /// 接続先サーバーへの通信に付ける、認証のヘッダー。
    /// 選ばれている方式のものだけを返す (方式が違うヘッダーは付けない)。
    /// 値がそろっていない方式では何も付けない。
    var serverAuthHeaders: [String: String] {
        switch authMethod {
        case .none:
            return [:]
        case .cloudflareAccess:
            return cfAccessHeaders
        case .basic:
            let user = basicUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = basicPassword
            guard !user.isEmpty, !pass.isEmpty else { return [:] }
            let credential = Data("\(user):\(pass)".utf8).base64EncodedString()
            return ["Authorization": "Basic \(credential)"]
        case .digest:
            // Digest は先回りで付けるヘッダーが無い (サーバーの求めに
            // 応じて計算する)。応答は ServerAuthChallengeResponder が行い、
            // AVPlayer 単独では応答できないため再生は中継経由になる。
            return [:]
        case .customHeader:
            // 名前と値がそろっている組だけを付ける (1組だけでもよい)。
            var headers: [String: String] = [:]
            for (name, value) in [(customHeaderName1, customHeaderValue1),
                                  (customHeaderName2, customHeaderValue2)] {
                let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedName.isEmpty, !value.isEmpty else { continue }
                headers[trimmedName] = value
            }
            return headers
        case .browserLogin:
            // ログイン画面で取り込んだ Cookie を付ける。
            guard let cookie = browserLoginCookieHeader else { return [:] }
            return ["Cookie": cookie]
        case .clientCertificate:
            // 証明書はヘッダーではなく、サーバーからの求めに応じて出す。
            // 応答は ServerAuthChallengeResponder が行い、AVPlayer 単独では
            // 出せないため再生は中継経由になる。
            return [:]
        case .urlParameter:
            // 合言葉はヘッダーではなく URL に付ける
            // (付け方は urlByApplyingAuthParameter)。
            return [:]
        }
    }

    /// 再生にアプリ内の中継が必須かどうか (VLCKit の経路)。
    /// VLCKit には認証の合言葉を確実に届ける入口が無く、Digest・
    /// クライアント証明書・合言葉つき URL も扱えないため、認証方式が
    /// 「なし」以外のときは中継が必須になる。中継の用意ができていない
    /// ときに直接再生へ落ちると、認証で弾かれて再生が始まらない。
    var vlcPlaybackRequiresRelay: Bool {
        authMethod != .none
    }

    /// 再生にアプリ内の中継が必須かどうか (AVPlayer の経路)。
    /// 以前は、ヘッダーで渡せる方式 (Access・Basic・カスタムヘッダ・
    /// ブラウザでログイン) は、AVURLAsset のオプションキーで
    /// ヘッダーを付けて直接再生していた。しかしそのキーは Apple が
    /// サポート対象外と明言しているもので、将来の iOS で無言に
    /// 効かなくなる可能性があるため、依存をやめた。今は VLCKit の
    /// 経路と同じく、認証方式が「なし」以外のときは中継が必須になる。
    /// 中継側は serverAuthHeaders をそのまま付けて取りに行くため、
    /// 付く認証は直接再生のときと同じになる。Digest・クライアント
    /// 証明書・合言葉つき URL は、元々中継でしか扱えない。
    var avPlaybackRequiresRelay: Bool {
        authMethod != .none
    }
}

/// サーバーからの認証の求め (401 の応答) への応答をまとめたもの。
/// 先回りでヘッダーを付ける方式 (Basic認証・カスタムヘッダ等) と違い、
/// Digest認証はサーバーが出す材料をもとに計算して返す必要があるため、
/// 通信の共通の口 (APIClient とアプリ内の中継) がここへ委ねる。
enum ServerAuthChallengeResponder {
    static func respond(to challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let store = SettingsStore.shared
        let space = challenge.protectionSpace
        // 接続先サーバー以外への求めには関与しない。相手の確かめは
        // ホスト名だけでなく、ポート番号と通信の保護 (https かどうか)
        // も見る。ポートが 0 の求めは、その方式の決まったポートとして
        // 扱う (通常の接続先・通常ポートでは今までどおり通る)。
        // 一度失敗した求めにも出し直さない (間違った合言葉での繰り返しを防ぐ)。
        // ホスト名の比べは大文字小文字を区別しない (URL を大文字で
        // 入れても、Digest や証明書の応答が出るように)。
        guard let base = store.baseURL,
              space.host.lowercased() == base.host?.lowercased(),
              challenge.previousFailureCount == 0 else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let baseScheme = base.scheme?.lowercased() ?? "https"
        if let spaceProtocol = space.protocol?.lowercased(),
           !spaceProtocol.isEmpty, spaceProtocol != baseScheme {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let defaultPort = baseScheme == "https" ? 443 : 80
        let basePort = base.port ?? defaultPort
        let spacePort = space.port == 0 ? defaultPort : space.port
        guard spacePort == basePort else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodHTTPDigest:
            // Digest認証が選ばれているときだけ、Digest用の
            // ユーザー名とパスワードを渡す。
            // 計算そのものは通信の仕組み (URLSession) 側が行う。
            guard store.authMethod == .digest else { break }
            let user = store.digestUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = store.digestPassword
            guard !user.isEmpty, !pass.isEmpty else { break }
            completionHandler(.useCredential,
                              URLCredential(user: user, password: pass, persistence: .none))
            return
        case NSURLAuthenticationMethodHTTPBasic:
            // Basic認証の求めには、Basic認証が選ばれているときだけ、
            // Basic用の資格情報を渡す。Digest用のパスワードを
            // Basic (平文に近い形) で送ることはしない。
            guard store.authMethod == .basic else { break }
            let user = store.basicUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = store.basicPassword
            guard !user.isEmpty, !pass.isEmpty else { break }
            completionHandler(.useCredential,
                              URLCredential(user: user, password: pass, persistence: .none))
            return
        case NSURLAuthenticationMethodClientCertificate:
            // クライアント証明書が選ばれているときだけ、取り込んだ証明書を出す。
            guard store.authMethod == .clientCertificate,
                  let credential = store.clientCertificateCredential() else { break }
            completionHandler(.useCredential, credential)
            return
        default:
            break
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

/// URLSession の受け手として、認証の求めへの応答だけを
/// ServerAuthChallengeResponder へ委ねるための小さな受け口。
/// APIClient が使う (アプリ内の中継は自分が受け手なので、直接委ねる)。
final class ServerAuthSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        ServerAuthChallengeResponder.respond(to: challenge, completionHandler: completionHandler)
    }
}
