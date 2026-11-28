import UIKit

/// 生放送のチャンネル一覧。上部のカテゴリ切り替え (ピン留め／地デジ／BS／CS など) で絞り込み、
/// 2列グリッドのタイルに、局ロゴと局名、今の番組 (題名と時刻) を出す。
/// 次の番組と番組の説明文はタイルには出さない (再生画面で見られる)。
/// タイルの隅のピンのボタンでピン留めを付け外しでき、ピン留めした
/// チャンネルは先頭の「ピン留め」の分類に、ピン留めした順で並ぶ
/// (Web 版のテレビ一覧と同じ。状態は利用者設定に保存され、同期が
/// 入っていれば Web 版ともやり取りされる)。
/// タイルは独立した角丸の面で、下端に放送中番組の進み具合のバーが付く。
///
/// 画面の組み立て:
/// - ロゴ帯とカテゴリ帯は画面側の重ね物 (headerContainer) に置き、横には動かさない。
///   縦スクロールでは、ロゴ帯が上に流れていきカテゴリ帯が上端に残る今の動きを、
///   重ね物全体の位置をスクロール量でずらして再現する (ロゴ帯の高さぶんまで)。
/// - 一覧はカテゴリごとに1台ずつ用意する。横ドラッグでは今のページと隣のページを
///   横に並べ、指に付いて一緒に滑らせる (透けて重なることはない)。
///   離した位置 (半分超え) と勢いで、隣へ進むか元に戻るかが決まる。
///   カテゴリの選択は標準の切り替え部品が受け持ち、ページの移行が終わった時点で切り替わる。
final class LiveListViewController: UIViewController, UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
    private let headerView = SPHeaderView()
    /// ロゴ帯とカテゴリ帯をまとめた画面側の重ね物。縦スクロールに合わせて
    /// 上へずらし、カテゴリ帯だけが上端に残る形にする。横には動かさない。
    private let headerContainer = UIView()
    private var headerTopConstraint: NSLayoutConstraint?
    private var headerHeightConstraint: NSLayoutConstraint?
    /// ステータスバーの帯 (セーフエリアの上端より上) を覆う地の板。
    /// 重ね物はセーフエリアの上端を起点に上へ流れるため、ロゴ帯の
    /// 高さぶん流れてもロゴはステータスバーの帯の中に残って見えて
    /// しまう。その帯を地の色で覆い、流れ込んだロゴが見えない
    /// ようにする (実機の動画で確認した不具合の直し、2026-11-28)。
    private let topCoverView = UIView()
    private let categoryBar = UIView()
    private var categoryBarHeightConstraint: NSLayoutConstraint?
    /// カテゴリ切り替えは標準の UISegmentedControl に任せる。
    /// 以前は自前のガラスカプセルに印を手で合わせていたが、
    /// 最初に開いたときだけ印の縦位置がずれる問題があり、
    /// 部品ごと標準に替えた (live-grid-drift の報告書)。
    private let categorySegmentedControl = UISegmentedControl()
    /// ページ (カテゴリごとの一覧) を並べる受け枠。中身は横に滑るため切り抜く。
    private let pagerContainer = UIView()
    /// 横ドラッグでページを移るためのしぐさ。受け枠に1つだけ付け、
    /// どのページが出ていても、カードの上からでも、同じ条件で拾えるようにする
    /// (以前は一覧ごとに付けていて、向きの判定も不安定だった)。
    private let pagePan = UIPanGestureRecognizer()
    /// いま出ているページの一覧。tag にカテゴリの順番を持たせ、
    /// データの出し分けに使う。
    private var currentGridView: UICollectionView!
    /// 横ドラッグ・タップ切り替えの最中だけ隣に並ぶページの一覧。
    private var neighborGridView: UICollectionView?
    /// ページの受け枠の大きさの控え。変わったらタイルの幅を
    /// 決め直すために使う。
    private var lastPagerSize: CGSize = .zero
    private let refreshControl = UIRefreshControl()
    private let statusLabel = UILabel()

    /// ピン留めの分類を表す種別名 (API の種別とは別の、アプリ内の印)。
    private static let pinnedGroupType = "PINNED"

    private var groups: [(type: String, channels: [LiveChannel])] = []
    private var selectedGroupIndex = 0
    private var isLoading = false
    private var loadedBaseURLString: String?
    /// 直近に取得できたチャンネル情報 (応答そのままの控え)。
    /// ピン留めの付け外しでは再取得せず、この控えから一覧を組み直す。
    private var lastResponse: LiveChannelsResponse?
    /// 一覧を一度でも組み立てたか (初回だけ、表示する分類の初期値を
    /// Web 版と同じ決め方にするため)。
    private var hasBuiltGroups = false
    /// ピン留めの付け外しのときに画面下へ短く出す知らせ。
    private let noticeView = UIView()
    private let noticeLabel = UILabel()
    private var noticeDismissWork: DispatchWorkItem?

    /// ページ切り替え (ドラッグ／タップのアニメーション) の最中かどうか。
    /// この間は縦スクロールでヘッダーを動かさない (ドラッグ側が受け持つ)。
    private var isPageTransitioning = false
    /// ドラッグ中の控え。隣のページが無い端では targetIndex が nil になる。
    private struct PageDrag {
        var targetIndex: Int?
        /// 進む向き (+1 = 次のカテゴリ、-1 = 前のカテゴリ)。
        var step: Int
        /// ドラッグ開始時点でロゴ帯が隠れていた量 (0〜ロゴ帯の高さ)。
        var startHeaderHidden: CGFloat
    }
    private var pageDrag: PageDrag?

    /// 局ロゴのキャッシュと、ロゴが無かった局の控え (再取得を避ける)。
    private let logoCache = NSCache<NSString, UIImage>()
    private var failedLogoIDs: Set<String> = []
    /// ロゴを取得中の局。同じロゴを何度も取りに行かないための
    /// 重ね防ぎ (録画一覧と同じ)。
    private var logoLoadingIDs: Set<String> = []

    /// カテゴリ帯の高さ (Web 版の channels-tab と同じ 64px)。
    /// カテゴリが無い (読み込み前・0件) ときは 0 にして帯自体を出さない。
    private var categoryBarHeight: CGFloat { groups.isEmpty ? 0 : 64 }
    /// 一覧の上端に空ける量 (ロゴ帯 + カテゴリ帯)。ページの先頭では
    /// この分だけ下からカードが始まり、重ね物と重ならない。
    private var tablesTopInset: CGFloat { SPHeaderView.height + categoryBarHeight }

    /// 指定したカテゴリのチャンネル。
    private func channels(forGroupAt index: Int) -> [LiveChannel] {
        guard groups.indices.contains(index) else { return [] }
        return groups[index].channels
    }

    init() {
        super.init(nibName: nil, bundle: nil)
        // この画面ではナビゲーションバーを隠すため見出しには出ない。
        // 押し込んだ先の画面の戻るボタンの文字としてだけ残してある。
        title = "生放送"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background

        // 並びは Web 版のスマホ縦どおり、ロゴ帯 → カテゴリ帯 → カードの順。
        // ロゴ帯とカテゴリ帯は画面側の重ね物に置く。ページ (一覧) の先頭では
        // 重ね物の下にカードが来て、縦スクロールでロゴ帯が流れ終わると
        // カテゴリ帯だけが上端に残る (重ね物の位置をスクロールでずらす)。
        // ロゴのタップでは Web 版のリンク先 (/tv/ = この画面) に合わせて生放送タブへ移る。
        headerView.onLogoTap = { [weak self] in
            self?.mainTabBarController?.selectedIndex = 0
        }

        setupCategoryBar()

        // ページの受け枠は、今までの一覧と同じ場所 (画面の上端から下端まで) に敷く。
        pagerContainer.backgroundColor = AppPalette.background
        pagerContainer.clipsToBounds = true
        pagerContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pagerContainer)

        // 横ドラッグのしぐさは受け枠に付ける (一覧より先に用意し、
        // 一覧側のスクロールには、このしぐさが不成立になるまで待ってもらう)。
        pagePan.addTarget(self, action: #selector(handlePagePan(_:)))
        pagePan.delegate = self
        pagerContainer.addGestureRecognizer(pagePan)

        currentGridView = makeGridView(groupIndex: 0)
        pagerContainer.addSubview(currentGridView)
        refreshControl.tintColor = AppPalette.accent
        refreshControl.addTarget(self, action: #selector(refresh), for: .valueChanged)
        currentGridView.refreshControl = refreshControl

        setupHeader()

        statusLabel.textAlignment = .center
        statusLabel.textColor = AppPalette.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        setupNoticeView()

        NSLayoutConstraint.activate([
            pagerContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            pagerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pagerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pagerContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }

    /// 画面下の知らせ (Web 版の下部に出るお知らせと同じ役割) を置く。
    /// 普段は透明で、ピン留めの付け外しのときだけ短く出す。
    private func setupNoticeView() {
        noticeView.backgroundColor = AppPalette.pressed
        noticeView.layer.cornerRadius = 8
        noticeView.layer.shadowColor = UIColor.black.cgColor
        noticeView.layer.shadowOpacity = 0.4
        noticeView.layer.shadowRadius = 6
        noticeView.layer.shadowOffset = CGSize(width: 0, height: 2)
        noticeView.alpha = 0
        noticeView.isUserInteractionEnabled = false
        noticeView.translatesAutoresizingMaskIntoConstraints = false
        noticeLabel.font = .scaledSystemFont(ofSize: 14)
        noticeLabel.textColor = AppPalette.text
        noticeLabel.numberOfLines = 0
        noticeLabel.translatesAutoresizingMaskIntoConstraints = false
        noticeView.addSubview(noticeLabel)
        view.addSubview(noticeView)
        NSLayoutConstraint.activate([
            noticeView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            // 浮きボタンと同じく、下部バーの上に 16px 浮かせる。
            noticeView.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            noticeView.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            noticeView.trailingAnchor.constraint(
                lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            noticeLabel.topAnchor.constraint(equalTo: noticeView.topAnchor, constant: 10),
            noticeLabel.bottomAnchor.constraint(equalTo: noticeView.bottomAnchor, constant: -10),
            noticeLabel.leadingAnchor.constraint(equalTo: noticeView.leadingAnchor, constant: 16),
            noticeLabel.trailingAnchor.constraint(equalTo: noticeView.trailingAnchor, constant: -16),
        ])
    }

    /// 知らせを出して、少し経ったら消す。続けて出されたときは
    /// 前の分の消去を取り消して、新しい文面に差し替える。
    private func showNotice(_ text: String) {
        noticeLabel.text = text
        noticeDismissWork?.cancel()
        UIView.animate(withDuration: 0.2) { self.noticeView.alpha = 1 }
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.3) { self?.noticeView.alpha = 0 }
        }
        noticeDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    /// ロゴ帯とカテゴリ帯の重ね物を画面の上に置く。
    /// 上端の位置は縦スクロールに合わせてずらす (ロゴ帯の高さぶんまで)。
    private func setupHeader() {
        headerContainer.backgroundColor = AppPalette.background
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerContainer)

        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(headerView)
        headerContainer.addSubview(categoryBar)

        headerTopConstraint = headerContainer.topAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.topAnchor)
        // 読み込み前はカテゴリが無いため、高さはロゴ帯だけにしておく。
        // カテゴリが届いたら updateHeaderMetrics で広げる。
        headerHeightConstraint = headerContainer.heightAnchor.constraint(
            equalToConstant: SPHeaderView.height)
        NSLayoutConstraint.activate([
            headerTopConstraint!,
            headerHeightConstraint!,
            headerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerView.topAnchor.constraint(equalTo: headerContainer.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: SPHeaderView.height),
            categoryBar.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
            categoryBar.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
            categoryBar.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            categoryBarHeightConstraint!,
        ])

        // ステータスバーの帯を覆う板を、重ね物より上に置く。
        // ロゴ帯が上へ流れ切ったとき、カテゴリ帯はセーフエリアの
        // 上端に残り、ロゴはこの板の裏に隠れて完全に見えなくなる。
        topCoverView.backgroundColor = AppPalette.background
        topCoverView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topCoverView)
        NSLayoutConstraint.activate([
            topCoverView.topAnchor.constraint(equalTo: view.topAnchor),
            topCoverView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topCoverView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topCoverView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
        ])
    }

    /// カテゴリごとのページ (一覧) を作る。先頭の位置は重ね物の下に合わせる。
    /// 横ドラッグのしぐさ自体は受け枠側に1つだけある (pagePan) ため、
    /// ここでは縦スクロールに、そのしぐさの成否を待つ決まりだけを付ける。
    /// 並びは2列グリッド: 左右の余白 8px、タイルの間隔 10px、
    /// 先頭の上は 10px、下端は 12px (以前のカード一覧の余白と同じ)。
    private func makeGridView(groupIndex: Int) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 10
        layout.sectionInset = UIEdgeInsets(top: 10, left: 8, bottom: 12, right: 8)
        let grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        grid.tag = groupIndex
        grid.dataSource = self
        grid.delegate = self
        grid.register(LiveChannelTileCell.self, forCellWithReuseIdentifier: LiveChannelTileCell.reuseID)
        grid.backgroundColor = AppPalette.background
        grid.contentInset = UIEdgeInsets(top: tablesTopInset, left: 0, bottom: 0, right: 0)
        grid.scrollIndicatorInsets = UIEdgeInsets(top: tablesTopInset, left: 0, bottom: 0, right: 0)
        grid.contentOffset = CGPoint(x: 0, y: -tablesTopInset)
        // 縦スクロールは、横ドラッグのしぐさ (受け枠の pagePan) が
        // 不成立になるまで待つ。横方向のときはページ送りが先に拾い、
        // 縦方向のときはこのしぐさが即座に不成立になってスクロールが始まる。
        // どのページが表示中になっても同じ決まりが要るため、作るたびに付ける。
        grid.panGestureRecognizer.require(toFail: pagePan)
        configureEmptyState(for: grid)
        return grid
    }

    /// ピン留めの分類が空のときだけ、そのページの地に説明を出す
    /// (Web 版のピン留めタブの空表示と同じ文面・置き方)。
    /// それ以外のページ・ピン留めがあるときは何も出さない。
    private func configureEmptyState(for grid: UICollectionView) {
        guard groups.indices.contains(grid.tag),
              groups[grid.tag].type == Self.pinnedGroupType,
              groups[grid.tag].channels.isEmpty else {
            grid.backgroundView = nil
            return
        }
        let container = UIView()
        let titleLabel = UILabel()
        titleLabel.text = "ピン留めされているチャンネルが\nありません。"
        titleLabel.font = .scaledSystemFont(ofSize: 22, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        let descriptionLabel = UILabel()
        descriptionLabel.text = "各チャンネルのピン アイコンから、よくみる\nチャンネルをこのタブにピン留めできます。"
        descriptionLabel.font = .scaledSystemFont(ofSize: 15)
        descriptionLabel.textColor = AppPalette.metaText
        descriptionLabel.textAlignment = .center
        descriptionLabel.numberOfLines = 0
        let noteLabel = UILabel()
        noteLabel.text = "チャンネルをピン留めすると、\nこのタブが最初に表示されます。"
        noteLabel.font = .scaledSystemFont(ofSize: 15)
        noteLabel.textColor = AppPalette.metaText
        noteLabel.textAlignment = .center
        noteLabel.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [titleLabel, descriptionLabel, noteLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.setCustomSpacing(16, after: titleLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            // ページの先頭は重ね物 (ロゴ帯+カテゴリ帯) の下に隠れるため、
            // その分だけ中心を下へずらして見える範囲の中央に寄せる。
            stack.centerYAnchor.constraint(
                equalTo: container.centerYAnchor, constant: tablesTopInset / 2),
            stack.leadingAnchor.constraint(
                greaterThanOrEqualTo: container.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(
                lessThanOrEqualTo: container.trailingAnchor, constant: -24),
        ])
        grid.backgroundView = container
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // ページ切り替えの最中は枠をドラッグ／アニメーション側が動かすため触らない。
        guard !isPageTransitioning else { return }
        currentGridView.frame = pagerContainer.bounds
        // 画面の幅が変わったら (回転など)、タイルの幅と高さを決め直す。
        if lastPagerSize != pagerContainer.bounds.size {
            lastPagerSize = pagerContainer.bounds.size
            currentGridView.collectionViewLayout.invalidateLayout()
            neighborGridView?.collectionViewLayout.invalidateLayout()
        }
    }

    /// 上部のカテゴリ切り替え。標準の UISegmentedControl を
    /// 帯の幅いっぱいに置き、縦は帯の中央に合わせる。
    /// 項目の組み直しは rebuildCategoryControl、選択の反映は
    /// updateCategoryHighlight で行う。
    /// 帯そのものは画面側の重ね物 (headerContainer) の下段に置かれ、横には動かない。
    private func setupCategoryBar() {
        categoryBar.backgroundColor = AppPalette.background
        categoryBar.translatesAutoresizingMaskIntoConstraints = false
        categoryBarHeightConstraint = categoryBar.heightAnchor.constraint(equalToConstant: 0)

        categorySegmentedControl.translatesAutoresizingMaskIntoConstraints = false
        categorySegmentedControl.addTarget(
            self, action: #selector(categorySegmentChanged(_:)), for: .valueChanged)
        categoryBar.addSubview(categorySegmentedControl)
        NSLayoutConstraint.activate([
            categorySegmentedControl.leadingAnchor.constraint(
                equalTo: categoryBar.leadingAnchor, constant: 12),
            categorySegmentedControl.trailingAnchor.constraint(
                equalTo: categoryBar.trailingAnchor, constant: -12),
            categorySegmentedControl.centerYAnchor.constraint(
                equalTo: categoryBar.centerYAnchor),
        ])
        categoryBar.isHidden = true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        autoRefreshTimer?.invalidate()
        autoRefreshTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        // 先頭画面ではシステムのナビゲーションバー (ページ名の見出し) を隠し、
        // Web 版のスマホ縦と同じく自前のヘッダーだけを出す。
        // 押し込んだ先の再生画面では戻るボタンが要るため、隠すのはこの画面の間だけ。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        let current = SettingsStore.shared.baseURL?.absoluteString
        if groups.isEmpty || current != loadedBaseURLString {
            refresh()
        }
    }


    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        autoRefreshTimer?.invalidate()
        autoRefreshTimer = nil
        // 再生画面など、押し込んだ先ではナビゲーションバーを元に戻す。
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    // MARK: - カテゴリ切り替え (タップと横ドラッグ)

    /// カテゴリ切り替え部品の選択が変わったとき。今までボタンが
    /// 受け持っていた、ページが横へ滑る切り替えへつなぐ。
    @objc private func categorySegmentChanged(_ sender: UISegmentedControl) {
        let target = sender.selectedSegmentIndex
        guard groups.indices.contains(target) else { return }
        if isPageTransitioning || target == selectedGroupIndex {
            // 切り替えの最中や同じ項目のときは、表示を選択中の項目へ戻す。
            sender.selectedSegmentIndex = selectedGroupIndex
            return
        }
        switchToGroup(at: target)
    }

    /// 指定した順番の分類へ、ページが横へ滑る動きで移る。
    /// 新しいページは先頭から出す。
    private func switchToGroup(at target: Int) {
        guard !isPageTransitioning, target != selectedGroupIndex,
              groups.indices.contains(target) else { return }
        let step = target > selectedGroupIndex ? 1 : -1
        isPageTransitioning = true
        currentGridView.isScrollEnabled = false
        let width = pagerContainer.bounds.width
        let neighbor = makeGridView(groupIndex: target)
        neighbor.isScrollEnabled = false
        neighbor.frame = CGRect(
            x: CGFloat(step) * width, y: 0,
            width: width, height: pagerContainer.bounds.height)
        pagerContainer.addSubview(neighbor)
        neighborGridView = neighbor
        pageDrag = PageDrag(
            targetIndex: target, step: step, startHeaderHidden: currentHeaderHidden())
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseInOut], animations: {
            self.currentGridView.frame.origin.x = -CGFloat(step) * width
            neighbor.frame.origin.x = 0
            // 新しいページは先頭から出るため、ロゴ帯も先頭の位置に戻す。
            self.headerTopConstraint?.constant = 0
            self.view.layoutIfNeeded()
        }, completion: { _ in
            self.finalizeCategorySwitch(toGrid: neighbor, index: target)
            self.pageDrag = nil
        })
    }

    /// 横ドラッグのしぐさが成立するかどうか。横方向の動きのときだけ true を返し、
    /// 縦方向のときは false で即座に不成立にすることで、縦スクロールが
    /// 遅れずに始まるようにする (一覧側のスクロールはこの判定を待つ)。
    /// 向きの判定は、速度が出ていれば速度、無ければ移動量という具合に、
    /// 1つのベクトルでそろえて行う。以前は軸ごとに移動量と速度を
    /// 混ぜて比べていたため、横へ引いても縦の速度の揺れに負けて
    /// 「縦」と判定され、特に右向きやカードの上で拾えないことがあった。
    /// 左右どちらの向きでも、判定はこの1か所で同じ条件にしている。
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan === pagePan else {
            return true
        }
        guard !isPageTransitioning, groups.count > 1 else {
            return false
        }
        let velocity = pan.velocity(in: pagerContainer)
        let translation = pan.translation(in: pagerContainer)
        let useVelocity = abs(velocity.x) > 1 || abs(velocity.y) > 1
        let dx = useVelocity ? velocity.x : translation.x
        let dy = useVelocity ? velocity.y : translation.y
        return abs(dx) > abs(dy)
    }

    @objc private func handlePagePan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            startPageDrag(
                initialTranslationX: pan.translation(in: pagerContainer).x,
                initialVelocity: pan.velocity(in: pagerContainer))
        case .changed:
            updatePageDrag(translationX: pan.translation(in: pagerContainer).x)
        case .ended, .cancelled:
            finishPageDrag(
                translationX: pan.translation(in: pagerContainer).x,
                velocity: pan.velocity(in: pagerContainer))
        default:
            break
        }
    }

    /// ドラッグの開始。進む向きに隣のページがあれば、そのページを横に並べておく。
    /// 端で隣が無い場合はページを用意せず、抵抗付きの小さな動きだけにする。
    private func startPageDrag(initialTranslationX: CGFloat, initialVelocity: CGPoint) {
        // 左へ払う動きで次のカテゴリ、右で前のカテゴリ。
        // 向きは、開始時点までの移動量が読み取れればそちらを優先し、
        // 読み取れないときは速度で決める (ゆっくりしたドラッグでは
        // 開始時点の速度がほぼ 0 になり、向きを取り違えるため)。
        let directionX = abs(initialTranslationX) > 2 ? initialTranslationX : initialVelocity.x
        let step = directionX < 0 ? 1 : -1
        let target = selectedGroupIndex + step
        isPageTransitioning = true
        currentGridView.isScrollEnabled = false
        var drag = PageDrag(
            targetIndex: nil, step: step, startHeaderHidden: currentHeaderHidden())
        if groups.indices.contains(target) {
            let width = pagerContainer.bounds.width
            let neighbor = makeGridView(groupIndex: target)
            neighbor.isScrollEnabled = false
            neighbor.frame = CGRect(
                x: CGFloat(step) * width, y: 0,
                width: width, height: pagerContainer.bounds.height)
            pagerContainer.addSubview(neighbor)
            neighborGridView = neighbor
            drag.targetIndex = target
        }
        pageDrag = drag
    }

    /// ドラッグ中の追随。今のページと隣のページを指の移動量そのままで動かし、
    /// ロゴ帯の位置も進み具合に連動させる。
    /// 隣が無い端では、移動量を小さく抑えて「これ以上行けない」感触にする。
    private func updatePageDrag(translationX rawX: CGFloat) {
        guard let drag = pageDrag else { return }
        let width = pagerContainer.bounds.width
        guard width > 0 else { return }
        var tx = rawX
        if drag.targetIndex != nil {
            // 進む方向への移動量 (正で前進)。逆向きへは抵抗を付ける。
            let toward = -CGFloat(drag.step) * rawX
            if toward >= 0 {
                tx = max(-width, min(width, rawX))
            } else {
                tx = rawX * 0.25
            }
            let progress = min(max(toward / width, 0), 1)
            currentGridView.frame.origin.x = tx
            neighborGridView?.frame.origin.x = CGFloat(drag.step) * width + tx
            // 隣のページは先頭 (ロゴ帯が見える状態) から来るため、
            // ロゴ帯の隠れ具合も進み具合に合わせて戻していく。
            headerTopConstraint?.constant = -(drag.startHeaderHidden * (1 - progress))
        } else {
            // 端: 隣が無いので、少しだけ動いて止まる。
            tx = max(-44, min(44, rawX * 0.2))
            currentGridView.frame.origin.x = tx
        }
    }

    /// ドラッグの終わり。半分以上引いていたら隣へ進み、勢いが付いていれば
    /// 少ない移動でも進む。それ以外は元のページへ戻る。
    private func finishPageDrag(translationX rawX: CGFloat, velocity: CGPoint) {
        guard let drag = pageDrag else { return }
        let width = pagerContainer.bounds.width
        var shouldComplete = false
        if drag.targetIndex != nil {
            let toward = -CGFloat(drag.step) * rawX
            let progress = toward / max(width, 1)
            let towardVelocity = -CGFloat(drag.step) * velocity.x
            shouldComplete = progress > 0.5 || (towardVelocity > 550 && progress > 0.12)
        }
        animatePageSlide(complete: shouldComplete, drag: drag)
    }

    /// ドラッグの締めのアニメーション。進む場合は隣のページを所定の位置まで、
    /// 戻る場合は今のページとロゴ帯を開始時点の状態まで、それぞれ滑らせる。
    private func animatePageSlide(complete: Bool, drag: PageDrag) {
        let width = pagerContainer.bounds.width
        let neighbor = neighborGridView
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut], animations: {
            if complete, let neighbor, let target = drag.targetIndex {
                self.currentGridView.frame.origin.x = -CGFloat(drag.step) * width
                neighbor.frame.origin.x = 0
                self.headerTopConstraint?.constant = 0
            } else {
                self.currentGridView.frame.origin.x = 0
                if let neighbor {
                    neighbor.frame.origin.x = CGFloat(drag.step) * width
                }
                self.headerTopConstraint?.constant = -(drag.startHeaderHidden)
            }
            self.view.layoutIfNeeded()
        }, completion: { _ in
            if complete, let neighbor, let target = drag.targetIndex {
                self.finalizeCategorySwitch(toGrid: neighbor, index: target)
            } else {
                neighbor?.removeFromSuperview()
                self.neighborGridView = nil
                self.currentGridView.isScrollEnabled = true
                self.isPageTransitioning = false
            }
            self.pageDrag = nil
        })
    }

    /// ページの入れ替えの後片付け。隣だったページを今のページにし、
    /// 引っ張り直しの下準備と、選択中の項目の切り替え部品への反映を付け直す。
    private func finalizeCategorySwitch(toGrid newGrid: UICollectionView, index: Int) {
        let old = currentGridView
        old?.refreshControl = nil
        old?.removeFromSuperview()
        currentGridView = newGrid
        neighborGridView = nil
        selectedGroupIndex = index
        configureEmptyState(for: newGrid)
        newGrid.isScrollEnabled = true
        newGrid.refreshControl = refreshControl
        newGrid.frame = pagerContainer.bounds
        updateCategoryHighlight()
        updateHeaderPosition()
        isPageTransitioning = false
    }


    /// 選ばれている項目を、標準の切り替え部品へ反映する。
    /// プログラムから selectedSegmentIndex を変えても
    /// valueChanged は飛ばないため、切り替えの動きとは混ざらない。
    private func updateCategoryHighlight() {
        categorySegmentedControl.selectedSegmentIndex = selectedGroupIndex
    }

    // MARK: - ヘッダー (ロゴ帯 + カテゴリ帯) の位置

    /// いまのページのスクロールで、ロゴ帯がどれだけ隠れているか (0〜ロゴ帯の高さ)。
    private func currentHeaderHidden() -> CGFloat {
        let scrolled = currentGridView.contentOffset.y + tablesTopInset
        return min(max(scrolled, 0), SPHeaderView.height)
    }

    /// 重ね物の位置を、いまのページのスクロールに合わせる。
    /// ロゴ帯が流れ終わるまでは一緒に上がり、それ以降はカテゴリ帯が上端に残る。
    private func updateHeaderPosition() {
        headerTopConstraint?.constant = -currentHeaderHidden()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // ページ切り替えの最中は、ヘッダーの位置はドラッグ／アニメーション側が受け持つ。
        guard scrollView === currentGridView, !isPageTransitioning else { return }
        updateHeaderPosition()
    }

    /// カテゴリの有無に合わせて、重ね物の高さとページの上端の空きを直す。
    /// 先頭にいたページは、先頭のまま見えるよう位置も合わせ直す。
    private func updateHeaderMetrics() {
        categoryBar.isHidden = groups.isEmpty
        categoryBarHeightConstraint?.constant = categoryBarHeight
        headerHeightConstraint?.constant = SPHeaderView.height + categoryBarHeight
        for grid in [currentGridView, neighborGridView].compactMap({ $0 }) {
            let oldTop = grid.contentInset.top
            let newTop = tablesTopInset
            guard oldTop != newTop else { continue }
            let wasAtTop = grid.contentOffset.y <= -oldTop + 0.5
            grid.contentInset.top = newTop
            grid.scrollIndicatorInsets.top = newTop
            if wasAtTop {
                grid.contentOffset.y = -newTop
            }
        }
        updateHeaderPosition()
    }

    /// カテゴリ切り替えの並びを、取得できたカテゴリだけで組み直す。
    private func rebuildCategoryControl() {
        categorySegmentedControl.removeAllSegments()
        for (index, group) in groups.enumerated() {
            categorySegmentedControl.insertSegment(
                withTitle: Self.prettyTypeName(group.type), at: index, animated: false)
        }
        if !groups.indices.contains(selectedGroupIndex) {
            selectedGroupIndex = 0
        }
        updateCategoryHighlight()
    }

    /// API の種別名を表示用の名前にする (Web 版の表現に合わせる)。
    private static func prettyTypeName(_ type: String) -> String {
        switch type {
        case Self.pinnedGroupType: return "ピン留め"
        case "GR": return "地デジ"
        case "BS": return "BS"
        case "CS": return "CS"
        case "CATV": return "CATV"
        case "SKY": return "SKY"
        case "BS4K": return "BS4K"
        default: return type
        }
    }

    /// 一覧を開いたままにしても番組情報が古くならないよう、表示中は
    /// 定期的に取り直すためのタイマー (viewWillAppear で張る)。
    private var autoRefreshTimer: Timer?

    @objc private func refresh() {
        guard !isLoading else { return }
        guard SettingsStore.shared.isConfigured else {
            statusLabel.text = "設定タブで接続先 URL を設定してください。"
            refreshControl.endRefreshing()
            return
        }
        // 接続先が変わっていたら、前の接続先のロゴは使い回さない。
        if SettingsStore.shared.baseURL?.absoluteString != loadedBaseURLString {
            logoCache.removeAllObjects()
            failedLogoIDs.removeAll()
        }
        isLoading = true
        // 読み込みを始めた時点の接続先を控える。終わった時点の接続先で
        // 記録すると、読み込み中に接続先が変わった場合に、前の接続先の
        // 一覧が新しい接続先のものとして扱われてしまうため。
        let baseURLAtStart = SettingsStore.shared.baseURL?.absoluteString
        Task { [weak self] in
            guard let self else { return }
            // 同期が入っていれば、利用者設定を先に取り込んでおく
            // (Web 版で付け外ししたピン留めなどを、この画面にも
            // 反映するため。失敗しても端末内の値で続ける)。
            _ = await SyncedSettingsStore.shared.refreshFromServer()
            do {
                let response = try await APIClient.shared.fetchChannels()
                self.loadedBaseURLString = baseURLAtStart
                self.lastResponse = response
                // 取得できたチャンネルに無いピン留めは取り除く
                // (Web 版がチャンネル情報の更新時に行う掃除と同じ)。
                self.removeStalePins(using: response)
                self.rebuildGroups()
                // 生放送 HLS 対応の確認 (試作)。結果は次に生放送を
                // 開くときから効く。
                if let anyChannel = self.groups.lazy.flatMap(\.channels).first {
                    LiveHLSSupportStore.shared.probeIfNeeded(channel: anyChannel)
                }
            } catch {
                if self.lastResponse == nil {
                    self.statusLabel.text = "読み込めませんでした。\n接続先とネットワークを確認してください。\n(\(error.localizedDescription))"
                } else {
                    // データがある状態での再読み込み失敗は、古い表示の
                    // まま更新できたと思い込まないよう知らせる。
                    let alert = UIAlertController(
                        title: "再読み込みできませんでした",
                        message: "接続先とネットワークを確認してください。表示は前回の内容のままです。",
                        preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "OK", style: .default))
                    self.present(alert, animated: true)
                }
            }
            self.isLoading = false
            self.refreshControl.endRefreshing()
            // 読み込み中に接続先が変わっていたら、今の一覧は前の
            // 接続先のものなので、新しい接続先で取り直す。
            if SettingsStore.shared.baseURL?.absoluteString != baseURLAtStart {
                self.refresh()
            }
        }
    }

    /// 取得済みのチャンネル情報と現在の設定から、分類ごとの一覧を
    /// 組み直して表示へ反映する。再取得はしないため、ピン留めの
    /// 付け外しの直後にもそのまま使える。
    /// 並びは Web 版と同じ: 先頭がピン留めの分類 (ピン留めが無いときも
    /// 分類自体は残す)、続いて種別ごとの分類 (中身が無い分類は出さない)。
    private func rebuildGroups() {
        guard let response = lastResponse else { return }
        let synced = SyncedSettingsStore.shared.current
        let sortByForce = synced.tvChannelSortByJikkyoForce
        let allChannels = response.groups.flatMap { $0.channels }

        // ピン留めの分類: 表示対象外のサブチャンネルも含め、
        // ピン留めした順に並べる。ピン留めしたチャンネルは、
        // 種別ごとの分類にも今までどおり残る。
        var pinned = synced.pinnedChannelIDs.compactMap { id in
            allChannels.first { $0.id == id }
        }
        if sortByForce {
            pinned = Self.sortPinnedByJikkyoForce(pinned)
        }
        var newGroups: [(type: String, channels: [LiveChannel])] =
            [(type: Self.pinnedGroupType, channels: pinned)]
        // 種別ごとの分類: Web 版で表示対象になっているチャンネルだけに
        // 絞る (印が無い場合は全部出す)。設定が入っていれば、各分類の中で
        // 実況の勢いが強い順に並び替える (Web 版の「実況勢いが強い順」と
        // 同じ。勢いが同じか無い局はチャンネル番号の順を保つ)。
        for group in response.groups {
            var channels = group.channels.filter { $0.is_display ?? true }
            if sortByForce {
                channels = channels.enumerated().sorted { lhs, rhs in
                    let lhsForce = lhs.element.jikkyo_force ?? 0
                    let rhsForce = rhs.element.jikkyo_force ?? 0
                    if lhsForce != rhsForce { return lhsForce > rhsForce }
                    return lhs.offset < rhs.offset
                }.map(\.element)
            }
            if !channels.isEmpty {
                newGroups.append((type: group.type, channels: channels))
            }
        }

        // 表示中の分類はなるべく保つ。初回だけ Web 版と同じ決め方で、
        // ピン留めがあればピン留めの分類、無ければ地デジの分類を出す。
        let previousType = groups.indices.contains(selectedGroupIndex)
            ? groups[selectedGroupIndex].type : nil
        groups = newGroups
        if !hasBuiltGroups {
            hasBuiltGroups = true
            selectedGroupIndex = pinned.isEmpty
                ? (newGroups.firstIndex { $0.type == "GR" } ?? 0)
                : 0
        } else if let previousType,
                  let index = newGroups.firstIndex(where: { $0.type == previousType }) {
            selectedGroupIndex = index
        } else if !newGroups.indices.contains(selectedGroupIndex) {
            selectedGroupIndex = 0
        }
        statusLabel.text = newGroups.contains { !$0.channels.isEmpty }
            ? nil : "チャンネルがありません。"
        rebuildCategoryControl()
        // 分類の並びが変わっていた場合に備え、表示中のページの番号を
        // 選択中の項目に付け直してから読み直す。
        currentGridView.tag = selectedGroupIndex
        currentGridView.reloadData()
        configureEmptyState(for: currentGridView)
        updateHeaderMetrics()
    }

    /// 取得できたチャンネルに存在しないピン留めを取り除く。
    /// 取得に失敗したときは呼ばない (意図せずピン留めが消えるのを
    /// 防ぐためで、Web 版も更新に失敗したときはこの掃除を飛ばす)。
    private func removeStalePins(using response: LiveChannelsResponse) {
        let allIDs = Set(response.groups.flatMap { $0.channels }.map { $0.id })
        var settings = SyncedSettingsStore.shared.current
        let filtered = settings.pinnedChannelIDs.filter { allIDs.contains($0) }
        guard filtered != settings.pinnedChannelIDs else { return }
        settings.pinnedChannelIDs = filtered
        SyncedSettingsStore.shared.update(settings)
    }

    /// チャンネルのピン留めを付け外しする (Web 版のテレビ一覧と同じ動き)。
    /// 変更は利用者設定へその場で保存され、同期が入っていれば Web 版とも
    /// やり取りされる。一覧は再取得せず、手元の情報で組み直す。
    private func togglePin(for channel: LiveChannel) {
        var settings = SyncedSettingsStore.shared.current
        let wasPinned = settings.pinnedChannelIDs.contains(channel.id)
        if wasPinned {
            settings.pinnedChannelIDs.removeAll { $0 == channel.id }
        } else {
            settings.pinnedChannelIDs.append(channel.id)
        }
        SyncedSettingsStore.shared.update(settings)
        rebuildGroups()
        showNotice(wasPinned
            ? "\(channel.name)のピン留めを外しました。"
            : "\(channel.name)をピン留めしました。")
        // Web 版と同じく、ピン留めが無くなったら地デジの分類へ移る。
        if wasPinned && settings.pinnedChannelIDs.isEmpty {
            switchToGroup(type: "GR")
        }
    }

    /// 指定した種別の分類へ、カテゴリ切り替えと同じ
    /// 滑る動きで移る。すでにその分類にいるときは何もしない。
    private func switchToGroup(type: String) {
        guard let index = groups.firstIndex(where: { $0.type == type }) else { return }
        switchToGroup(at: index)
    }

    /// ピン留めの分類を実況勢い順に並び替えるときの比べ方
    /// (Web 版と同じ: 勢いの強い順、同点ならチャンネル番号順、
    /// それも同じなら ID 順)。
    private static func sortPinnedByJikkyoForce(_ channels: [LiveChannel]) -> [LiveChannel] {
        channels.sorted { a, b in
            let aForce = a.jikkyo_force ?? 0
            let bForce = b.jikkyo_force ?? 0
            if aForce != bForce { return aForce > bForce }
            let numberOrder = compareChannelNumber(a.channel_number, b.channel_number)
            if numberOrder != 0 { return numberOrder < 0 }
            return a.id < b.id
        }
    }

    /// チャンネル番号の比べ方 (Web 版と同じ: メイン番号とサブ番号を
    /// 数値として比べ、読めない番号は最後に回す)。
    /// 戻り値は a が前なら -1、後なら 1、同じなら 0。
    private static func compareChannelNumber(_ a: String?, _ b: String?) -> Int {
        func parse(_ value: String?) -> (main: Int, sub: Int) {
            guard let value else { return (Int.max, Int.max) }
            let parts = value.split(separator: "-", maxSplits: 1)
            // 空文字や「-」だけのときは分割結果自体が空になるため、
            // 先頭を取りに行く前に確かめる (読めない番号は最後に回す)。
            guard let first = parts.first, let main = Int(first) else {
                return (Int.max, Int.max)
            }
            let sub = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
            return (main, sub)
        }
        let parsedA = parse(a)
        let parsedB = parse(b)
        if parsedA.main != parsedB.main { return parsedA.main < parsedB.main ? -1 : 1 }
        if parsedA.sub != parsedB.sub { return parsedA.sub < parsedB.sub ? -1 : 1 }
        return 0
    }

    // MARK: - UICollectionViewDataSource

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        channels(forGroupAt: collectionView.tag).count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: LiveChannelTileCell.reuseID, for: indexPath) as! LiveChannelTileCell
        let channel = channels(forGroupAt: collectionView.tag)[indexPath.item]
        let isPinned = SyncedSettingsStore.shared.current.pinnedChannelIDs.contains(channel.id)
        cell.configure(with: channel, isPinned: isPinned)
        cell.onPinToggle = { [weak self] in self?.togglePin(for: channel) }
        // ロゴはキャッシュにあればその場で出し、無ければタイルごとに後から読み込む
        // (一覧の表示をロゴの取得で待たせない)。
        if let logo = logoCache.object(forKey: channel.id as NSString) {
            cell.setLogo(logo)
        } else {
            loadLogo(for: channel, at: indexPath, in: collectionView)
        }
        return cell
    }

    /// 局ロゴを取ってきて、表示中のタイルがまだ同じ局ならその場で反映する。
    /// 取れなかった局 (ロゴ無しなど) は地だけのままにし、再取得もしない。
    private func loadLogo(for channel: LiveChannel, at indexPath: IndexPath, in grid: UICollectionView) {
        guard !failedLogoIDs.contains(channel.id),
              !logoLoadingIDs.contains(channel.id) else { return }
        logoLoadingIDs.insert(channel.id)
        Task { [weak self] in
            guard let self else { return }
            defer { self.logoLoadingIDs.remove(channel.id) }
            guard let data = try? await APIClient.shared.fetchChannelLogo(channelID: channel.id),
                  let image = UIImage(data: data) else {
                self.failedLogoIDs.insert(channel.id)
                return
            }
            self.logoCache.setObject(image, forKey: channel.id as NSString)
            // カテゴリ切り替えなどでタイルの対応が変わっていたら反映しない
            // (次にそのタイルが表示されるときにキャッシュから出る)。
            let channels = self.channels(forGroupAt: grid.tag)
            guard channels.indices.contains(indexPath.item),
                  channels[indexPath.item].id == channel.id,
                  let cell = grid.cellForItem(at: indexPath) as? LiveChannelTileCell else { return }
            cell.setLogo(image)
        }
    }

    // MARK: - UICollectionViewDelegateFlowLayout

    /// タイルの大きさ。幅は「画面幅 − 左右の余白 (8+8) − 列の間隔 (10)」の
    /// 半分、高さはタイル側の組み立てから決める。
    func collectionView(_ collectionView: UICollectionView,
                        layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let channels = channels(forGroupAt: collectionView.tag)
        let available = collectionView.bounds.width - 16
        let width = floor((available - 10) / 2)
        guard channels.indices.contains(indexPath.item) else {
            return CGSize(width: width, height: width)
        }
        return CGSize(
            width: width,
            height: LiveChannelTileCell.tileHeight(for: channels[indexPath.item], tileWidth: width))
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let channel = channels(forGroupAt: collectionView.tag)[indexPath.item]
        // チューナーに空きがなく受信中でもないチャンネルは視聴できないため、
        // 再生画面へは移らず理由を知らせる (Web 版と同じ。チューナー
        // 使用中のチャンネル表示のトグルがオンのときだけ)。
        // 録画中のチャンネルはチューナーを共有して視聴できるため、
        // サーバー側の判定で視聴可になっている。
        if AppEdition.tunerInUseEnabled, !channel.isTunerViewable {
            showNotice("チューナーに空きがないため、このチャンネルは視聴できません。録画中のチャンネルは視聴できます。")
            return
        }
        // 生放送も録画と同じく常駐の入れ物で開く (小さい窓にできる)。
        openLivePlayer(LivePlayerFactory.makePlayer(channel: channel))
    }
}

