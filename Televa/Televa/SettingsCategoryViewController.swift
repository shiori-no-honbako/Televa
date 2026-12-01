import UIKit

/// 設定の分類一覧 (マイページの「設定」の先)。
///
/// たつやさんの指示で、設定を Web 版と同じ階層にした: この画面が分類の
/// 一覧 (大きな入口ボタン) で、分類ごとに別の画面を開く。
/// 分類は Web 版の設定の並びに合わせた「全般」「画質」「字幕」
/// 「データ放送」「アカウント」「ニコニコ実況」と、アプリ専用の
/// 「このアプリの設定」。
/// Web 版にある「キャプチャ」「Twitter / Bluesky 連携」「サーバー設定」
/// は、アプリに土台が無い (サーバー設定は出さない決まり) ため置いていない。
/// 見た目: 上部に見出し (高さ 60px、地は敷かない) を置くのは
/// 他の設定画面と同じ。本文は YouTube の設定のような平らな
/// 行の並びで、行は面へ載せず画面の地へそのまま並ぶ
/// (SettingsListRowView、高さ 48px、アイコンは小さく左に、
/// 行き先のある行は右端に矢印)。
/// 一番下には「アプリに関する情報」の節 (App version /
/// Server version / ライセンス / 再生の診断ログを共有) を置く。
/// 以前はマイページに
/// あった行で、YouTube の設定内の「アプリに関する情報」と
/// 同じ置き方に移した。App version の行の7回タップ (拡張
/// オプションの解放) と長押し (追加タブの解放の合言葉) も、
/// この行で従来どおり効く。
final class SettingsCategoryViewController: UIViewController {
    /// 見出し帯の戻るボタン (この画面はナビゲーションバーを隠すため、
    /// 帯側で戻り口を用意する。他の設定画面と同じ作り)。
    private let backButton = RippleButton()

    /// サーバーの版の行。開くたびに取り直して文字を差し替えるため保持する。
    private var serverVersionRow: SettingsListRowView?
    private var serverVersionRefreshGeneration = 0

