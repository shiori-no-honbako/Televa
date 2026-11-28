import CoreGraphics
import UIKit

/// L字画面のクロップの拡大起点 (Web 版の lshaped_screen_crop_zoom_origin
/// と同じ値)。拡大率を変えたときに、どの位置を基準に拡大するかを表す。
enum LShapedScreenCropZoomOrigin: String, CaseIterable, Sendable {
    case topLeft = "TopLeft"
    case topRight = "TopRight"
    case bottomLeft = "BottomLeft"
    case bottomRight = "BottomRight"

    var title: String {
        switch self {
        case .topLeft: return "左上"
        case .topRight: return "右上"
        case .bottomLeft: return "左下"
        case .bottomRight: return "右下"
        }
    }

    /// 変形の起点 (表示側の座標系で、左上が (0, 0))。
    var anchorPoint: CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: 0, y: 0)
        case .topRight: return CGPoint(x: 1, y: 0)
        case .bottomLeft: return CGPoint(x: 0, y: 1)
        case .bottomRight: return CGPoint(x: 1, y: 1)
        }
    }

    var isRight: Bool { self == .topRight || self == .bottomRight }
    var isBottom: Bool { self == .bottomLeft || self == .bottomRight }
}

/// L字画面のクロップ一式の値 (Web 版の lshaped_screen_crop_* と同じ
/// 項目・範囲・既定値)。災害情報などの帯が付いた L字画面で、番組の
/// 部分だけを切り取って広げて見るための設定。
/// 値は作るたびに範囲内へ丸める (保存されている値が壊れていても、
/// 表示と撮影が壊れないようにするため)。
struct LShapedScreenCropValues: Equatable, Sendable {
    var enabled: Bool
    /// 拡大率 (%)。100〜200。
    var zoomLevel: Int
    /// X座標 (%)。0〜100。
    var xPosition: Int
    /// Y座標 (%)。0〜100。
    var yPosition: Int
    var zoomOrigin: LShapedScreenCropZoomOrigin

    init(enabled: Bool, zoomLevel: Int, xPosition: Int, yPosition: Int,
         zoomOrigin: LShapedScreenCropZoomOrigin) {
        self.enabled = enabled
        self.zoomLevel = min(200, max(100, zoomLevel))
        self.xPosition = min(100, max(0, xPosition))
        self.yPosition = min(100, max(0, yPosition))
        self.zoomOrigin = zoomOrigin
    }

    /// Web 版の既定値 (無効・拡大率 100%・座標 0・起点は右下)。
    static let defaults = LShapedScreenCropValues(
        enabled: false, zoomLevel: 100, xPosition: 0, yPosition: 0,
        zoomOrigin: .bottomRight)

    /// 変形が何も起きない状態か (Web 版がスタイルを外す条件と同じ:
    /// 無効、または拡大率 100% かつ座標が両方 0)。
    var isIdentityTransform: Bool {
        !enabled || (zoomLevel == 100 && xPosition == 0 && yPosition == 0)
    }

    /// 映像の枠へ変形を掛ける。Web 版が映像要素へ掛ける transform と
    /// 同じ結果になる変形 (起点を固定して拡大し、拡大で生じた余りの
    /// 範囲内で座標ぶんずらす)。字幕や実況コメントの重ね物にも同じ
    /// 変形を掛ければ、映像と一緒に切り取られて位置がずれない。
    /// 変形の起点 (anchorPoint) は変えず、中央を起点とする変形へ
    /// 換算して掛ける (配置の決まりと競合しないようにするため)。
    /// 何度呼んでも同じ結果になる。
    func applyTransform(to view: UIView) {
        let size = view.bounds.size
        guard !isIdentityTransform, size.width > 0, size.height > 0 else {
            view.transform = .identity
            return
        }
        let scale = CGFloat(zoomLevel) / 100
        // ずらす量は、拡大率を超えた分 (拡大で生じた余り) に座標の
        // 割合を掛けたもの。符号は起点の側で決まる (Web 版と同じ)。
        let extra = CGFloat(zoomLevel - 100) / 100
        let tx = size.width * extra * CGFloat(xPosition) / 100
            * (zoomOrigin.isRight ? 1 : -1)
        let ty = size.height * extra * CGFloat(yPosition) / 100
            * (zoomOrigin.isBottom ? 1 : -1)
        // 起点と中央の差ぶん、拡大で生じるずれを打ち消す。
        let dx = (zoomOrigin.anchorPoint.x - 0.5) * size.width
        let dy = (zoomOrigin.anchorPoint.y - 0.5) * size.height
        view.transform = CGAffineTransform(scaleX: scale, y: scale)
            .concatenating(CGAffineTransform(
                translationX: tx - (scale - 1) * dx,
                y: ty - (scale - 1) * dy))
    }