/// カード下端の進み具合バー。Web 版の channel__progressbar と同じ:
/// 下地は gray、進んだ分は primary、高さ 4px。
final class LiveProgressView: UIView {
    var ratio: Double = 0 {
        didSet { setNeedsDisplay() }
    }

    override func draw(_ rect: CGRect) {
        AppPalette.placeholder.setFill()
        UIRectFill(rect)
        let clamped = min(max(ratio, 0), 1)
        guard clamped > 0 else { return }
        AppPalette.accent.setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: rect.width * CGFloat(clamped), height: rect.height))
    }
}

/// 生放送一覧の1件。Web 版のチャンネルカード (TV/Home.vue、スマホ縦) の寸法に
/// 合わせた、独立した角丸カード。
/// 中身の並び: 局ロゴ (69x40) の右に「Ch: 番号 局名」と
/// 勢い・視聴数、その下に放送中番組の題名 → 時刻、
/// 続けて「NEXT 次の番組の題名」→ 時刻。カード下端に進み具合のバー。
/// 番組の説明文はカードには出さない (録画一覧の簡素化とそろえた)。
final class LiveChannelCell: UITableViewCell {
    static let reuseID = "LiveChannelCell"

    private let cardView = UIView()
    private let logoView = UIImageView()
    private let nameLabel = UILabel()
    private let forceIconView = UIImageView()
    private let forceLabel = UILabel()
    private let viewersIconView = UIImageView()
    private let viewersLabel = UILabel()
    /// チューナー使用中で視聴できないときの案内 (Web 版カードの
    /// 「チューナー使用中のため視聴できません」)。局の行の下に出す。
    /// 上の余白 (Web 版は 10px) は、並びの間隔 8px との差分を
    /// 入れ物側の上の余白 2px で足して合わせる。
    private let tunerUnavailableWrap = UIView()
    private let tunerUnavailableLabel = UILabel()
    private let presentTitleLabel = UILabel()
    private let presentTimeLabel = UILabel()
    private let followingNextLabel = UILabel()
    private let followingIconView = UIImageView()
    private let followingTitleLabel = UILabel()
    private let followingTimeLabel = UILabel()
    private let progressView = LiveProgressView()
    /// ピン留めの付け外しのボタン (Web 版カードの右上のピンと同じ)。
    private let pinButton = RippleButton()
    /// ピンのボタンが押されたときの受け口 (一覧側で付け外しを行う)。
    var onPinToggle: (() -> Void)?
    /// 押したときの波紋 (共通部品)。本家 Web 版のカードと同じく、
    /// カード全体を対象に、触れた位置から広げる。
    private let ripple = RippleSurface()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        // セル自体は透明にし、カードだけを見せる。押したときはカードの面が
        // 一段明るくなる (Web 版カードの hover = background-lighten-2。
        // タッチ機器では Web 版も hover を無効化しているが、押下の手応えとして残す)。
        backgroundColor = .clear
        selectionStyle = .none