    /// App version の行のタップ回数 (拡張オプションの区分の解放用)。
    /// 解放できたら数え直す。解放の状態そのものは端末ごとに保存される。
    private var appVersionTapCount = 0
    /// 最後に App version の行をタップした時刻 (間が空いたら数え直し)。
    private var appVersionLastTapAt: Date?
    /// 短い知らせ (解放までの残り回数・解放の完了) を出している間の保持。
    private var briefNoticeView: UIView?
    private var briefNoticeLabel: UILabel?
    private var briefNoticeGeneration = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        buildLayout()
        // 左端からの横スワイプでも前の画面へ戻れるようにする。
        installEdgeSwipeBack(action: #selector(goBack))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 見出しは自前の帯で出すため、ナビゲーションバーは隠す
        // (他の設定画面と同じ)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // 同期が入っていれば、開くときにサーバー側の共通設定を
        // 取り込んでおく (各分類の画面が最新の値で開けるように)。
        Task {
            _ = await SyncedSettingsStore.shared.refreshFromServer()
        }
        // サーバーの版も、接続先が変わっている場合があるため開くたびに取り直す。
        refreshServerVersion()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 隠すのはこの画面の間だけ。遷移先ではナビゲーションバーを元に戻す。
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    private func buildLayout() {
        // 上部の見出し帯 (高さ 60px、地が background-lighten-1、
        // ページ名 22px。他の設定画面と同じ)。
        let headingBar = UIView()
        // 見出しは帯の地を敷かず、画面の地 (黒) へそのまま載せる。
        headingBar.backgroundColor = .clear
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        let headingLabel = UILabel()
        headingLabel.text = "設定"
        headingLabel.font = .scaledSystemFont(ofSize: 22, weight: .semibold)
        headingLabel.textColor = AppPalette.text
        // 戻るボタンは本家に合わせて矢印だけ (文字は付けない)。
        backButton.setImage(
            UIImage(systemName: "chevron.left")?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        backButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)
        let headingStack = UIStackView(arrangedSubviews: [backButton, headingLabel])
        headingStack.axis = .horizontal
        headingStack.alignment = .center
        headingStack.spacing = 4
        headingStack.translatesAutoresizingMaskIntoConstraints = false
        headingBar.addSubview(headingStack)
        view.addSubview(headingBar)

        // 入口の並びは Web 版の設定一覧と同じ順 (全般 → 画質 → 字幕 →
        // データ放送 → アカウント → ニコニコ実況)。アプリ専用の
        // 「このアプリの設定」は最後に置く。
        // 形は YouTube の設定のような平らな行の並び: 行は面へ
        // 載せず画面の地へそのまま並び、アイコンは小さく左に、
        // 行き先のある行は右端に矢印を出す。
        let generalRow = makeListRow(
            iconName: "", fallbackSystemName: "slider.horizontal.3",
            title: "全般", showsChevron: true)
        generalRow.addTarget(self, action: #selector(openGeneralSettings), for: .touchUpInside)
        let playbackRow = makeListRow(
            iconName: "ic_fluent_movies_and_tv_20_regular", fallbackSystemName: "film",
            title: "画質", showsChevron: true)
        playbackRow.addTarget(self, action: #selector(openPlaybackSettings), for: .touchUpInside)
        let captionRow = makeListRow(
            iconName: "", fallbackSystemName: "captions.bubble",
            title: "字幕", showsChevron: true)
        captionRow.addTarget(self, action: #selector(openCaptionSettings), for: .touchUpInside)
        // データ放送の入口の印は、Web 版の設定一覧と同じ「d」のロゴ。
        let dataBroadcastingRow = makeListRow(
            iconName: "data_broadcast_d_logo", fallbackSystemName: "antenna.radiowaves.left.and.right",
            title: "データ放送", showsChevron: true)
        dataBroadcastingRow.addTarget(self, action: #selector(openDataBroadcastingSettings), for: .touchUpInside)
        let accountRow = makeListRow(
            iconName: "ic_fluent_person_20_regular", fallbackSystemName: "person",
            title: "アカウント", showsChevron: true)
        accountRow.addTarget(self, action: #selector(openAccountSettings), for: .touchUpInside)
        let jikkyoRow = makeListRow(
            iconName: "", fallbackSystemName: "text.bubble",
            title: "ニコニコ実況", showsChevron: true)
        jikkyoRow.addTarget(self, action: #selector(openJikkyoSettings), for: .touchUpInside)
        let appSettingsRow = makeListRow(
            iconName: "ic_fluent_settings_20_regular", fallbackSystemName: "gearshape",
            title: "このアプリの設定", showsChevron: true)
        appSettingsRow.addTarget(self, action: #selector(openAppSettings), for: .touchUpInside)
        let categoriesSurface = makeGroupSurface(rows: [
            generalRow, playbackRow, captionRow, dataBroadcastingRow,
            accountRow, jikkyoRow, appSettingsRow,
        ])

        // 一番下に「アプリに関する情報」の節。以前はマイページに
        // あった行を、YouTube の設定内の置き方に合わせて移した。
        let infoHeading = UILabel()
        infoHeading.text = "アプリに関する情報"
        infoHeading.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        infoHeading.textColor = AppPalette.metaText
        // アプリの版の行は行き先は無いが、「拡張オプション」の
        // 区分の解放用にタップを受け付ける (7回タップで解放。
        // Android の開発者向けオプションと同じ出し方)。
        // アプリの版は、ビルド時にアプリへ入った値 (Info.plist の版) から取る。
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        let appVersionRow = makeListRow(
            iconName: "ic_fluent_info_20_regular", fallbackSystemName: "info.circle",
            title: "App version \(appVersion)", showsChevron: false)
        appVersionRow.addTarget(self, action: #selector(appVersionRowTapped), for: .touchUpInside)
        // 長押しで、追加タブの段階的な公開の解放の入力欄を出す。
        // 画面のどこにも、それ以外の手がかりは出さない。
        let appVersionLongPress = UILongPressGestureRecognizer(
            target: self, action: #selector(appVersionRowLongPressed))
        appVersionRow.addGestureRecognizer(appVersionLongPress)
        // サーバーの版は開くたびに取り直して差し替える (refreshServerVersion)。
        let serverVersionRow = makeListRow(
            iconName: "ic_fluent_info_20_regular", fallbackSystemName: "info.circle",
            title: "Server version 取得中…", showsChevron: false)
        serverVersionRow.isEnabled = false
        self.serverVersionRow = serverVersionRow
        let licenseRow = makeListRow(
            iconName: "ic_fluent_document_20_regular", fallbackSystemName: "doc.text",
            title: "ライセンス", showsChevron: true)
        licenseRow.addTarget(self, action: #selector(openLicenses), for: .touchUpInside)
        // 再生の診断ログの取り出し口。録画の VLC 経路の再生で
        // 起きた出来事の記録を、共有シートで送れるようにする
        // (事故の切り分けの材料。記録自体は PlaybackDiagnostics)。
        let diagnosticsRow = makeListRow(
            iconName: "", fallbackSystemName: "square.and.arrow.up",
            title: "再生の診断ログを共有", showsChevron: false)
        diagnosticsRow.addTarget(self, action: #selector(sharePlaybackDiagnostics), for: .touchUpInside)
        let infoSurface = makeGroupSurface(rows: [
            appVersionRow, serverVersionRow, licenseRow, diagnosticsRow,
        ])

        // 「アプリに関する情報」の節の先頭に、アプリ名の表示として
        // ワードマーク (Televa の文字の絵) を置く。一覧系の画面の上に
        // アプリ名は出さない決まりで、名前の絵を出すのはこの場所だけ。
        // 絵は明暗の2色 (明るい地には濃い紺、暗い地には白) があり、
        // 画像セット側の出し分けで切り替わる。
        let wordmarkView = UIImageView(image: UIImage(named: "televa_wordmark"))
        wordmarkView.contentMode = .scaleAspectFit
        wordmarkView.isAccessibilityElement = true
        wordmarkView.accessibilityLabel = "Televa"
        wordmarkView.translatesAutoresizingMaskIntoConstraints = false
        let wordmarkContainer = UIView()
        wordmarkContainer.addSubview(wordmarkView)
        NSLayoutConstraint.activate([
            wordmarkView.leadingAnchor.constraint(
                equalTo: wordmarkContainer.leadingAnchor, constant: 4),
            wordmarkView.topAnchor.constraint(equalTo: wordmarkContainer.topAnchor),
            wordmarkView.bottomAnchor.constraint(equalTo: wordmarkContainer.bottomAnchor),
            wordmarkView.heightAnchor.constraint(equalToConstant: 30),
            wordmarkView.widthAnchor.constraint(equalToConstant: 125),
        ])

        let stack = UIStackView(arrangedSubviews: [
            categoriesSurface,
            infoHeading,
            wordmarkContainer,
            infoSurface,
        ])
        stack.axis = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(26, after: categoriesSurface)
        stack.setCustomSpacing(10, after: infoHeading)
        stack.setCustomSpacing(12, after: wordmarkContainer)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            headingBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headingBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headingBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headingBar.heightAnchor.constraint(equalToConstant: 60),
            headingStack.leadingAnchor.constraint(equalTo: headingBar.leadingAnchor, constant: 16),
            headingStack.centerYAnchor.constraint(equalTo: headingBar.centerYAnchor),
            headingStack.trailingAnchor.constraint(lessThanOrEqualTo: headingBar.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: headingBar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // 下端はセーフエリアの下端に留める (他の設定画面と同じ)。
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            // 中身の余白は他の設定画面と同じ左右 16px、上は 24px。
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])
    }

    /// 一覧の行1つ分 (SettingsListRowView、高さ 48px)。
    private func makeListRow(iconName: String, fallbackSystemName: String, title: String, showsChevron: Bool) -> SettingsListRowView {
        let image = (UIImage(named: iconName)
            ?? UIImage(systemName: fallbackSystemName))?
            .withRenderingMode(.alwaysTemplate)
        return SettingsListRowView(icon: image, title: title, showsChevron: showsChevron)
    }

    /// 行の集まりを、面 (カード) へは載せず、画面の地へそのまま
    /// 並べる縦並びにする (YouTube の設定の形)。行どうしの
    /// 区切り線は出さず、節の境目は外側の並びの空きで分ける。
    private func makeGroupSurface(rows: [SettingsListRowView]) -> UIView {
        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        for row in rows {
            row.setSeparatorHidden(true)
        }
        return stack
    }

    // MARK: - 行き先

    @objc private func openGeneralSettings() {
        navigationController?.pushViewController(
            GeneralSettingsViewController(), animated: true)
    }

    @objc private func openPlaybackSettings() {
        navigationController?.pushViewController(
            PlaybackSettingsViewController(), animated: true)
    }

    @objc private func openCaptionSettings() {
        navigationController?.pushViewController(
            CaptionSettingsViewController(), animated: true)
    }

    @objc private func openDataBroadcastingSettings() {
        navigationController?.pushViewController(
            DataBroadcastingSettingsViewController(), animated: true)
    }

    @objc private func openAccountSettings() {
        navigationController?.pushViewController(
            AccountSettingsViewController(), animated: true)
    }

    @objc private func openJikkyoSettings() {
        navigationController?.pushViewController(
            JikkyoSettingsViewController(), animated: true)
    }

    @objc private func openAppSettings() {
        navigationController?.pushViewController(
            SettingsViewController(mode: .tab), animated: true)
    }

    @objc private func openLicenses() {
        navigationController?.pushViewController(LicenseViewController(), animated: true)
    }

    /// 再生の診断ログを共有する。記録がまだ無い場合 (VLC 経路の
    /// 再生をまだしていない場合) は、その旨を短い知らせで伝える。
    @objc private func sharePlaybackDiagnostics() {
        let url = PlaybackDiagnostics.shared.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            showBriefNotice("診断ログはまだありません")
            return
        }
        let activity = UIActivityViewController(
            activityItems: [url], applicationActivities: nil)
        // iPad では吹き出しの出どころが要るため、落ちないように
        // 設定しておく (この画面は主に iPhone で使う)。
        activity.popoverPresentationController?.sourceView = view
        activity.popoverPresentationController?.sourceRect = CGRect(
            x: view.bounds.midX, y: view.bounds.maxY - 60, width: 1, height: 1)
        present(activity, animated: true)
    }

    /// 接続中のサーバーの版を取り直して、サーバーの版の行に反映する。
    /// バージョン情報の取得口はログイン不要なので、未ログインでも取れる。
    /// 取れなかったとき (接続先未設定・接続失敗など) は、その旨の控えめな
    /// 表示にする。アプリの版の行はそのまま残る。
    private func refreshServerVersion() {
        serverVersionRefreshGeneration += 1
        let generation = serverVersionRefreshGeneration
        Task { [weak self] in
            guard let self else { return }
            if let version = await APIClient.shared.fetchServerVersion() {
                guard generation == self.serverVersionRefreshGeneration else { return }
                self.serverVersionRow?.updateTitle("Server version \(version)")
            } else {
                guard generation == self.serverVersionRefreshGeneration else { return }
                self.serverVersionRow?.updateTitle("Server version 取得できませんでした")
            }
        }
    }

    // MARK: - 拡張オプションの解放

    /// App version の行のタップ。7回タップで「拡張オプション」の
    /// 区分 (「このアプリの設定」の中) が解放される。残り3回からは
    /// 「あと○ステップ」と知らせ、解放できたらその旨を知らせる。
    /// 知らせの文面は、Android の開発者向けオプションの実物の
    /// 言い回しに合わせた短い文にしている。解放済みのときに
    /// タップしたら、すでに有効な旨を知らせる (Android の
    /// 「開発者向けオプションはすでに有効です」と同じ)。
    /// 解放の状態は端末ごとに保存される。専用画面の全体トグルを
    /// オフにすると解放が戻るため、そのときはここから解放を
    /// やり直す形になる。
    @objc private func appVersionRowTapped() {
        if SettingsStore.shared.customizedServerFeaturesUnlocked {
            showBriefNotice("拡張オプションはすでに有効です")
            return
        }
        // 前のタップから時間が空いていたら、最初から数え直す
        // (長い期間に分けたタップの合計では解放しない)。
        if let last = appVersionLastTapAt, Date().timeIntervalSince(last) > 3 {
            appVersionTapCount = 0
        }
        appVersionLastTapAt = Date()
        appVersionTapCount += 1
        let remaining = 7 - appVersionTapCount
        if remaining <= 0 {
            appVersionTapCount = 0
            SettingsStore.shared.customizedServerFeaturesUnlocked = true
            showBriefNotice("拡張オプションが有効になりました")
        } else if remaining <= 3 {
            showBriefNotice("あと \(remaining) ステップで拡張オプションが有効になります。")
        }
    }

    // MARK: - 追加タブの解放

    /// App version の行の長押し。追加タブ (シリーズ・Twitter) の
    /// 段階的な公開の解放のため、伏せ字の入力欄を出す。解放済みの
    /// 端末では何もしない (解放は端末ごとに覚える。拡張オプション
    /// の全体トグルをオフにすると、解放は戻る)。入力欄には
    /// 手がかりになる文面を出さず、合わないときも汎用の文だけを
    /// 知らせる。
    @objc private func appVersionRowLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        guard !SettingsStore.shared.extraPanelTabsUnlocked else { return }
        // 見た目は標準の UIAlertController のままにする (以前は
        // 入力欄の地や文字の色をアプリ側で寄せていたが、大きな
        // カプセル形の入力欄に見えて釣り合いが悪かったため、
        // 標準の釣り合いへ戻した)。
        let alert = UIAlertController(title: "合言葉", message: nil, preferredStyle: .alert)
        alert.addTextField { textField in
            textField.isSecureTextEntry = true
            // 合言葉は大文字・小文字・記号まじりなので、先頭の
            // 大文字化と自動修正を切り、英字キーボードにする。
            textField.autocapitalizationType = .none
            textField.autocorrectionType = .no
            textField.keyboardType = .asciiCapable
        }
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self, weak alert] _ in
            let input = alert?.textFields?.first?.text ?? ""
            if SettingsStore.shared.tryUnlockExtraPanelTabs(input) {
                self?.showBriefNotice("ロックを解除しました")
            } else {
                self?.showBriefNotice("入力が正しくありませんでした")
            }
        })
        present(alert, animated: true)
    }

    /// 画面の下の方 (下段バーの上あたり) に、小さい丸みのある帯の
    /// 知らせを出し、少し経ったら自動で消す。Android の開発者向け
    /// オプションの出し方と同じ、下に出る小さい知らせ (トースト) の形。
    /// 連続タップのときは、出ている知らせの文を差し替えて出し直さない。
    private func showBriefNotice(_ message: String) {
        briefNoticeGeneration += 1
        let generation = briefNoticeGeneration
        if let toast = briefNoticeView, let label = briefNoticeLabel {
            label.text = message
            // 消えかけていたら、見える状態に戻す。
            toast.layer.removeAllAnimations()
            toast.alpha = 1
        } else {
            let toast = UIView()
            toast.backgroundColor = AppPalette.pressed
            toast.layer.cornerRadius = 18
            toast.layer.shadowColor = UIColor.black.cgColor
            toast.layer.shadowOpacity = 0.3
            toast.layer.shadowRadius = 8
            toast.layer.shadowOffset = CGSize(width: 0, height: 2)
            toast.isUserInteractionEnabled = false
            toast.translatesAutoresizingMaskIntoConstraints = false
            let label = UILabel()
            label.text = message
            label.font = .scaledSystemFont(ofSize: 13)
            label.textColor = AppPalette.text
            label.textAlignment = .center
            label.numberOfLines = 0
            label.translatesAutoresizingMaskIntoConstraints = false
            toast.addSubview(label)
            view.addSubview(toast)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: toast.topAnchor, constant: 10),
                label.bottomAnchor.constraint(equalTo: toast.bottomAnchor, constant: -10),
                label.leadingAnchor.constraint(equalTo: toast.leadingAnchor, constant: 16),
                label.trailingAnchor.constraint(equalTo: toast.trailingAnchor, constant: -16),
                toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                toast.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
                toast.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
                toast.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            ])
            briefNoticeView = toast
            briefNoticeLabel = label
            toast.alpha = 0
            UIView.animate(withDuration: 0.2) { toast.alpha = 1 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.briefNoticeGeneration == generation,
                  let toast = self.briefNoticeView else { return }
            UIView.animate(withDuration: 0.25, animations: {
                toast.alpha = 0
            }) { [weak self] _ in
                guard let self, self.briefNoticeGeneration == generation else { return }
                toast.removeFromSuperview()
                self.briefNoticeView = nil
                self.briefNoticeLabel = nil
            }
        }
    }
}
