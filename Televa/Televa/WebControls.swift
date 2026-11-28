import UIKit

// MARK: - 表示の大きさ

/// 表示の大きさ (「このアプリの設定」の項目、Web 版うち改造の ui_scale に
/// 相当) を、文字や共通部品の寸法に効かせるための土台。
/// 保存は SettingsStore.uiScalePercent (端末ごと、同期対象外) で、
/// ここは「基準の寸法 × 倍率」の換算だけを持つ。
/// 100% のときは倍率が 1.0 になり、従来の表示と寸分も変わらない。
/// 効く範囲は、UIFont の scaledSystemFont / scaledMonospacedDigitSystemFont
/// 経由で作られた文字 (アプリのほぼ全画面) と、このファイルの共通部品の
/// 寸法、下部バー (MainTabBarController)、上部のロゴ帯 (SPHeaderView)。
/// 逆に、番組表の中の文字 (升目の寸法と一体のため)、字幕と流れる
/// コメントの描画 (映像に重ねる文字で、それぞれ専用の設定がある)、
/// アイコンの絵の大きさ、画面ごとの固定の余白や欄の高さには効かない。
enum UIScale {
    /// 現在の倍率 (100% で 1.0)。
    static var factor: CGFloat { SettingsStore.shared.uiScaleFactor }

    /// 基準の寸法に倍率を掛けた値を返す。
    static func value(_ base: CGFloat) -> CGFloat { base * factor }
}

extension UIImage {
    /// カードの「⋮」メニューの項目の絵。本家が項目ごとに使っている
    /// 絵 (Fluent の素材と、本家が直接埋め込んでいる情報の絵) を
    /// 同梱素材から出し、本家の表示の大きさ (20px) に合わせて
    /// 色替えが効く型で返す。素材が無いときは標準の絵で受ける。
    static func cardMenuIcon(named name: String, fallbackSystemName: String) -> UIImage? {
        bundledTemplateIcon(named: name, pointSize: 20, fallbackSystemName: fallbackSystemName)
    }

    /// 同梱素材の絵を、指定の大きさの正方形に収めて色替えが効く型で
    /// 返す (縦横比は保ち、中央に置く)。素材が無いときは標準の絵で
    /// 受ける。再生画面の操作帯やパネルのタブの絵で使う。
    static func bundledTemplateIcon(named name: String, pointSize: CGFloat,
                                    fallbackSystemName: String) -> UIImage? {
        bundledTemplateIcon(named: name, size: CGSize(width: pointSize, height: pointSize),
                            fallbackSystemName: fallbackSystemName)
    }

    /// 同梱素材の絵を、指定の大きさの枠に収めて色替えが効く型で
    /// 返す (縦横比は保ち、中央に置く)。正方形でない絵
    /// (生放送カードの炎や目など) で使う。
    static func bundledTemplateIcon(named name: String, size: CGSize,
                                    fallbackSystemName: String) -> UIImage? {
        let base = UIImage(named: name)
            ?? UIImage(systemName: fallbackSystemName,
                       withConfiguration: UIImage.SymbolConfiguration(
                           pointSize: max(size.width, size.height), weight: .regular))
        guard let base else { return nil }
        let scaled = UIGraphicsImageRenderer(size: size).image { _ in
            let scale = min(size.width / base.size.width, size.height / base.size.height)
            let drawn = CGSize(width: base.size.width * scale, height: base.size.height * scale)
            let origin = CGPoint(
                x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2)
            base.draw(in: CGRect(origin: origin, size: drawn))
        }
        return scaled.withRenderingMode(.alwaysTemplate)
    }
}

extension NSAttributedString {
    /// 本家の letter-spacing をカーニングで写した写しを返す。
    /// カーニングは最後の文字の後ろにも間隔が付くため、そのまま
    /// 当てると末尾で切る表示や右寄せで見かけがわずかにずれる。
    /// 最後の1文字には付けない形にして、そのずれ自体を無くす
    /// (末尾で切れる場合は、切れる位置の文字は文字列の途中なので
    /// 間隔は付いたままになり、本家の出方に近くなる)。
    func applyingLetterSpacing(_ kern: CGFloat) -> NSAttributedString {
        guard kern != 0, length > 1 else { return self }
        let copy = NSMutableAttributedString(attributedString: self)
        copy.addAttribute(.kern, value: kern,
                          range: NSRange(location: 0, length: length - 1))
        return copy
    }
}

