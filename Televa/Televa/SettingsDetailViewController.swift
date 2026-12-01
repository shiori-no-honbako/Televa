import UIKit

extension UIView {
    /// このビューの中 (自分を含む) で、入力中 (ファーストレスポンダ) の
    /// 欄を探す。キーボードに隠れないよう寄せるときに使う。
    func firstResponderDescendant() -> UIView? {
        if isFirstResponder { return self }
        for subview in subviews {
            if let found = subview.firstResponderDescendant() { return found }
        }
        return nil
    }
}

extension UIViewController {
    /// 画面の左端からの横スワイプで前の画面へ戻る受け口を足す。
    /// 自前の見出し帯を使う設定まわりの画面では標準の戻る動きが
    /// 効かないため、端スワイプ専用の受け口を用意する
    /// (見出し帯の矢印ボタンの戻りと両立させる)。
    func installEdgeSwipeBack(action: Selector) {
        let edgePan = UIScreenEdgePanGestureRecognizer(target: self, action: action)
        edgePan.edges = .left
        view.addGestureRecognizer(edgePan)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
    }
}

/// 設定の分類ごとの詳細画面の土台。
///
/// 上部に見出し (高さ 60px、左端は矢印だけの戻るボタン、
/// ページ名 22px、地は敷かず画面の地へそのまま載せる) を置く。
/// 項目の並びは、YouTube の設定のような平らな行の並びにする:
/// 受け継いだ側が足した項目を、表示の直前に
/// SettingsGroupedListForm で組み直し、面 (カード) へは集めず
/// 画面の地へそのまま並べ、細い線は区切りの境目にだけ出す。
/// 項目の中身は「見出し → 8px 空けて入力欄」で、入力欄は
/// 高さ 44px・枠線なし。
/// 分類ごとの画面は、この土台を受け継いで項目を足す。
class SettingsDetailViewController: UIViewController {
    /// 見出し帯に出すページ名。
    private let headingTitle: String
    /// 見出し帯の戻るボタン。本家に合わせて矢印だけ (文字は付けない)。
    private let backButton = RippleButton()
    /// 項目を積む縦並び。受け継いだ側が viewDidLoad で項目を足す。
    let contentStack = UIStackView()
    /// 土台のスクロール。キーボードへの追随で使うため保持する。
    private var scaffoldScrollView: UIScrollView?
    /// 項目の並びを一覧の形へ組み直したかどうか (一度だけ行う)。
    private var groupedListFormApplied = false