        // カードは Web 版 (スマホ縦) どおり角丸 11px、面は background-lighten-1。
        // 進み具合バーを下端で切り抜くため clipsToBounds が要る。
        cardView.backgroundColor = AppPalette.panel
        cardView.layer.cornerRadius = 12
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        // 局ロゴは Web 版 (スマホ縦) どおり 69x40px、角丸 4px。
        // 読み込まれるまでの地は Web 版では gray → lighten-2 のグラデーションだが、
        // ここでは gray のベタで近似する。
        logoView.contentMode = .scaleAspectFill
        logoView.clipsToBounds = true
        logoView.backgroundColor = AppPalette.placeholder
        logoView.layer.cornerRadius = 4
        logoView.translatesAutoresizingMaskIntoConstraints = false

        // 局名は Web 版 (スマホ縦) どおり 15.5px、色は text、1行で省略。
        nameLabel.font = .scaledSystemFont(ofSize: 15.5)
        nameLabel.textColor = AppPalette.text
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail

        // 勢い・視聴数は Web 版 (スマホ縦) どおり 11px、色は text-darken-1。
        forceLabel.font = .scaledSystemFont(ofSize: 11)
        forceLabel.textColor = AppPalette.metaText
        viewersLabel.font = .scaledSystemFont(ofSize: 11)
        viewersLabel.textColor = AppPalette.metaText
        // アイコンは Web 版では勢いが炎 (10.5x12px)、視聴数が目 (15.75x14px)。
        // 字形の近い SF Symbol で近似する。
        forceIconView.contentMode = .scaleAspectFit
        viewersIconView.contentMode = .scaleAspectFit

