import UIKit

/// マイページのタブの先頭画面。YouTube の「マイページ」の形に
/// 寄せた構成:
/// - 最上段の右に歯車 (設定) ボタン。設定はここから開く。
/// - アカウント部: 丸いアバター + 名前 + 補足の1行 (地のカードは
///   置かない)。未ログインのときは、その状態の表示とログイン
///   ボタンを出す。全体のタップでアカウント画面へ進む。
/// - 「履歴」の節: 見出し + 横スクロールのサムネイルカード。
///   見出しのタップで視聴履歴の全画面へ進む。カードのタップで
///   そのまま再生する。
/// - 「ライブラリ」の節: マイリスト・オフライン動画・キャプチャの
///   入口の行 (キャプチャは下のメニューのタブから移した)。
///
/// 以前ここにあった App version / Server version / ライセンスの
/// 行は、設定の分類一覧の下の「アプリに関する情報」の節へ
/// 移した (App version の7回タップと長押しも、移した先の行で
/// 従来どおり効く)。
final class MyPageViewController: UIViewController {
    private let iconPhotoView = UIImageView()
    private let iconGlyphView = UIImageView()
    private let nameLabel = UILabel()
    private let adminBadge = UILabel()
    private let idLabel = UILabel()

    /// 取得できたアカウント情報。未ログイン・取得前は nil。
    private var currentUser: UserInfo?

    /// 画面全体のスクロール (タブの再タップで一番上へ戻すため保持する)。
    private var mainScrollView: UIScrollView?

    /// 未ログインのときにアカウント部の下に出すログインボタン。
    private var loginButton: UIButton?

    /// 「履歴」の節全体。履歴が無い・使えないときは節ごと隠す。
    private var historySection: UIView?
    /// 履歴カードの横並び (読み直しのたびに作り直す)。
    private var historyCardsStack: UIStackView?
    /// 履歴カードに出している番組 (タップで再生するときに使う)。
    private var historyPrograms: [RecordedProgram] = []
    /// 履歴の読み直しの世代 (古い取得結果を今の表示へ混ぜない)。
    private var historyLoadGeneration = 0

    /// マイリストの行。左端の表紙 (最後に追加した録画の
    /// サムネイル) を差し替えるため保持する。
    private var mylistButton: EntryButtonView?
    /// ライブラリの行の表紙の読み直しの世代 (古い取得結果を
    /// 今の表示へ混ぜない)。
    private var libraryCoverGeneration = 0

    /// オフライン動画の行。右側の明細 (件数と合計容量) を
    /// 差し替えるため保持する。
    private var offlineButton: EntryButtonView?
    /// キャプチャの行。表紙 (最後のキャプチャ画像) を
    /// 差し替えるため保持する。
    private var capturesButton: EntryButtonView?
    /// 端末内の控えが変わったら明細を出し直すための観測。
    private var offlineLibraryObserver: NSObjectProtocol?
    /// 進行中の変換・ダウンロードが変わったら行の出し分けを
    /// 見直すための観測。
    private var offlineDownloadsObserver: NSObjectProtocol?

    init() {
        super.init(nibName: nil, bundle: nil)
        // ナビゲーションバーは隠すため見出しには出ないが、押し込んだ先の
        // 戻るボタンの文字として残る。
        title = "マイページ"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        buildLayout()
        showLoggedOut()
        updateOfflineDetail()
        offlineLibraryObserver = NotificationCenter.default.addObserver(
            forName: .offlineLibraryDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateOfflineDetail()
        }
        offlineDownloadsObserver = NotificationCenter.default.addObserver(
            forName: .offlineDownloadsDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateOfflineRowVisibility()
        }
    }