    init(headingTitle: String) {
        self.headingTitle = headingTitle
        super.init(nibName: nil, bundle: nil)
        title = headingTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        buildScaffold()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Web 版のスマホ縦では、設定系のページは上部のヘッダー自体が出ない。
        // それに合わせ、この画面ではナビゲーションバーを隠し、
        // 代わりに自前の見出し帯を出す (他の設定画面と同じ)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // 端からの横スワイプで戻る動きも生かしておく (見出し帯の
        // 矢印ボタンと両立させる)。
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        // 項目の並びを、平らな行の並びの形へ
        // 組み直す (受け継いだ側が項目を足し終えた後に一度だけ)。
        if !groupedListFormApplied {
            groupedListFormApplied = true
            SettingsGroupedListForm.apply(to: contentStack)
        }
        installKeyboardAvoidance()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        removeKeyboardAvoidance()
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    /// 見出し帯とスクロールの土台を組み立てる。
    private func buildScaffold() {
        let headingBar = UIView()
        // 見出しは帯の地を敷かず、画面の地 (黒) へそのまま載せる。
        headingBar.backgroundColor = .clear
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        let headingLabel = UILabel()
        headingLabel.text = headingTitle
        headingLabel.font = .scaledSystemFont(ofSize: 22, weight: .semibold)
        headingLabel.textColor = AppPalette.text
        backButton.setImage(
            UIImage(systemName: "chevron.left")?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)
        // 矢印だけでも押しやすいよう、当たり判定は広めに取る。
        backButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        let headingStack = UIStackView(arrangedSubviews: [backButton, headingLabel])
        headingStack.axis = .horizontal
        headingStack.alignment = .center
        headingStack.spacing = 4
        headingStack.translatesAutoresizingMaskIntoConstraints = false
        headingBar.addSubview(headingStack)
        view.addSubview(headingBar)

        contentStack.axis = .vertical
        contentStack.spacing = 24
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(contentStack)
        view.addSubview(scroll)
        scaffoldScrollView = scroll
        NSLayoutConstraint.activate([
            headingBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headingBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headingBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headingBar.heightAnchor.constraint(equalToConstant: 60),
            headingStack.leadingAnchor.constraint(equalTo: headingBar.leadingAnchor, constant: 8),
            headingStack.centerYAnchor.constraint(equalTo: headingBar.centerYAnchor),
            headingStack.trailingAnchor.constraint(lessThanOrEqualTo: headingBar.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: headingBar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // 下端は画面の最下端ではなくセーフエリアの下端に留める。
            // 最下端まで伸ばすと、末尾が下部バーの裏に入り込み、
            // 中身が少しだけはみ出す画面ではスクロール量が足りず
            // 最後の項目に届かなくなる (マイページと同じ留め方)。
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            contentStack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            contentStack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])

        // 画面の左端からの横スワイプでも前の画面へ戻れるようにする。
        installEdgeSwipeBack(action: #selector(goBack))
    }

    // MARK: - キーボードへの追随

    /// キーボードの開閉への追随を始める。入力欄のある画面
    /// (アカウント、ミュート設定など) で編集中の欄がキーボードに
    /// 隠れないようにするため、土台側で面倒を見る。入力欄の無い
    /// 画面では、通知が来ても欄が見つからず何も起きない。
    private func installKeyboardAvoidance() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    private func removeKeyboardAvoidance() {
        NotificationCenter.default.removeObserver(
            self, name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.removeObserver(
            self, name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let scrollView = scaffoldScrollView,
              let userInfo = notification.userInfo,
              let frameValue = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue
        else { return }
        // キーボードの枠 (画面全体の座標) をこの画面の座標に直し、
        // スクロール範囲と重なる分だけ下に余白を足す。
        let keyboardFrame = view.convert(frameValue.cgRectValue, from: nil)
        let overlap = max(scrollView.frame.maxY - keyboardFrame.minY, 0)
        let duration = (userInfo[UIResponder.keyboardAnimationDurationUserInfoKey]
            as? Double) ?? 0.25
        UIView.animate(withDuration: duration) {
            scrollView.contentInset.bottom = overlap
            scrollView.verticalScrollIndicatorInsets.bottom = overlap
        }
        // 編集中の欄が見える位置まで寄せる。欄の位置は中身の座標
        // (スクロール量を含む) に直してから渡す。
        if let field = scrollView.firstResponderDescendant() {
            var rect = field.convert(field.bounds, to: scrollView)
            rect.origin.x += scrollView.contentOffset.x
            rect.origin.y += scrollView.contentOffset.y
            scrollView.scrollRectToVisible(rect.insetBy(dx: 0, dy: -16), animated: true)
        }
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        guard let scrollView = scaffoldScrollView else { return }
        let duration = (notification.userInfo?[
            UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        UIView.animate(withDuration: duration) {
            scrollView.contentInset.bottom = 0
            scrollView.verticalScrollIndicatorInsets.bottom = 0
        }
    }

    // MARK: - 見た目の部品 (Web 版の設定画面の値)

    /// 項目の見出し (16.5px、テーマの text 色)。
    func makeItemHeading(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .scaledSystemFont(ofSize: 16.5)
        label.textColor = AppPalette.text
        label.numberOfLines = 0
        return label
    }

    /// 説明文 (13.5px、text-darken-1、行の高さ 1.6 倍)。
    func makeDescriptionLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.font = .scaledSystemFont(ofSize: 13.5)
        label.textColor = AppPalette.metaText
        label.numberOfLines = 0
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 13.5 * 1.6
        style.maximumLineHeight = 13.5 * 1.6
        label.attributedText = NSAttributedString(
            string: text, attributes: [.paragraphStyle: style])
        return label
    }

    /// グループの区切り線 (2px、background-lighten-2)。
    /// 一覧の形へ組み直すときは、この印 (settingsGroupDividerTag)
    /// の場所がグループの分かれ目になる。
    func makeDivider() -> UIView {
        let divider = UIView()
        divider.tag = settingsGroupDividerTag
        divider.backgroundColor = AppPalette.pressed
        divider.heightAnchor.constraint(equalToConstant: 2).isActive = true
        return divider
    }

    /// 固定の高さの余白。
    func makeSpacer(_ height: CGFloat) -> UIView {
        let spacer = UIView()
        spacer.heightAnchor.constraint(equalToConstant: height).isActive = true
        return spacer
    }

    /// 「デバイス間同期無効」の印の幅 (全項目で共通)。
    /// 表示の大きさに合わせて文字の幅も変わるため、固定値にせず
    /// その都度測り直す。
    private static var syncDisabledBadgeWidth: CGFloat {
        let font = UIFont.scaledSystemFont(ofSize: 11)
        let textWidth = ("デバイス間同期無効" as NSString)
            .size(withAttributes: [.font: font]).width
        return ceil(textWidth) + 8
    }

    /// 「デバイス間同期無効」の印 (Web 版 Base.vue の作り: 地は
    /// background-lighten-2、文字 11px、角丸 4px、余白は上下 2px・
    /// 左右 4px、見出し行の右端に寄せて置く)。Web 版でデバイス間
    /// 同期の対象外になっている項目にだけ付ける。
    func makeSyncDisabledBadge() -> UIView {
        let label = UILabel()
        label.text = "デバイス間同期無効"
        label.font = .scaledSystemFont(ofSize: 11)
        label.textColor = AppPalette.text
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        let badge = UIView()
        badge.backgroundColor = AppPalette.pressed
        badge.layer.cornerRadius = 4
        badge.clipsToBounds = true
        badge.addSubview(label)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: Self.syncDisabledBadgeWidth),
            label.topAnchor.constraint(equalTo: badge.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: badge.bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -4),
        ])
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        return badge
    }

    /// 設定項目1つ分のまとまり (見出し → 8px 空けて入力欄)。
    /// syncDisabled が true の項目は、見出しの右端に Web 版と同じ
    /// 「デバイス間同期無効」の印を付ける。
    func itemGroup(title: String, field: UIView, syncDisabled: Bool = false) -> UIStackView {
        let heading = makeItemHeading(title)
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var headingViews: [UIView] = [heading]
        if syncDisabled {
            headingViews.append(makeSyncDisabledBadge())
        }
        let headingRow = UIStackView(arrangedSubviews: headingViews)
        headingRow.axis = .horizontal
        headingRow.alignment = .center
        headingRow.spacing = 8
        let stack = UIStackView(arrangedSubviews: [
            headingRow,
            makeSpacer(8),
            field,
        ])
        stack.axis = .vertical
        return stack
    }

    /// 説明文とスイッチを横に並べた行。文が残りの幅で折り返し、
    /// スイッチが右端に収まる組み方 (他の設定画面と同じ)。
    /// headingStyle が true のときは、文を説明文ではなく項目の
    /// 見出し (16.5px) と同じ大きさ・色で出す (上に見出しの無い、
    /// 単独で立つ行用)。
    func makeSwitchRow(text: String, toggle: UISwitch, headingStyle: Bool = false) -> UIStackView {
        let label = headingStyle ? makeItemHeading(text) : makeDescriptionLabel(text)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, toggle])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        return row
    }

    /// 選択ボタンに、一覧の行の中の入力欄の見た目を付ける
    /// (地はパネルの色、枠線なし、角丸 8px、高さ 44px、
    /// 右端に下向きの矢印)。メニューは呼び出し側で付ける。
    /// 地は以前はページ地と同じだったが、項目を面へ集めるのを
    /// やめて画面の地へ直接並べる形にしたため、欄の範囲が
    /// 分かるようパネルの色にした。
    func styleSelectButton(_ button: UIButton) {
        button.contentHorizontalAlignment = .leading
        button.showsMenuAsPrimaryAction = true
        button.backgroundColor = AppPalette.panel
        button.layer.borderWidth = 0
        button.layer.cornerRadius = 8
        button.setTitleColor(AppPalette.text, for: .normal)
        button.titleLabel?.font = .scaledSystemFont(ofSize: 16)
        // 右の余白は、右端に留める矢印の分 (12 + 12 + 8) を空ける。
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 32)
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        addSelectChevron(to: button)
    }