    /// 撮影画像 (ピクセル寸法) に対する切り取り範囲 (左上原点)。
    /// Web 版の CaptureManager.cropImageForLShapedScreen と同じ計算。
    func captureCropRect(pixelWidth: Int, pixelHeight: Int) -> CGRect {
        let width = CGFloat(pixelWidth)
        let height = CGFloat(pixelHeight)
        let cropWidth = width * 100 / CGFloat(zoomLevel)
        let cropHeight = height * 100 / CGFloat(zoomLevel)
        let slackX = width - cropWidth
        let slackY = height - cropHeight
        let xRatio = CGFloat(xPosition) / 100
        let yRatio = CGFloat(yPosition) / 100
        var startX: CGFloat = 0
        var startY: CGFloat = 0
        switch zoomOrigin {
        case .topRight:
            startX = slackX - slackX * xRatio
            startY = slackY * yRatio
        case .bottomRight:
            startX = slackX - slackX * xRatio
            startY = slackY - slackY * yRatio
        case .topLeft:
            startX = slackX * xRatio
            startY = slackY * yRatio
        case .bottomLeft:
            startX = slackX * xRatio
            startY = slackY - slackY * yRatio
        }
        // 画素の境界へ丸め、画像の範囲内に収める。
        let rect = CGRect(x: startX, y: startY, width: cropWidth, height: cropHeight)
            .integral
        return rect.intersection(CGRect(x: 0, y: 0, width: width, height: height))
    }
}

// MARK: - 調整パネル

/// L字画面のクロップの調整パネル (録画・生放送共通)。
/// Web 版の L字画面のクロップ設定画面に倣い、有効の切り替えと、
/// 拡大率・X座標・Y座標のスライダー、拡大起点の選択を持つ。
/// スライダーや切り替えを動かすと、その都度 onValuesChanged で
/// 知らせる (使う側が設定へ書き、映像へその場で反映する)。
/// 置き場所は使う側の画面が決める (再生中の設定パネルと同じ場所に
/// 重ねて出す想定で、ここは並びと見た目だけを持つ)。
final class LShapedScreenCropPanelView: UIView {
    /// 戻るボタンが押されたときの知らせ先 (設定パネルへ戻る)。
    var onBack: (() -> Void)?
    /// 値が変わったときの知らせ先。
    var onValuesChanged: ((LShapedScreenCropValues) -> Void)?

    private(set) var values: LShapedScreenCropValues = .defaults

    private let enableToggle = UISwitch()
    private let zoomSlider = UISlider()
    private let xSlider = UISlider()
    private let ySlider = UISlider()
    private let zoomValueLabel = UILabel()
    private let xValueLabel = UILabel()
    private let yValueLabel = UILabel()
    private let originControl = UISegmentedControl(
        items: LShapedScreenCropZoomOrigin.allCases.map { $0.title })
    /// setValues で部品へ値を写している間は、知らせを出さない。
    private var isApplyingValues = false

    static let headerHeight: CGFloat = 44
    private static let sliderRowHeight: CGFloat = 52