        let forceGroup = UIStackView(arrangedSubviews: [forceIconView, forceLabel])
        forceGroup.axis = .horizontal
        forceGroup.alignment = .center
        forceGroup.spacing = 4
        let viewersGroup = UIStackView(arrangedSubviews: [viewersIconView, viewersLabel])
        viewersGroup.axis = .horizontal
        viewersGroup.alignment = .center
        viewersGroup.spacing = 4
        // 2つの並びの間は Web 版の ml-4 = 16px。
        let statusRow = UIStackView(arrangedSubviews: [forceGroup, viewersGroup])
        statusRow.axis = .horizontal
        statusRow.alignment = .center
        statusRow.spacing = 16

        // 局名と状態の間は Web 版の status の margin-top 2px。
        let broadcasterContent = UIStackView(arrangedSubviews: [nameLabel, statusRow])
        broadcasterContent.axis = .vertical
        broadcasterContent.spacing = 2
        broadcasterContent.translatesAutoresizingMaskIntoConstraints = false

        // ピンのボタンは Web 版どおり、局の行の右端に置く (当たり判定は
        // 34x34、絵は 24px)。絵は本家が直接埋め込んでいる Fluent の
        // ピン (pin-20-filled) そのものを同梱素材から出す。色は
        // configure で、ピン留め中はスマホ表示の本家の色
        // (secondary-lighten-2)、それ以外は text-darken-1 に切り替える。
        pinButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_fluent_pin_20_filled", pointSize: 24,
                                        fallbackSystemName: "pin.fill"),
            for: .normal)
        // 本家はピンの置き場所が、行の中の自然な位置から上へ 5px・
        // 右へ 5px ずれている (CSS の top: -5px / right: -5px)。
        // 並びの中の部品なので、表示と当たり判定ごとずらして合わせる。
        pinButton.transform = CGAffineTransform(translationX: 5, y: -5)
        pinButton.addTarget(self, action: #selector(pinButtonTapped), for: .touchUpInside)
        pinButton.translatesAutoresizingMaskIntoConstraints = false
        pinButton.setContentHuggingPriority(.required, for: .horizontal)
        pinButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            pinButton.widthAnchor.constraint(equalToConstant: 34),
            pinButton.heightAnchor.constraint(equalToConstant: 34),
        ])
        // 局名側は残りの幅で縮み、ピンのボタンが押し出されないようにする。
        broadcasterContent.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // ロゴと本文の間は Web 版 (スマホ縦) の margin-left 14px。
        let broadcasterRow = UIStackView(arrangedSubviews: [logoView, broadcasterContent, pinButton])
        broadcasterRow.axis = .horizontal
        broadcasterRow.alignment = .center
        broadcasterRow.spacing = 14

        // チューナー使用中の案内は Web 版どおり 12px 太字・warning 色。
        // 視聴できないときだけ出す (入れ物ごと隠す)。
        tunerUnavailableLabel.text = "チューナー使用中のため視聴できません"
        tunerUnavailableLabel.font = .scaledSystemFont(ofSize: 12, weight: .bold)
        tunerUnavailableLabel.textColor = AppPalette.warning
        tunerUnavailableLabel.numberOfLines = 1
        tunerUnavailableLabel.translatesAutoresizingMaskIntoConstraints = false
        tunerUnavailableWrap.addSubview(tunerUnavailableLabel)
        tunerUnavailableWrap.isHidden = true
        NSLayoutConstraint.activate([
            tunerUnavailableLabel.topAnchor.constraint(equalTo: tunerUnavailableWrap.topAnchor, constant: 2),
            tunerUnavailableLabel.bottomAnchor.constraint(equalTo: tunerUnavailableWrap.bottomAnchor),
            tunerUnavailableLabel.leadingAnchor.constraint(equalTo: tunerUnavailableWrap.leadingAnchor),
            tunerUnavailableLabel.trailingAnchor.constraint(equalTo: tunerUnavailableWrap.trailingAnchor),
        ])

        // 放送中番組の題名は Web 版 (スマホ縦) どおり 14px 太字、1行で省略
        // (縦画面では Web 版も display:block + nowrap で1行に制限している)。
        presentTitleLabel.font = .scaledSystemFont(ofSize: 14, weight: .bold)
        presentTitleLabel.textColor = AppPalette.text
        presentTitleLabel.numberOfLines = 1
        presentTitleLabel.lineBreakMode = .byTruncatingTail

        // 放送中番組の時刻は Web 版 (スマホ縦) どおり 12px、text-darken-1。
        presentTimeLabel.font = .scaledSystemFont(ofSize: 12)
        presentTimeLabel.textColor = AppPalette.metaText
        presentTimeLabel.numberOfLines = 1

        // 次の番組は Web 版 (スマホ縦) どおり 12px。「NEXT」は太字、
        // 続く二重三角のアイコン (16x16px) は、本家が直接埋め込んで
        // いる Fluent の絵そのものを同梱素材から出す。
        followingNextLabel.text = "NEXT"
        followingNextLabel.font = .scaledSystemFont(ofSize: 12, weight: .bold)
        followingNextLabel.textColor = AppPalette.text
        // Web 版では「NEXT」とアイコンは縮まず (flex-shrink: 0)、番組名が残りの幅を
        // 受け持って左に続き、はみ出す分は省略される。横並びのスタックでは
        // 優先度を付けないと「NEXT」側が伸びて番組名が右端へ飛んでしまうため、
        // 「NEXT」とアイコンは幅を固定する側、番組名は伸び縮みする側に振り分ける。
        followingNextLabel.setContentHuggingPriority(.required, for: .horizontal)
        followingNextLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        followingIconView.setContentHuggingPriority(.required, for: .horizontal)
        followingTitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        followingTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        followingIconView.contentMode = .scaleAspectFit
        followingIconView.image = UIImage.bundledTemplateIcon(
            named: "ic_fluent_next_20_filled", pointSize: 16,
            fallbackSystemName: "forward.fill"
        )?.withTintColor(AppPalette.text, renderingMode: .alwaysOriginal)
        followingTitleLabel.font = .scaledSystemFont(ofSize: 12)
        followingTitleLabel.textColor = AppPalette.text
        followingTitleLabel.numberOfLines = 1
        followingTitleLabel.lineBreakMode = .byTruncatingTail

        // アイコンの前は 3px、題名の前は 2px (Web 版の margin-left)。
        let followingRow = UIStackView(arrangedSubviews: [followingNextLabel, followingIconView, followingTitleLabel])
        followingRow.axis = .horizontal
        followingRow.alignment = .center
        followingRow.setCustomSpacing(3, after: followingNextLabel)
        followingRow.setCustomSpacing(2, after: followingIconView)

        // 次の番組の時刻は Web 版 (スマホ縦) どおり 11.5px、text-darken-1。
        followingTimeLabel.font = .scaledSystemFont(ofSize: 11.5)
        followingTimeLabel.textColor = AppPalette.metaText
        followingTimeLabel.numberOfLines = 1

        // 並び: 局の行 → 題名 → 時刻 → 次の番組 → その時刻。
        // 番組の説明文はカードには出さない (録画一覧の簡素化と
        // そろえた。説明は再生画面で見られる)。
        // 間隔は、題名の上 8px、時刻の上 1px、次の番組の上 4px。
        let mainStack = UIStackView(arrangedSubviews: [
            broadcasterRow, tunerUnavailableWrap, presentTitleLabel, presentTimeLabel,
            followingRow, followingTimeLabel,
        ])
        mainStack.axis = .vertical
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.setCustomSpacing(8, after: broadcasterRow)
        mainStack.setCustomSpacing(8, after: tunerUnavailableWrap)
        mainStack.setCustomSpacing(1, after: presentTitleLabel)
        mainStack.setCustomSpacing(4, after: presentTimeLabel)
        cardView.addSubview(mainStack)

        progressView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(progressView)

        // 波紋の入れ物はカードの一番上に重ねる (操作は受けない)。
        cardView.addSubview(ripple.container)

        // カード間の余白は Web 版 (スマホ縦) の行間 10px、
        // 画面の左右は同コンテナの左右パディング 8px。
        // カード内は Web 版 (スマホ縦) の padding: 上 10px、左右 14px、下 12px。
        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            logoView.widthAnchor.constraint(equalToConstant: 69),
            logoView.heightAnchor.constraint(equalToConstant: 40),
            forceIconView.widthAnchor.constraint(equalToConstant: 11),
            forceIconView.heightAnchor.constraint(equalToConstant: 12),
            viewersIconView.widthAnchor.constraint(equalToConstant: 16),
            viewersIconView.heightAnchor.constraint(equalToConstant: 14),
            followingIconView.widthAnchor.constraint(equalToConstant: 16),
            followingIconView.heightAnchor.constraint(equalToConstant: 16),
            mainStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 10),
            mainStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            mainStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            mainStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -12),
            progressView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // 押したときの反応は波紋だけにする。本家ではカードの地が
    // 明るくなるのはホバー向けの決まりで、タッチでは無効にする
    // 上書きまで入っているため、地の変化は付けない。
    override func layoutSubviews() {
        super.layoutSubviews()
        ripple.update(bounds: cardView.bounds, cornerRadius: cardView.layer.cornerRadius)
    }

    // カードへのタッチで波紋を出す。タッチは中身の部品 (文字や絵) では
    // 受けず、カード面を通してセルまで届く。スクロールが始まると
    // 「取り消し」が届くので、そこで波紋を取り消す。
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first else { return }
        ripple.startRipple(at: touch.location(in: cardView))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        ripple.endRipple()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        ripple.cancelRipple()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        logoView.image = nil
        progressView.ratio = 0
        onPinToggle = nil
        tunerUnavailableWrap.isHidden = true
        cardView.alpha = 1
    }

    @objc private func pinButtonTapped() {
        onPinToggle?()
    }

    func configure(with channel: LiveChannel, isPinned: Bool) {
        // チューナーに空きがなく視聴できないチャンネルは、Web 版と同じく
        // カード全体を薄くして (不透明度 0.55) 案内を出す (チューナー
        // 使用中のチャンネル表示のトグルがオンのときだけ。通常の
        // サーバーの応答には判定の項目自体が無く、その場合は視聴できる
        // ものとして扱うため表示は変わらない)。
        // Web 版は色味も落とす (grayscale) が、アプリでは部品の集まりに
        // そのまま効かせる手段がないため、薄さだけで近似する。
        let tunerUnavailable = AppEdition.tunerInUseEnabled && !channel.isTunerViewable
        tunerUnavailableWrap.isHidden = !tunerUnavailable
        cardView.alpha = tunerUnavailable ? 0.55 : 1
        // ピンの色と読み上げ名は、ピン留めの状態で切り替える (Web 版の
        // ピンの色・ツールチップと同じ意味合い)。ピン留め中の色は、
        // スマホ表示の本家が secondary-lighten-2 (#FF7088) のため
        // それに合わせる (パソコン表示の primary とは異なる)。
        pinButton.tintColor = isPinned
            ? UIColor(red: 0xFF / 255, green: 0x70 / 255, blue: 0x88 / 255, alpha: 1)
            : AppPalette.metaText
        pinButton.accessibilityLabel = isPinned ? "ピン留めを外す" : "ピン留めする"
        // 局名行は Web 版どおり「Ch: 番号 局名」。番号が無い応答では局名だけにする。
        if let number = channel.channel_number, !number.isEmpty {
            nameLabel.text = "Ch: \(number) \(channel.name)"
        } else {
            nameLabel.text = channel.name
        }
        // 勢い。対応する実況が無い局では Web 版どおり「--」を出す。
        // 勢いの段階で色が変わる (ChannelUtils.getChannelForceType):
        // 500以上は祭 #E7556E、200以上は #E76B55、100以上は #E7A355。
        let force = channel.jikkyo_force
        forceLabel.text = "勢い: \(force.map(String.init) ?? "--") コメ/分"
        let forceColor: UIColor
        switch force ?? 0 {
        case 500...: forceColor = UIColor(red: 0xE7 / 255, green: 0x55 / 255, blue: 0x6E / 255, alpha: 1)
        case 200...: forceColor = UIColor(red: 0xE7 / 255, green: 0x6B / 255, blue: 0x55 / 255, alpha: 1)
        case 100...: forceColor = UIColor(red: 0xE7 / 255, green: 0xA3 / 255, blue: 0x55 / 255, alpha: 1)
        default: forceColor = AppPalette.metaText
        }
        forceLabel.textColor = forceColor
        // 炎と目の絵は、本家が直接埋め込んでいる Font Awesome の
        // 絵そのものを同梱素材から出す (枠の中で縦横比を保つと、
        // 本家の大きさ 炎 10.5x12px・目 15.75x14px に一致する)。
        forceIconView.image = UIImage.bundledTemplateIcon(
            named: "ic_fa_fire", size: CGSize(width: 11, height: 12),
            fallbackSystemName: "flame.fill"
        )?.withTintColor(forceColor, renderingMode: .alwaysOriginal)
        viewersLabel.text = "視聴数: \(channel.viewer_count ?? 0)"
        viewersIconView.image = UIImage.bundledTemplateIcon(
            named: "ic_fa_eye", size: CGSize(width: 16, height: 14),
            fallbackSystemName: "eye.fill"
        )?.withTintColor(AppPalette.metaText, renderingMode: .alwaysOriginal)

        // 放送中の番組。無い (放送休止中など) ときは行ごと隠す。
        if let present = channel.program_present {
            // 題名の [字] [再] などは、Web 版のテレビ一覧のカードと同じく
            // ピンク地の印に描き分ける (再生画面の情報欄と同じ部品を使う)。
            presentTitleLabel.attributedText = decoratedProgramTitle(
                present.title, font: presentTitleLabel.font, textColor: AppPalette.text)
            presentTitleLabel.isHidden = false
            presentTimeLabel.text = Self.programTimeText(present)
            presentTimeLabel.isHidden = presentTimeLabel.text?.isEmpty ?? true
            progressView.isHidden = false
            progressView.ratio = Self.programProgress(present)
        } else {
            presentTitleLabel.isHidden = true
            presentTimeLabel.isHidden = true
            progressView.isHidden = true
        }

        // 次の番組。無いときは行ごと隠す。
        if let following = channel.program_following {
            followingNextLabel.isHidden = false
            followingIconView.isHidden = false
            followingTitleLabel.attributedText = decoratedProgramTitle(
                following.title, font: followingTitleLabel.font, textColor: AppPalette.text)
            followingTitleLabel.isHidden = false
            followingTimeLabel.text = Self.programTimeText(following)
            followingTimeLabel.isHidden = followingTimeLabel.text?.isEmpty ?? true
        } else {
            followingNextLabel.isHidden = true
            followingIconView.isHidden = true
            followingTitleLabel.isHidden = true
            followingTimeLabel.isHidden = true
        }
    }

    /// Web 版の ProgramUtils.getProgramTime (時刻のみ) と同じ形: "HH:mm ～ HH:mm"。
    /// 設定が入っていれば 28 時間表記の置き換えも行う (Web 版と同じ)。
    private static func programTimeText(_ program: LiveProgram) -> String {
        guard let start = program.startDate, let end = program.endDate else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "ja_JP")
        return TimeFormat.apply28HourClock("\(formatter.string(from: start)) ～ \(formatter.string(from: end))")
    }

    /// Web 版の ProgramUtils.getProgramProgress と同じ計算:
    /// 開始からの経過秒 ÷ 番組の長さ (秒) × 100 を、0〜1 の割合で返す。
    private static func programProgress(_ program: LiveProgram) -> Double {
        guard let start = program.startDate, let end = program.endDate, end > start else { return 0 }
        let elapsed = Date().timeIntervalSince(start)
        return min(max(elapsed / end.timeIntervalSince(start), 0), 1)
    }

    /// 局ロゴを出す。取れなかった局では呼ばれず、地だけのままになる。
    func setLogo(_ image: UIImage) {
        logoView.image = image
    }
}

