import UIKit

/// 「全般」の設定画面。Web 版の設定 → 全般 (General.vue) の並びに
/// 合わせてある: ピン留め中チャンネルの並び替えへの入口、番組表の
/// 表示設定への入口、実況勢い順の並び替え、28 時間表記、元の放送
/// 時刻の表示、ビデオのパネルのタブ、視聴履歴の保持件数、スキップ
/// 秒数、再生速度。アプリ側の再生まわり (再開時の巻き戻し、
/// CM自動スキップ) は、本家に無い項目として末尾に置く。
/// 本家の全般のうち、アプリに土台が無い項目 (背景写真、完全な黒、
/// リモコン準拠の方向、キーボードショートカット、パネルの表示状態、
/// テレビのパネルのタブ、設定の出し入れ) は置かない。
/// 「ツイートにつけるハッシュタグの位置」は本家では Twitter 設定の
/// 項目だが、アプリには Twitter 設定の区分が無いため、この画面に
/// 置く (値は利用者設定として同期される)。
///
/// スキップ秒数と再生速度は Web 版 (改造) でも端末ごとに持つ項目で、
/// アプリでも端末に保存する。それ以外の項目は利用者設定と共通で、
/// 読み書きは SyncedSettingsStore が担う。視聴履歴の保持件数は
/// 入力の確定時に、それ以外は変更のその場で保存する。
final class GeneralSettingsViewController: SettingsDetailViewController, UITextFieldDelegate {
    private let pinnedChannelsButton = RippleButton()
    private let timeTableButton = RippleButton()
    private let jikkyoForceSwitch = UISwitch()
    private let use28HourClockSwitch = UISwitch()
    private let originalTimeSwitch = UISwitch()
    private let seekBackwardButton = RippleButton()
    private let seekForwardButton = RippleButton()
    private let playbackRateButton = RippleButton()
    private let resumeRewindButton = RippleButton()
    private let cmAutoSkipSwitch = UISwitch()
    private let maxCountField = UITextField()
    /// 保持件数の編集中の控え。入力を始めた時点の保存値と、その時点の
    /// 状態 (アカウント・同期・接続先)。確定するまで保存はせず、
    /// 編集中であることの印も兼ねる (取り込みなどで入力中の文を
    /// 上書きしないために使う)。
    private var maxCountOriginal: Int?
    private var maxCountContext: MaxCountEditContext?
    /// 編集の世代。取り消す・画面を離れるたびに進め、確定処理の
    /// 非同期の続きが、古い編集の内容を保存しないようにする。
    private var maxCountEditGeneration = 0
    /// 確定処理の実行中かどうか。入力欄を閉じる動きが、確定処理を
    /// 取り消しと誤判定しないために使う。
    private var maxCountIsSaving = false
    private let panelTabButton = RippleButton()
    private let hashtagPositionButton = RippleButton()
    /// 再生画面の時計の表示範囲の選択ボタン (端末だけに保存)。
    private let clockScopeButton = RippleButton()
    /// パネルのタブの出し分け (タブごと、端末だけに保存)。
    /// 追加タブ (シリーズ・Twitter) の切り替えは、拡張オプションの
    /// 画面の中に置く (段階的な公開の解放が済んだ端末でのみ出る)。
    private let channelTabSwitch = UISwitch()
    private let commentTabSwitch = UISwitch()
    /// 「パネルのタブの表示」の入力欄一式 (buildItems で組み立てる)。
    private var panelTabVisibilityField: UIStackView!

    init() {
        super.init(headingTitle: "全般")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildItems()
        reloadValues()
    }

