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

// MARK: - 再生中の設定パネル

/// 再生画面の中で開く設定パネル (録画・生放送共通)。
/// YouTube の再生中の設定と同じ形で、まず項目の一覧 (項目名を左、
/// 現在値と進む印を右) を出し、値を選ぶ行を押すとパネルの中身が
/// その項目の選択肢の一覧に切り替わる。選択肢には現在の選択へ
/// チェック印が付き、選ぶか頭の戻る印で項目の一覧へ戻る。
/// 選択肢の材料は、行が持つメニュー (UIMenu) の中身をそのまま使う。
/// 項目の一部を「その他」のようなグループに括ることもでき、
/// グループの行を押すと中身がその項目の一覧に切り替わり、
/// 頭の戻る印で項目の一覧へ戻る。
/// 置き場所 (通常画面では映像の下に固定、全画面では映像への重ね) と
/// 中身は、使う側の画面が決める。ここは並びと見た目だけを持つ。
final class PlayerSettingsPanelView: UIView {
    /// 1行の右側の操作の形。
    enum RowControl {
        /// 現在値を出し、行を押すと選択肢の一覧へ進む。選択肢は
        /// メニューの中身から作る。
        case value(text: String, menu: UIMenu)
        /// トグル。切り替えはその場で知らせる。
        case toggle(isOn: Bool, onChange: (Bool) -> Void)
        /// 行全体がボタンの動作 (設定メニューの最下部の再起動など)。
        case action(handler: () -> Void)
        /// 行全体が次のパネルへ進む動作。右に現在の状態と進む印を出す
        /// (L字画面のクロップの調整パネルへの入口など)。
        case disclosure(text: String, handler: () -> Void)
        /// 行全体がボタンの動作で、押したらその場で完結するもの
        /// (音声のみへの切り替えなど)。右に状態の文を出せるが、
        /// 次へ進むわけではないため進む印は付けない。
        case button(text: String?, handler: () -> Void)
        /// 行を押すと、パネルの中身がこの行の項目の一覧へ
        /// 切り替わる (「その他」の括り)。頭は行の題名になり、
        /// 戻る印で項目の一覧へ戻る。
        case group(rows: [Row])
    }

    struct Row {
        /// 値の文だけを後から直すときに使う印。
        let key: String
        let title: String
        let control: RowControl
    }

    /// 閉じるボタンが押されたときの知らせ先。
    var onClose: (() -> Void)?

    /// 中身の高さが変わったときの知らせ先 (選択肢の一覧へ進む・
    /// 戻ると行数が変わるため)。置き場所側が高さを追随するために使う。
    var onContentHeightChanged: (() -> Void)?

    /// 見出し行と項目行の高さ。標準のスイッチ (UISwitch) が
    /// 本家 (DPlayer) の設定箱の寸法 (見出し行 33pt・項目行 30pt) では
    /// 隣の行にはみ出して詰まって見えたため、手本 (YouTube の再生設定) の
    /// 行間・余白の水準に合わせて広げる (見出し行 44pt・項目行 52pt)。
    static let headerHeight: CGFloat = 44
    static let rowHeight: CGFloat = 52

    /// 全画面で浮き箱にするときの地 (本家の設定箱と同じ
    /// rgba(28, 28, 28, 0.9))。置き場所を使う側が、画面の形に
    /// 合わせて切り替える。
    static let floatingBackgroundColor =
        UIColor(red: 28.0 / 255, green: 28.0 / 255, blue: 28.0 / 255, alpha: 0.9)

    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    /// 選択肢の一覧から項目の一覧へ戻る印 (選択肢の表示中だけ出す)。
    private let backButton = UIButton(type: .system)
    /// 見出しの文字の左位置。選択肢の表示中は戻る印の分だけ右へずらす。
    private var titleLeadingConstraint: NSLayoutConstraint?
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var valueLabels: [String: UILabel] = [:]
    /// 項目の一覧の材料 (setRows で受け取った控え)。選択肢から
    /// 戻るときと、選択肢を選んだ後の値の出し直しに使う。
    private var rows: [Row] = []
    /// 選択肢を表示中の行。nil なら項目の一覧を出している。
    private var optionsRow: Row?
    /// グループ (「その他」など) を表示中の行。nil なら
    /// 1段目の項目の一覧を出している。
    private var groupRow: Row?
    private(set) var rowCount = 0