    /// 選択ボタンの右端に、下向きの矢印を留める。
    /// ボタン標準の画像の並べ方 (semanticContentAttribute の
    /// forceRightToLeft) は、左寄せの指定と干渉して文字まで右寄せに
    /// なってしまう (実機確認)。番組表の種別ボタンと同じく、
    /// 画像を右端に留める形にする。
    func addSelectChevron(to button: UIButton) {
        let tag = 0x5E1EC7
        if button.viewWithTag(tag) != nil { return }
        let chevron = UIImageView(
            image: UIImage(systemName: "chevron.down")?
                .withTintColor(AppPalette.metaText, renderingMode: .alwaysOriginal))
        chevron.tag = tag
        chevron.contentMode = .scaleAspectFit
        chevron.isUserInteractionEnabled = false
        chevron.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(chevron)
        NSLayoutConstraint.activate([
            chevron.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -12),
            chevron.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 12),
            chevron.heightAnchor.constraint(equalToConstant: 12),
        ])
    }

    /// 一覧の行の中の実行ボタンの形 (高さ 44px、地は
    /// background-lighten-2、文字 15.5px、角丸 8px) をボタンに付ける。
    func styleActionButton(_ button: UIButton) {
        button.backgroundColor = AppPalette.pressed
        button.setTitleColor(AppPalette.text, for: .normal)
        button.titleLabel?.font = .scaledSystemFont(ofSize: 15.5)
        button.layer.cornerRadius = 8
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
    }

    /// 入力欄に、一覧の行の中の入力欄の見た目を付ける
    /// (地はパネルの色、枠線なし、角丸 8px、高さ 44px)。
    /// 地の考え方は styleSelectButton と同じ。
    func styleTextField(_ field: UITextField, placeholder: String) {
        field.borderStyle = .none
        field.backgroundColor = AppPalette.panel
        field.layer.borderWidth = 0
        field.layer.cornerRadius = 8
        field.textColor = AppPalette.text
        field.font = .scaledSystemFont(ofSize: 16)
        field.tintColor = AppPalette.accent
        field.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: AppPalette.secondaryText])
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.leftViewMode = .always
        field.heightAnchor.constraint(equalToConstant: 44).isActive = true
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
    }

    /// つまみの値を横に出すスライダーの行 (スライダー + 右に値の表示)。
    func makeSliderRow(slider: UISlider, valueLabel: UILabel) -> UIStackView {
        slider.minimumTrackTintColor = AppPalette.accent
        slider.maximumTrackTintColor = AppPalette.pressed
        slider.thumbTintColor = AppPalette.accent
        valueLabel.font = .scaledSystemFont(ofSize: 14)
        valueLabel.textColor = AppPalette.text
        valueLabel.textAlignment = .right
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let row = UIStackView(arrangedSubviews: [slider, valueLabel])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        return row
    }
}