/// 生放送一覧のタイル (2列グリッドの1件)。上の面に局ロゴを大きく置き、
/// その下にチャンネル名、いまの番組名 (太字・最大2行)、時刻、勢いと
/// 視聴数を小さい文字で並べる。下端に進み具合のバー、右上の隅に
/// ピン留めの小さいボタンを置く。次の番組はタイルには出さない
/// (再生画面で見られる)。
final class LiveChannelTileCell: UICollectionViewCell {
    static let reuseID = "LiveChannelTileCell"

    // 組み立ての寸法 (tileHeight と共用)。
    private static let paddingTop: CGFloat = 10
    private static let paddingBottom: CGFloat = 12
    private static let paddingSide: CGFloat = 10
    private static let logoHeight: CGFloat = 54
    private static let nameFont = UIFont.scaledSystemFont(ofSize: 12.5)
    private static let titleFont = UIFont.scaledSystemFont(ofSize: 13, weight: .bold)
    private static let timeFont = UIFont.scaledSystemFont(ofSize: 11)
    private static let nextFont = UIFont.scaledSystemFont(ofSize: 12.5)
    private static let nextPrefixFont = UIFont.scaledSystemFont(ofSize: 12.5, weight: .bold)
    /// NEXT の段の高さ (1行分)。
    private static var nextRowHeight: CGFloat { ceil(nextFont.lineHeight) }
    private static let noticeFont = UIFont.scaledSystemFont(ofSize: 11, weight: .bold)