    /// 中身の高さ (見出し + 各行の合計)。置き場所側で高さを決める
    /// ために使う。
    var contentHeight: CGFloat {
        Self.headerHeight
            + Self.sliderRowHeight * 3
            + 30 + 34 + UIScale.value(36) + 16
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppPalette.panel

        // 見出し (戻る・題名・有効の切り替え)。有効の切り替えを
        // 見出しに置くのは Web 版の設定画面と同じ。
        let backButton = UIButton(type: .system)
        backButton.setImage(
            UIImage(systemName: "chevron.left",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)),
            for: .normal)
        backButton.tintColor = AppPalette.text
        backButton.accessibilityLabel = "設定に戻る"
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        backButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backButton)
        let titleLabel = UILabel()
        titleLabel.text = "L字画面のクロップ"
        titleLabel.font = .scaledSystemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        enableToggle.accessibilityLabel = "L字画面のクロップを有効にする"
        enableToggle.addAction(UIAction { [weak self] _ in
            guard let self, !self.isApplyingValues else { return }
            self.values.enabled = self.enableToggle.isOn
            self.onValuesChanged?(self.values)
        }, for: .valueChanged)
        enableToggle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(enableToggle)
        let headerDivider = UIView()
        headerDivider.backgroundColor = AppPalette.pressed
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerDivider)
        NSLayoutConstraint.activate([
            backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            backButton.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight / 2),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),
            titleLabel.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 4),
            titleLabel.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight / 2),
            enableToggle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            enableToggle.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight / 2),
            headerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerDivider.topAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),
        ])

        // 中身はスクロールできるようにする (全画面の重ね表示で
        // 高さが限られても、項目へ届くようにするため)。
        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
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

        configureSlider(zoomSlider, minimum: 100, maximum: 200)
        configureSlider(xSlider, minimum: 0, maximum: 100)
        configureSlider(ySlider, minimum: 0, maximum: 100)
        stack.addArrangedSubview(makeSliderRow(
            title: "拡大率", slider: zoomSlider, valueLabel: zoomValueLabel))
        stack.addArrangedSubview(makeSliderRow(
            title: "X座標", slider: xSlider, valueLabel: xValueLabel))
        stack.addArrangedSubview(makeSliderRow(
            title: "Y座標", slider: ySlider, valueLabel: yValueLabel))

        // 拡大起点 (Web 版の説明文と選択肢をそのまま使う)。
        let originTitle = UILabel()
        originTitle.text = "拡大起点"
        originTitle.font = .scaledSystemFont(ofSize: 14)
        originTitle.textColor = AppPalette.text
        originTitle.translatesAutoresizingMaskIntoConstraints = false
        let originTitleRow = UIView()
        originTitleRow.addSubview(originTitle)
        originTitleRow.heightAnchor.constraint(equalToConstant: 30).isActive = true
        NSLayoutConstraint.activate([
            originTitle.leadingAnchor.constraint(equalTo: originTitleRow.leadingAnchor, constant: 16),
            originTitle.bottomAnchor.constraint(equalTo: originTitleRow.bottomAnchor, constant: -2),
        ])
        stack.addArrangedSubview(originTitleRow)
        let originNote = UILabel()
        originNote.text = "拡大率を変更したときに、どの位置を基準に拡大するかを設定します。"
        originNote.font = .scaledSystemFont(ofSize: 12.5)
        originNote.textColor = AppPalette.metaText
        originNote.numberOfLines = 0
        originNote.translatesAutoresizingMaskIntoConstraints = false
        let originNoteRow = UIView()
        originNoteRow.addSubview(originNote)
        originNoteRow.heightAnchor.constraint(equalToConstant: 34).isActive = true
        NSLayoutConstraint.activate([
            originNote.leadingAnchor.constraint(equalTo: originNoteRow.leadingAnchor, constant: 16),
            originNote.trailingAnchor.constraint(equalTo: originNoteRow.trailingAnchor, constant: -16),
            originNote.topAnchor.constraint(equalTo: originNoteRow.topAnchor, constant: 2),
        ])
        stack.addArrangedSubview(originNoteRow)
        originControl.addAction(UIAction { [weak self] _ in
            guard let self, !self.isApplyingValues else { return }
            let origins = LShapedScreenCropZoomOrigin.allCases
            guard origins.indices.contains(self.originControl.selectedSegmentIndex) else { return }
            self.values.zoomOrigin = origins[self.originControl.selectedSegmentIndex]
            self.onValuesChanged?(self.values)
        }, for: .valueChanged)
        originControl.translatesAutoresizingMaskIntoConstraints = false
        let originRow = UIView()
        originRow.addSubview(originControl)
        NSLayoutConstraint.activate([
            originControl.leadingAnchor.constraint(equalTo: originRow.leadingAnchor, constant: 16),
            originControl.trailingAnchor.constraint(equalTo: originRow.trailingAnchor, constant: -16),
            originControl.topAnchor.constraint(equalTo: originRow.topAnchor),
            originRow.heightAnchor.constraint(
                equalTo: originControl.heightAnchor, constant: 16),
        ])
        stack.addArrangedSubview(originRow)

        setValues(.defaults)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 表示する値を差し替える (開くときに今の設定を写す)。
    /// 部品の操作としての知らせは出さない。
    func setValues(_ newValues: LShapedScreenCropValues) {
        isApplyingValues = true
        values = newValues
        enableToggle.isOn = newValues.enabled
        zoomSlider.value = Float(newValues.zoomLevel)
        xSlider.value = Float(newValues.xPosition)
        ySlider.value = Float(newValues.yPosition)
        originControl.selectedSegmentIndex =
            LShapedScreenCropZoomOrigin.allCases.firstIndex(of: newValues.zoomOrigin) ?? 3
        refreshValueLabels()
        isApplyingValues = false
    }

    private func configureSlider(_ slider: UISlider, minimum: Float, maximum: Float) {
        slider.minimumValue = minimum
        slider.maximumValue = maximum
        slider.addTarget(self, action: #selector(sliderChanged(_:)), for: .valueChanged)
    }

    private func makeSliderRow(title: String, slider: UISlider, valueLabel: UILabel) -> UIView {
        let row = UIView()
        row.heightAnchor.constraint(equalToConstant: Self.sliderRowHeight).isActive = true
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .scaledSystemFont(ofSize: 14)
        titleLabel.textColor = AppPalette.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(titleLabel)
        valueLabel.font = .scaledSystemFont(ofSize: 13.5)
        valueLabel.textColor = AppPalette.metaText
        valueLabel.textAlignment = .right
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(valueLabel)
        slider.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(slider)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            titleLabel.widthAnchor.constraint(equalToConstant: 52),
            valueLabel.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            valueLabel.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            valueLabel.widthAnchor.constraint(equalToConstant: 46),
            slider.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 8),
            slider.trailingAnchor.constraint(equalTo: valueLabel.leadingAnchor, constant: -8),
            slider.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func refreshValueLabels() {
        zoomValueLabel.text = "\(values.zoomLevel)%"
        xValueLabel.text = "\(values.xPosition)%"
        yValueLabel.text = "\(values.yPosition)%"
    }

    @objc private func backTapped() {
        onBack?()
    }

    /// スライダーは Web 版と同じく 1 刻みで扱う (値を丸めてから
    /// 知らせる)。
    @objc private func sliderChanged(_ slider: UISlider) {
        guard !isApplyingValues else { return }
        let stepped = Int(slider.value.rounded())
        if slider.value != Float(stepped) {
            slider.value = Float(stepped)
        }
        switch slider {
        case zoomSlider: values.zoomLevel = stepped
        case xSlider: values.xPosition = stepped
        case ySlider: values.yPosition = stepped
        default: return
        }
        refreshValueLabels()
        onValuesChanged?(values)
    }
}