    deinit {
        if let offlineLibraryObserver {
            NotificationCenter.default.removeObserver(offlineLibraryObserver)
        }
        if let offlineDownloadsObserver {
            NotificationCenter.default.removeObserver(offlineDownloadsObserver)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Web 版のスマホ縦ではマイページに上部の帯は出ない。それに合わせ、
        // ナビゲーションバーは隠し、見出しは中身の先頭に置く (他のタブの
        // 先頭画面と同じ扱い)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // ログイン状態が設定画面側で変わっている場合もあるため、開くたびに取り直す。
        refreshAccount()
        // 履歴の節も、再生から戻るたびに並びが変わるため取り直す。
        loadHistoryStrip()
        // オフライン動画の明細 (件数と合計容量) も開くたびに出し直す。
        // 行の出し分けも、他の画面で受け口の確認が済んでいる場合が
        // あるため、開くたびに見直す。
        updateOfflineDetail()
        // ライブラリの行の表紙も開くたびに出し直す (他の画面で
        // 追加・取り込みが進んでいる場合があるため)。
        loadLibraryCovers()
    }

    /// オフライン動画の行を出すかどうかを決め直す。
    /// 基本は、カードのメニューの「ダウンロード」と同じ条件
    /// (拡張オプションの「オフライン再生」が入っていて、サーバーに
    /// 変換の受け口があることが確認できていること)。
    /// 例外として、条件が揃っていなくても、端末内にダウンロード
    /// 済みの動画や進行中の変換・ダウンロード (失敗して再試行待ち
    /// の分を含む) があれば出す (既に持っている物へ届かなくなる
    /// のを避けるため。この例外はこの行だけに効く)。
    private func updateOfflineRowVisibility() {
        let manager = OfflineDownloadManager.shared
        let supported = AppEdition.offlineEnabled
            && manager.conversionAPIAvailable == true
        let hasLocalContent = OfflineVideoLibrary.shared.count > 0
        let hasActiveItems = !manager.activeVideoIDs().isEmpty
        offlineButton?.isHidden = !(supported || hasLocalContent || hasActiveItems)
    }

    /// オフライン動画の行の右側の明細を、端末内の控えから出し直す。
    /// 1件も無いときは明細を出さない。端末内の控えは行の出し分けの
    /// 例外条件にもなるため、出し分けも併せて見直す。
    private func updateOfflineDetail() {
        updateOfflineRowVisibility()
        let library = OfflineVideoLibrary.shared
        let count = library.count
        if count == 0 {
            offlineButton?.updateDetail(nil)
        } else {
            offlineButton?.updateDetail("\(count)件 ・ \(FileSizeFormat.text(bytes: library.totalBytes))")
        }
        // 表紙 (最後に取り込んだ録画) も、控えが変わるたびに出し直す。
        refreshOfflineCover()
    }

    /// ライブラリの行の表紙を出し直す。
    /// - マイリストの行: 最後にマイリストへ追加した録画のサムネイル。
    /// - オフライン動画の行: 最後に取り込んだ録画のサムネイル
    ///   (端末内の控えのサムネイル画像)。
    /// 中身が無い・取れなかったときは、表紙を外してアイコンの
    /// 表示に戻す。
    private func loadLibraryCovers() {
        // キャプチャの表紙は端末内の画像で完結するため、先に出し直す
        // (マイリスト側の早期リターンで飛ばされないように)。
        refreshCaptureCover()
        libraryCoverGeneration += 1
        let generation = libraryCoverGeneration
        // マイリスト: 追加の時刻が一番新しい録画の項目が表紙。
        let latest = SyncedSettingsStore.shared.current.mylist
            .filter(\.isRecordedProgram)
            .max(by: { $0.createdAt < $1.createdAt })
        guard let latest else {
            mylistButton?.updateCover(nil)
            return
        }
        let videoID = latest.id
        Task { [weak self] in
            guard let self else { return }
            let image = (try? await APIClient.shared.fetchThumbnail(videoID: videoID))
                .flatMap { UIImage(data: $0) }
            // 取りに行っている間に別の出し直しが始まっていたら混ぜない。
            guard generation == self.libraryCoverGeneration else { return }
            self.mylistButton?.updateCover(image)
        }
    }

    /// キャプチャの行の表紙を出し直す。最後のキャプチャ画像
    /// (撮影日時の新しい順の先頭) を表紙にし、1件も無いときは
    /// 表紙を外してアイコンの表示に戻す (他の行と同じ扱い)。
    private func refreshCaptureCover() {
        guard let record = CaptureLibraryStore.shared.allRecords().first,
              let url = CaptureLibraryStore.shared.fileURL(for: record) else {
            capturesButton?.updateCover(nil)
            return
        }
        let recordID = record.id
        Task.detached { [weak self] in
            let image = UIImage(contentsOfFile: url.path)
            await MainActor.run { [weak self] in
                guard let self else { return }
                // 届くまでの間に別のキャプチャが最新になっていたら混ぜない。
                guard CaptureLibraryStore.shared.allRecords().first?.id == recordID
                else { return }
                self.capturesButton?.updateCover(image)
            }
        }
    }

    /// オフライン動画の行の表紙だけを出し直す (端末内の控えの
    /// 変化の知らせからも呼ばれるため、マイリスト側とは分ける)。
    private func refreshOfflineCover() {
        guard let record = OfflineVideoLibrary.shared.allRecords().first,
              let url = OfflineVideoLibrary.shared.thumbnailURL(for: record) else {
            offlineButton?.updateCover(nil)
            return
        }
        let videoID = record.videoID
        Task.detached { [weak self] in
            let image = UIImage(contentsOfFile: url.path)
            await MainActor.run { [weak self] in
                guard let self else { return }
                // 届くまでの間に別の録画が最新になっていたら混ぜない。
                guard OfflineVideoLibrary.shared.allRecords().first?.videoID == videoID
                else { return }
                self.offlineButton?.updateCover(image)
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 隠すのはこの画面の間だけ。遷移先ではナビゲーションバーを元に戻す。
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    // MARK: - 並び

    private func buildLayout() {
        // 最上段: 右端に歯車 (設定) ボタンだけを置く。設定は
        // ここから開く (以前あった「設定」の行は置かない)。
        let gearButton = UIButton(type: .system)
        gearButton.setImage(
            UIImage(systemName: "gearshape",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .regular)),
            for: .normal)
        gearButton.tintColor = AppPalette.text
        gearButton.accessibilityLabel = "設定"
        gearButton.addTarget(self, action: #selector(openSettings), for: .touchUpInside)
        gearButton.translatesAutoresizingMaskIntoConstraints = false
        let topRow = UIView()
        topRow.addSubview(gearButton)
        NSLayoutConstraint.activate([
            gearButton.topAnchor.constraint(equalTo: topRow.topAnchor),
            gearButton.bottomAnchor.constraint(equalTo: topRow.bottomAnchor),
            gearButton.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            gearButton.widthAnchor.constraint(equalToConstant: 44),
            gearButton.heightAnchor.constraint(equalToConstant: 44),
        ])

        let accountSection = makeAccountSection()

        // 「履歴」の節。履歴は読み終わるまで節ごと隠しておく
        // (空の節を一瞬見せない)。出し分けは loadHistoryStrip。
        let historySection = makeHistorySection()
        historySection.isHidden = true
        self.historySection = historySection

        // 「ライブラリ」の節の入口の行。
        let libraryHeading = makeSectionHeading("ライブラリ")
        let mylistButton = makeEntryButton(
            iconName: "ic_round_playlist_play", fallbackSystemName: "list.bullet",
            title: "マイリスト")
        mylistButton.addTarget(self, action: #selector(openMyList), for: .touchUpInside)
        self.mylistButton = mylistButton
        // オフライン動画の入口は、マイリストのすぐ下に置く (他の場所には
        // 置かない)。右側にはダウンロード済みの件数と合計容量を出す。
        // 出し分けは updateOfflineRowVisibility で行う。
        let offlineButton = makeEntryButton(
            iconName: "ic_fluent_arrow_download_24_regular", fallbackSystemName: "arrow.down.circle",
            title: "オフライン動画")
        offlineButton.addTarget(self, action: #selector(openOfflineVideos), for: .touchUpInside)
        self.offlineButton = offlineButton
        // キャプチャの入口 (以前は下のメニューのタブだったもの)。
        // アイコンはタブだったときと同じ素材にし、表紙は最後の
        // キャプチャ画像 (出し方は refreshCaptureCover)。
        let capturesButton = makeEntryButton(
            iconName: "ic_fluent_image_multiple_24_regular", fallbackSystemName: "photo.on.rectangle.angled",
            title: "キャプチャ")
        capturesButton.addTarget(self, action: #selector(openCaptures), for: .touchUpInside)
        self.capturesButton = capturesButton

        // 並び: 歯車の行 → アカウント部 → 履歴の節 → ライブラリの節。
        let stack = UIStackView(arrangedSubviews: [
            topRow,
            accountSection,
            historySection,
            libraryHeading,
            mylistButton,
            offlineButton,
            capturesButton,
        ])
        stack.axis = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(16, after: topRow)
        stack.setCustomSpacing(30, after: accountSection)
        stack.setCustomSpacing(30, after: historySection)
        stack.setCustomSpacing(10, after: libraryHeading)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        mainScrollView = scroll
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            // 中身の余白は左右 16px。
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])
    }

    /// 節の見出し (YouTube の「履歴」「ライブラリ」と同じ、
    /// 太字の中くらいの文字)。
    private func makeSectionHeading(_ title: String) -> UILabel {
        let label = UILabel()
        label.text = title
        label.font = .scaledSystemFont(ofSize: 17, weight: .bold)
        label.textColor = AppPalette.text
        return label
    }

    /// アカウント部。地のカードは置かず、丸いアバター (64px) と
    /// 名前・補足の1行を横に並べる (YouTube のマイページと同じ
    /// 並び)。上段全体を押すとアカウントの設定画面へ進む。
    /// 未ログインのときは、下にログインボタンを出す (出し分けは
    /// refreshAccount / showLoggedOut)。
    private func makeAccountSection() -> UIView {
        // アイコン (丸、64px)。写真が無い間は人の形の標準アイコンを
        // 薄く出す。
        let iconContainer = UIView()
        iconContainer.backgroundColor = AppPalette.pressed
        iconContainer.layer.cornerRadius = 32
        iconContainer.clipsToBounds = true
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        iconGlyphView.image = UIImage(systemName: "person.fill")?
            .withTintColor(AppPalette.metaText, renderingMode: .alwaysOriginal)
        iconGlyphView.contentMode = .center
        iconGlyphView.translatesAutoresizingMaskIntoConstraints = false
        iconPhotoView.contentMode = .scaleAspectFill
        iconPhotoView.clipsToBounds = true
        iconPhotoView.isHidden = true
        iconPhotoView.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(iconGlyphView)
        iconContainer.addSubview(iconPhotoView)

        // 名前 (太字 20px、1行、はみ出たら省略) と管理者バッジ。
        nameLabel.font = .scaledSystemFont(ofSize: 20, weight: .bold)
        nameLabel.textColor = AppPalette.text
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        adminBadge.text = "管理者"
        adminBadge.font = .scaledSystemFont(ofSize: 11.5, weight: .medium)
        adminBadge.textColor = AppPalette.text
        adminBadge.textAlignment = .center
        adminBadge.backgroundColor = AppPalette.secondary
        adminBadge.layer.cornerRadius = 4
        adminBadge.clipsToBounds = true
        adminBadge.isHidden = true
        adminBadge.translatesAutoresizingMaskIntoConstraints = false
        let nameRow = UIStackView(arrangedSubviews: [nameLabel, adminBadge])
        nameRow.axis = .horizontal
        nameRow.alignment = .center
        nameRow.spacing = 10

        // 補足の1行 (ログイン中は「User ID: 番号」、14px)。
        idLabel.font = .scaledSystemFont(ofSize: 14)
        idLabel.textColor = AppPalette.metaText

        let infoStack = UIStackView(arrangedSubviews: [nameRow, idLabel])
        infoStack.axis = .vertical
        infoStack.spacing = 2
        infoStack.translatesAutoresizingMaskIntoConstraints = false

        let topRow = UIView()
        topRow.addSubview(iconContainer)
        topRow.addSubview(infoStack)
        NSLayoutConstraint.activate([
            iconContainer.leadingAnchor.constraint(equalTo: topRow.leadingAnchor),
            iconContainer.topAnchor.constraint(equalTo: topRow.topAnchor),
            iconContainer.bottomAnchor.constraint(equalTo: topRow.bottomAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: 64),
            iconContainer.heightAnchor.constraint(equalToConstant: 64),
            iconGlyphView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconGlyphView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),
            iconGlyphView.widthAnchor.constraint(equalToConstant: 30),
            iconGlyphView.heightAnchor.constraint(equalToConstant: 30),
            iconPhotoView.topAnchor.constraint(equalTo: iconContainer.topAnchor),
            iconPhotoView.leadingAnchor.constraint(equalTo: iconContainer.leadingAnchor),
            iconPhotoView.trailingAnchor.constraint(equalTo: iconContainer.trailingAnchor),
            iconPhotoView.bottomAnchor.constraint(equalTo: iconContainer.bottomAnchor),
            infoStack.leadingAnchor.constraint(equalTo: iconContainer.trailingAnchor, constant: 12),
            infoStack.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            infoStack.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),
            adminBadge.widthAnchor.constraint(equalToConstant: 45),
            adminBadge.heightAnchor.constraint(equalToConstant: 24),
        ])
        // 上段全体が押せる (行き先はアカウントの設定画面)。
        let tap = UITapGestureRecognizer(target: self, action: #selector(openAccount))
        topRow.addGestureRecognizer(tap)

        // ログインボタン (未ログインのときだけ出す)。行き先は
        // 上段と同じアカウント画面 (ログインも同じ画面で扱う)。
        let loginButton = UIButton(type: .system)
        loginButton.setTitle("ログイン", for: .normal)
        loginButton.titleLabel?.font = .scaledSystemFont(ofSize: 14, weight: .semibold)
        loginButton.setTitleColor(AppPalette.text, for: .normal)
        loginButton.backgroundColor = AppPalette.secondary
        loginButton.layer.cornerRadius = 18
        loginButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 18, bottom: 8, right: 18)
        loginButton.addTarget(self, action: #selector(openAccount), for: .touchUpInside)
        self.loginButton = loginButton

        let section = UIStackView(arrangedSubviews: [topRow, loginButton])
        section.axis = .vertical
        section.alignment = .leading
        section.spacing = 12
        return section
    }

    // MARK: - 履歴の節

    /// 「履歴」の節。見出し (タップで視聴履歴の全画面へ) と、
    /// 横スクロールのサムネイルカードの並び。カードの中身は
    /// loadHistoryStrip が読み終わってから作る。
    private func makeHistorySection() -> UIView {
        let heading = makeSectionHeading("履歴")
        heading.translatesAutoresizingMaskIntoConstraints = false
        let chevron = UIImageView()
        chevron.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))?
            .withTintColor(AppPalette.metaText, renderingMode: .alwaysOriginal)
        chevron.contentMode = .center
        chevron.translatesAutoresizingMaskIntoConstraints = false
        let headingRow = UIView()
        headingRow.addSubview(heading)
        headingRow.addSubview(chevron)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: headingRow.leadingAnchor),
            heading.centerYAnchor.constraint(equalTo: headingRow.centerYAnchor),
            chevron.leadingAnchor.constraint(equalTo: heading.trailingAnchor, constant: 4),
            chevron.centerYAnchor.constraint(equalTo: headingRow.centerYAnchor),
            headingRow.heightAnchor.constraint(equalToConstant: 32),
        ])
        let tap = UITapGestureRecognizer(target: self, action: #selector(openWatchedHistory))
        headingRow.addGestureRecognizer(tap)

        let cardsStack = UIStackView()
        cardsStack.axis = .horizontal
        cardsStack.alignment = .top
        cardsStack.spacing = 12
        cardsStack.translatesAutoresizingMaskIntoConstraints = false
        self.historyCardsStack = cardsStack
        let stripScroll = UIScrollView()
        stripScroll.showsHorizontalScrollIndicator = false
        stripScroll.translatesAutoresizingMaskIntoConstraints = false
        stripScroll.addSubview(cardsStack)
        NSLayoutConstraint.activate([
            cardsStack.topAnchor.constraint(equalTo: stripScroll.contentLayoutGuide.topAnchor),
            cardsStack.bottomAnchor.constraint(equalTo: stripScroll.contentLayoutGuide.bottomAnchor),
            cardsStack.leadingAnchor.constraint(equalTo: stripScroll.contentLayoutGuide.leadingAnchor),
            cardsStack.trailingAnchor.constraint(equalTo: stripScroll.contentLayoutGuide.trailingAnchor),
            cardsStack.heightAnchor.constraint(equalTo: stripScroll.frameLayoutGuide.heightAnchor),
            stripScroll.heightAnchor.constraint(equalToConstant: 146),
        ])

        let section = UIStackView(arrangedSubviews: [headingRow, stripScroll])
        section.axis = .vertical
        section.spacing = 8
        return section
    }