    /// タイルの高さ。幅から中身の幅を決め、番組名の行数 (最大2行) と
    /// チューナー使用中の案内の有無で決める。他の要素は固定の高さ。
    static func tileHeight(for channel: LiveChannel, tileWidth: CGFloat) -> CGFloat {
        let contentWidth = tileWidth - paddingSide * 2
        var height = paddingTop + logoHeight
        height += 8 + nameFont.lineHeight
        if let following = channel.program_following, !following.title.isEmpty {
            height += 5 + nextRowHeight
        }
        if AppEdition.tunerInUseEnabled && !channel.isTunerViewable {
            height += 5 + noticeFont.lineHeight * 2
        }
        if let present = channel.program_present {
            let attributed = decoratedProgramTitle(
                present.title, font: titleFont, textColor: .black)
            let measured = attributed.boundingRect(
                with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
            let lines = measured <= titleFont.lineHeight * 1.2 ? 1 : 2
            height += 5 + CGFloat(lines) * titleFont.lineHeight
            if !programTimeText(present).isEmpty {
                height += 2 + timeFont.lineHeight
            }
        }
        height += paddingBottom
        return ceil(height)
    }

    /// Web 版の ProgramUtils.getProgramProgress と同じ計算
    /// (LiveChannelCell と同じ)。
    private static func programProgress(_ program: LiveProgram) -> Double {
        guard let start = program.startDate, let end = program.endDate, end > start else { return 0 }
        let elapsed = Date().timeIntervalSince(start)
        return min(max(elapsed / end.timeIntervalSince(start), 0), 1)
    }

    /// Web 版の ProgramUtils.getProgramTime (時刻のみ) と同じ形
    /// (LiveChannelCell と同じ計算)。
    private static func programTimeText(_ program: LiveProgram) -> String {
        guard let start = program.startDate, let end = program.endDate else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "ja_JP")
        return TimeFormat.apply28HourClock("\(formatter.string(from: start)) ～ \(formatter.string(from: end))")
    }