// MARK: - 一覧の形 (グループ化されたリスト)

/// グループの区切りの印 (makeDivider の線に付ける)。
/// 一覧の形へ組み直すとき、この印の場所でグループを分ける。
let settingsGroupDividerTag = 0x5E77_D1DE
/// 一覧の形へ組み直し済みの印 (グループの縦並びと、呼び出し側が
/// 用意した面につける)。
let settingsGroupSurfaceTag = 0x5E77_5012

/// 設定の一覧の行 (1行)。
/// 小さいアイコン (22px) + 題名、行き先がある行は右端に矢印。
/// 行の高さは標準の 48px。地は持たず (画面の地へそのまま載る)、
/// 押している間だけ地を pressed にする。下端の区切り線は
/// 題名の位置から引く (平らな並びでは呼び出し側が隠す)。
final class SettingsListRowView: UIControl {
    private let titleLabel = UILabel()
    private let separatorView = UIView()

    init(icon: UIImage?, title: String, showsChevron: Bool) {
        super.init(frame: .zero)
        let iconView = UIImageView(image: icon)
        iconView.tintColor = AppPalette.text
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = title
        titleLabel.font = .scaledSystemFont(ofSize: 16)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        separatorView.backgroundColor = AppPalette.fieldBorder
        separatorView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(separatorView)
        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(equalToConstant: 48),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            separatorView.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            separatorView.trailingAnchor.constraint(equalTo: trailingAnchor),
            separatorView.bottomAnchor.constraint(equalTo: bottomAnchor),
            separatorView.heightAnchor.constraint(equalToConstant: 0.5),
        ]
        if showsChevron {
            let chevron = UIImageView(image: UIImage(systemName: "chevron.right")?
                .withTintColor(AppPalette.secondaryText, renderingMode: .alwaysOriginal))
            chevron.contentMode = .scaleAspectFit
            chevron.translatesAutoresizingMaskIntoConstraints = false
            addSubview(chevron)
            constraints += [
                chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
                chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
                chevron.widthAnchor.constraint(equalToConstant: 10),
                chevron.heightAnchor.constraint(equalToConstant: 16),
                titleLabel.trailingAnchor.constraint(
                    lessThanOrEqualTo: chevron.leadingAnchor, constant: -12),
            ]
        } else {
            constraints.append(
                titleLabel.trailingAnchor.constraint(
                    lessThanOrEqualTo: trailingAnchor, constant: -16))
        }
        NSLayoutConstraint.activate(constraints)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 行の文字を差し替える (サーバーの版のように、開いてから値が届く行用)。
    func updateTitle(_ title: String) {
        titleLabel.text = title
    }