extension UIFont {
    /// 表示の大きさを反映したシステムフォント。
    /// アプリ内の文字は原則こちらで作る (100% では systemFont と同じ)。
    static func scaledSystemFont(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        systemFont(ofSize: size * UIScale.factor, weight: weight)
    }

    /// 表示の大きさを反映した、数字の幅がそろうシステムフォント
    /// (再生画面の時刻表示用)。
    static func scaledMonospacedDigitSystemFont(
        ofSize size: CGFloat, weight: UIFont.Weight = .regular
    ) -> UIFont {
        monospacedDigitSystemFont(ofSize: size * UIScale.factor, weight: weight)
    }
}

/// アプリ共通の操作部品のうち、自前で持つもの(波紋の反応など)。
/// トグルと分節の切り替えは、標準部品(UISwitch / UISegmentedControl)
/// に置き換えたため、ここには無い。残っている部品の形の値は
/// Web 版の実測で、根拠は各部品のコメントに書く。

// MARK: - 波紋 (押したときの反応)

/// 本家 Web 版のボタン (Vuetify のボタン) の、押したときの反応を写す
/// ための入れ物。触れた位置から円が広がって薄く消える波紋を、
/// 部品の内側に描く。押したときの反応は本家では波紋だけで、
/// 押している間の重なりは無い (以前入れていた文字色 0.10 の膜は
/// 本家に定義が無いため外した)。
/// 数値は本家の波紋の定義そのまま: 濃さは 0.25 (0.1 秒で上がる)、
/// 広がる時間は 0.25 秒、最後の半径は面の対角線の半分で、出だしは
/// その 0.3 倍から。緩急は cubic-bezier(0, 0, 0.2, 1)。
/// タッチでは 80 ミリ秒待ってから出し (スクロールのつもりで
/// 触れたときにちらつかせないため)、消え始めは触れてから
/// 250 ミリ秒が下限で、消えるのに 0.3 秒かける。
/// 波紋の色は、押す部品の文字色 (text) を使う (本家も文字色で描く)。
/// 明るい地の面 (番組表の番組の枠など) では、使う側が色を差し替えられる。
final class RippleSurface {
    /// 波紋を描く入れ物。使う側の角丸に合わせて切り取る。
    let container = UIView()
    /// 波紋の色。既定は文字色 (text)。
    var color: UIColor = AppPalette.text

    /// 1回分の波紋の状態。出るまでの遅れや、消し始めの下限を
    /// 数えるために持つ。
    private final class Ripple {
        let point: CGPoint
        let startedAt: TimeInterval
        var view: UIView?
        var released = false
        var showWork: DispatchWorkItem?
        var fadeWork: DispatchWorkItem?
        init(point: CGPoint, startedAt: TimeInterval) {
            self.point = point
            self.startedAt = startedAt
        }
    }
    private var ripples: [Ripple] = []

    /// 本家の波紋の決まりの数値。
    private static let showDelay: TimeInterval = 0.08
    private static let minimumDuration: TimeInterval = 0.25
    private static let expandDuration: TimeInterval = 0.25
    private static let fadeDuration: TimeInterval = 0.3
    private static let peakOpacity: CGFloat = 0.25