    private let cardView = UIView()
    private let logoFace = UIView()
    private let logoView = UIImageView()
    private let nameLabel = UILabel()
    private let tunerUnavailableWrap = UIView()
    private let tunerUnavailableLabel = UILabel()
    private let presentTitleLabel = UILabel()
    private let presentTimeLabel = UILabel()
    private let nextPrefixLabel = UILabel()
    private let nextClipView = UIView()
    private let nextNameLabel = UILabel()
    private let nextRow = UIStackView()
    /// NEXT の番組名のはみ出しを右端でぼかすためのマスク。
    private let nextFadeMask = CAGradientLayer()
    /// 流れる表示の世代。セルの使い回しや組み直しのたびに進め、
    /// 古いアニメーションの続きが新しい中身に効かないようにする。
    private var marqueeGeneration = 0
    private var marqueeActive = false
    private let progressView = LiveProgressView()
    private let pinButton = RippleButton()
    var onPinToggle: (() -> Void)?
    /// 押したときの波紋 (カード一覧と同じ部品)。
    private let ripple = RippleSurface()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        cardView.backgroundColor = AppPalette.panel
        cardView.layer.cornerRadius = 12
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        // ロゴの面。局ごとに縦横比が違うロゴを、面の中で収まる
        // 大きさで出す (前後は余白 4px)。読み込まれるまでの地は
        // カード一覧と同じ gray。
        logoFace.backgroundColor = AppPalette.placeholder
        logoFace.layer.cornerRadius = 4
        logoFace.clipsToBounds = true
        logoFace.translatesAutoresizingMaskIntoConstraints = false
        logoView.contentMode = .scaleAspectFit
        logoView.translatesAutoresizingMaskIntoConstraints = false
        logoFace.addSubview(logoView)

        nameLabel.font = Self.nameFont
        nameLabel.textColor = AppPalette.text
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail

        // チューナー使用中の案内はカード一覧と同じ文面・色。
        // タイルの幅では1行に収まらないため、最大2行にする。
        tunerUnavailableLabel.text = "チューナー使用中のため視聴できません"
        tunerUnavailableLabel.font = Self.noticeFont
        tunerUnavailableLabel.textColor = AppPalette.warning
        tunerUnavailableLabel.numberOfLines = 2
        tunerUnavailableLabel.translatesAutoresizingMaskIntoConstraints = false
        tunerUnavailableWrap.addSubview(tunerUnavailableLabel)
        tunerUnavailableWrap.isHidden = true
        NSLayoutConstraint.activate([
            tunerUnavailableLabel.topAnchor.constraint(equalTo: tunerUnavailableWrap.topAnchor),
            tunerUnavailableLabel.bottomAnchor.constraint(equalTo: tunerUnavailableWrap.bottomAnchor),
            tunerUnavailableLabel.leadingAnchor.constraint(equalTo: tunerUnavailableWrap.leadingAnchor),
            tunerUnavailableLabel.trailingAnchor.constraint(equalTo: tunerUnavailableWrap.trailingAnchor),
        ])