    /// 視聴履歴の先頭を取り直して、履歴の節に出す (録画ホームの
    /// 視聴履歴の区切りと同じ取り方)。履歴が使えない・無いときは
    /// 節ごと隠す。
    private func loadHistoryStrip() {
        historyLoadGeneration += 1
        let generation = historyLoadGeneration
        guard WatchedHistorySync.isEnabled else {
            historyPrograms = []
            historySection?.isHidden = true
            return
        }
        let authGeneration = SettingsStore.shared.authGeneration
        let syncGeneration = SettingsStore.shared.syncGeneration
        Task { [weak self] in
            guard let self else { return }
            let ids = await WatchedHistorySync.historyVideoIDs()
            // 取得の間にログインや同期の状態が変わっていたら、
            // その結果は今の状態のものではないため使わない
            // (録画ホームと同じ考え方)。
            guard generation == self.historyLoadGeneration,
                  SettingsStore.shared.authGeneration == authGeneration,
                  SettingsStore.shared.syncGeneration == syncGeneration else { return }
            guard let ids, !ids.isEmpty,
                  let response = try? await APIClient.shared.fetchVideos(
                      page: 1, order: "ids", ids: ids)
            else {
                self.historyPrograms = []
                self.historySection?.isHidden = true
                return
            }
            self.historyPrograms = Array(response.recorded_programs.prefix(10))
            self.rebuildHistoryCards()
            self.historySection?.isHidden = self.historyPrograms.isEmpty
        }
    }