    /// 本家の波紋の緩急 (cubic-bezier(0, 0, 0.2, 1))。
    private static func stockTiming() -> UITimingCurveProvider {
        UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0, y: 0),
            controlPoint2: CGPoint(x: 0.2, y: 1))
    }

    init() {
        container.isUserInteractionEnabled = false
        container.clipsToBounds = true
        container.backgroundColor = .clear
    }

    /// 置き場所の大きさと角丸に合わせ直す。
    func update(bounds: CGRect, cornerRadius: CGFloat) {
        container.frame = bounds
        container.layer.cornerRadius = cornerRadius
    }

    /// 触れた位置から波紋を広げる。実際に出るのは 80 ミリ秒後で、
    /// それまでに取り消されれば出ない。
    func startRipple(at point: CGPoint) {
        let ripple = Ripple(point: point, startedAt: CACurrentMediaTime())
        ripples.append(ripple)
        let work = DispatchWorkItem { [weak self, weak ripple] in
            guard let self, let ripple else { return }
            self.show(ripple)
        }
        ripple.showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.showDelay, execute: work)
    }

    private func show(_ ripple: Ripple) {
        let size = container.bounds.size
        guard size.width > 0, size.height > 0 else {
            ripples.removeAll { $0 === ripple }
            return
        }
        // 最後の半径は面の対角線の半分 (触れた位置にはよらない)。
        let radius = ceil(sqrt(size.width * size.width + size.height * size.height) / 2)
        guard radius > 0 else {
            ripples.removeAll { $0 === ripple }
            return
        }
        let view = UIView()
        view.backgroundColor = color
        view.layer.cornerRadius = radius
        view.frame = CGRect(
            x: ripple.point.x - radius, y: ripple.point.y - radius,
            width: radius * 2, height: radius * 2)
        view.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
        view.alpha = 0
        view.isUserInteractionEnabled = false
        container.addSubview(view)
        ripple.view = view
        let expand = UIViewPropertyAnimator(
            duration: Self.expandDuration, timingParameters: Self.stockTiming())
        expand.addAnimations { view.transform = .identity }
        expand.startAnimation()
        let fadeIn = UIViewPropertyAnimator(
            duration: 0.1, timingParameters: Self.stockTiming())
        fadeIn.addAnimations { view.alpha = Self.peakOpacity }
        fadeIn.startAnimation()
        // 出るまでの間に指が離れていたら、消す段取りを続ける。
        if ripple.released {
            scheduleFade(ripple)
        }
    }

    /// 指が離れたときに呼ぶ。波紋が出ていれば、触れてから
    /// 250 ミリ秒までは消し始めずに 0.3 秒かけて消す。
    /// まだ出ていない波紋は、予定どおり出してから消す。
    func endRipple() {
        guard let ripple = ripples.last(where: { !$0.released }) else { return }
        ripple.released = true
        scheduleFade(ripple)
    }

    /// スクロールなどで取り消されたときに呼ぶ。まだ出ていない
    /// 波紋は出さず、出ているものは指が離れたときと同じく消す。
    func cancelRipple() {
        for ripple in ripples where !ripple.released {
            ripple.released = true
            if ripple.view == nil {
                ripple.showWork?.cancel()
                ripple.showWork = nil
            } else {
                scheduleFade(ripple)
            }
        }
        ripples.removeAll { $0.released && $0.view == nil }
    }

    private func scheduleFade(_ ripple: Ripple) {
        guard ripple.released, ripple.view != nil, ripple.fadeWork == nil else { return }
        let delay = max(0, ripple.startedAt + Self.minimumDuration - CACurrentMediaTime())
        let work = DispatchWorkItem { [weak self, weak ripple] in
            guard let ripple, let view = ripple.view else { return }
            let animator = UIViewPropertyAnimator(
                duration: Self.fadeDuration, timingParameters: Self.stockTiming())
            animator.addAnimations { view.alpha = 0 }
            animator.addCompletion { [weak self] _ in
                view.removeFromSuperview()
                self?.ripples.removeAll { $0 === ripple }
            }
            animator.startAnimation()
        }
        ripple.fadeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

/// アプリ共通のボタン。色・形・高さは今までどおり呼び出し側の
/// 形付けで決め、この部品は押したときの反応だけを足す。
/// 反応は UIKit の標準ボタンに寄せ、押している間だけ全体を薄く
/// する (波紋のような Web/Android 寄りの反応は使わない)。
/// クラス名は、呼び出し側が多数あるため従来のまま残してある。
final class RippleButton: UIButton {
    override var isHighlighted: Bool {
        didSet {
            guard isEnabled else { return }
            alpha = isHighlighted ? 0.6 : 1
        }
    }
}

/// ボタンではない面 (カードやロゴのタップの受け口など) に波紋を付ける
/// ための土台。面そのものがタッチを受け、触れた位置から波紋を広げる。
/// 行き先の処理は、使う側が付けるタップのしぐさ
/// (UITapGestureRecognizer) 側で行う (この土台は見た目の反応だけを持つ)。
/// しぐさがタップを確定させると、こちらには触れた指が離れた代わりに
/// 「取り消し」が届くため、両方を「指が離れた」と同じ扱いにする。
/// 触れたまま大きく動いたとき (スクロール) は、まだ出ていない
/// 波紋を取り消す。
class RippleSurfaceView: UIView {
    /// 波紋の入れ物。使う側で色と角丸を合わせられる。
    let ripple = RippleSurface()
    /// 波紋を切り取る角丸 (面の角丸に合わせる)。
    var rippleCornerRadius: CGFloat = 0
    /// 触れ始めた位置。大きく動いたらスクロールとみなす判定用。
    private var touchStartPoint: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        ripple.container.frame = bounds
        ripple.container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(ripple.container)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        ripple.update(bounds: bounds, cornerRadius: rippleCornerRadius)
        // 波紋は中身の上に重ねて描く (半透明で、中身の邪魔はしない)。
        if subviews.last !== ripple.container {
            bringSubviewToFront(ripple.container)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        touchStartPoint = point
        ripple.startRipple(at: point)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        guard let start = touchStartPoint, let touch = touches.first else { return }
        let point = touch.location(in: self)
        // 10pt 以上動いたらスクロールのつもりとみなし、まだ出ていない
        // 波紋は出さない (本家の「動かしたら出さない」と同じ考え方)。
        if hypot(point.x - start.x, point.y - start.y) > 10 {
            touchStartPoint = nil
            ripple.cancelRipple()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        touchStartPoint = nil
        ripple.endRipple()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        touchStartPoint = nil
        ripple.endRipple()
    }
}

// MARK: - 番組表の操作帯のボタンの形

extension UIButton {
    /// 番組表の操作帯の文字ボタン (種別・日付・時刻) の形。
    /// Web 版のスマホ用コントロールの実測: 高さ 36px、角丸 6px、
    /// 地は background-lighten-1。枠線は呼び出し側で色だけ決める
    /// (選択欄は on-surface の 38%、日付ボタンは 26%)。
    func styleAsTimeTableBarTextButton(borderColor: UIColor) {
        backgroundColor = AppPalette.panel
        layer.cornerRadius = 6
        layer.borderWidth = 1
        layer.borderColor = borderColor.cgColor
        titleLabel?.font = .scaledSystemFont(ofSize: 14)
        setTitleColor(AppPalette.text, for: .normal)
        tintColor = AppPalette.text
        heightAnchor.constraint(equalToConstant: UIScale.value(36)).isActive = true
    }

    /// 番組表の操作帯の絵のボタン (現在時刻・表示設定) の形。
    /// Web 版のスマホ用コントロールの実測: 34x34px、角丸 6px、
    /// 地は background-lighten-2、枠線なし、絵は 18px。
    func styleAsTimeTableBarIconButton() {
        backgroundColor = AppPalette.pressed
        layer.cornerRadius = 6
        layer.borderWidth = 0
        tintColor = AppPalette.text
        widthAnchor.constraint(equalToConstant: UIScale.value(34)).isActive = true
        heightAnchor.constraint(equalToConstant: UIScale.value(34)).isActive = true
    }
}

// MARK: - 再生中の設定パネル

/// 再生画面の中で開く設定パネル (録画・生放送共通)。
/// Web 版プレイヤーの設定パネルと同じ考え方で、項目名を左、
/// 現在値やトグルを右に置き、選択肢は値のボタンのメニューから選ぶ。
/// 置き場所 (通常画面では映像の下に固定、全画面では映像への重ね) と
/// 中身は、使う側の画面が決める。ここは並びと見た目だけを持つ。
final class PlayerSettingsPanelView: UIView {
    /// 1行の右側の操作の形。
    enum RowControl {
        /// 現在値を出し、押すとメニューで選ぶ。
        case value(text: String, menu: UIMenu)
        /// トグル。切り替えはその場で知らせる。
        case toggle(isOn: Bool, onChange: (Bool) -> Void)
        /// 行全体がボタンの動作 (設定メニューの最下部の再起動など)。
        case action(handler: () -> Void)
        /// 行全体が次のパネルへ進む動作。右に現在の状態と進む印を出す
        /// (L字画面のクロップの調整パネルへの入口など)。
        case disclosure(text: String, handler: () -> Void)
    }

    struct Row {
        /// 値の文だけを後から直すときに使う印。
        let key: String
        let title: String
        let control: RowControl
    }

    /// 閉じるボタンが押されたときの知らせ先。
    var onClose: (() -> Void)?

    /// 見出し行と項目行の高さは、本家 (DPlayer) の設定箱の
    /// 寸法 (見出し行 33pt・項目行 30pt) に合わせる。
    static let headerHeight: CGFloat = 33
    static let rowHeight: CGFloat = 30

    /// 全画面で浮き箱にするときの地 (本家の設定箱と同じ
    /// rgba(28, 28, 28, 0.9))。置き場所を使う側が、画面の形に
    /// 合わせて切り替える。
    static let floatingBackgroundColor =
        UIColor(red: 28.0 / 255, green: 28.0 / 255, blue: 28.0 / 255, alpha: 0.9)

    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var valueButtons: [String: UIButton] = [:]
    private(set) var rowCount = 0

    /// 中身の高さ (見出し + 行の合計)。置き場所側で高さを決めるために使う。
    var contentHeight: CGFloat {
        Self.headerHeight + CGFloat(rowCount) * Self.rowHeight
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppPalette.panel
        titleLabel.text = "設定"
        titleLabel.font = .scaledSystemFont(ofSize: 13, weight: .bold)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        closeButton.setImage(
            UIImage(systemName: "xmark",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)),
            for: .normal)
        closeButton.tintColor = AppPalette.text
        closeButton.accessibilityLabel = "設定を閉じる"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)
        let headerDivider = UIView()
        headerDivider.backgroundColor = AppPalette.pressed
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerDivider)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight / 2),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            closeButton.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight / 2),
            closeButton.widthAnchor.constraint(equalToConstant: Self.headerHeight),
            closeButton.heightAnchor.constraint(equalToConstant: Self.headerHeight),
            headerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerDivider.topAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),
            scrollView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func closeTapped() {
        onClose?()
    }

    /// 行を丸ごと組み直す。開くときと、操作で状態が変わったときに呼ぶ。
    func setRows(_ rows: [Row]) {
        for arranged in stack.arrangedSubviews {
            stack.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        valueButtons.removeAll()
        rowCount = rows.count
        for (index, row) in rows.enumerated() {
            stack.addArrangedSubview(makeRowView(row, isLast: index == rows.count - 1))
        }
    }

    /// 値の文だけを直す (残り時間で変わる表示など)。
    func setValueText(_ key: String, _ text: String) {
        valueButtons[key]?.setTitle(text, for: .normal)
    }

    private func makeRowView(_ row: Row, isLast: Bool) -> UIView {
        let container = UIView()
        container.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
        let titleLabel = UILabel()
        titleLabel.text = row.title
        titleLabel.font = .scaledSystemFont(ofSize: 13)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        switch row.control {
        case .value(let text, let menu):
            let button = UIButton(type: .system)
            button.setTitle(text, for: .normal)
            button.setTitleColor(AppPalette.metaText, for: .normal)
            button.titleLabel?.font = .scaledSystemFont(ofSize: 12)
            button.setImage(
                UIImage(systemName: "chevron.up.chevron.down",
                        withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)),
                for: .normal)
            button.tintColor = AppPalette.metaText
            button.semanticContentAttribute = .forceRightToLeft
            button.menu = menu
            button.showsMenuAsPrimaryAction = true
            button.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(button)
            NSLayoutConstraint.activate([
                button.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                button.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
            ])
            valueButtons[row.key] = button
        case .toggle(let isOn, let onChange):
            let toggle = UISwitch()
            toggle.isOn = isOn
            toggle.accessibilityLabel = row.title
            toggle.addAction(UIAction { _ in onChange(toggle.isOn) }, for: .valueChanged)
            toggle.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(toggle)
            NSLayoutConstraint.activate([
                toggle.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                toggle.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            ])
        case .action(let handler):
            let button = UIButton(type: .system)
            button.setImage(
                UIImage(systemName: "arrow.clockwise",
                        withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)),
                for: .normal)
            button.tintColor = AppPalette.metaText
            button.accessibilityLabel = row.title
            button.addAction(UIAction { _ in handler() }, for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(button)
            NSLayoutConstraint.activate([
                button.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                button.widthAnchor.constraint(equalToConstant: Self.rowHeight),
                button.heightAnchor.constraint(equalToConstant: Self.rowHeight),
            ])
        case .disclosure(let text, let handler):
            let stateLabel = UILabel()
            stateLabel.text = text
            stateLabel.font = .scaledSystemFont(ofSize: 12)
            stateLabel.textColor = AppPalette.metaText
            stateLabel.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(stateLabel)
            let chevron = UIImageView(image: UIImage(
                systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
            chevron.tintColor = AppPalette.metaText
            chevron.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(chevron)
            // 行全体を受ける透明なボタン (題名の上にも重なる)。
            let button = UIButton(type: .system)
            button.accessibilityLabel = row.title
            button.addAction(UIAction { _ in handler() }, for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(button)
            NSLayoutConstraint.activate([
                chevron.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                chevron.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                stateLabel.trailingAnchor.constraint(equalTo: chevron.leadingAnchor, constant: -6),
                stateLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                stateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
                button.topAnchor.constraint(equalTo: container.topAnchor),
                button.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        }
        if !isLast {
            let divider = UIView()
            divider.backgroundColor = AppPalette.pressed
            divider.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(divider)
            NSLayoutConstraint.activate([
                divider.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
                divider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                divider.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                divider.heightAnchor.constraint(equalToConstant: 1),
            ])
        }
        return container
    }
}