    /// 下端の区切り線の出し分け (グループの最後の行では隠す)。
    func setSeparatorHidden(_ hidden: Bool) {
        separatorView.isHidden = hidden
    }

    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? AppPalette.pressed : .clear
        }
    }
}

/// 設定の項目の並びを、YouTube の設定のような平らな行の並びへ
/// 組み直す。以前は区切り (settingsGroupDividerTag) ごとに項目を
/// 角丸の面 (カード) へ集めていたが、面は外し、項目を画面の地へ
/// そのまま並べる。区切りの境目にだけ細い線を出し、同じ区切り
/// の中の項目どうしの間は空きだけにする。項目の中身 (スイッチ・
/// 選択・入力欄の動き) には触らない。
enum SettingsGroupedListForm {
    static func apply(to stack: UIStackView) {
        let children = stack.arrangedSubviews
        // 既に組み直し済み (組み直しの印が付いた子がある) なら何もしない。
        if children.contains(where: { $0.tag == settingsGroupSurfaceTag }) { return }

        // 区切りでグループに分ける (区切り自体は取り除く)。
        var groups: [[UIView]] = [[]]
        for child in children {
            if child.tag == settingsGroupDividerTag {
                groups.append([])
            } else {
                groups[groups.count - 1].append(child)
            }
        }
        groups.removeAll { $0.isEmpty }
        // 項目がすべて隠れているグループは、まとまりごと除く
        // (分類一覧から開いた「このアプリの設定」で、アカウントの
        // 画面へ移したログインのまとまりがこれに当たる)。項目本体は
        // 積み重ねの中で潰れても、受け皿と境目の線だけが残ると、
        // 線に挟まれた大きな空白になるため。
        groups.removeAll { group in group.allSatisfy { $0.isHidden } }

        for child in children {
            stack.removeArrangedSubview(child)
        }
        stack.spacing = 20

        var isFirstBlock = true
        for group in groups {
            // 呼び出し側が用意した面 (アプリ名の表示など) は、
            // 1要素だけのグループとしてそのまま置く。
            if group.count == 1, group[0].tag == settingsGroupSurfaceTag {
                if !isFirstBlock { stack.addArrangedSubview(makeSeparatorBlock()) }
                stack.addArrangedSubview(group[0])
                isFirstBlock = false
                continue
            }
            // 区切りの境目にだけ、細い線を出す。
            if !isFirstBlock { stack.addArrangedSubview(makeSeparatorBlock()) }
            isFirstBlock = false
            // グループの中身は地を持たない縦並び。項目どうしの間は
            // 線なしの空きだけにする (印は組み直し済みの判定用)。
            // 間隔は積み重ね自体の間隔で空ける。固定の高さの余白
            // ビューを項目の間に差し込むと、項目が隠れたときに
            // 余白だけが残ってしまうため (積み重ねの間隔は、隠れた
            // 項目の分は自動で詰まる)。
            let groupStack = UIStackView()
            groupStack.axis = .vertical
            groupStack.spacing = 14
            groupStack.tag = settingsGroupSurfaceTag
            groupStack.translatesAutoresizingMaskIntoConstraints = false
            for item in group {
                groupStack.addArrangedSubview(item)
            }
            stack.addArrangedSubview(groupStack)
        }
    }

    /// 区切りの境目の線 (高さ 25px の帯の中央に 0.5px の線)。
    /// 線の色は入力欄の枠と同じ fieldBorder。線は、表示される
    /// グループどうしの境目にだけ出す (項目がすべて隠れている
    /// グループは apply の側で除かれるため、その境目の線も出ない)。
    private static func makeSeparatorBlock() -> UIView {
        let block = UIView()
        block.translatesAutoresizingMaskIntoConstraints = false
        let line = UIView()
        line.backgroundColor = AppPalette.fieldBorder
        line.translatesAutoresizingMaskIntoConstraints = false
        block.addSubview(line)
        NSLayoutConstraint.activate([
            block.heightAnchor.constraint(equalToConstant: 25),
            line.leadingAnchor.constraint(equalTo: block.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: block.trailingAnchor),
            line.centerYAnchor.constraint(equalTo: block.centerYAnchor),
            line.heightAnchor.constraint(equalToConstant: 0.5),
        ])
        return block
    }
}