        presentTitleLabel.font = Self.titleFont
        presentTitleLabel.textColor = AppPalette.text
        presentTitleLabel.numberOfLines = 2
        presentTitleLabel.lineBreakMode = .byTruncatingTail

        presentTimeLabel.font = Self.timeFont
        presentTimeLabel.textColor = AppPalette.metaText
        presentTimeLabel.numberOfLines = 1

        // NEXT の段。チャンネルの段のすぐ下に置き、タイルでは
        // 勢い・視聴数の代わりになる。「NEXT ⏩」の印は固定で、
        // 番組名だけが、はみ出す場合に限り自動で流れる
        // (updateNextRowLayout で受け持つ)。
        nextPrefixLabel.text = "NEXT \u{23E9}\u{FE0E}"
        nextPrefixLabel.font = Self.nextPrefixFont
        nextPrefixLabel.textColor = AppPalette.text
        nextPrefixLabel.numberOfLines = 1
        nextPrefixLabel.setContentHuggingPriority(.required, for: .horizontal)
        nextPrefixLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        nextNameLabel.font = Self.nextFont
        nextNameLabel.textColor = AppPalette.text
        nextNameLabel.numberOfLines = 1
        nextClipView.clipsToBounds = true
        nextClipView.addSubview(nextNameLabel)
        nextRow.axis = .horizontal
        nextRow.alignment = .center
        nextRow.spacing = 6
        nextRow.addArrangedSubview(nextPrefixLabel)
        nextRow.addArrangedSubview(nextClipView)

        let mainStack = UIStackView(arrangedSubviews: [
            logoFace, nameLabel, nextRow, tunerUnavailableWrap,
            presentTitleLabel, presentTimeLabel,
        ])
        mainStack.axis = .vertical
        mainStack.spacing = 5
        mainStack.setCustomSpacing(8, after: logoFace)
        mainStack.setCustomSpacing(2, after: presentTitleLabel)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(mainStack)

        progressView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(progressView)

        // ピン留めのボタンはタイルの右上の隅に重ねる。ロゴの色に
        // 埋もれないよう、薄い黒の丸い地を敷く。
        pinButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_fluent_pin_20_filled", pointSize: 18,
                                        fallbackSystemName: "pin.fill"),
            for: .normal)
        pinButton.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        pinButton.layer.cornerRadius = 16
        pinButton.addTarget(self, action: #selector(pinButtonTapped), for: .touchUpInside)
        pinButton.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(pinButton)

        // 波紋の入れ物はカードの一番上に重ねる (操作は受けない)。
        cardView.addSubview(ripple.container)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            mainStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: Self.paddingTop),
            mainStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: Self.paddingSide),
            mainStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -Self.paddingSide),
            logoFace.heightAnchor.constraint(equalToConstant: Self.logoHeight),
            logoView.topAnchor.constraint(equalTo: logoFace.topAnchor, constant: 4),
            logoView.bottomAnchor.constraint(equalTo: logoFace.bottomAnchor, constant: -4),
            logoView.leadingAnchor.constraint(equalTo: logoFace.leadingAnchor, constant: 4),
            logoView.trailingAnchor.constraint(equalTo: logoFace.trailingAnchor, constant: -4),
            nextRow.heightAnchor.constraint(equalToConstant: Self.nextRowHeight),
            nextClipView.heightAnchor.constraint(equalToConstant: Self.nextRowHeight),
            progressView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 4),
            pinButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 4),
            pinButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -4),
            pinButton.widthAnchor.constraint(equalToConstant: 32),
            pinButton.heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        ripple.update(bounds: cardView.bounds, cornerRadius: cardView.layer.cornerRadius)
        updateNextRowLayout()
    }

    /// NEXT の番組名の置き方を決める。名前の幅が表示幅を超えるとき
    /// だけ、右端をぼかすマスクを付け、流れる表示を始める。
    /// 超えないときは、マスクも流れも無い。
    private func updateNextRowLayout() {
        guard !nextRow.isHidden,
              let text = nextNameLabel.text, !text.isEmpty else { return }
        let clipWidth = nextClipView.bounds.width
        let clipHeight = nextClipView.bounds.height
        guard clipWidth > 0, clipHeight > 0 else { return }
        let textWidth = ceil(
            (text as NSString).size(withAttributes: [.font: Self.nextFont]).width)
        let overflow = textWidth - clipWidth
        if overflow > 0 {
            // 右端の約 16px をぼかす。
            nextFadeMask.frame = nextClipView.bounds
            nextFadeMask.colors = [
                UIColor.white.cgColor, UIColor.white.cgColor, UIColor.clear.cgColor]
            nextFadeMask.locations = [
                0, NSNumber(value: Float(max(0, (clipWidth - 16) / clipWidth))), 1]
            nextFadeMask.startPoint = CGPoint(x: 0, y: 0.5)
            nextFadeMask.endPoint = CGPoint(x: 1, y: 0.5)
            nextClipView.layer.mask = nextFadeMask
            // 流れている最中は、名前の置き直しがアニメーションと
            // ぶつかるため触らない。
            if !marqueeActive {
                nextNameLabel.frame = CGRect(
                    x: 0, y: 0, width: textWidth, height: clipHeight)
                // 「視覚効果を減らす」が有効なときは流さない。
                if !UIAccessibility.isReduceMotionEnabled {
                    startMarquee(overflow: overflow)
                }
            }
        } else {
            nextClipView.layer.mask = nil
            if marqueeActive {
                stopMarquee()
            }
            nextNameLabel.frame = CGRect(
                x: 0, y: 0, width: textWidth, height: clipHeight)
        }
    }

    /// 番組名をゆっくり流す。少し待ってから流れ始め、末尾まで
    /// 行ったら少し止まり、戻ってから繰り返す。
    private func startMarquee(overflow: CGFloat) {
        marqueeActive = true
        let generation = marqueeGeneration
        // 速さは 1 秒あたり 28px (ゆっくり)。
        let duration = TimeInterval(overflow / 28)
        UIView.animate(withDuration: duration, delay: 2.0,
                       options: [.curveLinear, .beginFromCurrentState],
                       animations: {
            self.nextNameLabel.transform = CGAffineTransform(translationX: -overflow, y: 0)
        }, completion: { [weak self] finished in
            guard let self, finished, self.marqueeGeneration == generation else { return }
            UIView.animate(withDuration: 0.6, delay: 1.2,
                           options: [.curveEaseInOut, .beginFromCurrentState],
                           animations: {
                self.nextNameLabel.transform = .identity
            }, completion: { [weak self] finished in
                guard let self, finished, self.marqueeGeneration == generation else { return }
                self.marqueeActive = false
                // 先頭に戻ったところから、また流れ始めるよう
                // 組み直させる (開始までの待ちはアニメーションの
                // 遅延の側で取る)。
                self.setNeedsLayout()
            })
        })
    }

    /// 流れる表示を止めて、名前を先頭の位置に戻す。
    private func stopMarquee() {
        marqueeGeneration += 1
        marqueeActive = false
        nextNameLabel.layer.removeAllAnimations()
        nextNameLabel.transform = .identity
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first else { return }
        ripple.startRipple(at: touch.location(in: cardView))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        ripple.endRipple()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        ripple.cancelRipple()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        logoView.image = nil
        progressView.ratio = 0
        onPinToggle = nil
        tunerUnavailableWrap.isHidden = true
        cardView.alpha = 1
        stopMarquee()
        nextNameLabel.text = nil
        nextClipView.layer.mask = nil
    }

    @objc private func pinButtonTapped() {
        onPinToggle?()
    }

    func configure(with channel: LiveChannel, isPinned: Bool) {
        // チューナー使用中で視聴できない局は、カード一覧と同じく
        // 全体を薄くして案内を出す。
        let tunerUnavailable = AppEdition.tunerInUseEnabled && !channel.isTunerViewable
        tunerUnavailableWrap.isHidden = !tunerUnavailable
        cardView.alpha = tunerUnavailable ? 0.55 : 1
        pinButton.tintColor = isPinned
            ? UIColor(red: 0xFF / 255, green: 0x70 / 255, blue: 0x88 / 255, alpha: 1)
            : .white
        pinButton.accessibilityLabel = isPinned ? "ピン留めを外す" : "ピン留めする"
        if let number = channel.channel_number, !number.isEmpty {
            nameLabel.text = "Ch: \(number) \(channel.name)"
        } else {
            nameLabel.text = channel.name
        }
        // NEXT の段。次の番組が返っていないときは段ごと出さない。
        stopMarquee()
        if let following = channel.program_following, !following.title.isEmpty {
            nextRow.isHidden = false
            nextNameLabel.text = following.title
        } else {
            nextRow.isHidden = true
            nextNameLabel.text = nil
        }
        nextClipView.layer.mask = nil
        setNeedsLayout()

        if let present = channel.program_present {
            presentTitleLabel.attributedText = decoratedProgramTitle(
                present.title, font: Self.titleFont, textColor: AppPalette.text)
            presentTitleLabel.isHidden = false
            presentTimeLabel.text = Self.programTimeText(present)
            presentTimeLabel.isHidden = presentTimeLabel.text?.isEmpty ?? true
            progressView.isHidden = false
            progressView.ratio = Self.programProgress(present)
        } else {
            presentTitleLabel.isHidden = true
            presentTimeLabel.isHidden = true
            progressView.isHidden = true
        }
    }

    /// 局ロゴを出す。取れなかった局では呼ばれず、地だけのままになる。
    func setLogo(_ image: UIImage) {
        logoView.image = image
    }
}

// MARK: - タブの再タップで一番上へ

extension LiveListViewController: TabRootScrollingToTop {
    func scrollTabContentToTop() {
        currentGridView?.scrollToTopForTabRetap()
    }
}