    /// 中身の高さ (見出し + 行の合計)。置き場所側で高さを決めるために使う。
    var contentHeight: CGFloat {
        Self.headerHeight + CGFloat(rowCount) * Self.rowHeight
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppPalette.panel
        titleLabel.text = "設定"
        titleLabel.font = .scaledSystemFont(ofSize: 15, weight: .bold)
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
        backButton.setImage(
            UIImage(systemName: "chevron.left",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)),
            for: .normal)
        backButton.tintColor = AppPalette.text
        backButton.accessibilityLabel = "項目の一覧へ戻る"
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.isHidden = true
        addSubview(backButton)
        let headerDivider = UIView()
        headerDivider.backgroundColor = AppPalette.pressed
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerDivider)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        let titleLeading = titleLabel.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: 16)
        titleLeadingConstraint = titleLeading
        NSLayoutConstraint.activate([
            titleLeading,
            titleLabel.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight / 2),
            titleLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),
            backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            backButton.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight / 2),
            backButton.widthAnchor.constraint(equalToConstant: Self.headerHeight),
            backButton.heightAnchor.constraint(equalToConstant: Self.headerHeight),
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

    @objc private func backTapped() {
        if optionsRow != nil {
            // 選択肢からは、開いた元の側 (グループの中か
            // 1段目か) へ戻る。
            showParentList()
        } else {
            showList()
        }
    }

    /// 行を丸ごと組み直す。開くときと、操作で状態が変わったときに呼ぶ。
    /// グループを表示中なら、組み直した同じグループで出し直す
    /// (グループの中の操作で組み直されても、1段目へ戻されない
    /// ようにするため)。選択肢を表示中だった場合は、その親の
    /// 一覧へ戻してから組み直す。
    func setRows(_ rows: [Row]) {
        self.rows = rows
        if let groupRow,
           let fresh = rows.first(where: { $0.key == groupRow.key }),
           case .group = fresh.control {
            showGroup(fresh)
        } else {
            showList()
        }
    }

    /// 開き直したとき用に、表示を1段目へ戻しておく。
    func resetNavigation() {
        groupRow = nil
        optionsRow = nil
        showList()
    }

    /// 項目の一覧を出す (頭は「設定」に戻し、戻る印は隠す)。
    private func showList() {
        groupRow = nil
        optionsRow = nil
        titleLabel.text = "設定"
        backButton.isHidden = true
        titleLeadingConstraint?.constant = 16
        rebuildStack {
            for (index, row) in rows.enumerated() {
                stack.addArrangedSubview(
                    makeRowView(row, isLast: index == rows.count - 1))
            }
        }
    }

    /// グループの項目の一覧を出す。頭はグループの題名になり、
    /// 戻る印を出す。
    private func showGroup(_ row: Row) {
        guard case .group(let subRows) = row.control else { return }
        groupRow = row
        optionsRow = nil
        titleLabel.text = row.title
        backButton.isHidden = false
        titleLeadingConstraint?.constant = 48
        rebuildStack {
            for (index, subRow) in subRows.enumerated() {
                stack.addArrangedSubview(
                    makeRowView(subRow, isLast: index == subRows.count - 1))
            }
        }
    }

    /// 選択肢から戻る先の一覧を出す (グループの中から開いた
    /// 選択肢ならグループへ、それ以外は1段目へ)。
    private func showParentList() {
        if let groupRow {
            showGroup(groupRow)
        } else {
            showList()
        }
    }

    /// 値を選ぶ行の選択肢の一覧を出す。頭は項目名に替わり、
    /// 戻る印を出す。選択肢は行のメニューの中身から作り、
    /// 現在の選択 (state が .on のもの) へチェック印を付ける。
    private func showOptions(for row: Row) {
        guard case .value(_, let menu) = row.control else { return }
        let options = Self.flattenMenu(menu)
        guard !options.isEmpty else { return }
        optionsRow = row
        titleLabel.text = row.title
        backButton.isHidden = false
        titleLeadingConstraint?.constant = 48
        rebuildStack {
            for (index, action) in options.enumerated() {
                stack.addArrangedSubview(makeOptionRowView(
                    action, isLast: index == options.count - 1))
            }
        }
    }

    /// 中身の組み直し共通手続き。行数を数え直し、先頭へ戻して、
    /// 高さが変わっていたら知らせる。
    private func rebuildStack(_ build: () -> Void) {
        let oldHeight = contentHeight
        for arranged in stack.arrangedSubviews {
            stack.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        valueLabels.removeAll()
        build()
        rowCount = stack.arrangedSubviews.count
        scrollView.setContentOffset(.zero, animated: false)
        if contentHeight != oldHeight {
            onContentHeightChanged?()
        }
    }

    /// メニューの中身を選択肢の並びへ平らにする (入れ子のメニューは
    /// 中身をその場に広げる)。
    private static func flattenMenu(_ menu: UIMenu) -> [UIAction] {
        var result: [UIAction] = []
        for child in menu.children {
            if let action = child as? UIAction {
                result.append(action)
            } else if let submenu = child as? UIMenu {
                result += flattenMenu(submenu)
            }
        }
        return result
    }

    /// 値の文だけを直す (残り時間で変わる表示など)。
    /// 項目の一覧を出しているときだけ効く。
    func setValueText(_ key: String, _ text: String) {
        valueLabels[key]?.text = text
    }

    private func makeRowView(_ row: Row, isLast: Bool) -> UIView {
        let container = UIView()
        container.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
        let titleLabel = UILabel()
        titleLabel.text = row.title
        titleLabel.font = .scaledSystemFont(ofSize: 15)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        switch row.control {
        case .value(let text, _):
            // 現在値と進む印を右に置き、行全体で選択肢の一覧へ進む
            // (YouTube の再生設定と同じ形)。
            let valueLabel = UILabel()
            valueLabel.text = text
            valueLabel.font = .scaledSystemFont(ofSize: 12)
            valueLabel.textColor = AppPalette.metaText
            valueLabel.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(valueLabel)
            let chevron = UIImageView(image: UIImage(
                systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
            chevron.tintColor = AppPalette.metaText
            chevron.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(chevron)
            let button = UIButton(type: .system)
            button.accessibilityLabel = row.title
            button.accessibilityValue = text
            button.addAction(UIAction { [weak self] _ in
                self?.showOptions(for: row)
            }, for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(button)
            NSLayoutConstraint.activate([
                chevron.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                chevron.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                valueLabel.trailingAnchor.constraint(equalTo: chevron.leadingAnchor, constant: -6),
                valueLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                valueLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
                button.topAnchor.constraint(equalTo: container.topAnchor),
                button.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
            valueLabels[row.key] = valueLabel
        case .toggle(let isOn, let onChange):
            let toggle = UISwitch()
            toggle.isOn = isOn
            toggle.accessibilityLabel = row.title
            toggle.addAction(UIAction { _ in onChange(toggle.isOn) }, for: .valueChanged)
            toggle.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(toggle)
            NSLayoutConstraint.activate([
                toggle.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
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
                button.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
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
                chevron.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                chevron.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                stateLabel.trailingAnchor.constraint(equalTo: chevron.leadingAnchor, constant: -6),
                stateLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                stateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
                button.topAnchor.constraint(equalTo: container.topAnchor),
                button.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        case .button(let text, let handler):
            // 行全体を受ける透明なボタン。状態の文があるときは
            // 右に置く (次へ進むわけではないため、進む印は付けない)。
            if let text {
                let stateLabel = UILabel()
                stateLabel.text = text
                stateLabel.font = .scaledSystemFont(ofSize: 12)
                stateLabel.textColor = AppPalette.metaText
                stateLabel.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(stateLabel)
                NSLayoutConstraint.activate([
                    stateLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                    stateLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                    stateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
                ])
            }
            let button = UIButton(type: .system)
            button.accessibilityLabel = row.title
            button.addAction(UIAction { _ in handler() }, for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(button)
            NSLayoutConstraint.activate([
                button.topAnchor.constraint(equalTo: container.topAnchor),
                button.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        case .group:
            // 進む印を右に置き、行全体でグループの項目の一覧へ
            // 進む (値の行と同じ形で、現在値は出さない)。
            let chevron = UIImageView(image: UIImage(
                systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
            chevron.tintColor = AppPalette.metaText
            chevron.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(chevron)
            let button = UIButton(type: .system)
            button.accessibilityLabel = row.title
            button.addAction(UIAction { [weak self] _ in
                self?.showGroup(row)
            }, for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(button)
            NSLayoutConstraint.activate([
                chevron.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                chevron.centerYAnchor.constraint(equalTo: container.centerYAnchor),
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
                divider.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                divider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                divider.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                divider.heightAnchor.constraint(equalToConstant: 1),
            ])
        }
        return container
    }

    /// 選択肢の行。名前を左に置き、現在の選択には右へチェック印を
    /// 付ける。選んだら、まず項目の一覧へ戻してから選択肢の動作を
    /// 実行する (動作側が setRows で組み直す場合も、一覧の形で
    /// 受けられるようにするため)。
    private func makeOptionRowView(_ action: UIAction, isLast: Bool) -> UIView {
        let container = UIView()
        container.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
        let titleLabel = UILabel()
        titleLabel.text = action.title
        titleLabel.font = .scaledSystemFont(ofSize: 15)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        if action.state == .on {
            let check = UIImageView(image: UIImage(
                systemName: "checkmark",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
            check.tintColor = AppPalette.text
            check.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(check)
            NSLayoutConstraint.activate([
                check.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                check.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                titleLabel.trailingAnchor.constraint(
                    lessThanOrEqualTo: check.leadingAnchor, constant: -12),
            ])
        } else {
            NSLayoutConstraint.activate([
                titleLabel.trailingAnchor.constraint(
                    lessThanOrEqualTo: container.trailingAnchor, constant: -16),
            ])
        }
        // 選択肢の動作は、行のボタンへそのまま持たせる (押せば
        // メニューで選んだときと同じ受け口が動く)。先に一覧へ
        // 戻す動作を足し、実行の順は「戻る → 選んだ動作」にする。
        // 戻る先は、開いた元の側 (グループの中か1段目か)。
        let button = UIButton(type: .system)
        button.accessibilityLabel = action.title
        if action.state == .on {
            button.accessibilityTraits.insert(.selected)
        }
        button.addAction(UIAction { [weak self] _ in
            self?.showParentList()
        }, for: .touchUpInside)
        button.addAction(action, for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        if action.attributes.contains(.disabled) {
            button.isEnabled = false
            container.alpha = 0.5
        }
        container.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: container.topAnchor),
            button.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        if !isLast {
            let divider = UIView()
            divider.backgroundColor = AppPalette.pressed
            divider.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(divider)
            NSLayoutConstraint.activate([
                divider.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                divider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                divider.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                divider.heightAnchor.constraint(equalToConstant: 1),
            ])
        }
        return container
    }
}

// MARK: - NEXT の行 (次の番組名)

/// 「NEXT ⏩ 次の番組名」の行。生放送一覧のタイルと、再生画面の
/// チャンネルの塊で共用する (条件がずれないよう、部品はここ1つ)。
/// 流れる条件はタイルで決めた決まりと同一:
/// - 流れるのは番組名だけ。「NEXT ⏩」の印は固定。
/// - 番組名が表示幅をはみ出すときだけ流れる。収まるときは
///   流れず、ぼかしも付けない。
/// - 2秒待つ → 1秒あたり28pxで末尾まで → 1.2秒止まる →
///   0.6秒で先頭へ戻る、の繰り返し。
/// - はみ出すときは右端の約16pxをぼかす。
/// - 「視覚効果を減らす」が有効なときは流さない (ぼかしは付く)。
/// 次の番組が無いときは、行ごと隠れる。
final class NextProgramRowView: UIView {
    private let prefixLabel = UILabel()
    private let clipView = UIView()
    private let nameLabel = UILabel()
    /// 印と名前の囲いを横に並べる入れ物。名前の置き場所を決める
    /// ときに、こちらの並びが済んでいる必要があるため持っておく。
    private let contentStack = UIStackView()
    /// 番組名のはみ出しを右端でぼかすためのマスク。
    private let fadeMask = CAGradientLayer()
    /// 流れる表示の世代。組み直しのたびに進め、古いアニメーションの
    /// 続きが新しい中身に効かないようにする。
    private var marqueeGeneration = 0
    private var marqueeActive = false
    private var heightConstraint: NSLayoutConstraint?
    private var clipHeightConstraint: NSLayoutConstraint?

    /// 既定の文字の大きさ (タイルの決まり)。高さの計算にも使う。
    static let defaultNameFont = UIFont.scaledSystemFont(ofSize: 12.5)
    static var defaultRowHeight: CGFloat { ceil(defaultNameFont.lineHeight) }

    /// 番組名の文字。変えると行の高さも追随する。
    var nameFont: UIFont = NextProgramRowView.defaultNameFont {
        didSet {
            nameLabel.font = nameFont
            heightConstraint?.constant = ceil(nameFont.lineHeight)
            clipHeightConstraint?.constant = ceil(nameFont.lineHeight)
            setNeedsLayout()
        }
    }
    /// 「NEXT ⏩」の印の文字。
    var prefixFont: UIFont = .scaledSystemFont(ofSize: 12.5, weight: .bold) {
        didSet { prefixLabel.font = prefixFont }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        prefixLabel.text = "NEXT \u{23E9}\u{FE0E}"
        prefixLabel.font = prefixFont
        prefixLabel.textColor = AppPalette.text
        prefixLabel.numberOfLines = 1
        prefixLabel.setContentHuggingPriority(.required, for: .horizontal)
        prefixLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        nameLabel.font = nameFont
        nameLabel.textColor = AppPalette.text
        nameLabel.numberOfLines = 1
        clipView.clipsToBounds = true
        clipView.addSubview(nameLabel)
        contentStack.addArrangedSubview(prefixLabel)
        contentStack.addArrangedSubview(clipView)
        contentStack.axis = .horizontal
        contentStack.alignment = .center
        contentStack.spacing = 6
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)
        let height = heightAnchor.constraint(equalToConstant: Self.defaultRowHeight)
        heightConstraint = height
        let clipHeight = clipView.heightAnchor.constraint(
            equalToConstant: Self.defaultRowHeight)
        clipHeightConstraint = clipHeight
        NSLayoutConstraint.activate([
            height,
            contentStack.topAnchor.constraint(equalTo: topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            clipHeight,
        ])
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 次の番組名を入れる。nil や空のときは行ごと隠れる。
    /// 組み直しのたびに、流れる表示は止めて先頭から決め直す。
    func setTitle(_ title: String?) {
        stopMarquee()
        if let title, !title.isEmpty {
            isHidden = false
            nameLabel.text = title
        } else {
            isHidden = true
            nameLabel.text = nil
        }
        clipView.layer.mask = nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 名前の置き場所は、名前を囲う部分の幅から決める。初めて
        // 出るときは、この時点では内側の並びの大きさがまだ決まって
        // おらず、囲いの幅が 0 のまま測ってしまい、置き場所が
        // 決まらないまま名前だけ出なくなる (印は並びの側で置かれる
        // ため出る)。先に内側の並びを済ませてから測る。
        contentStack.layoutIfNeeded()
        updateLayout()
    }

    /// 番組名の置き方を決める。名前の幅が表示幅を超えるときだけ、
    /// 右端をぼかすマスクを付け、流れる表示を始める。
    /// 超えないときは、マスクも流れも無い。
    private func updateLayout() {
        guard !isHidden,
              let text = nameLabel.text, !text.isEmpty else { return }
        let clipWidth = clipView.bounds.width
        let clipHeight = clipView.bounds.height
        guard clipWidth > 0, clipHeight > 0 else { return }
        let textWidth = ceil(
            (text as NSString).size(withAttributes: [.font: nameFont]).width)
        let overflow = textWidth - clipWidth
        if overflow > 0 {
            // 右端の約 16px をぼかす。
            fadeMask.frame = clipView.bounds
            fadeMask.colors = [
                UIColor.white.cgColor, UIColor.white.cgColor, UIColor.clear.cgColor]
            fadeMask.locations = [
                0, NSNumber(value: Float(max(0, (clipWidth - 16) / clipWidth))), 1]
            fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
            fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
            clipView.layer.mask = fadeMask
            // 流れている最中は、名前の置き直しがアニメーションと
            // ぶつかるため触らない。
            if !marqueeActive {
                nameLabel.frame = CGRect(
                    x: 0, y: 0, width: textWidth, height: clipHeight)
                // 「視覚効果を減らす」が有効なときは流さない。
                if !UIAccessibility.isReduceMotionEnabled {
                    startMarquee(overflow: overflow)
                }
            }
        } else {
            clipView.layer.mask = nil
            if marqueeActive {
                stopMarquee()
            }
            nameLabel.frame = CGRect(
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
            self.nameLabel.transform = CGAffineTransform(translationX: -overflow, y: 0)
        }, completion: { [weak self] finished in
            guard let self, finished, self.marqueeGeneration == generation else { return }
            UIView.animate(withDuration: 0.6, delay: 1.2,
                           options: [.curveEaseInOut, .beginFromCurrentState],
                           animations: {
                self.nameLabel.transform = .identity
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
        nameLabel.layer.removeAllAnimations()
        nameLabel.transform = .identity
    }
}

// MARK: - 下端の短い知らせ

/// 画面の下端に短く出して、少し経ったら消える知らせ。
/// 生放送一覧の知らせと同じ形 (面の色・角丸 8・余白) を共用部品に
/// したもの。削除したことを知らせる用途などで使う。
/// 操作は受けない (下の一覧の操作を妨げない)。
final class BottomNoticeView: UIView {
    private let label = UILabel()
    private var dismissWork: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppPalette.pressed
        layer.cornerRadius = 8
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 2)
        alpha = 0
        isUserInteractionEnabled = false
        translatesAutoresizingMaskIntoConstraints = false
        label.font = .scaledSystemFont(ofSize: 14)
        label.textColor = AppPalette.text
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 持ち主の画面へ、下端 (セーフエリアの上 16pt) に置く。
    func install(in hostView: UIView) {
        hostView.addSubview(self)
        NSLayoutConstraint.activate([
            centerXAnchor.constraint(equalTo: hostView.centerXAnchor),
            bottomAnchor.constraint(
                equalTo: hostView.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            leadingAnchor.constraint(
                greaterThanOrEqualTo: hostView.leadingAnchor, constant: 24),
            trailingAnchor.constraint(
                lessThanOrEqualTo: hostView.trailingAnchor, constant: -24),
        ])
    }

    /// 知らせを出して、少し経ったら消す。続けて出されたときは
    /// 前の分の消去を取り消して、新しい文面に差し替える。
    func show(_ text: String) {
        label.text = text
        dismissWork?.cancel()
        UIView.animate(withDuration: 0.2) { self.alpha = 1 }
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.3) { self?.alpha = 0 }
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }
}