    private var appearRefreshGeneration = 0

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        appearRefreshGeneration += 1
        let generation = appearRefreshGeneration
        Task { [weak self] in
            if await SyncedSettingsStore.shared.refreshFromServer() {
                guard let self, generation == self.appearRefreshGeneration else { return }
                self.reloadValues()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 画面を離れたら、確定していない入力は取り消す (保存しない)。
        cancelMaxCountEdit()
    }

    private func buildItems() {
        for button in [seekBackwardButton, seekForwardButton, playbackRateButton,
                       resumeRewindButton, panelTabButton, hashtagPositionButton,
                       clockScopeButton] {
            styleSelectButton(button)
        }
        // 保持件数は Web 版と同じく数値の直接入力。キーボードの上に
        // 確定とキャンセルを置き、確定するまでは保存しない。
        styleTextField(maxCountField, placeholder: "1以上の整数")
        maxCountField.keyboardType = .numberPad
        maxCountField.textAlignment = .right
        maxCountField.accessibilityLabel = "視聴履歴の保持件数"
        maxCountField.delegate = self
        let maxCountToolbar = UIToolbar()
        maxCountToolbar.items = [
            UIBarButtonItem(title: "キャンセル", style: .plain, target: self, action: #selector(cancelMaxCountEdit)),
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "確定", style: .done, target: self, action: #selector(confirmMaxCountEdit)),
        ]
        maxCountToolbar.sizeToFit()
        maxCountField.inputAccessoryView = maxCountToolbar
        let maxCountUnit = makeDescriptionLabel("件")
        maxCountUnit.setContentHuggingPriority(.required, for: .horizontal)
        maxCountUnit.setContentCompressionResistancePriority(.required, for: .horizontal)
        let maxCountRow = UIStackView(arrangedSubviews: [maxCountField, maxCountUnit])
        maxCountRow.spacing = 8
        maxCountRow.alignment = .center
        cmAutoSkipSwitch.addTarget(self, action: #selector(cmAutoSkipChanged), for: .valueChanged)
        channelTabSwitch.addTarget(self, action: #selector(channelTabChanged), for: .valueChanged)
        commentTabSwitch.addTarget(self, action: #selector(commentTabChanged), for: .valueChanged)
        jikkyoForceSwitch.addTarget(self, action: #selector(jikkyoForceChanged), for: .valueChanged)
        use28HourClockSwitch.addTarget(self, action: #selector(use28HourClockChanged), for: .valueChanged)
        originalTimeSwitch.addTarget(self, action: #selector(originalTimeChanged), for: .valueChanged)

        pinnedChannelsButton.setTitle("ピン留め中チャンネルの並び替え設定を開く", for: .normal)
        pinnedChannelsButton.addTarget(self, action: #selector(openPinnedChannels), for: .touchUpInside)
        styleActionButton(pinnedChannelsButton)
        let pinnedField = UIStackView(arrangedSubviews: [
            makeDescriptionLabel("ピン留め中のチャンネルの表示順序を変更できます。よくみるチャンネルは先頭に配置しておくと便利です。ピン留め中のチャンネルの追加・削除は、別途 テレビをみる画面のチャンネル一覧から行えます。"),
            pinnedChannelsButton,
        ])
        pinnedField.axis = .vertical
        pinnedField.spacing = 14

        timeTableButton.setTitle("番組表の表示設定を開く", for: .normal)
        timeTableButton.addTarget(self, action: #selector(openTimeTableSettings), for: .touchUpInside)
        styleActionButton(timeTableButton)
        let timeTableField = UIStackView(arrangedSubviews: [
            makeDescriptionLabel("各チャンネルの表示幅や時間軸の表示密度、ジャンル別のハイライト色を設定します。番組表の歯車から開く表示設定と同じものです。"),
            timeTableButton,
        ])
        timeTableField.axis = .vertical
        timeTableField.spacing = 14

        let playbackRateField = UIStackView(arrangedSubviews: [
            playbackRateButton,
            makeDescriptionLabel("録画の再生を始めるときの速度です。再生中に変えると、次回もその速度で始まります。"),
        ])
        playbackRateField.axis = .vertical
        playbackRateField.spacing = 14
        let resumeRewindField = UIStackView(arrangedSubviews: [
            resumeRewindButton,
            makeDescriptionLabel("前回見た位置から再開するとき、この秒数だけ戻して始めます。"),
        ])
        resumeRewindField.axis = .vertical
        resumeRewindField.spacing = 14

        // パネルのタブの出し分け。番組情報はパネルの土台として常に
        // 出すため、ここには置かない。切り替えは端末だけに保存する。
        // 追加タブ (シリーズ・Twitter) の切り替えはここには置かず、
        // 拡張オプションの画面の中に置く。
        let panelTabVisibilityField = UIStackView(arrangedSubviews: [
            makeSwitchRow(text: "チャンネルタブ (生放送)", toggle: channelTabSwitch),
            makeSwitchRow(text: "コメントタブ (録画再生・生放送)", toggle: commentTabSwitch),
            makeDescriptionLabel("オフにしたタブは、再生画面のパネルに出なくなります。番組情報タブは常に出ます。"),
        ])
        panelTabVisibilityField.axis = .vertical
        panelTabVisibilityField.spacing = 14
        self.panelTabVisibilityField = panelTabVisibilityField

        // 並びは本家の全般 (General.vue) に合わせる。本家に無い
        // アプリ側の項目 (再開時の巻き戻し、CM自動スキップ) は末尾。
        for view in [
            itemGroup(title: "ピン留め中チャンネルの並び替え", field: pinnedField),
            itemGroup(title: "番組表の表示設定", field: timeTableField),
            makeDivider(),
            itemGroup(title: "チャンネル一覧を実況勢いが強い順に並び替える", field: makeSwitchRow(
                text: "オンにすると、チャンネル一覧を実況勢い (ニコニコ実況に1分間に投稿されたコメント数) が強い順に並べ替えます。デフォルトはオフです。実況勢いが同じ場合や、ニコニコ実況が存在しないチャンネル、実況勢いの取得に失敗したチャンネルは、通常通りチャンネル番号順で表示されます。",
                toggle: jikkyoForceSwitch)),
            itemGroup(title: "時刻を 28 時間表記で表示する", field: makeSwitchRow(
                text: "深夜番組でよく使われる 28 時間表記 (24 時 〜 27 時) で時刻を表示します。デフォルトはオフです。オンにすると、午前 0 時 〜 3 時が前日の 24 時 〜 27 時と表示され、深夜番組の放送時間がよりわかりやすくなります。",
                toggle: use28HourClockSwitch)),
            itemGroup(title: "録画番組の再生中に元の放送時刻を表示する", field: makeSwitchRow(
                text: "オンにすると、録画番組の再生中に現在時刻ではなく、元の放送時刻を再生位置に合わせて表示します。デフォルトはオフです。元の放送時刻が表示されているときは、タイムシフト再生中であることを示すアイコンが時刻の左側に表示されます。",
                toggle: originalTimeSwitch)),
            itemGroup(title: "再生画面の時計を表示する範囲", field: clockScopeButton),
            makeDivider(),
            itemGroup(title: "ビデオをみるときにデフォルトで表示されるパネルのタブ", field: panelTabButton),
            itemGroup(title: "パネルのタブの表示", field: panelTabVisibilityField),
            itemGroup(title: "ツイートにつけるハッシュタグの位置", field: hashtagPositionButton),
            itemGroup(title: "視聴履歴の保持件数", field: maxCountRow),
            itemGroup(title: "スキップ秒数 (戻し)", field: seekBackwardButton, syncDisabled: true),
            itemGroup(title: "スキップ秒数 (送り)", field: seekForwardButton, syncDisabled: true),
            itemGroup(title: "録画再生の再生速度", field: playbackRateField, syncDisabled: true),
            itemGroup(title: "再開時の巻き戻し", field: resumeRewindField, syncDisabled: true),
            itemGroup(title: "CM自動スキップ", field: makeSwitchRow(
                text: "録画の再生中に CM 区間の開始を跨ぐと、自動で CM の終わりまで飛ばします。シークで CM の途中へ移ったときは飛ばしません。",
                toggle: cmAutoSkipSwitch), syncDisabled: true),
        ] as [UIView] {
            contentStack.addArrangedSubview(view)
        }
    }

    // MARK: - 値の読み書き (保持件数は入力の確定時、それ以外はその場で保存する)

    private func reloadValues() {
        let store = SettingsStore.shared
        updateSecondsButton(seekBackwardButton, choices: SettingsStore.seekBackwardChoices,
                            selected: store.seekBackwardSeconds) {
            SettingsStore.shared.seekBackwardSeconds = $0
        }
        updateSecondsButton(seekForwardButton, choices: SettingsStore.seekForwardChoices,
                            selected: store.seekForwardSeconds) {
            SettingsStore.shared.seekForwardSeconds = $0
        }
        updateSecondsButton(resumeRewindButton, choices: SettingsStore.resumeRewindChoices,
                            selected: store.resumeRewindSeconds) {
            SettingsStore.shared.resumeRewindSeconds = $0
        }
        updatePlaybackRateButton(selected: store.playbackRate)
        cmAutoSkipSwitch.isOn = store.cmAutoSkip
        let synced = SyncedSettingsStore.shared.current
        jikkyoForceSwitch.isOn = synced.tvChannelSortByJikkyoForce
        use28HourClockSwitch.isOn = synced.use28HourClock
        originalTimeSwitch.isOn = synced.showOriginalBroadcastTimeDuringPlayback
        // 編集中は、取り込みや他項目の変更で入力中の文を上書きしない。
        if maxCountOriginal == nil {
            maxCountField.text = String(synced.videoWatchedHistoryMaxCount)
        }
        updatePanelTabButton(selected: synced.videoPanelActiveTab)
        updateHashtagPositionButton(selected: synced.tweetHashtagPosition)
        channelTabSwitch.isOn = store.panelShowChannelTab
        commentTabSwitch.isOn = store.panelShowCommentTab
        updateClockScopeButton()
    }

    /// 時計の表示範囲の選択ボタンの表示とメニューを、保存値に
    /// 合わせて作り直す。
    private func updateClockScopeButton() {
        let selected = SettingsStore.shared.playerClockScope
        clockScopeButton.setTitle(Self.clockScopeTitle(selected), for: .normal)
        clockScopeButton.menu = UIMenu(children: SettingsStore.PlayerClockScope.allCases.map { scope in
            UIAction(title: Self.clockScopeTitle(scope),
                     state: scope == selected ? .on : .off) { [weak self] _ in
                SettingsStore.shared.playerClockScope = scope
                self?.reloadValues()
            }
        })
    }

    private static func clockScopeTitle(_ scope: SettingsStore.PlayerClockScope) -> String {
        switch scope {
        case .both: return "両方"
        case .liveOnly: return "生放送のみ"
        case .recordedOnly: return "録画のみ"
        case .none: return "表示しない"
        }
    }

    @objc private func channelTabChanged() {
        SettingsStore.shared.panelShowChannelTab = channelTabSwitch.isOn
    }

    @objc private func commentTabChanged() {
        SettingsStore.shared.panelShowCommentTab = commentTabSwitch.isOn
    }

    /// 秒数の選択ボタンの表示とメニューを、保存値に合わせて作り直す。
    private func updateSecondsButton(_ button: UIButton, choices: [Int], selected: Int,
                                     setter: @escaping (Int) -> Void) {
        button.setTitle("\(selected)秒", for: .normal)
        button.menu = UIMenu(children: choices.map { choice in
            UIAction(title: "\(choice)秒", state: choice == selected ? .on : .off) { [weak self] _ in
                setter(choice)
                self?.reloadValues()
            }
        })
    }

    /// 再生速度の選択ボタンの表示とメニューを、保存値に合わせて作り直す。
    private func updatePlaybackRateButton(selected: Double) {
        playbackRateButton.setTitle(SettingsStore.playbackRateText(selected), for: .normal)
        playbackRateButton.menu = UIMenu(children: SettingsStore.playbackRateChoices.map { rate in
            UIAction(title: SettingsStore.playbackRateText(rate),
                     state: rate == selected ? .on : .off) { [weak self] _ in
                SettingsStore.shared.playbackRate = rate
                self?.reloadValues()
            }
        })
    }

    // MARK: - 視聴履歴の保持件数の入力

    func textFieldDidBeginEditing(_ textField: UITextField) {
        guard textField === maxCountField, maxCountOriginal == nil else { return }
        maxCountOriginal = SyncedSettingsStore.shared.current.videoWatchedHistoryMaxCount
        maxCountContext = MaxCountEditContext.current
        maxCountEditGeneration += 1
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        // 入力欄を閉じただけでは確定しない。確定の処理中だけは、
        // 取り消しと誤判定しないよう下書きを保持する。
        if textField === maxCountField, maxCountOriginal != nil, !maxCountIsSaving {
            cancelMaxCountEdit()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === maxCountField { confirmMaxCountEdit() }
        return false
    }

    /// 入力を取り消して、保存されている値の表示へ戻す。
    @objc private func cancelMaxCountEdit() {
        maxCountEditGeneration += 1
        maxCountOriginal = nil
        maxCountContext = nil
        maxCountIsSaving = false
        maxCountField.isEnabled = true
        maxCountField.resignFirstResponder()
        maxCountField.text = String(SyncedSettingsStore.shared.current.videoWatchedHistoryMaxCount)
    }

    /// 入力を確定する。不正な値は保存しない。同期が効いているときは、
    /// 減らすかどうかの判断の元が古くならないよう、まず最新の値を
    /// 取り直して確かめてから進む。
    @objc private func confirmMaxCountEdit() {
        guard !maxCountIsSaving, let original = maxCountOriginal, let context = maxCountContext else { return }
        guard let value = WatchedHistoryLimitInput.parse(maxCountField.text ?? "") else {
            showMaxCountMessage("1以上の整数を入力してください。小数・記号・端末で表現できない大きな数値は保存できません。")
            return
        }
        maxCountIsSaving = true
        maxCountField.resignFirstResponder()
        maxCountField.isEnabled = false
        let generation = maxCountEditGeneration
        Task { [weak self] in
            let verified: Bool
            if SyncedSettingsStore.isSyncEnabled {
                verified = await SyncedSettingsStore.shared.refreshFromServer(requireFresh: true)
            } else { verified = true }
            guard let self, generation == self.maxCountEditGeneration else { return }
            guard context == MaxCountEditContext.current else {
                self.cancelMaxCountEdit()
                self.showMaxCountMessage("接続先またはアカウントが変更されたため、保存を取り消しました。")
                return
            }
            guard verified else {
                self.cancelMaxCountEdit()
                self.showMaxCountMessage("設定の同期中、または最新の設定を確認できませんでした。現在の値は変更していません。少し待ってから再度お試しください。")
                return
            }
            self.reviewMaxCount(value, original: original, context: context, generation: generation)
        }
    }

    /// 確定した値と現在の保存値を見比べる。減らすときと、編集中に
    /// 他の端末などで値が変わっていたときは、保存の前に確認を出す。
    private func reviewMaxCount(_ value: Int, original: Int, context: MaxCountEditContext, generation: Int) {
        guard generation == maxCountEditGeneration, context == MaxCountEditContext.current else { return }
        let current = SyncedSettingsStore.shared.current.videoWatchedHistoryMaxCount
        if value == current { cancelMaxCountEdit(); return }
        if value < current || current != original {
            var message = current != original
                ? "編集中に保持件数が\(current)件へ変更されました。\(value)件へ変更しますか？"
                : "保持件数を\(current)件から\(value)件へ減らしますか？"
            if value < current {
                message += "\n次回の新しい履歴追加時に、上限を超える古い履歴が削除される場合があります。"
            }
            let alert = UIAlertController(title: "視聴履歴の保持件数", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { [weak self] _ in
                self?.cancelMaxCountEdit()
            })
            alert.addAction(UIAlertAction(title: "変更する", style: .default) { [weak self, weak alert] _ in
                // 確認の最中に同期で値が変わって見比べ直しが必要になって
                // も、古い確認と同時に表示しないよう、先に閉じてから
                // 保存へ進む。
                alert?.dismiss(animated: true) {
                    self?.saveMaxCount(value, reviewedCount: current, context: context, generation: generation)
                }
            })
            present(alert, animated: true)
        } else {
            saveMaxCount(value, reviewedCount: current, context: context, generation: generation)
        }
    }

    /// 保持件数だけを差し替えて保存する。確認の最中に同期で値が
    /// 変わっていたら、盲目的に上書きせず見比べ直す (保持件数以外の
    /// 項目は、最後の控えの値をそのまま使うため巻き戻らない)。
    private func saveMaxCount(_ value: Int, reviewedCount: Int, context: MaxCountEditContext, generation: Int) {
        guard generation == maxCountEditGeneration else { return }
        guard context == MaxCountEditContext.current else { cancelMaxCountEdit(); return }
        var settings = SyncedSettingsStore.shared.current
        guard settings.videoWatchedHistoryMaxCount == reviewedCount else {
            reviewMaxCount(value, original: reviewedCount, context: context, generation: generation)
            return
        }
        settings.videoWatchedHistoryMaxCount = value
        SyncedSettingsStore.shared.update(settings)
        cancelMaxCountEdit()
    }

    private func showMaxCountMessage(_ message: String) {
        let alert = UIAlertController(title: "視聴履歴の保持件数", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "閉じる", style: .default))
        present(alert, animated: true)
    }

    private func updatePanelTabButton(selected: String) {
        // 追加タブ (シリーズ・Twitter) は、段階的な公開の解放が
        // 済んだ端末でのみ選択肢に出す。解放していない端末で
        // 保存値がこの2つだったときは、番組情報タブの表示に倒す
        // (保存値そのものは変えない)。
        let unlocked = SettingsStore.shared.extraPanelTabsUnlocked
        var options: [(value: String, title: String)] = [
            ("RecordedProgram", "番組情報タブ"),
        ]
        if unlocked {
            options.append(("Series", "シリーズタブ"))
        }
        options.append(("Comment", "コメントタブ"))
        if unlocked {
            options.append(("Twitter", "Twitterタブ"))
        }
        panelTabButton.setTitle(
            options.first { $0.value == selected }?.title ?? "番組情報タブ", for: .normal)
        panelTabButton.menu = UIMenu(children: options.map { option in
            UIAction(title: option.title, state: option.value == selected ? .on : .off) { [weak self] _ in
                var settings = SyncedSettingsStore.shared.current
                settings.videoPanelActiveTab = option.value
                SyncedSettingsStore.shared.update(settings)
                self?.reloadValues()
            }
        })
    }

    /// ハッシュタグの位置の選択ボタンの表示とメニューを、保存値に
    /// 合わせて作り直す。選んだその場で利用者設定へ保存する。
    private func updateHashtagPositionButton(selected: TweetHashtagPosition) {
        hashtagPositionButton.setTitle(selected.title, for: .normal)
        hashtagPositionButton.menu = UIMenu(children: TweetHashtagPosition.allCases.map { position in
            UIAction(title: position.title, state: position == selected ? .on : .off) { [weak self] _ in
                var settings = SyncedSettingsStore.shared.current
                settings.tweetHashtagPosition = position
                SyncedSettingsStore.shared.update(settings)
                self?.reloadValues()
            }
        })
    }

    @objc private func cmAutoSkipChanged() {
        SettingsStore.shared.cmAutoSkip = cmAutoSkipSwitch.isOn
    }

    @objc private func jikkyoForceChanged() {
        var settings = SyncedSettingsStore.shared.current
        settings.tvChannelSortByJikkyoForce = jikkyoForceSwitch.isOn
        SyncedSettingsStore.shared.update(settings)
    }

    @objc private func use28HourClockChanged() {
        var settings = SyncedSettingsStore.shared.current
        settings.use28HourClock = use28HourClockSwitch.isOn
        SyncedSettingsStore.shared.update(settings)
    }

    @objc private func originalTimeChanged() {
        var settings = SyncedSettingsStore.shared.current
        settings.showOriginalBroadcastTimeDuringPlayback = originalTimeSwitch.isOn
        SyncedSettingsStore.shared.update(settings)
    }

    /// ピン留め中チャンネルの並び替えは、設定の詳細画面として押し込む
    /// (Web 版では全般の中のダイアログだが、アプリの設定は画面遷移で
    /// 統一しているため、それに合わせた)。
    @objc private func openPinnedChannels() {
        navigationController?.pushViewController(
            PinnedChannelsViewController(), animated: true)
    }

    /// 番組表の表示設定は、番組表から開くときと同じシートで開く。
    @objc private func openTimeTableSettings() {
        let settingsController = TimeTableSettingsViewController()
        if let sheet = settingsController.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(settingsController, animated: true)
    }
}

/// 保持件数の入力を数値として読み取る。本家の数値入力 (1以上、
/// 上限の指定なし) に合わせ、独自の件数上限は設けない。数字以外の
/// 文字が混ざった文や、整数で表現できない大きな数は、保存できる
/// 値にしない。
enum WatchedHistoryLimitInput {
    static func parse(_ text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
              let count = Int(value), count > 0 else { return nil }
        return count
    }
}

/// 保持件数の入力を始めた時点の状態。確定までの間にアカウント・
/// 同期・接続先が変わっていたら、その入力は今の状態のものでは
/// ないため保存しない。
private struct MaxCountEditContext: Equatable {
    let authGeneration: Int
    let syncGeneration: Int
    let authConfigGeneration: Int
    let baseURLString: String?
    /// 同期が効いているか (ログイン中かつ「設定をデバイス間で同期する」がオン)。
    let syncEnabled: Bool

    static var current: MaxCountEditContext {
        let store = SettingsStore.shared
        return MaxCountEditContext(
            authGeneration: store.authGeneration,
            syncGeneration: store.syncGeneration,
            authConfigGeneration: store.authConfigGeneration,
            baseURLString: store.baseURL?.absoluteString,
            syncEnabled: store.isLoggedIn && store.syncSettings)
    }
}
