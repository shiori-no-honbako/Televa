import UIKit

/// 録画予約タブの中身。Web 版の録画予約一覧 (/reservations/) を写したもの:
/// 見出し「録画予約一覧 ○件」、並び替え (放送が近い順が既定)、
/// 優先度と有効/無効の切り替えが付いたカードの一覧。
/// 土台が EDCB でないサーバーでは、一覧の代わりに利用できない案内を出す
/// (Web 版の「取得エラー + 予約なしの見た目」は真似しない)。
final class ReservationListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    private let tableView = UITableView(frame: .zero, style: .plain)
    /// 削除したことを知らせる、下端の短い知らせ。
    private let noticeView = BottomNoticeView()
    /// 横滑り削除の部品 (帯はカードの高さいっぱいに広がる形)。
    private let swipeDelete = SwipeDeleteController()
    /// 横滑り削除の確認・実行中の予約の ID。確認を出してから
    /// 削除の応答が返るまでの間に同じ予約をもう一度滑らせても、
    /// 確認や削除が二重にならないため。
    private var swipeDeletingReservationIDs: Set<Int> = []
    /// 横滑り削除の確認で「条件も一緒に削除」が選ばれた場合に、
    /// 実行側へ条件を引き渡すための控え (予約の番号 → 条件)。
    private var swipeDeleteWithCondition: [Int: ReservationCondition] = [:]
    private let headerView = SPHeaderView()
    private let listHeaderView = UIView()
    private let countLabel = UILabel()
    private let sortButton = RippleButton()
    /// 「自動予約の条件」への入口のボタン (拡張版だけ、見出し行の下の行)。
    private let conditionsButton = RippleButton()
    private let statusLabel = UILabel()
    private let refreshControl = UIRefreshControl()
    /// 予約一覧と録画結果の切り替え (録画結果の入口は、録画一覧の
    /// 上からこのタブへ移した)。録画結果が使える (拡張オプションの
    /// トグルがオン) ときだけ出す。
    private let modeSwitch = UISegmentedControl(items: ["予約一覧", "録画結果"])
    private let switcherRow = UIView()
    /// 埋め込む録画結果の画面 (初めて切り替えたときに作る)。
    private var resultsViewController: RecordingResultsViewController?
    /// 上部 (ロゴ帯 + 切り替え) をまとめた画面側の重ね物。
    /// 縦スクロールに合わせてロゴ帯の高さぶんまで上へずらし、
    /// 切り替えの段だけが上端に残る形にする (生放送一覧と同じ)。
    private let headerStack = UIStackView()
    private var headerTopConstraint: NSLayoutConstraint?
    /// ステータスバーの帯 (セーフエリアの上端より上) を覆う地の板。
    /// 重ね物はセーフエリアの上端を起点に上へ流れるため、ロゴ帯の
    /// 高さぶん流れてもロゴはステータスバーの帯の中に残って見えて
    /// しまう。その帯を地の色で覆い、流れ込んだロゴが見えない
    /// ようにする (生放送一覧と同じ直し、2026-11-28)。
    private let topCoverView = UIView()
    /// 重ね物の高さ (ロゴ帯 + 切り替えの段)。一覧の上端の空きに使う。
    private var headerTotalHeight: CGFloat = 0

    /// 表示中の予約 (並び替え済み)。
    private var reservations: [Reservation] = []
    /// 並び順。true = 放送が近い順 (Web 版の既定)、false = 放送が遠い順。
    private var sortAscending = true
    /// 土台が EDCB でないことが分かったら true (案内表示)。
    private var isBackendUnavailable = false
    private var isLoading = false

    private let logoCache = NSCache<NSString, UIImage>()
    private var failedLogoIDs = Set<String>()
    /// ロゴを取得中の局。同じロゴを何度も取りに行かないための
    /// 重ね防ぎ (録画一覧と同じ)。
    private var logoLoadingIDs = Set<String>()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background

        headerView.onLogoTap = { [weak self] in
            self?.mainTabBarController?.selectedIndex = 0
        }

        // 見出し行: 「録画予約一覧」+「○件」、右端に並び替えボタン。
        // 見出しの寸法は録画一覧の見出し (Web 版) と同じ:
        // 文字 22px の太字、件数 14px、件数の左の間隔 12px。
        let titleLabel = UILabel()
        titleLabel.text = "録画予約一覧"
        titleLabel.font = .scaledSystemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        listHeaderView.addSubview(titleLabel)

        countLabel.font = .scaledSystemFont(ofSize: 14)
        countLabel.textColor = AppPalette.metaText
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        listHeaderView.addSubview(countLabel)

        sortButton.setTitle("放送が近い順", for: .normal)
        sortButton.titleLabel?.font = .scaledSystemFont(ofSize: 13)
        sortButton.setTitleColor(AppPalette.text, for: .normal)
        sortButton.setImage(
            UIImage(systemName: "chevron.down")?
                .withConfiguration(UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)),
            for: .normal)
        sortButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 12, bottom: 5, right: 12)
        sortButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        sortButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 3, bottom: 0, right: -3)
        sortButton.layer.cornerRadius = 14
        sortButton.layer.borderWidth = 1
        sortButton.layer.borderColor = AppPalette.outlineBorder.cgColor
        sortButton.showsMenuAsPrimaryAction = true
        sortButton.menu = makeSortMenu()
        sortButton.translatesAutoresizingMaskIntoConstraints = false
        listHeaderView.addSubview(sortButton)

        // 「自動予約の条件」への入口。Web 版の録画予約一覧では
        // 見出しの上にこの入口の行がある。アプリでは見出し行の下に置く。
        // 拡張オプションのトグルからは外し、予約機能と同じ条件
        // (後ろ側が EDCB のとき) に寄せた。この画面自体が、土台が
        // EDCB でないときは利用できない案内を出す作りなので、入口は
        // 常時出す。
        let headerHeight: CGFloat = 86
        conditionsButton.setTitle("自動予約の条件", for: .normal)
        conditionsButton.titleLabel?.font = .scaledSystemFont(ofSize: 14)
        conditionsButton.setTitleColor(AppPalette.text, for: .normal)
        conditionsButton.setImage(
            UIImage(systemName: "calendar.badge.plus")?
                .withConfiguration(UIImage.SymbolConfiguration(pointSize: 14, weight: .regular)),
            for: .normal)
        conditionsButton.tintColor = AppPalette.text
        conditionsButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
        conditionsButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: -2)
        conditionsButton.contentHorizontalAlignment = .leading
        conditionsButton.addTarget(
            self, action: #selector(conditionsTapped), for: .touchUpInside)
        conditionsButton.translatesAutoresizingMaskIntoConstraints = false
        listHeaderView.addSubview(conditionsButton)
        NSLayoutConstraint.activate([
            conditionsButton.leadingAnchor.constraint(
                equalTo: listHeaderView.leadingAnchor, constant: 16),
            conditionsButton.topAnchor.constraint(
                equalTo: listHeaderView.topAnchor, constant: 46),
            conditionsButton.heightAnchor.constraint(equalToConstant: 40),
            conditionsButton.trailingAnchor.constraint(
                lessThanOrEqualTo: listHeaderView.trailingAnchor, constant: -16),
        ])
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: listHeaderView.leadingAnchor, constant: 16),
            titleLabel.topAnchor.constraint(equalTo: listHeaderView.topAnchor, constant: 10),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 12),
            countLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            sortButton.trailingAnchor.constraint(equalTo: listHeaderView.trailingAnchor, constant: -12),
            sortButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            sortButton.leadingAnchor.constraint(greaterThanOrEqualTo: countLabel.trailingAnchor, constant: 8),
        ])
        listHeaderView.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: headerHeight)

        // 上部 (ロゴ帯 + 切り替え) は画面側の重ね物に置く。
        // 縦スクロールではロゴ帯だけが上に流れて隠れ、切り替えの
        // 段は上端に残る (切り替えを常時届く場所に置くため。
        // 生放送一覧のロゴ帯 + カテゴリ帯と同じ組み立て)。
        // 見出し行は従来どおり一覧と一緒に流れる。一覧の上端には
        // 重ね物の高さぶんの空きを入れる (viewDidLayoutSubviews)。
        // 重ね物はこの時点では一覧より下の層に置き、一覧と状態表示を
        // 置いたあとで最前面へ持ってくる。
        headerView.translatesAutoresizingMaskIntoConstraints = false
        modeSwitch.selectedSegmentIndex = 0
        modeSwitch.addTarget(self, action: #selector(modeSwitchChanged), for: .valueChanged)
        modeSwitch.translatesAutoresizingMaskIntoConstraints = false
        switcherRow.addSubview(modeSwitch)
        switcherRow.isHidden = !AppEdition.recordingResultsEnabled
        // 重ね物として一覧の上に来るため、段にも地の色を付ける。
        switcherRow.backgroundColor = AppPalette.background
        headerStack.addArrangedSubview(headerView)
        headerStack.addArrangedSubview(switcherRow)
        headerStack.axis = .vertical
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerStack)
        headerTopConstraint = headerStack.topAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.topAnchor)
        NSLayoutConstraint.activate([
            headerTopConstraint!,
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: SPHeaderView.height),
            modeSwitch.topAnchor.constraint(equalTo: switcherRow.topAnchor, constant: 8),
            modeSwitch.bottomAnchor.constraint(equalTo: switcherRow.bottomAnchor, constant: -8),
            modeSwitch.leadingAnchor.constraint(equalTo: switcherRow.leadingAnchor, constant: 16),
            modeSwitch.trailingAnchor.constraint(equalTo: switcherRow.trailingAnchor, constant: -16),
        ])

        let tableHeader = UIView(
            frame: CGRect(x: 0, y: 0, width: view.bounds.width,
                          height: listHeaderView.frame.height))
        listHeaderView.frame = CGRect(
            x: 0, y: 0, width: view.bounds.width, height: listHeaderView.frame.height)
        tableHeader.addSubview(listHeaderView)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 132
        tableView.register(ReservationCell.self, forCellReuseIdentifier: ReservationCell.reuseID)
        tableView.tableHeaderView = tableHeader
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        refreshControl.addTarget(self, action: #selector(refreshPulled), for: .valueChanged)
        refreshControl.tintColor = AppPalette.metaText
        tableView.refreshControl = refreshControl
        noticeView.install(in: view)
        setupSwipeDelete()

        // 中央の状態表示 (読み込み中・案内・空・失敗)。
        statusLabel.font = .scaledSystemFont(ofSize: 14)
        statusLabel.textColor = AppPalette.metaText
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        // 重ね物は一覧と状態表示より上に置く。
        view.bringSubviewToFront(headerStack)

        // ステータスバーの帯を覆う板を、重ね物より上に置く。
        // ロゴ帯が上へ流れ切ったとき、切り替えの段はセーフエリアの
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

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // 下端はセーフエリアの下端に留める (録画一覧と同じ。
            // 最下端まで伸ばすと最後の行が下部バーの裏に入る)。
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 重ね物の高さが決まったら、一覧の上端の空きを合わせる。
        // 先頭にいた一覧は、先頭のまま見えるよう位置も合わせ直す
        // (生放送一覧の updateHeaderMetrics と同じ決め方)。
        // 埋め込んだ録画結果の一覧にも同じ空きを渡す。
        let total = headerStack.bounds.height
        guard total > 0, total != headerTotalHeight else { return }
        let oldTop = tableView.contentInset.top
        let wasAtTop = tableView.contentOffset.y <= -oldTop + 0.5
        headerTotalHeight = total
        tableView.contentInset.top = total
        tableView.scrollIndicatorInsets.top = total
        if wasAtTop {
            tableView.contentOffset.y = -total
        }
        resultsViewController?.embeddedTopInset = total
    }

    /// 縦スクロールでロゴ帯だけを隠す。隠れる量はスクロール量に
    /// そのまま連動し (ロゴ帯の高さぶんまで)、上へ戻すと出てくる。
    /// 切り替えの段は重ね物の下段に残り、上端に留まる
    /// (生放送一覧のカテゴリ帯と同じ)。
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        swipeDelete.reset()
        guard scrollView === tableView else { return }
        let scrolled = scrollView.contentOffset.y + headerTotalHeight
        let hidden = min(max(scrolled, 0), SPHeaderView.height)
        headerTopConstraint?.constant = -hidden
    }

    /// 予約一覧と録画結果の切り替え。録画結果は、このタブの中に
    /// 埋め込んだ録画結果の画面と入れ替えて出す (開く先の中身は
    /// 従来の録画結果の画面そのまま)。
    @objc private func modeSwitchChanged() {
        // 切り替え先の一覧のスクロールでは帯を動かさないため、
        // 帯は出した状態に戻してから切り替える。
        headerTopConstraint?.constant = 0
        if modeSwitch.selectedSegmentIndex == 1 {
            let results = ensureResultsViewController()
            results.view.isHidden = false
            tableView.isHidden = true
            statusLabel.isHidden = true
            results.reloadForTabDisplay()
        } else {
            resultsViewController?.view.isHidden = true
            tableView.isHidden = false
            load()
        }
    }

    /// 録画結果の画面を子として用意する (初めて切り替えたときだけ作る)。
    private func ensureResultsViewController() -> RecordingResultsViewController {
        if let resultsViewController { return resultsViewController }
        let results = RecordingResultsViewController()
        results.isEmbeddedInTab = true
        results.embeddedTopInset = headerTotalHeight
        addChild(results)
        results.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(results.view)
        // 重ね物 (ロゴ帯 + 切り替え) は結果の一覧より上に残す。
        // 覆う板も一緒に最前面へ戻す (ロゴの隠れ方の直しを保つため)。
        view.bringSubviewToFront(headerStack)
        view.bringSubviewToFront(topCoverView)
        NSLayoutConstraint.activate([
            results.view.topAnchor.constraint(equalTo: tableView.topAnchor),
            results.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            results.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            results.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        results.didMove(toParent: self)
        resultsViewController = results
        return results
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        load()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    // MARK: - 読み込み

    @objc private func refreshPulled() {
        load()
    }

    private func load() {
        guard !isLoading else {
            refreshControl.endRefreshing()
            return
        }
        guard SettingsStore.shared.isConfigured else {
            refreshControl.endRefreshing()
            showStatus("設定タブで接続先 URL を設定してください。")
            return
        }
        isLoading = true
        if reservations.isEmpty && !isBackendUnavailable {
            showStatus("読み込み中…")
        }
        Task { [weak self] in
            guard let self else { return }
            // まず土台を確認する。EDCB でない値が返ってきたら案内を出す。
            let backend = await APIClient.shared.fetchServerBackend()
            if let backend, backend != "EDCB" {
                self.isBackendUnavailable = true
                self.reservations = []
                self.finishLoad()
                self.showStatus("録画予約機能は EDCB バックエンド選択時のみ利用できます。")
                return
            }
            do {
                let response = try await APIClient.shared.fetchReservations()
                self.isBackendUnavailable = false
                self.reservations = response.reservations
                self.applySort()
                self.finishLoad()
                if self.reservations.isEmpty {
                    self.showStatus("まだ録画予約がありません。\n番組表から録画予約を追加できます。")
                } else {
                    self.hideStatus()
                }
            } catch let APIError.badStatus(code) where code == 422 {
                // 一覧の口が 422 を返した場合も、土台が EDCB でない案内にする。
                self.isBackendUnavailable = true
                self.reservations = []
                self.finishLoad()
                self.showStatus("録画予約機能は EDCB バックエンド選択時のみ利用できます。")
            } catch {
                self.finishLoad()
                if self.reservations.isEmpty {
                    self.showStatus("録画予約一覧を取得できませんでした。\n下に引いて再読み込みしてください。")
                } else {
                    self.showReloadFailedAlert()
                }
            }
        }
    }

    private func finishLoad() {
        isLoading = false
        refreshControl.endRefreshing()
        countLabel.text = isBackendUnavailable ? "" : "\(reservations.count)件"
        tableView.reloadData()
    }

    private func applySort() {
        reservations.sort { lhs, rhs in
            let l = lhs.program.startDate ?? .distantFuture
            let r = rhs.program.startDate ?? .distantFuture
            return sortAscending ? l < r : l > r
        }
    }

    /// データがある状態での再読み込み失敗の知らせ (古い表示のまま
    /// 更新できたと思い込まないため)。
    private func showReloadFailedAlert() {
        let alert = UIAlertController(
            title: "再読み込みできませんでした",
            message: "接続先とネットワークを確認してください。表示は前回の内容のままです。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func showStatus(_ text: String) {
        statusLabel.text = text
        statusLabel.isHidden = false
    }

    private func hideStatus() {
        statusLabel.isHidden = true
    }

    // MARK: - 自動予約の条件

    /// 「自動予約の条件」の画面を開く (拡張版だけに出る入口)。
    @objc private func conditionsTapped() {
        let conditions = ReservationConditionsViewController()
        navigationController?.pushViewController(conditions, animated: true)
    }

    // MARK: - 並び替え

    private func makeSortMenu() -> UIMenu {
        let ascending = UIAction(
            title: "放送が近い順",
            state: sortAscending ? .on : .off
        ) { [weak self] _ in self?.setSort(ascending: true) }
        let descending = UIAction(
            title: "放送が遠い順",
            state: sortAscending ? .off : .on
        ) { [weak self] _ in self?.setSort(ascending: false) }
        return UIMenu(title: "並び替え", children: [ascending, descending])
    }

    private func setSort(ascending: Bool) {
        guard sortAscending != ascending else { return }
        sortAscending = ascending
        sortButton.setTitle(ascending ? "放送が近い順" : "放送が遠い順", for: .normal)
        sortButton.menu = makeSortMenu()
        applySort()
        tableView.reloadData()
    }

    // MARK: - 有効/無効の切り替え

    /// カード上の切り替え。設定一式の is_enabled だけを反転させて送る
    /// (Web 版のカードと同じ)。失敗したら切り替えを元に戻して知らせる。
    /// 切り替えの通信が終わっていない予約の ID (連打で二重に送らないため)。
    private var togglingReservationIDs: Set<Int> = []

    private func toggleReservation(_ reservation: Reservation, toggle: UISwitch) {
        guard !togglingReservationIDs.contains(reservation.id) else {
            toggle.isOn = reservation.record_settings.is_enabled
            return
        }
        // 手動予約の無効化は録画側に対応する状態が無いため、送らずに
        // 案内する (Web 版の保存時の守りと同じ)。切り替え自体は手動予約
        // のカードでは出していないため、通常はここへは来ない。
        if reservation.isManualReservation {
            toggle.isOn = reservation.record_settings.is_enabled
            let alert = UIAlertController(
                title: "手動予約は無効化できません",
                message: "予約を取りやめる場合は「予約を削除」を使ってください。",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        var settings = reservation.record_settings
        settings.is_enabled = toggle.isOn
        togglingReservationIDs.insert(reservation.id)
        toggle.isEnabled = false
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.togglingReservationIDs.remove(reservation.id)
                toggle.isEnabled = true
            }
            do {
                let updated = try await APIClient.shared.updateReservation(
                    id: reservation.id, recordSettings: settings)
                if let index = self.reservations.firstIndex(where: { $0.id == updated.id }) {
                    self.reservations[index] = updated
                    self.tableView.reloadRows(at: [IndexPath(row: index, section: 0)], with: .none)
                }
            } catch {
                // 通信中にその行がスクロールで別の予約に使い回されて
                // いることがあるため、控えたスイッチを直接戻すと別の
                // 予約の表示を書き換えてしまう。成功したときと同じく、
                // 予約の ID で行を探して表示を直す。
                if let index = self.reservations.firstIndex(where: { $0.id == reservation.id }) {
                    self.tableView.reloadRows(at: [IndexPath(row: index, section: 0)], with: .none)
                }
                let message: String
                if let apiError = error as? APIError, case .message(let text) = apiError {
                    message = text
                } else {
                    message = "録画予約の更新に失敗しました。"
                }
                let alert = UIAlertController(
                    title: "録画予約を更新できませんでした", message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                self.present(alert, animated: true)
            }
        }
    }

    // MARK: - テーブル

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        reservations.count
    }

    /// 行の横滑りで、予約を削除する。
    /// 左へ滑らせると右端から赤い削除の帯 (ゴミ箱の印) が出て、
    /// 最後まで滑らせるか、出た帯を押すと、まず確認を出す。
    /// 確認の文面と出し分けは番組詳細の削除とそろえてあり、
    /// キーワード自動予約で作られた予約で、作った条件が特定
    /// できた場合は「条件も一緒に削除」も選べる。
    /// 横滑り削除の用意。帯の形は共用部品 (SwipeDeleteController) で
    /// カードの高さいっぱいに広がる四角い形にそろえる (標準の横滑りは
    /// 背の高い行で帯が浮いたカプセル形になるため)。
    private func setupSwipeDelete() {
        swipeDelete.targetProvider = { [weak self] point in
            guard let self,
                  let indexPath = self.tableView.indexPathForRow(at: point),
                  self.reservations.indices.contains(indexPath.row),
                  let cell = self.tableView.cellForRow(at: indexPath) as? SwipeDeleteBandCell
            else { return nil }
            return (indexPath.row, cell)
        }
        swipeDelete.confirmBeforeDelete = { [weak self] row, respond in
            guard let self, self.reservations.indices.contains(row) else {
                respond(false)
                return
            }
            self.confirmSwipeDeleteReservation(self.reservations[row], respond: respond)
        }
        swipeDelete.onDelete = { [weak self] row in
            guard let self, self.reservations.indices.contains(row) else { return }
            self.executeSwipeDeleteReservation(self.reservations[row])
        }
        swipeDelete.install(on: tableView)
    }

    /// 横滑り削除の確認。番組詳細の削除と同じ流れで、キーワード
    /// 自動予約で作られた予約は、先に作った条件を特定してから
    /// 確認を出す (特定できなかった場合は、従来の確認に倒す)。
    /// 確認を出してから実行が終わるまでは、その予約の番号を
    /// 実行中の控えへ入れておき、同じ予約への操作を重ねない。
    /// 「条件も一緒に削除」が選ばれた場合は、条件を実行側へ
    /// 引き渡す控えへ入れてから、続ける旨を返す。
    private func confirmSwipeDeleteReservation(
        _ reservation: Reservation, respond: @escaping (Bool) -> Void
    ) {
        guard swipeDeletingReservationIDs.insert(reservation.id).inserted else {
            respond(false)
            return
        }
        guard reservation.isKeywordAutoReservation else {
            showSwipeDeleteConfirmation(
                reservation: reservation, condition: nil, respond: respond)
            return
        }
        let program = reservation.program
        Task { [weak self] in
            guard let self else {
                respond(false)
                return
            }
            let condition = await ReservationConditions.findCreatingCondition(
                title: program.title, seriesTitle: nil,
                networkID: program.network_id, serviceID: program.service_id,
                transportStreamID: reservation.channel.transport_stream_id)
            self.showSwipeDeleteConfirmation(
                reservation: reservation, condition: condition, respond: respond)
        }
    }

    /// 削除の確認を出す。文面と出し分けは、番組詳細の
    /// showDeleteConfirmation と同じ。
    private func showSwipeDeleteConfirmation(
        reservation: Reservation, condition: ReservationCondition?,
        respond: @escaping (Bool) -> Void
    ) {
        let program = reservation.program
        var message = program.title + "\n"
            + TimeFormat.recordingTimeText(
                start: program.startDate, end: program.endDate,
                durationSeconds: program.duration)
            + "\n\n"
        if reservation.is_recording_in_progress {
            message += "この番組は現在録画中です。\n予約を削除すると、現在までの録画ファイルは残りますが、残りの期間の録画は中断されます。"
        } else {
            message += "録画予約を削除すると、番組開始時刻までに再度予約を追加しない限り、この番組は録画されません。"
        }
        if let condition {
            message += "\n\nこの予約はキーワード自動予約（\(swipeConditionLabel(condition, channelName: reservation.channel.name))）で追加されました。「条件も一緒に削除」を選ぶと、この条件による自動予約も止まります。"
        } else if reservation.isKeywordAutoReservation {
            message += "\n\nこの予約はキーワード自動予約で追加されました。削除してもすぐに再追加される可能性があります。録画が不要な場合は削除ではなく「無効」にすることをおすすめします。"
        }
        let alert = UIAlertController(
            title: "録画予約を削除しますか？", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { [weak self] _ in
            self?.swipeDeletingReservationIDs.remove(reservation.id)
            respond(false)
        })
        alert.addAction(UIAlertAction(title: "予約を削除", style: .destructive) { _ in
            respond(true)
        })
        if let condition {
            alert.addAction(UIAlertAction(title: "条件も一緒に削除", style: .destructive) { [weak self] _ in
                self?.swipeDeleteWithCondition[reservation.id] = condition
                respond(true)
            })
        }
        present(alert, animated: true)
    }

    /// 条件の表示名 (キーワードとチャンネル名)。確認の文に使う
    /// (番組詳細の conditionLabel と同じ作り)。
    private func swipeConditionLabel(
        _ condition: ReservationCondition, channelName: String
    ) -> String {
        let search = condition.program_search_condition
        let keywordText = search.keyword.isEmpty
            ? "キーワード指定なし" : "「\(search.keyword)」"
        let hasChannel = !(search.service_ranges?.isEmpty ?? true)
        return "\(keywordText)・\(hasChannel ? channelName : "全チャンネル")"
    }

    /// 横滑り削除の実行。確認で「条件も一緒に削除」が選ばれて
    /// いた場合は、条件も続けて消す。削除できたら行を取り除いて、
    /// 下端に短い知らせを出す。
    private func executeSwipeDeleteReservation(_ reservation: Reservation) {
        if let condition = swipeDeleteWithCondition.removeValue(forKey: reservation.id) {
            performSwipeDeleteWithCondition(reservation: reservation, condition: condition)
        } else {
            performSwipeDeleteReservation(reservation)
        }
    }

    /// 予約だけの削除。サーバー側に予約が既に無い場合は、削除
    /// できたものとして扱う (番組詳細の削除と同じ)。
    private func performSwipeDeleteReservation(_ reservation: Reservation) {
        Task { [weak self] in
            guard let self else { return }
            defer { self.swipeDeletingReservationIDs.remove(reservation.id) }
            do {
                try await APIClient.shared.deleteReservation(id: reservation.id)
            } catch APIError.reservationNotFound {
                // サーバー側に予約が既に無い = 消す目的は果たせて
                // いるため、失敗として扱わず、下の後処理へ進む。
            } catch {
                let alert = UIAlertController(
                    title: "削除できませんでした",
                    message: "通信に失敗しました。もう一度お試しください。",
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                self.present(alert, animated: true)
                return
            }
            self.removeReservationRow(reservation)
        }
    }

    /// 条件と予約を続けて削除する。再作成が起きないよう、条件を
    /// 先に消す (番組詳細の performDeleteWithCondition と同じ
    /// 順序・同じ扱い)。片方だけ失敗した場合は、済んだ分と
    /// 失敗した分が分かるように伝える。
    private func performSwipeDeleteWithCondition(
        reservation: Reservation, condition: ReservationCondition
    ) {
        let label = swipeConditionLabel(condition, channelName: reservation.channel.name)
        Task { [weak self] in
            guard let self else { return }
            defer { self.swipeDeletingReservationIDs.remove(reservation.id) }
            do {
                try await APIClient.shared.deleteReservationCondition(id: condition.id)
            } catch {
                self.showSwipeDeleteFailure(
                    title: "自動予約の条件を削除できませんでした",
                    message: Self.message(from: error, fallback: "キーワード自動予約条件の削除に失敗しました。")
                        + "\n録画予約は削除していません。")
                return
            }
            do {
                try await APIClient.shared.deleteReservation(id: reservation.id)
            } catch APIError.reservationNotFound {
                // 条件を消したときに、その条件で作られた予約も
                // サーバー側で一緒に消える動きがある (実機で確認)。
                // 予約は実際に消えているため、削除完了として扱う。
            } catch {
                self.showSwipeDeleteFailure(
                    title: "録画予約を削除できませんでした",
                    message: "自動予約の条件（\(label)）は削除しましたが、録画予約の削除に失敗しました。\n"
                        + Self.message(from: error, fallback: "録画予約の削除に失敗しました。"))
                return
            }
            self.removeReservationRow(reservation)
        }
    }

    /// 削除できた予約の行を取り除き、件数を合わせる。
    private func removeReservationRow(_ reservation: Reservation) {
        if let row = reservations.firstIndex(where: { $0.id == reservation.id }) {
            reservations.remove(at: row)
            tableView.deleteRows(
                at: [IndexPath(row: row, section: 0)], with: .automatic)
            countLabel.text = "\(reservations.count)件"
            if reservations.isEmpty {
                showStatus("まだ録画予約がありません。\n番組表から録画予約を追加できます。")
            }
        }
        noticeView.show("予約を削除しました")
    }

    private func showSwipeDeleteFailure(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    /// サーバーからの文が入っている失敗はその文を、それ以外は
    /// 予備の文を返す (番組詳細と同じ)。
    private static func message(from error: Error, fallback: String) -> String {
        if let apiError = error as? APIError, case .message(let text) = apiError {
            return text
        }
        return fallback
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: ReservationCell.reuseID, for: indexPath) as! ReservationCell
        let reservation = reservations[indexPath.row]
        cell.configure(reservation: reservation)
        cell.onToggle = { [weak self] reservation, toggle in
            self?.toggleReservation(reservation, toggle: toggle)
        }
        loadLogo(for: reservation, into: cell)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let reservation = reservations[indexPath.row]
        let detail = ReservationDetailViewController(reservation: reservation)
        detail.onChanged = { [weak self] _ in self?.load() }
        // 放送中の番組の詳細で「視聴」が押されたら、同じナビゲーションへ
        // 再生画面を積む (戻ると詳細に戻る)。
        detail.onWatchRequested = { [weak self] channel in
            guard let self else { return }
            // 生放送も録画と同じく常駐の入れ物で開く (小さい窓にできる)。
            self.openLivePlayer(LivePlayerFactory.makePlayer(channel: channel))
        }
        navigationController?.pushViewController(detail, animated: true)
    }

    /// 局ロゴを取る (録画一覧と同じキャッシュの作り)。
    private func loadLogo(for reservation: Reservation, into cell: ReservationCell) {
        let channelID = reservation.channel.display_channel_id
        if let cached = logoCache.object(forKey: channelID as NSString) {
            cell.setLogo(cached)
            return
        }
        if failedLogoIDs.contains(channelID) { return }
        if logoLoadingIDs.contains(channelID) { return }
        logoLoadingIDs.insert(channelID)
        Task { [weak self, weak cell] in
            guard let self else { return }
            defer { self.logoLoadingIDs.remove(channelID) }
            do {
                let data = try await APIClient.shared.fetchChannelLogo(channelID: channelID)
                // 画像として読めなかった場合も、他の一覧と同じく
                // 失敗として記録する (記録しないと、表示のたびに
                // 取り直し続けてしまうため)。
                guard let image = UIImage(data: data) else {
                    self.failedLogoIDs.insert(channelID)
                    return
                }
                self.logoCache.setObject(image, forKey: channelID as NSString)
                // 行がスクロールで別の予約に使い回されていたら入れない
                // (生放送一覧側と同じ確かめ。次にその行が表示されるときに
                // キャッシュから出る)。
                guard cell?.logoChannelID == channelID else { return }
                cell?.setLogo(image)
            } catch {
                self.failedLogoIDs.insert(channelID)
            }
        }
    }
}

/// 予約カード1件。並びは録画一覧のカードにそろえ、題名 → 局ロゴと
/// 局名・日時 → 状態の行 (状態の印・録画中・優先度・有効/無効の
/// 切り替え) → 説明 → コメントと録画予定サイズ、とする。予約には
/// サムネイルが無いため、画像の帯は作らない。余白・角丸・文字の
/// 大きさは録画のカードと共通の値にする。無効な予約は切り替え
/// 以外を薄く表示する。
final class ReservationCell: UITableViewCell {
    static let reuseID = "ReservationCell"

    var onToggle: ((Reservation, UISwitch) -> Void)?

    private let cardView = UIView()
    private let priorityBox = UIView()
    private let priorityLabel = UILabel()
    private let priorityCaption = UILabel()
    private let priorityGroup = UIStackView()
    private let toggle = UISwitch()
    private let toggleStateLabel = UILabel()
    private let recordingStack = UIStackView()
    private let recordingDot = UIView()
    private let recordingLabel = UILabel()
    private let textStack = UIStackView()
    private let titleLabel = UILabel()
    private let statusChip = BadgeLabel()
    private let logoView = UIImageView()
    private let channelLabel = UILabel()
    private let timeLabel = UILabel()
    private let metaStack = UIStackView()
    private let statusRow = UIStackView()
    private let descriptionLabel = UILabel()
    private let commentLabel = UILabel()
    private let sizeLabel = UILabel()
    private var currentReservation: Reservation?
    /// 押したときの波紋 (共通部品)。本家 Web 版のカードと同じく、
    /// カード全体を対象に、触れた位置から広げる。
    private let ripple = RippleSurface()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none

        cardView.backgroundColor = AppPalette.panel
        cardView.layer.cornerRadius = 12
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        // 題名 (録画カードと同じ 15pt)。
        titleLabel.font = .scaledSystemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        // 局ロゴと局名・日時 (録画カードと同じ寸法と並び: ロゴ
        // 24x14・角丸 4、局名 12.5pt、その下に日時 12pt、間は 1pt)。
        logoView.contentMode = .scaleAspectFill
        logoView.clipsToBounds = true
        logoView.backgroundColor = AppPalette.placeholder
        logoView.layer.cornerRadius = 4
        logoView.isHidden = true
        logoView.translatesAutoresizingMaskIntoConstraints = false
        channelLabel.font = .scaledSystemFont(ofSize: 12.5)
        channelLabel.textColor = AppPalette.metaText
        channelLabel.numberOfLines = 1
        channelLabel.lineBreakMode = .byTruncatingTail
        let metaRow = UIStackView(arrangedSubviews: [logoView, channelLabel])
        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 8
        metaRow.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.font = .scaledSystemFont(ofSize: 12)
        timeLabel.textColor = AppPalette.metaText
        timeLabel.numberOfLines = 1
        timeLabel.lineBreakMode = .byTruncatingTail
        metaStack.addArrangedSubview(metaRow)
        metaStack.addArrangedSubview(timeLabel)
        metaStack.axis = .vertical
        metaStack.spacing = 1
        metaStack.translatesAutoresizingMaskIntoConstraints = false

        // 状態の印 (録画カードの印と同じ寸法: 10.5pt、角丸 4、
        // 内側の余白は上下 3・左右 7)。
        statusChip.font = .scaledSystemFont(ofSize: 10.5, weight: .semibold)
        statusChip.textColor = .white
        statusChip.layer.cornerRadius = 4
        statusChip.clipsToBounds = true
        statusChip.textInsets = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)
        statusChip.translatesAutoresizingMaskIntoConstraints = false

        // 録画中の印 (丸と文字を横並びに)。
        recordingDot.backgroundColor = AppPalette.recordingDot
        recordingDot.layer.cornerRadius = 5
        recordingDot.translatesAutoresizingMaskIntoConstraints = false
        recordingLabel.text = "録画中"
        recordingLabel.font = .scaledSystemFont(ofSize: 10)
        recordingLabel.textColor = AppPalette.metaText
        recordingLabel.translatesAutoresizingMaskIntoConstraints = false
        recordingStack.addArrangedSubview(recordingDot)
        recordingStack.addArrangedSubview(recordingLabel)
        recordingStack.axis = .horizontal
        recordingStack.alignment = .center
        recordingStack.spacing = 4
        recordingStack.isHidden = true
        recordingStack.translatesAutoresizingMaskIntoConstraints = false
        recordingDot.widthAnchor.constraint(equalToConstant: 10).isActive = true
        recordingDot.heightAnchor.constraint(equalToConstant: 10).isActive = true

        // 優先度の印 (見出しと数字の箱を横並びに)。
        priorityBox.layer.cornerRadius = 4
        priorityBox.layer.borderWidth = 1
        priorityBox.layer.borderColor = AppPalette.outlineBorder.cgColor
        priorityBox.translatesAutoresizingMaskIntoConstraints = false
        priorityLabel.font = .scaledSystemFont(ofSize: 13, weight: .bold)
        priorityLabel.textColor = AppPalette.text
        priorityLabel.textAlignment = .center
        priorityLabel.translatesAutoresizingMaskIntoConstraints = false
        priorityBox.addSubview(priorityLabel)
        priorityCaption.text = "優先度"
        priorityCaption.font = .scaledSystemFont(ofSize: 10)
        priorityCaption.textColor = AppPalette.metaText
        priorityCaption.translatesAutoresizingMaskIntoConstraints = false
        priorityGroup.addArrangedSubview(priorityCaption)
        priorityGroup.addArrangedSubview(priorityBox)
        priorityGroup.axis = .horizontal
        priorityGroup.alignment = .center
        priorityGroup.spacing = 4
        priorityGroup.translatesAutoresizingMaskIntoConstraints = false

        // 有効/無効の切り替えと状態の文字 (横並び。状態の文字が
        // 切り替えの左に来る)。
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.addTarget(self, action: #selector(toggleChanged), for: .valueChanged)
        toggleStateLabel.font = .scaledSystemFont(ofSize: 10.5)
        toggleStateLabel.textColor = AppPalette.metaText
        toggleStateLabel.translatesAutoresizingMaskIntoConstraints = false
        let toggleGroup = UIStackView(arrangedSubviews: [toggleStateLabel, toggle])
        toggleGroup.axis = .horizontal
        toggleGroup.alignment = .center
        toggleGroup.spacing = 6
        toggleGroup.translatesAutoresizingMaskIntoConstraints = false

        // 状態の行: 印 → 録画中 → 優先度 → (空き) → 状態と切り替え。
        let statusSpacer = UIView()
        statusSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusRow.addArrangedSubview(statusChip)
        statusRow.addArrangedSubview(recordingStack)
        statusRow.addArrangedSubview(priorityGroup)
        statusRow.addArrangedSubview(statusSpacer)
        statusRow.addArrangedSubview(toggleGroup)
        statusRow.axis = .horizontal
        statusRow.alignment = .center
        statusRow.spacing = 8
        statusRow.translatesAutoresizingMaskIntoConstraints = false

        // 説明 (録画カードと同じ 12pt)。
        descriptionLabel.font = .scaledSystemFont(ofSize: 12)
        descriptionLabel.textColor = AppPalette.metaText
        descriptionLabel.numberOfLines = 2
        descriptionLabel.lineBreakMode = .byTruncatingTail

        // 最下段: コメント (左) と録画予定サイズ (右)。文字の
        // 大きさは録画カードの容量表示と同じ 11pt。
        commentLabel.font = .scaledSystemFont(ofSize: 11)
        commentLabel.textColor = AppPalette.metaText
        commentLabel.numberOfLines = 1
        commentLabel.lineBreakMode = .byTruncatingTail
        sizeLabel.font = .scaledSystemFont(ofSize: 11)
        sizeLabel.textColor = AppPalette.metaText
        sizeLabel.textAlignment = .right
        let bottomRow = UIStackView(arrangedSubviews: [commentLabel, sizeLabel])
        bottomRow.axis = .horizontal
        bottomRow.spacing = 8
        bottomRow.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        commentLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 本文の縦並び: 題名 → 局名・日時 → 状態の行 → 説明 → 最下段。
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(metaStack)
        textStack.addArrangedSubview(statusRow)
        textStack.addArrangedSubview(descriptionLabel)
        textStack.addArrangedSubview(bottomRow)
        textStack.axis = .vertical
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setCustomSpacing(4, after: titleLabel)
        textStack.setCustomSpacing(6, after: metaStack)
        textStack.setCustomSpacing(4, after: statusRow)
        textStack.setCustomSpacing(4, after: descriptionLabel)
        cardView.addSubview(textStack)

        // 波紋の入れ物はカードの一番上に重ねる (操作は受けないため、
        // 状態の行の切り替えは今までどおり直接触れる)。
        cardView.addSubview(ripple.container)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            priorityBox.widthAnchor.constraint(equalToConstant: 32),
            priorityBox.heightAnchor.constraint(equalToConstant: 24),
            priorityLabel.centerXAnchor.constraint(equalTo: priorityBox.centerXAnchor),
            priorityLabel.centerYAnchor.constraint(equalTo: priorityBox.centerYAnchor),
            logoView.widthAnchor.constraint(equalToConstant: 24),
            logoView.heightAnchor.constraint(equalToConstant: 14),
            textStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            textStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 10),
            textStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        ripple.update(bounds: cardView.bounds, cornerRadius: cardView.layer.cornerRadius)
    }

    // カードへのタッチで波紋を出す。押したときの反応は波紋だけで、
    // 地の変化は付けない (他のカードとそろえる)。タッチは中身の
    // 部品 (文字や絵) では受けず、カード面を通してセルまで届く。
    // 状態の行の切り替えへのタッチは切り替え側が受け取るため、
    // こちらには届かない。スクロールが始まると「取り消し」が
    // 届くので、そこで波紋を取り消す。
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
        cleanupSwipeDeleteBand()
        logoView.image = nil
        logoView.isHidden = true
        onToggle = nil
        currentReservation = nil
    }

    func configure(reservation: Reservation) {
        currentReservation = reservation
        let isRecording = reservation.is_recording_in_progress
        let isEnabled = reservation.record_settings.is_enabled

        priorityLabel.text = "\(reservation.record_settings.priority)"
        toggle.isOn = isEnabled
        // 手動予約には録画側に「無効」の状態が無いため、切り替え自体を
        // 出さず「有効」の固定表示にする (Web 版の予約カードと同じ)。
        // 切り替えを出してしまうと、押したときにサーバー側で失敗する。
        let isManual = reservation.isManualReservation
        toggleStateLabel.text = isManual ? "有効" : (isEnabled ? "有効" : "無効")
        // 録画中は切り替えを出さない (Web 版と同じ)。
        toggle.isHidden = isRecording || isManual
        toggleStateLabel.isHidden = isRecording
        recordingStack.isHidden = !isRecording

        // 題名の [字] [再] などは、Web 版の予約カードと同じくピンク地の印に
        // 描き分ける (再生画面の情報欄と同じ部品を使う)。
        // 本家の予約カードは題名と説明に letter-spacing 0.07em が
        // 効いているため、カーニングで同じ間隔を当てる (文字詰めの
        // palt は再現できないため対象外)。
        titleLabel.attributedText = decoratedProgramTitle(
            reservation.program.title, font: titleLabel.font, textColor: AppPalette.text)
            .applyingLetterSpacing(titleLabel.font.pointSize * 0.07)
        statusChip.text = ReservationStatusDisplay.text(
            isRecording: isRecording, availability: reservation.recording_availability)
        statusChip.backgroundColor = ReservationStatusDisplay.color(
            isRecording: isRecording, availability: reservation.recording_availability)
        let channelNumber = reservation.channel.channel_number.map { "Ch: \($0) " } ?? ""
        channelLabel.text = channelNumber + reservation.channel.name
        timeLabel.text = TimeFormat.recordingTimeText(
            start: reservation.program.startDate,
            end: reservation.program.endDate,
            durationSeconds: reservation.program.duration)
        if let description = reservation.program.description, !description.isEmpty {
            descriptionLabel.attributedText = NSAttributedString(
                string: description,
                attributes: [.font: descriptionLabel.font,
                             .foregroundColor: AppPalette.metaText])
                .applyingLetterSpacing(descriptionLabel.font.pointSize * 0.07)
        } else {
            descriptionLabel.attributedText = nil
        }
        descriptionLabel.isHidden = (reservation.program.description ?? "").isEmpty
        commentLabel.text = reservation.comment.isEmpty ? "" : "コメント: \(reservation.comment)"
        sizeLabel.text = ReservationStatusDisplay.sizeText(
            bytes: reservation.estimated_recording_file_size)

        // 無効な予約は本文を薄くする (状態の文字と切り替えだけは
        // はっきり見せる)。
        let dimmed: CGFloat = isEnabled ? 1 : 0.45
        for view in [titleLabel, metaStack, statusChip, recordingStack,
                     priorityGroup, descriptionLabel, commentLabel, sizeLabel] {
            view.alpha = dimmed
        }
    }

    /// いまこの行が表している予約の局の ID (ロゴの取り込み完了時に、
    /// 行が別の予約へ使い回されていないかを確かめるために使う)。
    var logoChannelID: String? {
        currentReservation?.channel.display_channel_id
    }

    func setLogo(_ image: UIImage) {
        logoView.image = image
        logoView.isHidden = false
    }

    @objc private func toggleChanged() {
        guard let currentReservation else { return }
        onToggle?(currentReservation, toggle)
    }
}

// MARK: - タブの再タップで一番上へ

extension ReservationListViewController: TabRootScrollingToTop {
    func scrollTabContentToTop() {
        tableView.scrollToTopForTabRetap()
    }
}

// MARK: - 横滑り削除の帯の形 (SwipeDeleteBandCell)

extension ReservationCell: SwipeDeleteBandCell {
    var swipeMovingView: UIView { cardView }
    var swipeBandSuperview: UIView { contentView }
    var swipeBandFrame: CGRect { cardView.frame }
    var swipeBandCornerRadius: CGFloat { 12 }
}