    /// 履歴カードの並びを作り直す。
    private func rebuildHistoryCards() {
        guard let cardsStack = historyCardsStack else { return }
        for subview in cardsStack.arrangedSubviews {
            cardsStack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }
        for (index, program) in historyPrograms.enumerated() {
            cardsStack.addArrangedSubview(makeHistoryCard(program: program, index: index))
        }
    }

    /// 履歴カード1枚 (サムネイル 156x88 + 番組名 + 局名)。
    /// タップでそのまま再生する。
    private func makeHistoryCard(program: RecordedProgram, index: Int) -> UIView {
        let card = UIControl()
        card.tag = index
        card.addTarget(self, action: #selector(historyCardTapped(_:)), for: .touchUpInside)
        card.translatesAutoresizingMaskIntoConstraints = false
        let thumbnail = UIImageView()
        thumbnail.backgroundColor = AppPalette.panel
        thumbnail.layer.cornerRadius = 8
        thumbnail.clipsToBounds = true
        thumbnail.contentMode = .scaleAspectFill
        // サムネイルの反映のとき、カードが別の番組に替わって
        // いないか確かめる印。
        thumbnail.tag = program.id
        thumbnail.translatesAutoresizingMaskIntoConstraints = false
        let titleLabel = UILabel()
        titleLabel.text = program.title
        titleLabel.font = .scaledSystemFont(ofSize: 13)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 2
        let channelLabel = UILabel()
        channelLabel.text = program.channel?.name ?? ""
        channelLabel.font = .scaledSystemFont(ofSize: 11.5)
        channelLabel.textColor = AppPalette.metaText
        channelLabel.numberOfLines = 1
        let textStack = UIStackView(arrangedSubviews: [titleLabel, channelLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(thumbnail)
        card.addSubview(textStack)
        NSLayoutConstraint.activate([
            card.widthAnchor.constraint(equalToConstant: 156),
            thumbnail.topAnchor.constraint(equalTo: card.topAnchor),
            thumbnail.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            thumbnail.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            thumbnail.heightAnchor.constraint(equalToConstant: 88),
            textStack.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: 6),
            textStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            textStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            textStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
        loadHistoryThumbnail(videoID: program.id, into: thumbnail)
        return card
    }

    /// 履歴カードのサムネイルを取りにいく。
    private func loadHistoryThumbnail(videoID: Int, into imageView: UIImageView) {
        Task {
            guard let data = try? await APIClient.shared.fetchThumbnail(videoID: videoID),
                  let image = UIImage(data: data) else { return }
            // カードが作り直されて別の番組になっていたら混ぜない。
            if imageView.tag == videoID {
                imageView.image = image
            }
        }
    }

    /// 履歴カードのタップ。ダウンロード済みの録画は端末内の物を
    /// 再生する (録画ホームの行のタップと同じ)。
    @objc private func historyCardTapped(_ sender: UIControl) {
        guard historyPrograms.indices.contains(sender.tag) else { return }
        let program = historyPrograms[sender.tag]
        if let record = OfflineVideoLibrary.shared.record(videoID: program.id) {
            openRecordedPlayer(PlayerViewController(
                program: record.makeProgram(), offlineRecord: record))
            return
        }
        openRecordedPlayer(PlayerViewController(program: program))
    }

    /// 入口ボタン1つ分 (高さ 54px、角丸 6px、地は background-lighten-1、
    /// アイコン 26px + 16px 空けて文字 16px)。
    /// アイコンは Web 版と同じ素材 (Fluent 公式 / Iconify の ic) を
    /// Assets.xcassets に取り込んだもので、色は文字色に合わせる。
    private func makeEntryButton(iconName: String, fallbackSystemName: String, title: String) -> EntryButtonView {
        let image = (UIImage(named: iconName)
            ?? UIImage(systemName: fallbackSystemName))?
            .withRenderingMode(.alwaysTemplate)
        let button = EntryButtonView(icon: image, title: title)
        button.heightAnchor.constraint(equalToConstant: 54).isActive = true
        return button
    }

    // MARK: - アカウント表示の更新

    /// ログインしていれば GET /api/users/me で取り直して表示する。
    /// 未ログインなら、その旨の表示にする (設定の入口はそのまま使える)。
    private var accountRefreshGeneration = 0

    private func refreshAccount() {
        accountRefreshGeneration += 1
        let generation = accountRefreshGeneration
        guard SettingsStore.shared.isLoggedIn else {
            currentUser = nil
            showLoggedOut()
            return
        }
        // 認証の世代も控える。取り直しの間に別のアカウントへ
        // 切り替わっていたら、前の情報は今の表示へ混ぜない。
        let authGenerationAtStart = SettingsStore.shared.authGeneration
        // 前のアカウントのアイコンが残ったまま新しい表示に
        // 見えないよう、取り直しの開始時点で消しておく
        // (新しいアイコンが取れたら差し替える)。
        iconPhotoView.image = nil
        iconPhotoView.isHidden = true
        iconGlyphView.isHidden = false
        Task { [weak self] in
            guard let self, generation == self.accountRefreshGeneration else { return }
            do {
                let user = try await APIClient.shared.fetchCurrentUser()
                guard generation == self.accountRefreshGeneration,
                      SettingsStore.shared.authGeneration == authGenerationAtStart else { return }
                self.currentUser = user
                self.nameLabel.text = user.name
                self.adminBadge.isHidden = !user.is_admin
                self.idLabel.text = "User ID: \(user.id)"
                self.idLabel.isHidden = false
                self.loginButton?.isHidden = true
                // アイコンは取れたら差し替える。失敗したら placeholder のまま。
                // 取得の後にも世代を確かめる (アイコンだけ遅れて届いた
                // 前のアカウントの画像が、新しい表示に混ざらないため)。
                if let data = try? await APIClient.shared.fetchCurrentUserIcon(),
                   let image = UIImage(data: data) {
                    guard generation == self.accountRefreshGeneration,
                          SettingsStore.shared.authGeneration == authGenerationAtStart
                    else { return }
                    self.iconPhotoView.image = image
                    self.iconPhotoView.isHidden = false
                    self.iconGlyphView.isHidden = true
                }
            } catch {
                guard generation == self.accountRefreshGeneration else { return }
                // 期限切れ・接続不可などで取れなかったときは、保存済みの
                // ユーザー名だけ出して ID は出さない (「未ログイン」と
                // 決めつけると、単なる接続失敗のときに誤解を招くため)。
                self.currentUser = nil
                let stored = SettingsStore.shared.username
                self.nameLabel.text = stored.isEmpty ? "ログインしていません" : stored
                self.adminBadge.isHidden = true
                self.idLabel.isHidden = true
                self.iconPhotoView.isHidden = true
                self.iconGlyphView.isHidden = false
                // ログイン自体は済んでいるため、ログインボタンは出さない。
                self.loginButton?.isHidden = true
            }
        }
    }

    /// 未ログイン時の表示 (Web 版と同じ文言)。
    private func showLoggedOut() {
        nameLabel.text = "ログインしていません"
        adminBadge.isHidden = true
        idLabel.text = "Not logged in"
        idLabel.isHidden = false
        iconPhotoView.image = nil
        iconPhotoView.isHidden = true
        iconGlyphView.isHidden = false
        loginButton?.isHidden = false
    }

    // MARK: - 行き先

    @objc private func openSettings() {
        // 設定は階層化したため、まず分類一覧を開く (Web 版と同じ構造)。
        navigationController?.pushViewController(SettingsCategoryViewController(), animated: true)
    }

    @objc private func openAccount() {
        navigationController?.pushViewController(AccountSettingsViewController(), animated: true)
    }

    @objc private func openMyList() {
        navigationController?.pushViewController(MylistViewController(), animated: true)
    }

    @objc private func openWatchedHistory() {
        navigationController?.pushViewController(WatchedHistoryViewController(), animated: true)
    }

    @objc private func openOfflineVideos() {
        navigationController?.pushViewController(OfflineVideosViewController(), animated: true)
    }

    @objc private func openCaptures() {
        navigationController?.pushViewController(CapturesViewController(), animated: true)
    }

}

/// マイページの入口ボタン。アイコン 26px と文字 16px を左寄せで
/// 並べた、グループリストの行に寄せた形 (角丸 10px)。
/// 押している間だけ地を pressed にする (波紋は使わない)。
final class EntryButtonView: UIControl {
    private let backgroundView = UIView()
    /// 左端のアイコン。表紙を出す行では隠して表紙に差し替えるため保持する。
    private let iconView = UIImageView()
    /// 行の文字。サーバーの版のように、後から差し替える行があるため保持する。
    private let titleLabel = UILabel()
    /// 行の右側に出す明細 (オフライン動画の件数と合計容量など)。
    /// 設定した行だけに出し、他の行の見た目は変えない。
    private let detailLabel = UILabel()
    /// 明細があるときだけ、題名が明細の下に隠れないよう右端を寄せる制約。
    private var titleTrailingToDetailConstraint: NSLayoutConstraint?
    /// 題名の左端の寄せ先 (通常はアイコン、表紙を出すときは表紙)。
    private var titleLeadingToIconConstraint: NSLayoutConstraint?
    private var titleLeadingToCoverConstraint: NSLayoutConstraint?
    /// 表紙の入れ物 (YouTube のライブラリの行と同じ、後ろにカードが
    /// 重なった見せ方)。表紙を設定した行だけに出し、他の行の
    /// 見た目は変えない。
    private let coverContainer = UIView()
    private let coverBackView = UIView()
    private let coverImageView = UIImageView()

    init(icon: UIImage?, title: String) {
        super.init(frame: .zero)
        backgroundView.backgroundColor = AppPalette.panel
        backgroundView.layer.cornerRadius = 10
        backgroundView.isUserInteractionEnabled = false
        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backgroundView)

        iconView.image = icon
        iconView.tintColor = AppPalette.text
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = title
        titleLabel.font = .scaledSystemFont(ofSize: 16)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = .scaledSystemFont(ofSize: 13)
        detailLabel.textColor = AppPalette.metaText
        detailLabel.isHidden = true
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        // 表紙 (初期は隠す)。表の絵の後ろに、少しずらした地を
        // 1枚重ねて「カードが積み重なっている」見せ方にする。
        coverContainer.isHidden = true
        coverContainer.isUserInteractionEnabled = false
        coverContainer.translatesAutoresizingMaskIntoConstraints = false
        coverBackView.backgroundColor = AppPalette.pressed
        coverBackView.layer.cornerRadius = 6
        coverBackView.translatesAutoresizingMaskIntoConstraints = false
        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverImageView.layer.cornerRadius = 6
        coverImageView.backgroundColor = AppPalette.pressed
        coverImageView.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(coverBackView)
        coverContainer.addSubview(coverImageView)
        backgroundView.addSubview(iconView)
        backgroundView.addSubview(coverContainer)
        backgroundView.addSubview(titleLabel)
        backgroundView.addSubview(detailLabel)
        titleTrailingToDetailConstraint = titleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: detailLabel.leadingAnchor, constant: -12)
        titleLeadingToIconConstraint = titleLabel.leadingAnchor.constraint(
            equalTo: iconView.trailingAnchor, constant: 16)
        titleLeadingToCoverConstraint = titleLabel.leadingAnchor.constraint(
            equalTo: coverContainer.trailingAnchor, constant: 14)
        titleLeadingToCoverConstraint?.isActive = false
        NSLayoutConstraint.activate([
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),
            iconView.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor, constant: 16),
            iconView.centerYAnchor.constraint(equalTo: backgroundView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 26),
            iconView.heightAnchor.constraint(equalToConstant: 26),
            coverContainer.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor, constant: 16),
            coverContainer.centerYAnchor.constraint(equalTo: backgroundView.centerYAnchor),
            coverContainer.widthAnchor.constraint(equalToConstant: 70),
            coverContainer.heightAnchor.constraint(equalToConstant: 44),
            coverBackView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            coverBackView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            coverBackView.widthAnchor.constraint(equalToConstant: 64),
            coverBackView.heightAnchor.constraint(equalToConstant: 36),
            coverImageView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),
            coverImageView.widthAnchor.constraint(equalToConstant: 64),
            coverImageView.heightAnchor.constraint(equalToConstant: 36),
            titleLabel.centerYAnchor.constraint(equalTo: backgroundView.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: backgroundView.trailingAnchor, constant: -16),
            detailLabel.trailingAnchor.constraint(equalTo: backgroundView.trailingAnchor, constant: -16),
            detailLabel.centerYAnchor.constraint(equalTo: backgroundView.centerYAnchor),
        ])
        titleLeadingToIconConstraint?.isActive = true
    }

    /// 行の左端を表紙 (サムネイル) に差し替える。nil のときは
    /// アイコンの表示に戻す (中身が空の行はアイコンのまま)。
    func updateCover(_ image: UIImage?) {
        if let image {
            coverImageView.image = image
            coverContainer.isHidden = false
            iconView.isHidden = true
            titleLeadingToIconConstraint?.isActive = false
            titleLeadingToCoverConstraint?.isActive = true
        } else {
            coverImageView.image = nil
            coverContainer.isHidden = true
            iconView.isHidden = false
            titleLeadingToCoverConstraint?.isActive = false
            titleLeadingToIconConstraint?.isActive = true
        }
    }

    /// 行の文字を差し替える (サーバーの版のように、開いてから値が届く行用)。
    func updateTitle(_ title: String) {
        titleLabel.text = title
    }

    /// 行の右側の明細を差し替える。nil や空のときは明細を隠し、
    /// 題名の右端の寄せも元に戻す。
    func updateDetail(_ detail: String?) {
        if let detail, !detail.isEmpty {
            detailLabel.text = detail
            detailLabel.isHidden = false
            titleTrailingToDetailConstraint?.isActive = true
        } else {
            detailLabel.text = nil
            detailLabel.isHidden = true
            titleTrailingToDetailConstraint?.isActive = false
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet {
            backgroundView.backgroundColor = isHighlighted ? AppPalette.pressed : AppPalette.panel
        }
    }

    override var isEnabled: Bool {
        didSet {
            // バージョン表示のように押せない行は、見た目を変えず操作だけ止める。
            backgroundView.backgroundColor = AppPalette.panel
        }
    }
}

// MARK: - タブの再タップで一番上へ

extension MyPageViewController: TabRootScrollingToTop {
    func scrollTabContentToTop() {
        mainScrollView?.scrollToTopForTabRetap()
    }
}
