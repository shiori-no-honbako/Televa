import AVFoundation
import AVKit
import UIKit

#if canImport(VLCKit)
import VLCKit
#endif

/// 再生画面共通の部品 (録画・生放送の両方から使う)。
/// Web 版の再生画面は、操作類を映像に重ねて出し、しばらく触らなければ消す作り。
/// その重ね物の土台になるグラデーションと、通知ラベル、シークバーの色付けをここに置く。

/// 上端または下端に向けて黒へ抜けるグラデーションの板。
/// Web 版のヘッダー帯・操作帯と同じく、黒 (不透明度 0.81) から透明へ抜ける。
final class GradientView: UIView {
    enum Direction {
        /// 上が黒く、下へ向けて透明 (画面上部の帯用)。
        case top
        /// 上が透明で、下へ向けて黒く (画面下部の帯用)。
        case bottom
    }

    private let direction: Direction

    init(direction: Direction) {
        self.direction = direction
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override class var layerClass: AnyClass { CAGradientLayer.self }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let gradient = layer as? CAGradientLayer else { return }
        let black = UIColor.black.withAlphaComponent(0.81).cgColor
        let clear = UIColor.black.withAlphaComponent(0).cgColor
        gradient.colors = direction == .top ? [black, clear] : [clear, black]
        gradient.locations = [0, 1]
    }
}

/// 通知文のラベル。文が無いときは自分を隠し、下の情報欄で場所を取らない。
final class NoticeLabel: UILabel {
    override var text: String? {
        didSet { isHidden = (text ?? "").isEmpty }
    }
}

/// 細いシークバー用のスライダー。トラックは 4pt で、当たり判定の
/// 高さ (置き場所側で確保する 24pt) の中央に置く (Web 版 DPlayer の
/// シークバーの寸法に合わせる)。CM 区間の帯も、このトラックの
/// 矩形を基準に位置を合わせる。
final class PlayerSeekSlider: UISlider {
    override func trackRect(forBounds bounds: CGRect) -> CGRect {
        let height: CGFloat = 4
        return CGRect(x: bounds.minX, y: bounds.midY - height / 2,
                      width: bounds.width, height: height)
    }
}

/// シークバーの色を YouTube の形に合わせる。
/// 再生済みの部分は差し色の赤い帯、残りは白の薄い色、
/// つまみも赤い丸にする。
func stylePlayerSeekSlider(_ slider: UISlider) {
    slider.minimumTrackTintColor = AppPalette.accent
    slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.25)
    let thumb = seekThumbImage()
    slider.setThumbImage(thumb, for: .normal)
    slider.setThumbImage(thumb, for: .highlighted)
}

/// シークバーのつまみの絵 (12pt の赤い丸、薄い影代わりの縁つき)。
/// シークバーは常に映像の上に乗るため、色は差し色の
/// ダークモード側 (暗い画面で読める明るさ) で描く。
private func seekThumbImage() -> UIImage {
    let size = CGSize(width: 12, height: 12)
    return UIGraphicsImageRenderer(size: size).image { _ in
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
        let path = UIBezierPath(ovalIn: rect)
        AppPalette.accent.resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .dark)).setFill()
        path.fill()
        UIColor.black.withAlphaComponent(0.3).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// Web 版パネルの小さな操作ボタン (program-info__button) の形にボタンを整える。
/// 地は background-lighten-1、角丸 4pt、文字は text-darken-1 の 12.7pt、
/// 内側の余白は上下 5pt・左右 8pt。
func stylePlayerChip(_ button: UIButton) {
    button.setTitleColor(AppPalette.metaText, for: .normal)
    button.titleLabel?.font = .scaledSystemFont(ofSize: 12.7)
    button.backgroundColor = AppPalette.panel
    button.layer.cornerRadius = 4
    button.contentEdgeInsets = UIEdgeInsets(top: 5, left: 8, bottom: 5, right: 8)
}

/// 再生画面の操作行のカプセル形ボタン (YouTube の再生画面の操作行と
/// 同じ形)。地は面の色、角は高さの半分で丸く、文字は 13pt 中太。
/// 高さは余白と文字から決まる (34pt 前後)。
func stylePlayerCapsule(_ button: UIButton) {
    button.setTitleColor(AppPalette.text, for: .normal)
    button.tintColor = AppPalette.text
    button.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .medium)
    button.backgroundColor = AppPalette.panel
    button.layer.cornerRadius = 17
    button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
    // アイコンと文字の間は Web 版と同じ 6px (改造版 Web の
    // program-info__button で、文字の span に付く margin-left: 6px
    // が実測値)。間は左右対称に割り、アイコンと文字の組の中央が
    // ずれないようにする。この形のボタンは全てアイコン付きで、
    // 間隔は全ボタン共通。
    button.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
    button.titleEdgeInsets = UIEdgeInsets(top: 0, left: 3, bottom: 0, right: -3)
}

/// 操作ボタンのアイコン (素材) を、Web 版の大きさ (18px) に
/// そろえて出す。色はボタンの状態に付いてくるよう型 (template)
/// で出す (おやすみタイマーの絵と同じ作り)。
func playerActionIcon(named name: String) -> UIImage? {
    guard let base = UIImage(named: name) else { return nil }
    let target = CGSize(width: 18, height: 18)
    let scaled = UIGraphicsImageRenderer(size: target).image { _ in
        let scale = min(target.width / base.size.width, target.height / base.size.height)
        let size = CGSize(width: base.size.width * scale, height: base.size.height * scale)
        let origin = CGPoint(
            x: (target.width - size.width) / 2, y: (target.height - size.height) / 2)
        base.draw(in: CGRect(origin: origin, size: size))
    }
    return scaled.withRenderingMode(.alwaysTemplate)
}

/// 操作ボタンのアイコン (標準の絵)。素材が無い意味のものに使う。
/// 大きさの見え方は素材側 (18px) に寄せる。
func playerActionSymbol(_ name: String) -> UIImage? {
    UIImage(systemName: name,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .regular))
}

/// 小さな印やボタンを左から並べ、幅に収まらなければ次の行へ折り返す入れ物。
/// Web 版パネルのジャンルの印とボタンの並び (横に流して折り返す) を再現する。
/// 中身の大きさに合わせて高さが決まる (縦の並びの中では、その高さで場所を取る)。
final class ChipFlowView: UIView {
    /// 横の間隔 (印同士・ボタン同士)。
    var horizontalSpacing: CGFloat = 10 { didSet { setNeedsLayout() } }
    /// 行の間隔。
    var verticalSpacing: CGFloat = 16 { didSet { setNeedsLayout() } }
    /// 直近の配置で決まった中身の高さ。
    private var contentHeight: CGFloat = 0

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: contentHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews where !subview.isHidden {
            let size = subview.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        let height = y + rowHeight
        if abs(height - contentHeight) > 0.5 {
            contentHeight = height
            invalidateIntrinsicContentSize()
        }
    }
}

/// 番組名の中の [字] [再] などの印を、Web 版と同じピンク地の印に描き分けた
/// 属性付き文字列を作る (Web 版 ProgramUtils.decorateProgramInfo の写し)。
/// 対象の印の一覧と、通常の括弧で囲まれた (二) (字) (再) の扱いも Web 版どおり。
/// 題名の文字列を、[字] [再] などの印をピンク地の絵に描き分けた
/// 属性付き文字列にする。lineHeightMultiple を渡すと、Web 版の
/// line-height と同じ割合で行の高さを固定する (渡さない画面は従来どおり)。
func decoratedProgramTitle(_ title: String, font: UIFont, textColor: UIColor,
                           lineHeightMultiple: CGFloat? = nil,
                           lineBreakMode: NSLineBreakMode = .byTruncatingTail) -> NSAttributedString {
    // 本来 ARIB 外字である記号の一覧 (Web 版の定義そのまま)。
    let marks = ["新", "終", "再", "交", "映", "手", "声", "多", "副", "字", "文", "CC", "OP", "二", "S", "B", "SS", "無", "無料",
                 "C", "S1", "S2", "S3", "MV", "双", "デ", "D", "N", "W", "P", "H", "HV", "SD", "天", "解", "料", "前", "後初", "生", "販", "吹", "PPV",
                 "演", "移", "他", "収", "・", "英", "韓", "中", "字/日", "字/日英", "3D", "2ndScr", "2K", "4K", "8K", "5.1", "7.1", "22.2", "60P", "120P", "d", "HC", "HDR", "Hi-Res", "Lossless", "SHV", "UHD", "VOD", "配", "初"]
    let alternation = marks.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
    let pattern = "\\[(\(alternation))\\]|\\((二|字|再)\\)"
    var baseAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
    // 行の高さの指定 (Web 版の line-height)。折り返しの出方は呼び出し側の
    // ラベルの設定にそろえる (通常は末尾省略、番組表は文字単位の折り返し)。
    var paragraphStyle: NSMutableParagraphStyle?
    if let lineHeightMultiple {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = font.pointSize * lineHeightMultiple
        paragraph.maximumLineHeight = font.pointSize * lineHeightMultiple
        paragraph.lineBreakMode = lineBreakMode
        paragraphStyle = paragraph
        baseAttributes[.paragraphStyle] = paragraph
    }
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
        return NSAttributedString(string: title, attributes: baseAttributes)
    }
    let result = NSMutableAttributedString()
    let fullRange = NSRange(title.startIndex..., in: title)
    var cursor = title.startIndex
    for match in regex.matches(in: title, range: fullRange) {
        guard let matchRange = Range(match.range, in: title),
              let markRange = Range(match.range(at: 1), in: title) ?? Range(match.range(at: 2), in: title)
        else { continue }
        if cursor < matchRange.lowerBound {
            result.append(NSAttributedString(string: String(title[cursor..<matchRange.lowerBound]), attributes: baseAttributes))
        }
        // 印は画像として差し込む (ピンク地に文字色の字、角丸 4pt、左右に 2.5pt の余白)。
        let mark = String(title[markRange])
        let image = programMarkChipImage(mark, baseFont: font)
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(
            x: 0,
            y: (font.capHeight - image.size.height) / 2,
            width: image.size.width,
            height: image.size.height
        )
        result.append(NSAttributedString(attachment: attachment))
        cursor = matchRange.upperBound
    }
    if cursor < title.endIndex {
        result.append(NSAttributedString(string: String(title[cursor...]), attributes: baseAttributes))
    }
    // 段落の指定は、題名が印から始まる場合でも効くよう全体へ付け直す
    // (印の絵の並びには段落の指定が付かないため)。
    if let paragraphStyle, result.length > 0 {
        result.addAttribute(
            .paragraphStyle, value: paragraphStyle,
            range: NSRange(location: 0, length: result.length))
    }
    return result
}

/// 印1つ分の画像を描く。Web 版の .decorate-symbol と同じ見た目:
/// 地は primary (#E64F97)、字は text (#FFEAEA)、字の大きさは題名の 0.94 倍、
/// 内側の余白は左右 3pt、角丸 4pt、両脇に 2.5pt の透明な余白。
private func programMarkChipImage(_ mark: String, baseFont: UIFont) -> UIImage {
    let label = BadgeLabel()
    label.text = mark
    // baseFont は呼び出し側の題名のフォント (表示の大きさは反映済み) なので、
    // ここで倍率を掛け直すと二重に効いてしまう。そのまま使う。
    label.font = .systemFont(ofSize: baseFont.pointSize * 0.94, weight: .bold)
    label.textColor = AppPalette.text
    label.backgroundColor = AppPalette.accent
    label.layer.cornerRadius = 4
    label.clipsToBounds = true
    label.textInsets = UIEdgeInsets(top: 0, left: 3, bottom: 0, right: 3)
    label.sizeToFit()
    let sideMargin: CGFloat = 2.5
    let size = CGSize(width: label.bounds.width + sideMargin * 2, height: label.bounds.height)
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { _ in
        label.frame = CGRect(x: sideMargin, y: 0, width: label.bounds.width, height: label.bounds.height)
        if let context = UIGraphicsGetCurrentContext() {
            label.layer.render(in: context)
        }
    }
}

/// 録画番組の再生画面。HLS を再生する。
/// 再生の仕組みは画質で出し分ける: 通常 (H.264) は AVPlayer。
/// H.265 / HEVC は、サーバーが fMP4 形式で出せるかどうかを先に
/// 確かめ、出せれば AVPlayer、出せなければ VLCKit。サーバーは録画の
/// 映像を通常は MPEG-TS の分割ファイルで送っており、AVPlayer は
/// HEVC を MP4 形式の分割でしか映像として出せない (TS に入った
/// HEVC は音だけ出て映像が出ない) ため。fMP4 形式は、詰め替え
/// (再変換なし) で出せるサーバーが合図つきのときにだけ返す出し方で、
/// 対応していないサーバー・録画では従来の TS が返る。VLCKit は
/// TS に入った HEVC を読み解ける。
/// CM チャプター移動、前後スキップ (秒数は設定値)、シークバー、画質切り替え、
/// 音声のみ切り替え、再生速度の切り替え、CM自動スキップ、前回見た位置からの
/// 再開 (巻き戻し付き) を持つ (どちらの仕組みでも同じに効かせる)。

/// 再生を行う画面の共通の印。録画の再生画面・生放送の再生画面
/// (HLS / VLC の両方) が持つ。小窓再生中に別の再生画面へ進んだ
/// かどうかを判定するために使う (進んだ先が再生画面なら、
/// 前の再生は引き継がれるものとして片付ける)。
protocol PlaybackScreen: AnyObject {}

final class PlayerViewController: UIViewController, PlaybackScreen {
    private let program: RecordedProgram

    /// 端末内にダウンロード済みの録画を再生するときの控え。
    /// 渡された場合は「端末内モード」になり、配信セッションを
    /// 使わずに端末内の MP4 を再生する。通常の再生では nil。
    private let offlineRecord: OfflineVideoRecord?

    /// 端末内モードかどうか。
    var isOfflineMode: Bool { offlineRecord != nil }

    private var player: AVPlayer?
    private var playerLayer: AVPlayerLayer?
    /// 小窓再生 (PiP) の受け口。標準の再生部品 (AVPlayer) の経路
    /// でのみ用意する (VLCKit の経路の小窓再生は vlcPiPDrawable 側
    /// で扱う)。
    private var pipController: AVPictureInPictureController?
    /// 小窓再生の最中 (開始の合図から終了の合図まで) かどうか。
    private var pipInProgress = false
    /// 小窓再生の最中に画面を離れたかどうか。この場合は、再生を
    /// 壊さないよう、後片付けを小窓再生が終わるまで遅らせる。
    private var leftScreenDuringPiP = false
    /// 小窓再生の最中に画面を離れた再生画面を、小窓再生が終わるまで
    /// 保持しておく控え (画面の持ち主から外れても、再生とセッション
    /// 維持が続くようにするため)。
    private static var retainedForPiP: PlayerViewController?
    /// 常駐の入れ物 (ミニプレーヤー) へ、再生・一時停止の状態が
    /// 変わったことを知らせるための任意の受け口。入れ物側が
    /// 小さい窓のボタンの絵を合わせるために使う。
    var miniPlayerPlayStateDidChange: (() -> Void)?
    /// 常駐の入れ物 (ミニプレーヤー) へ、小さい窓への切り替えを
    /// 頼むための任意の受け口。入れ物側が用意する。映像の左上に
    /// 重ねる「⌄」ボタンが押されたときに呼ぶ。受け口が無い開き方
    /// (入れ物を介さない押し込み) では、ボタン自体を出さない。
    var miniPlayerMinimizeRequested: (() -> Void)? {
        didSet { refreshMinimizeOverlayButton() }
    }
    /// 小さい窓 (ミニプレーヤー) の間かどうか。入れ物側が切り替えの
    /// たびに知らせる。小さい窓の間は、映像の中の一時的な知らせを
    /// 出さない (切り取られた小さい枠の中に知らせ文が入り込んで、
    /// 映像が見切れて見えるのを避けるため)。
    var miniPlayerIsMiniAppearance = false
    /// 小さい窓へ移るときに隠した、映像の中の重ね物 (横断再生の印と
    /// 次の話のカード) の元の出し分けの控え。広げた状態へ戻すときに
    /// 元へ戻す。
    private var miniPlayerOverlayHiddenStates: [(view: UIView, wasHidden: Bool)] = []
    private var timeObserver: Any?
    private var timeControlObservation: NSKeyValueObservation?
    /// AVPlayer 経路で、読み込みの失敗を拾うための観測。
    private var itemStatusObservation: NSKeyValueObservation?
#if canImport(VLCKit)
    /// H.265 / HEVC の画質のときに使う VLCKit のプレイヤー。
    /// H.264 のときは AVPlayer を使うので、こちらは nil のまま。
    private var vlcPlayer: VLCMediaPlayer?
    /// VLCKit 経路の小窓再生 (PiP) の描き先と受け口。
    /// プレイヤーを作るたびに用意し、後片付けで破棄する。
    private var vlcPiPDrawable: VLCPiPDrawable?
    /// VLCKit 経路で進み具合を 0.5 秒ごとに見るためのタイマー
    /// (AVPlayer の定期観測にあたる)。
    private var vlcTimeTimer: Timer?
    /// VLCKit 経路で、開始位置の控え。開始位置はメディアの指定では
    /// 渡さず (libVLC 4 では ":start-time" が開始位置のずれとして
    /// 扱われ、長さが「全体 − 開始位置」、位置が開始位置を 0 と
    /// した相対値になってしまうため)、先頭から開いて、位置が
    /// 読めるようになった最初の時刻の更新で、現在位置が控えと
    /// 大きく違う場合にだけ移る形にしている。
    private var vlcPendingStartPosition: Double?
    /// VLCKit 経路で、再生が始まる前に届いた開始位置の補正の保留分。
    /// 準備が終わる前に位置を送っても再生部品に届かないことがある
    /// ため、再生が始まった合図で効かせる。手動の移動・画質の
    /// 切り替え・後片付けのときは破棄する。
    private var vlcPendingStartCorrection: Double?
    /// VLCKit 経路で、移動 (シーク) の直前に再生していたことを示す印。
    /// 移動先で止まった状態になってしまった場合に、状態の知らせ側で
    /// 拾って再生を再開するために使う。利用者が自分で止めたときは
    /// 印を消すため、勝手に再開することはない。
    private var vlcResumeAfterSeek = false
    /// VLCKit 経路で、開始の見張り用タイマー。一定時間たっても再生が
    /// 始まらなければ、真っ黒のまま無言にせず、その旨を表示する。
    private var vlcStartWatchdog: Timer?
    /// VLCKit 経路で、一度でも再生が始まったかどうか (見張りの判定用)。
    private var vlcDidStartPlaying = false
    /// VLCKit 経路で、位置が読める時刻の更新が一度でも届いたかどうか。
    /// 再生が始まった合図と合わせて「一度も始まっていない」ことの
    /// 判定に使う (開始前に止まった場合の扱い)。
    private var vlcSawTimeUpdate = false
    /// VLCKit 経路で、開始に失敗した作り直しを既に試したかどうか。
    /// 作り直しは1回まで (直らない状態で繰り返さないため)。
    /// 新しい開始で戻すが、セッションの作り直しによる開始では
    /// 引き継ぐ (作り直しの作り直しを繰り返さないため)。
    private var vlcStartFailureRetried = false
    /// VLCKit の状態の知らせの受け口 (プレイヤーごとに作る)。
    /// delegate は弱い参照のため、画面側で保持する。受け口が送り主の
    /// プレイヤーを控えていて、知らせはそこで照合してから扱う。
    private var vlcStateRelay: VLCStateRelay?
    /// VLCKit 経路で、この再生でエラーの知らせを見たかどうか。
    /// エラーの後に届く「止まった」の知らせを、最後まで再生した
    /// ものとして扱わないために使う (プレイヤーを作るたびに消す)。
    private var vlcSawError = false
    /// VLCKit 経路で、割り込み (通話など) が始まったときに
    /// 再生中だったかどうか。割り込みが終わったときの再開の
    /// 判定に使う。
    private var vlcInterruptedWhilePlaying = false
    /// 「再生が途中で止まりました。」の表示の予約。途中で止まった
    /// 知らせが届いてもすぐには出さず、少し待っても再生が戻ら
    /// なければ出す (小窓再生の開始・終了などで一時的に止まる
    /// だけのときに、誤って出し続けないため)。
    private var midStopNoticeWorkItem: DispatchWorkItem?
    /// VLCKit 経路で、直近の読み込み具合の知らせ (0.0〜1.0) と
    /// 届いた時刻。移動後の止まりの見張りで使う。
    private var vlcLastBufferingProgress: Float = 1
    private var vlcLastBufferingAt: Date?
    /// VLCKit 経路で、移動した後に再生が再開するかを見張るための
    /// 控え。移動先、見張りを始めた時刻、直前に見た位置、試し直し
    /// 済みかどうか。見張り自体は進み具合の更新 (0.5秒ごと) から行う。
    private var vlcSeekWatchTarget: Double?
    private var vlcSeekWatchStartedAt: Date?
    private var vlcSeekWatchLastPosition: Double = 0
    private var vlcSeekWatchRetried = false
    /// 診断の記録用: プレイヤーの世代番号 (作るたびに増える)。
    /// 記録の各行に付け、作り直しの前後を区別できるようにする。
    private var vlcPlayerGeneration = 0
    /// 診断の記録用: 直近に記録した、書き戻しの関門の開閉と
    /// 映像出力の有無 (変化したときだけ記録するため)。
    private var diagLastWriteBackAllowed: Bool?
    private var diagLastHasVideoOut: Bool?
    /// 診断の記録用: 移動の直後として記録するための控え
    /// (移動の直前の位置)。位置がここから動き始めたら、移動後の
    /// 長さと位置を1回だけ記録して消す。
    private var diagPendingSeekFrom: Double?
#endif
    /// 録画再生で VLCKit を使うときの受け取りの溜め (ミリ秒)。
    /// 生放送 (低遅延オン 1000 / オフ 4000ms) と違い、録画は放送との
    /// 遅れが問題にならず、先読みを厚くして止まりにくくする方が大事。
    /// 以前は 30 秒分にしていたが、VLC ではこの値が開始時の貯め待ちの
    /// 長さも決めるため、出だしと移動 (シーク) のたびに待ちが目立って
    /// いた。標準の仕組み (AVPlayer) 側は届いた分から再生を始める形に
    /// したため、こちらも見直して 10 秒分にした。HLS の分割ファイルは
    /// 数秒単位で届くため、10 秒分は分割ファイル 2 個弱の余裕になり、
    /// 外回線の多少の揺れでは止まりにくい。代わりに、回線が大きく
    /// 揺れたときは以前より止まりやすくなる (止まりが目立つようなら、
    /// 15 秒分へ戻す余地がある)。
    /// なお、録画の HLS では、この値は読み解き側 (adaptive) に
    /// 届かず、先読みの量はそちらの既定 (30秒分) で決まることが
    /// VLCKit 4 の点検で分かっている。adaptive 側の指定
    /// (:adaptive-maxbuffer) へ機械的に置き換えると、既定より
    /// 先読みが減る方向になるため行わない。この値は、HLS 以外の
    /// 流れで効く分として残す。
    private static let vlcRecordedNetworkCaching = 10000
    private var keepAliveTimer: Timer?
    /// セッション維持の合図の、最初の1回用のタイマー。開始直後はまだ
    /// セッションができていない (合図が無効になる) ため、少し置いて
    /// から送り、その後は繰り返し用に切り替える。
    private var keepAliveFirstTimer: Timer?
    /// 合図の最初の遅れと繰り返しの間隔、失敗が何回続いたらセッションが
    /// 切れたとみなすか。間隔はサーバー側の持ち時間 (約10秒) の半分に
    /// し、1回の失敗や遅れがあっても次が持ち時間のうちに届くように
    /// している。
    private static let keepAliveFirstDelay: TimeInterval = 3
    private static let keepAliveInterval: TimeInterval = 5
    private static let keepAliveFailureLimit = 3
    /// 合図が続けて失敗した回数。成功したら 0 に戻す。
    private var keepAliveConsecutiveFailures = 0
    /// この開始で、切れたセッションの作り直しを既に試したかどうか。
    /// 作り直しは1回まで (直らない状態で作り直し続けないため)。
    private var keepAliveRecoveryAttempted = false
    /// 作り直しても直らなかったことを、既に知らせたかどうか。
    private var keepAliveDeadNotified = false
    /// 利用者の意図として再生中かどうか (再生・停止の集約口で更新する)。
    /// セッションを作り直すときに、止めていたものを勝手に再生し
    /// 始めないために使う。
    private var playbackIntentPlaying = true
    /// この開始で、再生が実際に始まったかどうか。始まる前の移動
    /// (シーク) は再生部品へ送っても届かないため、その判定に使う。
    private var playbackDidStart = false
    /// 再生が始まる前に利用者が指定した移動先。控えておき、再生が
    /// 始まったときに反映する。開始位置の復元 (受け皿・補正) より
    /// 優先する。
    private var pendingPreStartSeek: Double?
    /// 移動 (シーク) が確定したあと、再生部品の位置が飛び先へ移るまでの
    /// 間、表示だけを飛び先に合わせるための控え。とくに H.265 (VLC)
    /// では飛び先の用意に時間がかかることがあり、その間ずっと古い
    /// 位置・停止した見た目のままだと、固まったように見えてしまう
    /// (実機の画面録画で、離したあと約8秒間、元の位置のまま止まって
    /// 見えた)。再生部品の位置が飛び先へ近づくか、一定時間たったら解く。
    private var seekDisplayTarget: Double?
    private var seekDisplayDeadline: Date?
    /// 表示を飛び先に合わせておく上限の時間 (秒)。飛び先の用意が
    /// これより長くかかる場合は、実位置の表示に戻す。
    private static let seekDisplayTimeout: TimeInterval = 20
    private var sessionID = UUID().uuidString
    /// 再生を始めるときに決めた回線の区分。この再生の間は固定する
    /// (途中で回線が変わっても画質は変えない)。ただし、再生画面での
    /// 手動切り替え (モバイル回線向け画質) のときだけ、その場で変える。
    private var profile: PlaybackProfile
    private var quality: String
    /// 画質の切り替えが完了した時点で設定へ書き戻すための控え。
    /// 切り替え開始時点でも書き戻すが (本番 Web 版の追加の直しに合わせた)、
    /// 完了時点の書き戻しはこの控えを使って、再生が再開したタイミングで行う。
    private var pendingQualityWriteBack: String?
    private var qualityBeforeAudioOnly: String?
    private var audioOnly = false
    private var isScrubbing = false
    private var wasPlayingBeforeScrub = false
    /// CM自動スキップの判定用。前回の時刻チェックで見た再生位置。
    /// 「CM 区間の開始を跨いだ瞬間」だけを拾うため、シークしたときは
    /// 移動先の位置で上書きする (区間の真ん中へ移った直後は発動させない)。
    private var lastObservedPosition: Double = 0
    /// 視聴進捗の報告用。サーバーへ報告できた位置と、最後に報告を
    /// 試みた位置・時刻を分けて持つ。失敗した報告を「報告済み」に
    /// してしまうと、その位置が二度と送られなくなるため。
    private var lastReportedPosition: Double = -1
    private var lastReportAttemptPosition: Double = -1
    private var lastReportedAt: TimeInterval = 0
    /// まだ送れていない到達最大位置。報告が失敗した位置はここに残し、
    /// 巻き戻して見直しても、到達した最大位置が後の報告や画面を
    /// 離れるときの最後の報告で送られるようにする。
    private var maxUnreportedPosition: Double = -1
    /// 共通の視聴履歴 (利用者設定の watched_history) への書き戻し用。
    /// 再生を始めた時刻 (履歴への登録は30秒後、Web 版と同じ)、
    /// 最後に書き戻した時刻、書き戻し中かどうか、登録用のタイマー。
    private var playbackOpenedAt: TimeInterval = 0
    private var lastHistorySyncAt: TimeInterval = 0
    private var historySyncInFlight = false
    private var historyRegistrationTimer: Timer?
    /// 視聴履歴の書き戻しの世代。画面を離れるときの最後の保存で進め、
    /// まだ送られていない古い定期保存を無効にする (古い位置が最後の
    /// 位置を上書きしないため)。
    private var historySyncEpoch = 0
    /// 録画中かどうか (開いた時点の値から、録画の完了に合わせて更新する)。
    /// 番組の控えは開いた時点のまま変わらないため、履歴の書き戻しや
    /// ボタンの表示はこちらで判定する。
    private var recordingInProgress = false
    /// 再生の世代。画面を離れるたびに進め、離れる前に始めた非同期の
    /// 処理が、戻ってきた後や別の再生へ影響しないようにする。
    private var playbackGeneration = 0
    /// 「再生が終わった」出来事の通し番号。終わった直後に次の話を
    /// 取りに行っている間、利用者が巻き戻して再生を再開したり、
    /// 別の話へ移ったりしたら、その出来事は古くなる。取りに行く前に
    /// 控えた番号と応答時の番号が食い違っていたら、自動再生の
    /// 数え下げは始めない。
    private var playbackEndEventID = 0
    /// 前の話・次の話への移動が進んでいるかどうか (連打で複数の
    /// 再生画面が積まれないようにする)。
    private var isNavigatingToEpisode = false
    /// 画面を離れる処理が済んだかどうか。開始位置の取得 (非同期) が
    /// 離れた後に返ってきた場合、再生を始め直さないための印。
    private var didLeaveScreen = false
    /// 再生開始の通し番号。開始のたびに進める。並行して確かめている
    /// 続きの位置が返ってきたとき、別の開始に切り替わっていたら
    /// その確認は古いものとして移らないために使う。
    private var startPlaybackCount = 0
    /// 中継の用意ができずに開始できなかったときの開始位置の控え。
    /// 再生ボタンで始め直すときに使う (開始できたら消す)。
    private var pendingRelayRetryPosition: Double?
    /// 中継の URL の解決 (非同期) を待っている間かどうか。
    private var startResolutionInFlight = false
    /// 開始の用意を待つ間に、止める操作があったかどうか。画質の
    /// 切り替えなどは「開始してから止める」順で書かれているため、
    /// 開始が非同期になると、止める操作が仕組みの用意より先に来る
    /// ことがある。その場合は印を残し、開始の締めで再生を始めず、
    /// 止めたままにするために使う。
    private var pendingStartPause = false
    /// 開始の用意を待っている間の知らせ文。
    private static let startLoadingMessage = "読み込んでいます…"
    /// fMP4 経路 (H.265 を標準の再生部品で再生する経路) の開始の控え。
    /// 開始に失敗したときの受け皿 (少し待ってからの取り直しと、従来の
    /// VLC 経路への落ち方) に使う。初期化ファイルの行を確認して fMP4 で
    /// 始めたときだけ置き、新しい開始のたびに消す。
    private struct FMP4StartContext {
        /// 合図 (segment_format=fmp4) つきのプレイリストの URL (取り直し用)。
        let fmp4URL: URL
        /// 合図なしのプレイリストの URL (従来の VLC 経路への落ち方用)。
        let fallbackURL: URL
        /// 開始位置 (秒)。
        let seconds: Double
        /// この開始の通し番号。別の開始に切り替わっていたら、控えは
        /// 古いものとして扱わない。
        let startCount: Int
        /// 取り直しを既に使ったかどうか (取り直しは1回だけ)。
        var retried: Bool
    }
    private var fmp4StartContext: FMP4StartContext?
    /// fMP4 の開始失敗のあと、少し待ってから取り直すための予約。
    /// 予約はタイマーだけなので、待っている間も画面の操作は止まらない。
    private var fmp4RetryWorkItem: DispatchWorkItem?
    /// 取り直しまでの待ち時間 (秒)。続きの位置の区切りの用意には、
    /// サーバー側で数秒かかる実測があるため、用意が間に合う程度の
    /// 間を置く。
    private static let fmp4RetryDelay: TimeInterval = 3
    /// fMP4 経路のこの試みで、再生位置が開始位置から実際に進んだか
    /// どうか。「再生が始まった」ことの判定を、再生状態が「再生中」に
    /// なることで行うと、最初の区切りが届いた時点で状態だけ先に
    /// 「再生中」になり、位置が進まないまま項目が失敗する形では
    /// 受け皿の入口で弾かれてしまう (実機で確認済み)。そのため、
    /// 位置が意味のある幅だけ進んだことをもって「始まった」とし、
    /// 開始失敗の受け皿の条件にはこちらの印を使う。
    private var fmp4PlaybackProgressed = false
    /// fMP4 経路のこの試みの開始位置 (秒)。進み具合の判定の基準。
    /// 取り直しのたびに、その試みの開始位置で置き直す。
    private var fmp4AttemptStartPosition: Double = 0
    /// 「始まった」とみなす進み幅 (秒)。この幅を超えるまでは開始の
    /// 失敗として受け皿の対象にし、超えたあとの失敗 (視聴の途中で
    /// 止まる形) は今までどおり対象外にする。
    private static let fmp4ProgressThreshold: TimeInterval = 2
    /// fMP4 経路の開始の見張り。開始からしばらくたっても位置が
    /// 進んでいなければ、項目が失敗扱いになっていなくても受け皿へ
    /// つなぐ (固まったまま失敗表示も出ない形への備え)。
    private var fmp4StartWatchdog: Timer?
    /// 開始の見張りが働くまでの時間 (秒)。サーバー側の用意 (位置の
    /// 解決と詰め替え) に数秒かかる実測があるため、通常の開始では
    /// 働かない程度の余裕を持たせる。
    private static let fmp4StartWatchdogDelay: TimeInterval = 12
    /// 通常画質 (AVPlayer で TS の HLS を受ける) 経路の開始の見張り。
    /// この経路は、開始の締めで再生を1回指示するだけで、開始を
    /// 見張る仕組みが無かった。再生部品が最初の読み込みで
    /// 「再生待ち」のまま固まると (サーバー側の区切りの用意に
    /// 数秒かかる環境で起きる)、位置の定期観測も時刻が進まない
    /// ため回らず、途中の止まりへの見張り (updateStallRecovery)
    /// も「始まった」印が条件で働かないため、利用者が再生を
    /// 押し直すまで始まらなかった。fMP4 経路と VLC 経路には
    /// 実時間の見張りがあるため、同じ固まり方をしても自動で
    /// 立ち直る (実機でも、通信節約オンでは自動で再生される
    /// ことが確認されている)。こちらにも実時間の見張りを置き、
    /// 位置が進んでいなければ再生の指示を出し直す。
    private var avStartWatchdog: Timer?
    /// この試みの開始位置 (秒)。進み具合の判定の基準で、
    /// 開始前の移動や確定した続き位置への補正で置き直す
    /// (fMP4 経路の fmp4AttemptStartPosition と同じ考え方)。
    private var avStartAttemptPosition: Double = 0
    /// 再生の指示を出し直した回数 (出し直しは上限まで)。
    private var avStartKickCount = 0
    /// 見張りの間隔 (秒)。最初の区切りの用意にかかる数秒を
    /// 見込んだ値で、通常の開始では働かない。
    private static let avStartWatchdogDelay: TimeInterval = 5
    /// 再生の指示の出し直しの上限。超えたら失敗として知らせる。
    private static let avStartMaxKicks = 3
    /// 「始まった」とみなす進み幅 (秒)。
    private static let avStartProgressThreshold: TimeInterval = 0.5
    /// 診断の記録用: AVPlayer 経路の再生の世代番号。
    private var avDiagnosticsGeneration = 0
    /// 開始の後に、利用者が自分で位置を動かしたかどうか。動かして
    /// いたら、遅れて返ってきた続きの位置の確認では移らない。
    private var userSeekedSinceStart = false
    /// 画面を離れるときに控えた再生位置と、再生中だったかどうか。
    /// 次の話などへ進んでから戻ってきたとき、片付け済みの再生を
    /// 同じ位置から作り直すために使う。
    private var positionBeforeLeave: Double = 0
    private var wasPlayingBeforeLeave = true

    private let videoContainer = UIView()
    /// 映像の描画先。操作類の重ね物と兄弟にし、タップの受け口を映像だけに分ける。
    private let surfaceView = UIView()
    // MARK: 全画面 (再生画面の中の状態)
    /// 全画面表示中かどうか。全画面は別の画面へ移らず、この画面のまま
    /// 向きとレイアウトを切り替えて行う (映像の枠も、コメント・字幕・
    /// 波形の重ね物も、置き場所を変えない)。
    private var isFullscreen = false
    /// 全画面のスワイプ (通常表示で上へ引くと全画面、全画面で
    /// 下へ引くと戻る)。判定は、引く距離の境目 (48pt) か、速い
    /// 弾き (550pt/秒以上) のどちらかで決まる。
    private let fullscreenSwipePan = UIPanGestureRecognizer()
    /// 入る側で、映像の高さを指に付いて動かしている間は true
    /// (高さの自動計算を止める)。
    private var fullscreenSwipeDriving = false
    /// 境目を越えて全画面への切り替えを始めたら true (その後の
    /// 指の動きは受けない)。
    private var fullscreenSwipeCommitted = false
    /// 引っ張り始めの映像の高さ (戻すときの基準)。
    private var fullscreenSwipeStartHeight: CGFloat = 0
    /// 切り替わりが決まる引く距離 (pt)。行きも戻りも同じ。
    /// YouTube は短い引きでも入るため小さく取る (以前は 140pt で、
    /// 実機で「難しすぎる」と報告があった)。
    private let fullscreenSwipeThreshold: CGFloat = 48
    /// 速い弾きで切り替わりが決まる速さ (pt/秒)。引く距離が
    /// 境目未満でも、この速さ以上で弾けば切り替える。
    private let fullscreenSwipeFlickVelocity: CGFloat = 550
    /// 弾きで切り替えるときに要る、その向きへの最小の引く距離
    /// (pt)。ほんの少し触れただけでは切り替わらないための歯止め。
    private let fullscreenSwipeFlickMinDistance: CGFloat = 12
    /// 終える側で映像が縮む見た目の進み具合の基準 (pt)。判定の
    /// 境目とは別で、以前の進み方 (280pt で半分まで縮む) を保つ。
    private let fullscreenSwipeShrinkDistance: CGFloat = 280
    /// 通常表示で映像の入れ物を画面の上端 (安全領域) へ固定する決まり。
    /// 全画面へ移るときに外し、画面いっぱいの決まりへ切り替える。
    private var videoContainerTopConstraint: NSLayoutConstraint?
    /// 全画面で映像の入れ物を画面いっぱいに広げる決まり (通常は無効)。
    private var videoContainerFullscreenConstraints: [NSLayoutConstraint] = []
    /// 全画面の上部帯 (グラデーション + 終了ボタン + 番組名)。
    /// 全画面のときだけ出す。
    private let fsTopGradient = GradientView(direction: .top)
    private let fsTopBar = UIStackView()
    private let fsTitleLabel = UILabel()
    private let fsExitButton = RippleButton()
    /// 小さい窓へ移る「⌄」ボタン。上の帯 (ナビゲーションバー) を
    /// 外したため、映像の左上に重ねて出す。操作帯と一緒に
    /// 透明度で出し入れする (applyControlsVisibility)。
    private let minimizeOverlayButton = UIButton(type: .system)
    /// 映像の右上に重ねて出す時計 (時:分:秒のみ)。出す範囲は端末の
    /// 設定「再生画面の時計を表示する範囲」で決まる。同期設定の
    /// 「元の放送時刻を再生位置に合わせて表示」がオンのときだけ、
    /// 現在時刻ではなく放送時の時刻 (録画開始時刻+再生位置) を出す。
    /// 切り替えは設定側が担い、時計自体はタップを受けない。
    /// 出し入れは操作帯と一緒に透明度で行い、映像の左上の「⌄」と
    /// そろえる (applyControlsVisibility)。
    private let clockLabel = UILabel()
    private var clockTimer: Timer?
    /// 映像の右下に重ねる全画面ボタン (Web 版と同じ置き場所のアイコン)。
    /// 全画面の間は、元へ戻すアイコンに変える。
    private let fullscreenEnterButton = RippleButton()
    /// 全画面のまま画面を離れたとき (全画面では戻るボタンが出ないため
    /// スワイプで戻る場合がある) に、向きを戻す要求を出す先の控え。
    private weak var fullscreenWindowScene: UIWindowScene?
    /// 映像の下辺に重ねる操作帯 (グラデーション + 操作類)。
    private let bottomGradient = GradientView(direction: .bottom)
    /// 操作類の入れ物。グラデーションと一緒に透明度で出し入れする。
    private let controlsContainer = UIView()
    /// 映像の真ん中に置く操作の並び (前の場面へ・再生/一時停止・
    /// 次の場面へ)。秒数の移動は映像のダブルタップで行うため、
    /// ここには置かない。下の帯とは別に、操作帯と一緒に透明度で
    /// 出し入れする。
    private let centerTransport = UIStackView()
    // 操作ボタンはすべて共通部品の波紋つきボタン (押したときの反応)。
    private let playPauseButton = RippleButton()
    /// 映像のダブルタップ (左半分で戻し、右半分で送りのシーク)。
    private let videoDoubleTapGesture = UITapGestureRecognizer()
    /// 映像の長押し (再生中だけ、押している間は2倍速にする。
    /// YouTube と同じ形)。
    private let videoLongPressGesture = UILongPressGestureRecognizer()
    /// 長押しの2倍速が効いている間は true。離したら長押し前の
    /// 速度 (保存値) へ戻す。一時的な速度なので、保存値そのものは
    /// 書き換えない。
    private var holdSpeedActive = false
    /// 長押しを始めた時点の保存速度 (戻す先の控え)。
    private var rateBeforeHold: Double?
    /// 「2倍速」の表示 (映像の上部中央に出す小さな囲み。
    /// 操作は受けない)。
    private let holdSpeedIndicator = UIView()
    private let holdSpeedLabel = UILabel()
    /// ダブルタップシークの量の表示 (タップした側に出して、
    /// 短時間で消える。操作は受けない)。
    private let seekIndicatorBackView = UIView()
    private let seekIndicatorForwardView = UIView()
    private let seekIndicatorBackLabel = UILabel()
    private let seekIndicatorForwardLabel = UILabel()
    /// ダブルタップシークの積み上げの控え。短い間隔で同じ向きへ
    /// 続けると、移動量が積み上がる (YouTube と同じ)。
    private var doubleTapSeekDirection = 0
    private var doubleTapSeekTarget: Double?
    private var doubleTapSeekAccumulated: Double = 0
    private var doubleTapSeekLastAt: Date?
    private let prevChapterButton = RippleButton()
    private let nextChapterButton = RippleButton()
    private let seekSlider = PlayerSeekSlider()
    private let bandView = CMSectionBandView()
    /// 細いシークバーの入れ物 (高さ 24pt が当たり判定で、
    /// トラックはその中央の 4pt)。置き場所は本家の組み方で、
    /// 縦向き・全画面でないときは映像の一番下端、全画面では
    /// 操作帯より上 (底から 54pt)。操作帯と一緒に透明度で
    /// 出し入れする。
    private let seekBarContainer = UIView()
    /// 操作帯の設定ボタン (歯車)。再生中の設定パネルを開く。
    private let settingsButton = RippleButton()
    /// 操作帯の再起動ボタン。本家と同じく、右側のボタンの並びの
    /// 一番左に置く。働きは設定パネルの「プレイヤーを再起動」と同じ。
    private let restartButton = RippleButton()
    /// 操作帯の撮影ボタン (カメラ)。フォークと同じく、操作の並びの
    /// 先頭に置く。撮影の本体は VideoCaptureController。
    private let captureButton = RippleButton()
    private let captureController = VideoCaptureController()
    /// キャプチャページの「この場面から再生」で指定された開始位置。
    /// ある場合は、履歴の続き再生より優先してこの位置から始める。
    private let requestedStartPosition: Double?
    /// 操作帯のグラデーションの高さの決まり (操作帯 + シークバー)。
    private var gradientHeightConstraint: NSLayoutConstraint?
    // MARK: 再生中の設定パネル
    /// 再生中の設定を集めたパネル。縦向きの通常画面では画面の下に
    /// 寄せて重ね (後ろは暗い覆いで薄暗くし、映像は上に出たまま)、
    /// 横向きの通常画面では映像の下に固定 (映像は覆わない)、
    /// 全画面では映像へ重ねて出す。開いている間も再生は背後で続く。
    private let settingsPanel = PlayerSettingsPanelView()
    private var settingsPanelOpen = false
    /// 通常画面で映像の下へ固定する決まり、全画面で映像へ重ねる
    /// 決まり、縦向きで下に寄せて重ねる決まり。画面の形に合わせて
    /// 入れ替える。
    private var settingsPanelDockedConstraints: [NSLayoutConstraint] = []
    private var settingsPanelOverlayConstraints: [NSLayoutConstraint] = []
    /// 縦向きの通常画面で、画面の下に寄せて重ねる決まり (本家の
    /// スマホ縦の形)。高さは中身に合わせ、上限は画面の 55%。
    private var settingsPanelBottomConstraints: [NSLayoutConstraint] = []
    /// 下に寄せる出し方でのパネルの高さ (中身に合わせ、上限は
    /// 画面の 55%)。
    private var settingsPanelBottomHeightConstraint: NSLayoutConstraint?
    /// 縦向きで設定を開いたときに、後ろの画面を薄暗くする覆い
    /// (本家の設定カバーと同じ、黒の半透明)。押すと設定を閉じる。
    /// 他の置き方では出さない。
    private let settingsCoverView = UIView()
    // MARK: 再生速度のカード
    /// 再生速度を選ぶカードの覆い (画面全体。押すと閉じる)。
    /// カード自体は、この覆いの下端に寄せて置く (YouTube と
    /// 同じ形。全画面の横向きでも、下から出るカードにする)。
    private let rateCardOverlay = UIView()
    private let rateCard = UIView()
    /// カード中央の現在の倍率の表示 (例: 1.00x)。
    private let rateCardValueLabel = UILabel()
    /// カードのスライダー (範囲と刻みは SettingsStore の決まり)。
    private let rateCardSlider = UISlider()
    /// カード下段のプリセットのボタン (並びは
    /// SettingsStore.playbackRatePresets と同じ順)。
    private var ratePresetButtons: [UIButton] = []
    /// カードの後ろの薄暗い部分 (押すと閉じる)。
    private let rateCardDimView = UIView()
    private var rateCardVisible = false
    /// カードの用意が済んでいるかどうか (用意は初めて開くとき)。
    private var rateCardBuilt = false
    // MARK: 音声モードのパネル
    /// 音声モードのパネル (YouTube の外出先と同じ形)。映像の
    /// 領域の下に出て、引き上げると画面の上まで出て「完全な
    /// 音声モード」になる。中身は音楽プレイヤーの形で、大きな
    /// サムネイル (上げた状態のときだけパネルの中に出す)、
    /// 番組情報、シークバー、大きな操作 (前の話・−秒数・
    /// 再生/一時停止・＋秒数・次の話)、下段の補助の操作
    /// (映像と音声の切り替え・再生速度) を置く。形の軸は
    /// 1つだけで、上げた形 (サムネイル) = 音声のみ、下げた形
    /// = 映像あり。上げ下げの操作 (下段のボタン・頭のタップ・
    /// スワイプ) はすべて形の切り替えとして扱い、パネルの
    /// 高さだけが音声のみの状態とずれる組み合わせは作らない。
    /// 形の切り替えでは、音声のみの扱いに従って画質が
    /// 切り替わり、再生は位置を引き継いで作り直される。
    private let audioPanel = UIView()
    /// パネルの頭 (つまみと閉じるボタン)。ここのドラッグと
    /// タップで、形の切り替えをする。
    private let audioPanelHeaderView = UIView()
    private let audioPanelCloseButton = UIButton(type: .system)
    /// パネルの中身のスクロール (背の低い横向きでも、下段の
    /// 操作まで届くようにするため)。
    private let audioScrollView = UIScrollView()
    private let audioContentView = UIView()
    /// パネルの中の大きなサムネイルの枠 (上げた状態のとき
    /// だけ出す。下げた状態では上の領域のサムネイルが担う)。
    private let audioThumbnailBox = UIView()
    private let audioThumbnailView = UIImageView()
    /// サムネイルが無いときの代わりの絵 (音符)。
    private let audioThumbnailPlaceholder = UIImageView()
    /// 上の領域 (映像の場所) に出す大きなサムネイル。音声のみで
    /// パネルを下げた状態のときに、映像の代わりに出す。
    private let audioAreaThumbnailView = UIImageView()
    private let audioAreaThumbnailPlaceholder = UIImageView()
    private let audioTitleLabel = UILabel()
    private let audioMetaLabel = UILabel()
    private let audioSeekSlider = UISlider()
    private let audioCurrentTimeLabel = UILabel()
    private let audioDurationTimeLabel = UILabel()
    private let audioPlayPauseButton = RippleButton()
    private let audioSkipBackButton = RippleButton()
    private let audioSkipForwardButton = RippleButton()
    private let audioSkipBackSecondsLabel = UILabel()
    private let audioSkipForwardSecondsLabel = UILabel()
    private let audioPrevEpisodeButton = RippleButton()
    private let audioNextEpisodeButton = RippleButton()
    /// 下段の「映像と音声の切り替え」ボタン (文は形で替わる)。
    private let audioFormToggleButton = UIButton(type: .system)
    /// 下段の「再生速度」ボタン (現在の倍率を文に含める)。
    private let audioRateButton = UIButton(type: .system)
    /// シークバーと時刻表示の入れ物 (上げた形での置き場所の
    /// 計算で、位置を測るために持つ)。
    private let audioSeekBox = UIView()
    /// パネルの中身の縦並び (上げた形での置き場所の計算で、
    /// 高さを測るために持つ)。
    private let audioPanelStack = UIStackView()
    /// 番組情報とシークバーの間の空き。広げて、操作のまとまりを
    /// 下へ寄せる (置き場所の決め方は updateAudioPanelSpacers)。
    private let audioInfoSpacer = UIView()
    private var audioInfoSpacerHeight: NSLayoutConstraint?
    /// シークバーと操作の並びの間の空き。並びの画面上の高さを
    /// 物差しに合わせるために広げる。
    private let audioTransportSpacer = UIView()
    private var audioTransportSpacerHeight: NSLayoutConstraint?
    /// 操作の並びと下段のボタンの間の空き。残りの空きをここへ
    /// 入れて、下段をパネルの下端近くに置く。
    private let audioBottomSpacer = UIView()
    private var audioBottomSpacerHeight: NSLayoutConstraint?
    /// 操作の並びの入れ物 (置き場所の計算で、位置を測るために持つ)。
    private let audioTransportContainer = UIView()
    /// 音声モードのパネルの用意が済んでいるかどうか
    /// (用意はパネルを初めて開くときにだけ行う)。
    private var audioPanelBuilt = false
    /// 音声モードのパネルが開いているかどうかと、上げた状態
    /// (完全な音声モード) かどうか。開閉は openAudioPanel /
    /// closeAudioPanel に一本化する。上げた状態は音声のみと
    /// 常に一致する (形の軸は1つ)。単独で切り替えず、
    /// setAudioForm で音声のみと一緒に動かす。
    private var audioPanelOpen = false
    private var audioPanelRaised = false
    /// パネルの上端の決まり (画面の上端からの距離で制御する)。
    private var audioPanelTopConstraint: NSLayoutConstraint?
    /// パネルをドラッグしているかどうか (ドラッグ中は配置の
    /// 同期で上書きしない)。
    private var audioPanelDragging = false
    /// ドラッグを始めたときのパネルの上端の位置。
    private var audioPanelDragBaseTop: CGFloat = 0
    /// パネルのドラッグ。頭用は常時受け、中身用はスクロール
    /// との取り合いを判定してから受ける。
    private let audioPanelHeaderPan = UIPanGestureRecognizer()
    private let audioPanelBodyPan = UIPanGestureRecognizer()
    /// 固定の出し方でのパネルの高さ (閉じている間は 0)。
    private var settingsPanelDockedHeightConstraint: NSLayoutConstraint?
    /// 重ねの出し方でのパネルの高さ (中身に合わせ、上限は画面の 80%)。
    private var settingsPanelOverlayHeightConstraint: NSLayoutConstraint?
    /// 重ねの出し方 (全画面では中央のカード) でのパネルの幅。
    /// 画面の幅に合わせて置き直しのときに決める。
    private var settingsPanelOverlayWidthConstraint: NSLayoutConstraint?
    /// 情報欄の上端の決まり。固定の出し方では設定パネルの下端に付け、
    /// 下寄せと全画面では映像の下端に付ける (設定が情報欄を
    /// 押し下げないように)。
    private var infoTopPanelConstraints: [NSLayoutConstraint] = []
    private var infoTopVideoConstraints: [NSLayoutConstraint] = []
    /// いま有効な通常画面の置き方が下寄せかどうか。回転で画面の
    /// 縦横が替わったときに、置き直しが要るかどうかの判定に使う。
    private var settingsPanelBottomApplied = false
    /// L字画面のクロップの調整パネル。設定パネルと同じ場所へ重ねて
    /// 出し、枠も設定パネル側の決まりに合わせる (下寄せのときも
    /// 同じ枠に重なって付いてくる)。
    private let cropPanel = LShapedScreenCropPanelView()
    private var cropPanelOpen = false
    /// コメント (ニコニコ実況の過去ログ) を映像の上に流す重ね物。
    /// 映像の入れ物の中に置いたまま動かさず、全画面でも同じ場所で
    /// 流れ続ける。
    private let commentOverlay = JikkyoCommentOverlayView()
    /// コメント表示のオン/オフ (操作帯の中。Web 版プレイヤーの操作帯にある
    /// コメント表示の切り替えと同じ置き場所)。
    private let commentButton = RippleButton()
    /// 取得できたコメントの件数。取れなかったときは nil で、
    /// 情報欄の「コメント数:」の行は出さない。
    private var commentCount: Int?
    // MARK: 字幕
    /// 字幕の本体 (包みの蓄え・文字化・描画)。包みの入り口は経路ごとに
    /// 違うが、蓄えた後の扱いは共通 (AribCaption.swift)。
    private let captionEngine = CaptionDisplayEngine()
    /// 字幕の重ね物。映像の枠 (surfaceView) の中に入れる。
    /// 全画面でも置き場所は変えず、枠が広がるのに合わせて広がる。
    private let captionOverlayView = CaptionOverlayView()
    /// 字幕表示のオン/オフ (操作帯の中。Web 版プレイヤーの操作帯にある
    /// 字幕の切り替えと同じ置き場所で、コメント切り替えの隣に置く)。
    private let captionButton = RippleButton()
    /// AVPlayer 経路で、字幕データ (時刻つきデータ) の受け取り口。
    private var captionMetadataOutput: AVPlayerItemMetadataOutput?
    // MARK: シーク中のプレビュー (Web 版プレイヤーのシークバー上のプレビューと同じ仕組み)
    /// サーバーが用意するタイル画像 (サムネイルを並べた1枚絵) を切り出して出す。
    /// 映像の再生の仕組み (AVPlayer / VLCKit) には寄らないため、どちらの経路でも
    /// 同じように出せる。絵はシークを始めたときに初めて取りに行き、
    /// 切り出しはタイルが切り替わったときだけ行う (再生そのものには触れない)。
    private let seekPreviewView = UIView()
    private let seekPreviewImageView = UIImageView()
    private let seekPreviewTimeLabel = UILabel()
    /// プレビューの横位置 (映像の枠の中央からのずれ)。指の位置に合わせて動かす。
    private var seekPreviewCenterConstraint: NSLayoutConstraint?
    /// タイル画像の読み込み状態。
    private enum SpriteLoadState {
        case idle, loading, loaded, failed
    }
    private var spriteLoadState: SpriteLoadState = .idle
    /// 読み込んだタイル画像一式。切り出しの材料に CGImage も持つ。
    private var spriteImage: UIImage?
    private var spriteCGImage: CGImage?
    /// いまプレビューに出しているタイルの番号。切り替わったときだけ切り出し直す。
    private var seekPreviewTileIndex = -1
    // MARK: 情報欄のパネルとコメント一覧 (YouTube の再生画面の形)
    /// 情報欄のパネル (本家と同じ4つ: 番組情報 / シリーズ / コメント /
    /// Twitter)。値は利用者設定の保存名 (video_panel_active_tab) と同じ。
    /// 以前は画面下部のタブで切り替えていたが、YouTube の再生画面の
    /// 形に合わせ、番組情報は映像の下にそのまま並べ、他はカードを
    /// 押して下からせり上がるシートで開く作りに変えた。
    private enum InfoTab: String {
        case info = "RecordedProgram"
        case series = "Series"
        case comment = "Comment"
        case twitter = "Twitter"
    }
    /// この画面に実物があるタブ (本家の並び順どおり)。
    private var availableInfoTabs: [InfoTab] { [.info, .series, .comment, .twitter] }
    /// 選択中のパネル。開いたときの既定は、設定の「全般」にある
    /// 「ビデオをみるときにデフォルトで表示されるパネルのタブ」の値。
    /// 番組情報以外が選ばれているときは、そのパネルのシートが
    /// 開いている (開き方は applyInfoTab が担う)。
    private var selectedInfoTab: InfoTab =
        InfoTab(rawValue: SyncedSettingsStore.shared.current.videoPanelActiveTab) ?? .info
    /// いまシートで開いているパネル (無ければ nil)。シートを
    /// 閉じたら番組情報に戻る。
    private var openPanel: InfoTab?
    /// 開いた直後に、既定のパネルのシートを一度だけ自動で開いたか。
    private var didOpenInitialPanel = false
    /// 操作のカプセル行 (横スクロール)。中身は従来の操作ボタン一式。
    private let actionScrollView = UIScrollView()
    private let actionButtonStack = UIStackView()
    /// パネルの入り口のカード (1枚を横スワイプで切り替える。
    /// PanelCardCarouselView)。中身はコメント (件数と先頭の
    /// コメント)・シリーズ・Twitter で、並びと出し分けはパネルを
    /// 開いた後の横スワイプ切替と同じ。
    private let panelCarousel = PanelCardCarouselView()
    /// パネルの入れ物 (映像の下の領域に、番組情報と切り替えて出す)。
    /// シートとしての提示はやめた (PlayerPanelContainerView の頭書き
    /// 参照)。普段は隠れている。
    private let panelContainer = PlayerPanelContainerView()
    /// 説明のパネルが入れ物に出ているかどうか (タブのパネルとは
    /// 別に数える)。
    private var descriptionPanelOpen = false
    /// コメント一覧の表。コメントのシートの中に敷く。
    private let commentTableView = UITableView(frame: .zero, style: .plain)
    private let commentEmptyLabel = UILabel()
    /// シリーズパネルの中身。同じシリーズの録画を、録画一覧と同じ
    /// カード (VideoCell) で並べる表と、状態を伝える文字を重ねる入れ物。
    /// 本家のシリーズタブは「鋭意実装中…」の仮置きだが、アプリは
    /// サーバーのシリーズ情報から実物の一覧を出す。
    private let seriesContainer = UIView()
    private let seriesTableView = UITableView(frame: .zero, style: .plain)
    private let seriesStatusLabel = UILabel()
    /// シリーズの録画一式 (放送日時の昇順)。
    private var seriesPrograms: [RecordedProgram] = []
    /// 取得したシリーズの ID と題名。シリーズタブの先頭に置く、
    /// シリーズの詳細への入口の行に使う。
    private var seriesTabSeriesID: Int?
    private var seriesTabSeriesTitle: String?
    /// シリーズ取得の状態。空表示の文を出し分けるために持つ。
    private enum SeriesLoadState {
        case idle
        case loading
        case loaded
        case noSeries
        case failed
    }
    private var seriesLoadState: SeriesLoadState = .idle
    /// シリーズ一覧のサムネイルの控え (この画面の中だけで使う)。
    private var seriesThumbnailCache: [Int: UIImage] = [:]
    private var seriesThumbnailLoading: Set<Int> = []
    /// 情報欄の一番下に置く「次に観る」の欄 (YouTube のおすすめ欄の
    /// 位置づけ)。中身は同じシリーズの他の回と、未視聴の最近の録画で、
    /// どちらも無ければ欄ごと出さない。パネルの切り替えとは独立に、
    /// 番組情報の並びの末尾に置く。
    private let upNextContainer = UIView()
    private let upNextTableView = UITableView(frame: .zero, style: .plain)
    private var upNextTableHeightConstraint: NSLayoutConstraint?
    /// 「次に観る」の区切り (見出しと録画の並び) の一式。読み込みが
    /// 終わるまでは空で、欄は隠れている。
    private var upNextSections: [(title: String, programs: [RecordedProgram])] = []
    private var upNextLoadStarted = false
    /// Twitter タブの中身 (生放送側と共用の部品)。
    private let twitterPanel = TwitterPanelView()
    /// 取得した過去ログコメント一式 (時刻の昇順)。流れる表示と一覧で共用する。
    private var jikkyoComments: [JikkyoComment] = []
    /// コメント取得の状態。一覧の空表示の文を出し分けるために持つ。
    private enum JikkyoLoadState {
        case loading
        case loaded
        case failed(String)
    }
    private var jikkyoLoadState: JikkyoLoadState = .loading
    /// 一覧が追随しているコメントの番号 (再生位置を過ぎた最後のコメント)。
    private var commentFollowIndex = -1
    /// 利用者が一覧を手でスクロールした最後の時刻。しばらくは追随を止める
    /// (Web 版も手動スクロール中は自動で動かさない)。
    private var commentListManualScrollAt: Date?
    /// 時刻表示 (現在時刻と全体の長さを「現在時刻 / 全体の長さ」の
    /// 1つの文字列で出すラベル。版0.97から)。
    private let playbackTimeLabel = UILabel()
    /// 時刻表示の現在時刻の部分と全体の長さの部分。表示は
    /// refreshTimeDisplay() で1つの文字列へ組み合わせて出す。
    private var timeCurrentText = "0:00"
    private var timeDurationText = "0:00"
    /// 映像の下の情報欄 (Web 版パネルに相当)。中身が長いときはスクロールする。
    private let scrollView = UIScrollView()
    private let infoTitleLabel = UILabel()
    /// 番組名の行。番組名のタップで説明を開く (YouTube の再生画面と
    /// 同じ出し方)。題名の横に印のボタンは置かない (YouTube の実物に
    /// 合わせ、2026-11-29 に下向き印を外した)。
    private let titleRowView = UIStackView()
    /// 番組名が2行に収まらないときに、右端を薄く消すためのマスク
    /// (NEXT の行と同じやり方・同じ度合い)。
    private let titleFadeMask = CAGradientLayer()
    /// 題名のはみ出しを最後に判定したときの、題名の幅。
    private var titleFadeCheckedWidth: CGFloat = -1
    private let logoImageView = UIImageView()
    private let channelLabel = UILabel()
    private let programTimeLabel = UILabel()
    private let statusLabel = UILabel()
    /// 操作の小さなボタン群 (Web 版パネルのボタンの形)。
    /// 波紋つきボタン (共通部品) で、押したときの反応もそろえる。
    /// 画質・モバイル回線向け画質・再生速度・音声のみ再生は、本家と
    /// 同じく設定パネルの中だけに置くため、ここには持たない。
    private let protectButton = RippleButton()
    /// マイリストへの追加・削除ボタン (両版)。状態で文面と印を変える。
    private let mylistButton = RippleButton()
    private let watchedButton = RippleButton()
    private let sleepTimerButton = RippleButton()
    /// ダウンロードのボタン (情報欄のボタン並び)。サーバーに変換の
    /// 口が無いときは出さない。端末内モードではこの画面自体が
    /// ダウンロード済みの再生なので出さない。
    private let downloadButton = RippleButton()
    /// 端末内モードの字幕の材料と、読み込み済みかどうか。
    /// 正は字幕だけの TS から取り出した包み一式 (時刻印つき) で、
    /// 基準になる映像の先頭の時刻印も一緒に持つ。TS として
    /// 読めなかった場合の読み分けとして、JSON 形式の材料も持てる。
    private var offlineCaptionPackets: [TSID3Extractor.Packet] = []
    private var offlineCaptionVideoFirstPTS: Int64?
    private var offlineCaptionCues: [(time: Double, payload: Data)] = []
    private var offlineCaptionsLoaded = false
    /// 字幕の副ファイルの取り直しを試したかどうか (1回だけ試す)。
    private var offlineCaptionBackfillTried = false
    /// 端末内モードで、最後に再生位置を端末内へ書いた時刻 (間引き用)。
    private var lastOfflinePositionSavedAt: TimeInterval = 0
    /// ダウンロードの進み具合でダウンロードボタンを出し直すための観測。
    private let offlineChangeObserver = OfflineChangeObserver()
    // MARK: 拡張版の再生画面まわりの機能 (改造サーバー前提)
    /// 前の話・次の話ボタン。前後が有るかどうかは、開いたあとに単体取得で
    /// 確かめてから出し分ける (一覧の応答には前後の情報が無いため)。
    private let prevEpisodeButton = RippleButton()
    private let nextEpisodeButton = RippleButton()
    /// 場面一覧を開くボタン。場面の画像の材料が無い録画では出さない。
    private let sceneListButton = RippleButton()
    /// いまの再生位置にしおりを足すボタン。
    private let addBookmarkButton = RippleButton()
    /// ダイジェスト再生の切り替え。見どころ区間が取れたときだけ出す。
    private let digestButton = RippleButton()
    /// コメント検索を開くボタン。
    private let commentSearchButton = RippleButton()
    /// 次回の放送を探して予約するボタン。
    private let nextReserveButton = RippleButton()
    /// シリーズ予約 (キーワード自動予約の条件) を作るボタン。
    private let seriesReserveButton = RippleButton()
    /// 次回予約・シリーズ予約の実行中フラグ (二重実行の防止)。
    private var isReservingNext = false
    private var isCreatingSeries = false
    /// この番組のシリーズ予約の条件 (特定できた場合だけ持つ)。
    /// ある間はボタンを「シリーズ予約を削除」に出し分ける。
    private var seriesCondition: ReservationCondition?
    /// シリーズ予約の削除中フラグ (二重実行の防止)。
    private var isDeletingSeries = false
    /// ジャンルの印の並び (Web 版パネルの genre-container に相当)。材料が無いときは隠す。
    private let genreFlowView = ChipFlowView()
    /// おやすみタイマーの状態 (Web 版 SleepTimerManager の写し)。
    /// 押すたびに オフ → 15分 → 30分 → 60分 → 番組の終わりで停止 → オフ と巡る。
    private enum SleepTimerMode {
        case off
        case minutes
        case end
    }
    /// 巡回の現在位置 (["off", "15", "30", "60", "end"] の添字)。
    private var sleepTimerModeIndex = 0
    private var sleepTimerMode: SleepTimerMode = .off
    /// 分モードの残り秒数。分モードでないときは nil。
    private var sleepTimerRemainingSeconds: Int?
    /// 分モードの残り時間を1秒ごとに減らすタイマー。
    private var sleepTimerTicker: Timer?
    /// 保護の現在状態。切り替えたら手元の表示も追いつかせるため、番組データとは別に持つ。
    private lazy var currentProtected: Bool = program.isProtected
    private let messageLabel = NoticeLabel()
    private var videoHeightConstraint: NSLayoutConstraint?
    /// 操作帯の出し入れ (Web 版と同じく、再生中はしばらく触らなければ消える)。
    private var controlsVisible = true
    private var hideTimer: Timer?
    /// フォアグラウンドへ戻った合図の受け口 (消去タイマーの仕掛け直し用)。
    private var foregroundObserver: NSObjectProtocol?
    /// 操作帯の並び (映像の下辺)。盛り上がりの帯を差し込むために控えを持つ。
    private let controlsStackView = UIStackView()
    /// 操作帯の高さの決まり。盛り上がりの帯を差し込んだときに広げる。
    private var controlsHeightConstraint: NSLayoutConstraint?
    /// シークバーと操作帯の置き場所の決まり (本家の組み方)。
    /// 縦向き・全画面でないときは、シークバーが映像の下の縁に
    /// 重なり、操作帯はその上に来る。全画面では、操作帯が一番
    /// 下に来て、シークバーはボタンの列より上 (底から 54pt) に
    /// 来る。場面に合わせて有効な側を入れ替える
    /// (applySeekBarPlacement)。
    private var seekBarBottomDockedConstraint: NSLayoutConstraint?
    private var seekBarBottomFullscreenConstraint: NSLayoutConstraint?
    /// シークバーの左右の決まり。縦向きでは幅いっぱい、全画面では
    /// 本家の指定 (幅は全体から 36px を引いた分) に合わせて左右に
    /// 18pt ずつ内側へ寄せる。下端の決まりと一緒に入れ替える。
    private var seekBarLeadingDockedConstraint: NSLayoutConstraint?
    private var seekBarTrailingDockedConstraint: NSLayoutConstraint?
    private var seekBarLeadingFullscreenConstraint: NSLayoutConstraint?
    private var seekBarTrailingFullscreenConstraint: NSLayoutConstraint?
    private var controlsBottomDockedConstraint: NSLayoutConstraint?
    private var controlsBottomFullscreenConstraint: NSLayoutConstraint?
    /// シーク中のプレビューの下端の決まり。縦向きでは操作帯の
    /// 上、全画面ではシークバーの上に付ける (プレビューが
    /// シークバーに重ならないように)。
    private var seekPreviewBottomDockedConstraint: NSLayoutConstraint?
    private var seekPreviewBottomFullscreenConstraint: NSLayoutConstraint?
    // MARK: 拡張版の再生画面まわりの状態
    /// 単体取得で分かった前の話・次の話の録画 ID。無い間は nil。
    private var previousEpisodeID: Int?
    private var nextEpisodeID: Int?
    /// 実況コメントから計算した盛り上がりの密度と見どころ区間。
    private var excitementDensity: CommentDensity?
    private var highlightSegments: [HighlightSegment] = []
    /// シークバーの上に重ねる盛り上がりの波形の帯。
    /// 材料が揃った時点で操作帯の並びへ差し込む。
    private let excitementStrip = ExcitementStripView()
    /// ダイジェスト再生 (見どころ区間だけを続けて再生) が入っているか。
    private var digestPlaybackEnabled = false
    /// ダイジェスト再生の見張りの間引き用 (Web 版と同じ 300ミリ秒間隔)。
    private var lastDigestCheckAt: TimeInterval = 0
    /// 映像の上に短く出す知らせ (Web 版の画面下のお知らせと同じ役割)。
    /// 情報欄の文 (messageLabel) は映像の上では見えないため、再生中の
    /// 知らせはこちらに出す。
    private let playerNoticeView = UIView()
    private let playerNoticeLabel = UILabel()
    private var playerNoticeDismissWork: DispatchWorkItem?
    /// ハイライト横断再生の印 (映像の左上に出す「ハイライト再生中 n/m」
    /// と取り消しのボタン) と、その状態。
    private let reelBadgeView = UIView()
    private let reelBadgeLabel = UILabel()
    /// この再生画面がハイライト横断再生の対象になっているか。
    private var reelActive = false
    /// 横断再生で別の録画を取りに行っている最中かどうか。見張りが
    /// 0.5秒ごとに呼ばれるため、印が無いと取り込みが終わるまでの間に
    /// 同じ区間の取得が重なって走ってしまう。
    private var reelFetchInFlight = false
    /// 横断再生の見張りの間引き用 (Web 版と同じ 500ミリ秒間隔)。
    private var lastReelCheckAt: TimeInterval = 0
    /// 次の話の自動再生の数え下げカードと、その材料。
    private let autoplayCard = UIView()
    private let autoplayTitleLabel = UILabel()
    private let autoplayCountdownLabel = UILabel()
    private var autoplayTimer: Timer?
    private var autoplayRemainingSeconds = 0
    private var autoplayNextProgram: RecordedProgram?
    /// AVPlayer 経路で、再生が終わったことを知るための見張りの控え。
    private var itemEndObserver: NSObjectProtocol?
    /// 追いかけ再生の先端追従が効いているか (録画中の番組を開いたときだけ)。
    private var chaseFollowActive = false
    /// 先端に追いついた知らせを出したかどうか (出すのは1回だけ)。
    private var chaseEdgeNoticeShown = false
    /// 利用者が自分で止めたかどうか。止めた場合は先端へ戻して再開しない。
    private var chaseUserPaused = false
    /// 追従の見張りの間引き用 (Web 版と同じ: 確認は2秒ごと、
    /// 録画が続いているかの確認は30秒ごと)。
    private var chaseLastTickAt: TimeInterval = 0
    private var chaseLastStatusPollAt: TimeInterval = 0
    /// 先端で止まったままの検出用 (位置の控えと、止まり始めた時刻)。
    private var chaseStallPosition: Double = -1
    private var chaseStallSince: TimeInterval = 0
    /// 先端への復帰が続けて起きすぎないための間引き用。
    private var chaseLastRecoveryAt: TimeInterval = 0
    /// 通常再生で勝手に止まった検出用 (位置の控えと、位置が最後に
    /// 進んだ時刻、最後に復帰を試した時刻)。
    private var stallLastPosition: Double = -1
    private var stallLastProgressAt: TimeInterval = 0
    private var stallLastRecoveryAt: TimeInterval = 0

    init(program: RecordedProgram, startAtPosition: Double? = nil,
         offlineRecord: OfflineVideoRecord? = nil) {
        self.program = program
        self.offlineRecord = offlineRecord
        self.requestedStartPosition = startAtPosition
        self.recordingInProgress = program.isRecording
        // 回線の区分はこの時点で決める。手動切り替えの記憶があればそれを
        // 優先し、無ければ現在の回線から決める (Web 版の優先順位と同じ)。
        // 画質はビデオ側のその区分の値から始める。
        let profile = SettingsStore.shared.initialPlaybackProfile()
        self.profile = profile
        self.quality = SettingsStore.shared.streamingQuality(media: .video, profile: profile)
        super.init(nibName: nil, bundle: nil)
        title = program.title
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        buildLayout()
        // 再生速度のカードと音声モードのパネルは、開いたときの用意から
        // 外し、初めて使うときに用意する (0.146 で録画を開くと落ちる
        // 症状の切り分けのため。用意する処理自体は従来どおりで、
        // 呼ぶ時点だけを遅らせてある)。
        // 情報欄のパネルの既定 (設定の「全般」の値) に、カードの
        // 出し分けを合わせる。出し分けで隠れているパネルが既定
        // だったら、番組情報に倒す。既定のパネルのシート自体は、
        // 画面が出終わってから一度だけ開く (viewDidAppear)。
        refreshInfoTabVisibility()
        // 「次に観る」の欄の中身を取りに行く (再生と並行して行い、
        // 取れた時点で欄を出す)。
        loadUpNextIfNeeded()
        // シリーズ予約の条件の有無を確かめ、ボタンの出し分けに
        // 反映する (端末内モードではボタンを出さないため確かめない)。
        if !isOfflineMode {
            Task { [weak self] in
                guard let self else { return }
                await self.refreshSeriesCondition()
            }
        }
        // コメントの重ね物に再生位置の読み取り口を渡し、見張りを始める。
        // 過去ログコメントの取得は再生と並行して行う (取れた時点で流れ始める)。
        commentOverlay.positionProvider = { [weak self] in self?.currentPosition() ?? 0 }
        // 表示の濃さ・速さ・字の大きさ・無制限表示は、設定の
        // 「ニコニコ実況」の値を開くときに読み込む。
        commentOverlay.displayOpacity = SettingsStore.shared.commentOpacity
        commentOverlay.unlimited = SettingsStore.shared.showCommentsUnlimited
        commentOverlay.speedRate = SyncedSettingsStore.shared.current.commentSpeedRate
        commentOverlay.fontSizeReference = SyncedSettingsStore.shared.current.commentFontSize
        commentOverlay.start()
        applyCommentDisplayState()
        applyCaptionDisplayState()
        // 実況コメントは、端末内モードではダウンロード時に保存した
        // 副ファイルから読む (放送時の過去ログで、後から増えないため)。
        if isOfflineMode {
            loadOfflineJikkyoComments()
        } else {
            loadJikkyoComments()
        }
        // ダウンロードボタンの表示を、進み具合の変化に追随させる。
        offlineChangeObserver.handler = { [weak self] in
            self?.refreshDownloadButton()
        }
        // 再生画面まわりの用意。前の話・次の話 (と自動再生) は改造版
        // サーバーが要るため個別トグルの対象。それ以外 (ハイライト
        // 横断再生の用意、追いかけ再生の先端追従) はアプリだけで
        // 完結するため常時有効。
        // 端末内モードでは前後の話は出さないため、取りにも行かない。
        if AppEdition.episodeNavigationEnabled, !isOfflineMode {
            loadEpisodeNeighbors()
        }
        setupHighlightReel()
        // フォアグラウンドへ戻ったときも、消去タイマーを仕掛け直す
        // (ロック画面やコントロールセンターで操作して戻った場合は、
        // 画面の出入りの合図が来ないため。再生中でなければ
        // scheduleHideControls 側の判定で仕掛けられない)。
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.scheduleHideControls()
            // 小窓再生の最中に戻ってきたら、映像を画面の中へ戻す。
            self.restorePiPToInlineIfNeeded()
        }
        // 録画中の番組は追いかけ再生として、先端追従を効かせる。
        chaseFollowActive = recordingInProgress
        beginNowPlaying()
        beginInitialPlayback()
    }

    /// 最初の再生を始める。
    /// ハイライト横断再生の対象なら、続きの位置ではなく区間の開始
    /// から始める (Web 版と同じ)。
    /// 続きの位置をサーバーへ確かめに行く場合 (同期が効く状態) は、
    /// 確認の通信を待たずに、手元の材料 (一覧の応答に含まれる見た
    /// 割合) で先に再生を始める。プレイリストの取り込みも再生の
    /// 開始と一緒に走り出すため、開始がその分速くなる。確認が
    /// 返ってきたら、位置が大きく違う場合だけ移る。
    /// 録画中の番組 (追いかけ再生) は開始位置の決め方が大事なため、
    /// 今までどおり確かめてから始める。
    private func beginInitialPlayback() {
        // キャプチャページの「この場面から再生」から来た場合は、
        // 指定された位置から始める (ハイライト横断再生や履歴の
        // 続き再生より優先する)。
        if let requestedStartPosition {
            startPlayback(at: requestedStartPosition)
            return
        }
        if reelActive, let item = HighlightReelStore.shared.currentItem {
            startPlayback(at: item.start)
            return
        }
        if isOfflineMode {
            // 端末内モードの開始位置は、端末内の控えと (オンラインなら)
            // サーバーの同期済みの位置のうち、新しい方から決める。
            resolveOfflineStartPosition { [weak self] position in
                guard let self, !self.didLeaveScreen else { return }
                self.startPlayback(at: position)
            }
            return
        }
        guard WatchedHistorySync.isEnabled, !recordingInProgress else {
            resolveInitialStartPosition { [weak self] position in
                guard let self, !self.didLeaveScreen else { return }
                self.startPlayback(at: position)
            }
            return
        }
        let provisionalPosition = initialStartPosition()
        userSeekedSinceStart = false
        startPlayback(at: provisionalPosition)
        let startCount = startPlaybackCount
        Task { [weak self] in
            guard let self else { return }
            guard let saved = await WatchedHistorySync.lastPlaybackPosition(videoID: program.id)
            else { return }
            // 画面を離れた・別の開始に切り替わった・利用者が自分で
            // 位置を動かした場合は、遅れてきた確認では移らない。
            guard !self.didLeaveScreen,
                  self.startPlaybackCount == startCount,
                  !self.userSeekedSinceStart else { return }
            let target = self.startPosition(savedPosition: saved)
            // 仮の開始位置と、確定した開始位置を比べる。今の再生位置と
            // 比べると、応答が遅れた分だけ再生が進んだ状態と比べることに
            // なり、開始位置が同じでも差が開いて、再生が巻き戻ってしまう
            // (通信が遅いだけで起きる)。比べるのは位置同士にする。
            guard abs(target - provisionalPosition) > 5 else { return }
            self.applyStartPositionCorrection(target)
        }
    }

    /// 遅れて確定した開始位置への補正を効かせる。
    /// VLCKit 経路で、再生部品の準備がまだ終わっていないときに位置を
    /// 送っても、部品側に届かず補正が失われることがある。その場合は
    /// 準備が終わるまで補正を保留し、再生が始まった合図で効かせる
    /// (開始位置の指定と、こちらの補正で一元化する)。
    private func applyStartPositionCorrection(_ target: Double) {
#if canImport(VLCKit)
        if vlcPlayer != nil {
            if !vlcDidStartPlaying {
                vlcPendingStartCorrection = target
                return
            }
            // 再生が始まっている場合は、その場で補正を効かせる。
            // 仮の開始位置の控えが残っていると、位置が読めるように
            // なった最初の更新で受け皿が効いて、仮の位置へ戻って
            // しまうため、ここで破棄する (確定した位置が正)。
            vlcPendingStartPosition = nil
        }
#endif
        // 通常画質経路の開始の見張りでは、進み具合の判定の基準を
        // 補正先へ合わせる (補正で飛んだ分を「始まった」ことに
        // しないため。fMP4 経路の基準の置き直しと同じ考え方)。
        if player != nil {
            avStartAttemptPosition = target
        }
        seek(to: target)
    }

    /// 端末内モードの開始位置を決める。端末内の控えの位置と、
    /// (同期が効く状態なら) サーバーの同期済みの位置を、更新日時で
    /// 比べて新しい方を使う。比べる材料が片方だけならそちらを使う。
    /// 決めた位置には、通常再生と同じ巻き戻しと下限を効かせる。
    private func resolveOfflineStartPosition(completion: @escaping (Double) -> Void) {
        guard let record = offlineRecord else {
            completion(0)
            return
        }
        let localPosition = record.lastPosition
        let localUpdatedAt = record.lastPositionUpdatedAt?.timeIntervalSince1970 ?? 0
        guard WatchedHistorySync.isEnabled else {
            completion(startPosition(savedPosition: localPosition))
            return
        }
        Task { [weak self] in
            guard let self else { return }
            if let server = await WatchedHistorySync.lastPlaybackPositionWithUpdatedAt(
                videoID: record.videoID), server.updatedAt > localUpdatedAt {
                completion(self.startPosition(savedPosition: server.position))
            } else {
                completion(self.startPosition(savedPosition: localPosition))
            }
        }
    }

    /// 再生を始める位置を決める。
    /// 同期が効く状態 (ログイン中かつ「設定をデバイス間で同期する」がオン) で、
    /// Web 版と共通の視聴履歴に前回位置が残っていれば、それを元にする
    /// (使う直前にサーバーから取り直す)。履歴が無い・位置が取れない・
    /// 取得に失敗した場合は、今までどおりサーバー側の視聴状態を元にする。
    private func resolveInitialStartPosition(completion: @escaping (Double) -> Void) {
        guard WatchedHistorySync.isEnabled else {
            completion(initialStartPosition())
            return
        }
        Task { [weak self] in
            guard let self else { return }
            if let saved = await WatchedHistorySync.lastPlaybackPosition(videoID: program.id) {
                completion(startPosition(savedPosition: saved))
            } else {
                completion(initialStartPosition())
            }
        }
    }

    /// 位置の検証に使う、録画自体の長さ (秒)。録画の長さ
    /// (recorded_video.duration) が取れればそれを使い、取れない
    /// (0以下の) ときは番組表の長さに落とす。一部のみ録画された
    /// 番組では番組表の長さと実際の録画に差があり (例: 番組表
    /// 360秒・実録画321秒)、番組表を物差しにすると、実在しない
    /// 位置への移動を通してしまうため。
    private var recordedDurationSeconds: Double {
        let recorded = program.recorded_video.duration
        return recorded > 0 ? recorded : program.duration
    }

    /// 今までの元データ (サーバーが一元管理する視聴状態) からの開始位置。
    /// 一覧の応答に含まれる見た割合 × 録画の長さ が「到達した最大位置」
    /// にあたる (ログイン不要で取れる)。
    private func initialStartPosition() -> Double {
        guard let ratio = program.watched_ratio, ratio > 0 else { return 0 }
        return startPosition(savedPosition: ratio * recordedDurationSeconds)
    }

    /// 保存された前回位置から、再開する位置を計算する。
    /// 前回見た位置から、設定の秒数だけ巻き戻して始める (改造側の仕様確認済み)。
    /// - 下限は録画開始マージン + 2秒 (Web 版が履歴なしのときに始める位置と同じ)。
    /// - 最後まで見終わっている (残り10秒以内) ものと、録画中のものは先頭から。
    /// - 上限の物差しは録画自体の長さ (recordedDurationSeconds)。
    private func startPosition(savedPosition saved: Double) -> Double {
        guard !program.isRecording else { return 0 }
        let floor = program.recordingStartMargin + 2
        guard saved > floor, saved < recordedDurationSeconds - 10 else { return 0 }
        let target = max(saved - Double(SettingsStore.shared.resumeRewindSeconds), floor)
        if target > floor {
            messageLabel.text = "前回視聴した続きから再生します。"
        }
        return target
    }

    // 全画面の間だけ横向きに寄せる (別の画面へ移らないため、この画面
    // 自身が向きを申告する)。全画面でないときは今までどおり制限しない。
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        isFullscreen ? .landscape : super.supportedInterfaceOrientations
    }

    // 全画面の間は、操作類が消えているときだけステータスバーも隠す
    // (以前の全画面の画面と同じ扱い)。
    override var prefersStatusBarHidden: Bool {
        isFullscreen ? !controlsVisible : super.prefersStatusBarHidden
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        isFullscreen || super.prefersHomeIndicatorAutoHidden
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 上の帯 (ナビゲーションバー) は出さない。映像を画面の
        // 上端から始め、番組名は下の情報欄で大きく出す形に
        // そろえたため。帯の右端にあった時計も付けない (生放送の
        // 再生画面には元々なく、画面上部の時計とも重なるため)。
        // 小さい窓への「⌄」は、映像の左上に重ねて出す。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // 別の画面から戻ってきたとき用に、消えるタイマーを仕掛け直す。
        if hasActiveEngine {
            scheduleHideControls()
        }
        // パネルのタブの出し分けを、設定の変更に追いつかせる。
        // 選択中のタブが隠れたら、表示も番組情報に倒す。
        let selectedBeforeRefresh = selectedInfoTab
        refreshInfoTabVisibility()
        if selectedInfoTab != selectedBeforeRefresh {
            applyInfoTab(selectedInfoTab, save: false)
        }
        // ダウンロードボタンの表示を合わせる。変換の口の有無が
        // まだ分からなければ、この録画で確かめる。
        refreshDownloadButton()
        if !isOfflineMode, OfflineDownloadManager.shared.conversionAPIAvailable != true {
            let videoID = program.id
            Task { [weak self] in
                await OfflineDownloadManager.shared.probeAPIAvailability(videoID: videoID)
                self?.refreshDownloadButton()
            }
        }
        // マイリストの登録状態をサーバー側の最新に追いつかせる
        // (同期が効いていないときは何もしない)。
        if SyncedSettingsStore.isSyncEnabled {
            Task { [weak self] in
                guard let self else { return }
                if await SyncedSettingsStore.shared.refreshFromServer() {
                    self.updateMylistButtonTitle()
                }
            }
        }
        // ハイライト横断再生の対象だった画面に戻ってきたとき、順番が
        // すでに先の録画へ進んでいたら、この画面は対象から外れたもの
        // として扱い、横断再生自体も取り消す (Web 版で別の録画を
        // 開いたときにキューが消えるのと同じ扱い)。
        if reelActive, HighlightReelStore.shared.currentItem?.videoID != program.id {
            HighlightReelStore.shared.clear()
            reelActive = false
            updateReelBadge()
        }
        // 小窓再生の最中に離れて、再生を続けたまま戻ってきた場合は、
        // 作り直しは要らないため、離れた扱いの印と保持の控えだけ
        // 消す (小窓から戻す操作で戻ってきた場合は、戻す側で
        // すでに消してある)。
        if didLeaveScreen, leftScreenDuringPiP, hasActiveEngine {
            didLeaveScreen = false
            leftScreenDuringPiP = false
            Self.retainedForPiP = nil
        }
        // 小窓再生が続いたまま、この画面が再び見えるようになったら、
        // 小窓を終えて映像を画面の中へ戻す。戻す操作の受け口の
        // 処理と重ならないよう、このターンの終わりに回す。
        if pipInProgress {
            DispatchQueue.main.async { [weak self] in
                self?.restorePiPToInlineIfNeeded()
            }
        }
        // 音声モードのパネルの設定連動の表示 (±秒数の数字など) も
        // 追いつかせる。
        updateAudioModeVisibility()
        // 次の話など別の画面へ進んで戻ってきたときは、離れるときに
        // 片付けた再生を作り直す (この画面が閉じられた場合はここへは
        // 来ない)。全画面はこの画面の中の状態で、離れる扱いには
        // ならないため、ここには関わらない。
        if didLeaveScreen, !hasActiveEngine {
            didLeaveScreen = false
            resumePlaybackAfterReturn()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 隠していたナビゲーションバーを戻す (この画面の間だけ
        // 隠しているため。押し込んだ先の画面では戻るボタンが要る)。
        navigationController?.setNavigationBarHidden(false, animated: animated)
        hideTimer?.invalidate()
        hideTimer = nil
        // 長押しの2倍速のまま離れないよう、速度を戻しておく。
        endHoldSpeed()
        // 速度のカードを開いたまま離れる場合は、閉じておく。
        if rateCardVisible {
            rateCardVisible = false
            rateCardOverlay.alpha = 0
            rateCardOverlay.isHidden = true
        }
        // 全画面のまま離れる場合は、向きを戻す要求の出し先を控えておく
        // (離れた後はこの画面の窓が無くなるため)。
        if isFullscreen {
            fullscreenWindowScene = view.window?.windowScene
        }
        // 再生の後片付けは、離れることが確定してから viewDidDisappear で
        // 行う (下のコメント参照)。ここでは切り替わりの先頭で固まらない
        // よう、軽い片付けだけ行う。
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 既定のパネル (設定の「全般」の値) が番組情報以外だったら、
        // 初回だけそのシートを開く (従来はタブが選択済みの状態で
        // 開いていた分の置き換え)。小さい窓・全画面のときは開かない。
        guard !didOpenInitialPanel else { return }
        didOpenInitialPanel = true
        guard selectedInfoTab != .info, openPanel == nil,
              !isFullscreen, !miniPlayerIsMiniAppearance else { return }
        applyInfoTab(selectedInfoTab, save: false)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // 全画面のまま画面を離れたときは、全画面へ入るときに出した
        // 横向きへの要求が残り続けるため、端末の向きへ戻す要求を出す
        // (全画面を閉じて離れる場合は、閉じる側ですでに済んでいる)。
        if isFullscreen {
            isFullscreen = false
            // 設定パネルの置き方も通常画面の形へ戻しておく。
            applySettingsPanelPlacement()
            navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            restoreOrientation(on: fullscreenWindowScene)
            fullscreenWindowScene = nil
        }
        // 小窓再生の最中に離れた場合は、再生を壊さないよう後片付けを
        // 遅らせる。小窓再生が終わったときに、遅らせた後片付けを行う
        // (小窓再生の受け口側)。その間、この画面は控え (retainedForPiP)
        // で保持し続け、セッション維持の合図も送り続ける。小窓から
        // 画面へ戻す操作があった場合は、後片付けせずにそのまま戻る。
        // ただし、別の再生画面へ進んだ場合は話が別で、進んだ先の
        // 画面が再生を引き継ぐため、この画面は通常どおり片付ける
        // (小窓再生も後片付けの中で終える。2つの再生を重ねないため)。
        if pipInProgress {
            if let top = navigationController?.topViewController,
               top !== self, top is PlaybackScreen {
                didLeaveScreen = true
                stopPlayback()
                return
            }
            didLeaveScreen = true
            leftScreenDuringPiP = true
            Self.retainedForPiP = self
            return
        }
        // 離れることが確定してから後片付けする。以前は viewWillDisappear
        // (切り替わりの先頭) で行っていて、VLC を止める呼び出し (終わる
        // まで処理が返ってこない) が先頭で走るため、スワイプで戻る操作
        // ごと固まっていた。また、スワイプを途中でやめて戻ってきた場合
        // でも片付けが済んでしまい、再生が作り直しになっていた。
        // 確定後なら、やめた場合はここへ来ず、再生は壊れない。
        didLeaveScreen = true
        stopPlayback()
    }

    // MARK: - 画面構成

    private func buildLayout() {
        // MARK: 映像まわり (映像 + 下辺に重ねる操作帯)
        videoContainer.backgroundColor = .black
        videoContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoContainer)

        surfaceView.backgroundColor = .black
        surfaceView.translatesAutoresizingMaskIntoConstraints = false
        videoContainer.addSubview(surfaceView)
        // 字幕の重ね物は映像の枠の中に入れる (映像の上・コメントより下)。
        // 全画面でも枠の中のままで、枠が広がるのに合わせて広がる。
        captionOverlayView.translatesAutoresizingMaskIntoConstraints = false
        // 自動テストから重ね物を見つけるための目印 (見た目・動きは変えない)。
        captionOverlayView.isAccessibilityElement = true
        captionOverlayView.accessibilityIdentifier = "player.captionOverlay"
        captionOverlayView.accessibilityLabel = "字幕表示"
        surfaceView.addSubview(captionOverlayView)
        // コメントの重ね物は映像の上・操作帯の下に置く (操作は受けない)。
        commentOverlay.translatesAutoresizingMaskIntoConstraints = false
        // 自動テストから重ね物を見つけるための目印 (見た目・動きは変えない)。
        commentOverlay.isAccessibilityElement = true
        commentOverlay.accessibilityIdentifier = "player.commentOverlay"
        commentOverlay.accessibilityLabel = "コメント表示"
        videoContainer.addSubview(commentOverlay)
        // 音声のみのときに映像の代わりへ出す大きなサムネイル
        // (パネルに覆われていない場面で見える。ドラッグの途中や
        // 小さい窓のとき)。映像の領域に対して8割の大きさで、
        // 中央に置く (角丸はパネルの中のサムネイルと揃える)。
        // 映像へのタップの操作は下の映像側で受けるため、
        // ここは触らせない。
        audioAreaThumbnailView.contentMode = .scaleAspectFill
        audioAreaThumbnailView.clipsToBounds = true
        audioAreaThumbnailView.layer.cornerRadius = 12
        audioAreaThumbnailView.isUserInteractionEnabled = false
        audioAreaThumbnailView.isHidden = true
        audioAreaThumbnailView.translatesAutoresizingMaskIntoConstraints = false
        videoContainer.addSubview(audioAreaThumbnailView)
        audioAreaThumbnailPlaceholder.image = UIImage(
            systemName: "music.note",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 44, weight: .regular))
        audioAreaThumbnailPlaceholder.tintColor = AppPalette.metaText
        audioAreaThumbnailPlaceholder.contentMode = .center
        audioAreaThumbnailPlaceholder.isUserInteractionEnabled = false
        audioAreaThumbnailPlaceholder.isHidden = true
        audioAreaThumbnailPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        videoContainer.addSubview(audioAreaThumbnailPlaceholder)
        NSLayoutConstraint.activate([
            audioAreaThumbnailView.centerXAnchor.constraint(equalTo: videoContainer.centerXAnchor),
            audioAreaThumbnailView.centerYAnchor.constraint(equalTo: videoContainer.centerYAnchor),
            audioAreaThumbnailView.widthAnchor.constraint(
                equalTo: videoContainer.widthAnchor, multiplier: 0.8),
            audioAreaThumbnailView.heightAnchor.constraint(
                equalTo: videoContainer.heightAnchor, multiplier: 0.8),
            audioAreaThumbnailPlaceholder.centerXAnchor.constraint(equalTo: videoContainer.centerXAnchor),
            audioAreaThumbnailPlaceholder.centerYAnchor.constraint(equalTo: videoContainer.centerYAnchor),
        ])
        // 映像をタップしたら操作帯を出し入れする (Web 版と同じ作り)。
        // 2回タップは、左半分で戻し・右半分で送りのシークに割り当てる
        // (YouTube と同じ形)。1回タップは、2回タップでないことが
        // 分かってから反応する (わずかな待ちが入る)。
        videoDoubleTapGesture.addTarget(self, action: #selector(handleVideoDoubleTap(_:)))
        videoDoubleTapGesture.numberOfTapsRequired = 2
        videoDoubleTapGesture.delegate = self
        surfaceView.addGestureRecognizer(videoDoubleTapGesture)
        // 長押しは、再生中だけ押している間は2倍速にする
        // (YouTube と同じ形。判定は gestureRecognizerShouldBegin)。
        videoLongPressGesture.addTarget(self, action: #selector(handleVideoLongPress(_:)))
        videoLongPressGesture.minimumPressDuration = 0.3
        videoLongPressGesture.delegate = self
        surfaceView.addGestureRecognizer(videoLongPressGesture)
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleControls))
        tap.require(toFail: videoDoubleTapGesture)
        // 長押しが成立した押しでは、1回タップの出し入れが
        // 発動しないよう、長押しの失敗も待つ (短い押しでは
        // 指を離した時点で長押しが失敗になるため、待ちは増えない)。
        tap.require(toFail: videoLongPressGesture)
        surfaceView.addGestureRecognizer(tap)
        // ダブルタップシークの量の表示を用意する (映像の上・操作帯の
        // 下。左右それぞれ、映像の半分の中央に出す)。
        buildSeekIndicator(seekIndicatorBackView, label: seekIndicatorBackLabel,
                           symbolName: "gobackward", sideMultiplier: 0.25)
        buildSeekIndicator(seekIndicatorForwardView, label: seekIndicatorForwardLabel,
                           symbolName: "goforward", sideMultiplier: 0.75)
        // 長押しの2倍速の表示を用意する (映像の上部中央)。
        buildHoldSpeedIndicator()
        // 全画面のスワイプ (上へ引くと全画面、全画面で下へ引くと戻る)。
        fullscreenSwipePan.addTarget(self, action: #selector(handleFullscreenSwipe(_:)))
        fullscreenSwipePan.delegate = self
        fullscreenSwipePan.maximumNumberOfTouches = 1
        surfaceView.addGestureRecognizer(fullscreenSwipePan)

        // 真ん中の並びの絵の大きさは本家の比率に寄せる (再生/一時停止が
        // 一番大きく、場面移動は小さく)。
        // 当たり判定は絵より広く取る (再生/一時停止 64x64、それ以外 52x52)。
        // 再生・一時停止は、本家の再生部品 (DPlayer) が内蔵している
        // 絵に差し替える (大きさは従来のまま)。
        // 秒数の移動はボタンではなく、映像のダブルタップで行う
        // (YouTube と同じ形。秒数は設定「スキップ送り / 戻し」)。
        playPauseButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_play", pointSize: 40,
                                        fallbackSystemName: "play.fill"),
            for: .normal)
        playPauseButton.addTarget(self, action: #selector(togglePlayPause), for: .touchUpInside)
        // 前後の場面への移動は、本家の操作帯にも中央の並びにも
        // 対応するボタンが無く、絵の揃いにも無いため、今の絵のまま。
        configure(prevChapterButton, symbol: "backward.end.fill", pointSize: 26, action: #selector(prevChapter))
        configure(nextChapterButton, symbol: "forward.end.fill", pointSize: 26, action: #selector(nextChapter))
        for button in [playPauseButton, prevChapterButton, nextChapterButton] {
            button.tintColor = .white
            let hitSize: CGFloat = button === playPauseButton ? 64 : 52
            button.widthAnchor.constraint(equalToConstant: hitSize).isActive = true
            button.heightAnchor.constraint(equalToConstant: hitSize).isActive = true
        }
        let hasChapters = !program.chapterBoundaries.isEmpty
        prevChapterButton.isEnabled = hasChapters
        nextChapterButton.isEnabled = hasChapters
        prevChapterButton.alpha = hasChapters ? 1 : 0.35
        nextChapterButton.alpha = hasChapters ? 1 : 0.35

        // コメント表示の切り替え (Web 版プレイヤーの操作帯にある切り替えと同じ置き場所)。
        commentButton.addTarget(self, action: #selector(toggleComments), for: .touchUpInside)
        updateCommentButton()

        // 字幕表示の切り替え (Web 版プレイヤーの操作帯にある字幕の切り替えと
        // 同じ置き場所で、コメント切り替えの隣に置く)。
        captionButton.addTarget(self, action: #selector(toggleCaptions), for: .touchUpInside)
        updateCaptionButton()

        // 再起動ボタン。本家 (PlayerController) は右側のボタンの
        // 並びの一番左へ足しているため、アプリでも並びの先頭に置く。
        // 働きと知らせは設定パネルの項目と同じ (restartPlayer)。
        restartButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_player_restart", pointSize: 24,
                                        fallbackSystemName: "arrow.clockwise"),
            for: .normal)
        restartButton.tintColor = .white
        restartButton.accessibilityLabel = "プレイヤーを再起動"
        restartButton.addTarget(self, action: #selector(restartPlayer), for: .touchUpInside)

        // 撮影ボタン (カメラ)。操作の並びの先頭に置く。
        // 撮影の結果・失敗は、再生画面の知らせで伝える。
        captureButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_camera", pointSize: 24,
                                        fallbackSystemName: "camera"),
            for: .normal)
        captureButton.tintColor = .white
        captureButton.accessibilityLabel = "キャプチャ"
        captureButton.addTarget(self, action: #selector(captureVideo), for: .touchUpInside)
        captureController.onStateChanged = { [weak self] in self?.updateCaptureButton() }
        captureController.onError = { [weak self] message in self?.showPlayerNotice(message) }
        captureController.onResult = { [weak self] message in self?.showPlayerNotice(message) }
        updateCaptureButton()

        // 全画面ボタンは、Web 版と同じく映像の右下 (操作帯の右端) に
        // 重ねるアイコンボタンにする。全画面の間は元へ戻すアイコンに
        // 変える (updateFullscreenEnterButton)。
        fullscreenEnterButton.addTarget(self, action: #selector(toggleFullscreen), for: .touchUpInside)
        updateFullscreenEnterButton()

        // 設定ボタン (歯車)。再生中の設定パネルを開く (パネルの中身は
        // buildSettingsPanelRows、置き場所は applySettingsPanelPlacement)。
        settingsButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_setting", pointSize: 24,
                                        fallbackSystemName: "gearshape.fill"),
            for: .normal)
        settingsButton.tintColor = .white
        settingsButton.accessibilityLabel = "再生中の設定"
        settingsButton.addTarget(self, action: #selector(toggleSettingsPanel), for: .touchUpInside)

        // 操作帯のボタンの箱は、本家 (DPlayer) と同じ 40pt 四方に
        // する (当たり判定もこの箱が担う)。絵は右側のボタン群の
        // 寸法 (24pt 相当) で各ボタンに設定済み。箱同士の間隔は
        // 本家と同じく置かない (並び側の spacing 0)。
        // 狭い画面で時刻表示と場所を取り合うときは、時刻を潰さず
        // 箱の幅だけが譲るようにしておく (通常は 40 のまま)。
        for button in [restartButton, captureButton, captionButton, commentButton,
                       settingsButton, fullscreenEnterButton] {
            let width = button.widthAnchor.constraint(equalToConstant: 40)
            width.priority = .defaultHigh
            width.isActive = true
            button.heightAnchor.constraint(equalToConstant: 40).isActive = true
        }

        seekSlider.addTarget(self, action: #selector(scrubBegan), for: .touchDown)
        seekSlider.addTarget(self, action: #selector(scrubChanged), for: .valueChanged)
        seekSlider.addTarget(self, action: #selector(scrubEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        stylePlayerSeekSlider(seekSlider)

        // シークバーは細く置く。入れ物の高さ 24pt が当たり判定で、
        // トラックはその中央の 4pt (PlayerSeekSlider)。
        // CM 区間の帯はトラックの中に重ねる (帯は操作を受けない)。
        // 下端の決まりは2通りを控えに持ち、場面で入れ替える
        // (applySeekBarPlacement)。最初は縦向きの置き方。
        seekSlider.translatesAutoresizingMaskIntoConstraints = false
        bandView.translatesAutoresizingMaskIntoConstraints = false
        seekBarContainer.translatesAutoresizingMaskIntoConstraints = false
        seekBarContainer.addSubview(seekSlider)
        seekBarContainer.addSubview(bandView)
        videoContainer.addSubview(seekBarContainer)
        let seekBarBottomDocked = seekBarContainer.bottomAnchor.constraint(
            equalTo: videoContainer.bottomAnchor)
        seekBarBottomDockedConstraint = seekBarBottomDocked
        seekBarBottomFullscreenConstraint = seekBarContainer.bottomAnchor.constraint(
            equalTo: videoContainer.bottomAnchor, constant: -54)
        // 左右の決まりも2通り。縦向きは幅いっぱい、全画面は左右 18 内側
        // (本家の組み立て済み CSS の指定: 全画面のシークバーの幅は
        // 全体から 36px を引いた分)。CM の帯とスライダーは入れ物の
        // 端に付いているため、入れ物ごと寄せれば付いてくる。
        let seekBarLeadingDocked = seekBarContainer.leadingAnchor.constraint(
            equalTo: videoContainer.leadingAnchor)
        seekBarLeadingDockedConstraint = seekBarLeadingDocked
        let seekBarTrailingDocked = seekBarContainer.trailingAnchor.constraint(
            equalTo: videoContainer.trailingAnchor)
        seekBarTrailingDockedConstraint = seekBarTrailingDocked
        seekBarLeadingFullscreenConstraint = seekBarContainer.leadingAnchor.constraint(
            equalTo: videoContainer.leadingAnchor, constant: 18)
        seekBarTrailingFullscreenConstraint = seekBarContainer.trailingAnchor.constraint(
            equalTo: videoContainer.trailingAnchor, constant: -18)
        NSLayoutConstraint.activate([
            seekBarLeadingDocked,
            seekBarTrailingDocked,
            seekBarBottomDocked,
            seekBarContainer.heightAnchor.constraint(equalToConstant: 24),
            seekSlider.topAnchor.constraint(equalTo: seekBarContainer.topAnchor),
            seekSlider.bottomAnchor.constraint(equalTo: seekBarContainer.bottomAnchor),
            seekSlider.leadingAnchor.constraint(equalTo: seekBarContainer.leadingAnchor),
            seekSlider.trailingAnchor.constraint(equalTo: seekBarContainer.trailingAnchor),
            bandView.topAnchor.constraint(equalTo: seekBarContainer.topAnchor),
            bandView.bottomAnchor.constraint(equalTo: seekBarContainer.bottomAnchor),
            bandView.leadingAnchor.constraint(equalTo: seekBarContainer.leadingAnchor),
            bandView.trailingAnchor.constraint(equalTo: seekBarContainer.trailingAnchor),
        ])
        bandView.slider = seekSlider
        bandView.sections = program.cmSections

        // 時刻表示は「現在時刻 / 全体の長さ」の1つの文字列で出す
        // (版0.97。版0.96で3つのラベルを並べたところ間隔が広く
        // 見えたため、YouTube の時刻表示のように1つのラベルへ
        // まとめた)。
        timeDurationText = TimeFormat.hms(program.duration)
        refreshTimeDisplay()
        // 自動テストから再生位置を見つけるための目印 (見た目・動きは変えない)。
        playbackTimeLabel.accessibilityIdentifier = "player.currentTime"
        playbackTimeLabel.textColor = AppPalette.text
        // 時刻表示の文字は本家 (DPlayer) と同じ 13pt。
        playbackTimeLabel.font = .scaledMonospacedDigitSystemFont(ofSize: 13, weight: .regular)
        // 狭い画面ではボタンの箱の幅が譲る側で、時刻は潰さない。
        playbackTimeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        // 真ん中の並び: [前の場面へ] [再生/一時停止] [次の場面へ]。
        // 秒数の移動はダブルタップに寄せたため、中央には置かない。
        // 映像の真ん中に置く (下の帯には置かない)。
        centerTransport.addArrangedSubview(prevChapterButton)
        centerTransport.addArrangedSubview(playPauseButton)
        centerTransport.addArrangedSubview(nextChapterButton)
        centerTransport.axis = .horizontal
        centerTransport.spacing = 28
        centerTransport.alignment = .center
        centerTransport.translatesAutoresizingMaskIntoConstraints = false

        // 下の帯の並び: 左に時刻表示 [現在時刻 / 全体の長さ]、右に
        // [再起動・撮影・字幕切り替え・コメント切り替え・設定・全画面]。
        // 小窓再生はボタンではなく出入りが自動のため、ここには置かない。
        // 全画面でも同じ並び (この行は全画面と共用)。
        let rightGroup = UIStackView(arrangedSubviews: [restartButton, captureButton, captionButton, commentButton, settingsButton, fullscreenEnterButton])
        rightGroup.axis = .horizontal
        // 本家はボタンの箱 (40pt) がそのまま並んで間隔を決める
        // ため、並び自体の間隔は置かない。
        rightGroup.spacing = 0
        rightGroup.alignment = .center

        let transportRow = UIStackView(arrangedSubviews: [playbackTimeLabel, rightGroup])
        transportRow.axis = .horizontal
        transportRow.alignment = .center
        transportRow.distribution = .equalSpacing

        // 操作帯: グラデーションの上に、操作の並びを載せる。
        // シークバーは帯とは別に、映像の一番下端へ置いた (上記)。
        bottomGradient.translatesAutoresizingMaskIntoConstraints = false
        videoContainer.addSubview(bottomGradient)
        controlsStackView.addArrangedSubview(transportRow)
        // 全画面のときだけ出す画質・プロファイルの並びは置かない
        // (版0.95 で撤去。画質とモバイル回線向け画質の変更は、
        // 全画面でも開ける再生中の設定パネル側の項目で行う)。
        controlsStackView.axis = .vertical
        controlsStackView.spacing = 2
        controlsStackView.translatesAutoresizingMaskIntoConstraints = false
        controlsContainer.translatesAutoresizingMaskIntoConstraints = false
        controlsContainer.addSubview(controlsStackView)
        videoContainer.addSubview(controlsContainer)
        // 真ん中の並びは操作帯より上に置く (映像が低いときでも帯に
        // 触れて押せなくならないように)。
        videoContainer.addSubview(centerTransport)

        // シーク中のプレビュー: 操作帯のすぐ上に、指の位置の時刻の映像と
        // 時刻を出す (Web 版プレイヤーのシークバーのプレビューと同じ出方)。
        // シーク中だけ出し、タイル画像が届くまでは時刻だけ出す。
        seekPreviewView.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        seekPreviewView.layer.cornerRadius = 8
        seekPreviewView.clipsToBounds = true
        seekPreviewView.isHidden = true
        seekPreviewView.translatesAutoresizingMaskIntoConstraints = false
        videoContainer.addSubview(seekPreviewView)
        seekPreviewImageView.contentMode = .scaleToFill
        seekPreviewImageView.clipsToBounds = true
        seekPreviewImageView.isHidden = true
        seekPreviewTimeLabel.textColor = .white
        seekPreviewTimeLabel.font = .scaledMonospacedDigitSystemFont(ofSize: 11, weight: .regular)
        seekPreviewTimeLabel.textAlignment = .center
        let seekPreviewStack = UIStackView(arrangedSubviews: [seekPreviewImageView, seekPreviewTimeLabel])
        seekPreviewStack.axis = .vertical
        seekPreviewStack.spacing = 3
        seekPreviewStack.isLayoutMarginsRelativeArrangement = true
        seekPreviewStack.layoutMargins = UIEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        seekPreviewStack.translatesAutoresizingMaskIntoConstraints = false
        seekPreviewView.addSubview(seekPreviewStack)
        let seekPreviewCenter = seekPreviewView.centerXAnchor.constraint(equalTo: videoContainer.centerXAnchor)
        seekPreviewCenterConstraint = seekPreviewCenter
        // プレビューの下端は、縦向きでは操作帯の上、全画面では
        // シークバーの上に付ける (applySeekBarPlacement で入替)。
        let seekPreviewBottomDocked = seekPreviewView.bottomAnchor.constraint(
            equalTo: controlsContainer.topAnchor, constant: -8)
        seekPreviewBottomDockedConstraint = seekPreviewBottomDocked
        seekPreviewBottomFullscreenConstraint = seekPreviewView.bottomAnchor.constraint(
            equalTo: seekBarContainer.topAnchor, constant: -8)
        NSLayoutConstraint.activate([
            seekPreviewBottomDocked,
            seekPreviewCenter,
            seekPreviewStack.topAnchor.constraint(equalTo: seekPreviewView.topAnchor),
            seekPreviewStack.leadingAnchor.constraint(equalTo: seekPreviewView.leadingAnchor),
            seekPreviewStack.trailingAnchor.constraint(equalTo: seekPreviewView.trailingAnchor),
            seekPreviewStack.bottomAnchor.constraint(equalTo: seekPreviewView.bottomAnchor),
            // タイル1枚は 320x180 (16:9)。表示は幅 128pt に合わせる。
            seekPreviewImageView.widthAnchor.constraint(equalToConstant: 128),
            seekPreviewImageView.heightAnchor.constraint(equalToConstant: 72),
        ])

        // 盛り上がりの波形の帯: シークバーの直上に重ねて置き、シーク
        // 操作中だけ出す (出し分けは updateExcitementStripVisibility)。
        // 材料 (密度) は実況コメントから計算できた時点で入る。
        excitementStrip.translatesAutoresizingMaskIntoConstraints = false
        excitementStrip.isHidden = true
        videoContainer.addSubview(excitementStrip)
        NSLayoutConstraint.activate([
            // 左右はシークバーの入れ物に付ける。全画面でバーが内側へ
            // 寄ったときも、波形の位置と割合がバーとずれないように。
            excitementStrip.leadingAnchor.constraint(equalTo: seekBarContainer.leadingAnchor),
            excitementStrip.trailingAnchor.constraint(equalTo: seekBarContainer.trailingAnchor),
            excitementStrip.bottomAnchor.constraint(equalTo: seekBarContainer.topAnchor),
            excitementStrip.heightAnchor.constraint(equalToConstant: 26),
        ])
        excitementStrip.onTapped = { [weak self] ratio in
            guard let self, self.hasActiveEngine else { return }
            self.seek(to: ratio * self.effectiveDuration)
            self.playAtCurrentRate()
            self.setControlsVisible(true)
            self.scheduleHideControls()
        }

        // 映像の上に短く出す知らせ (生放送一覧の知らせと同じ見た目)。
        // 操作帯のすぐ上に置く。
        playerNoticeView.backgroundColor = AppPalette.pressed
        playerNoticeView.layer.cornerRadius = 8
        playerNoticeView.layer.shadowColor = UIColor.black.cgColor
        playerNoticeView.layer.shadowOpacity = 0.4
        playerNoticeView.layer.shadowRadius = 6
        playerNoticeView.layer.shadowOffset = CGSize(width: 0, height: 2)
        playerNoticeView.alpha = 0
        playerNoticeView.isUserInteractionEnabled = false
        playerNoticeView.translatesAutoresizingMaskIntoConstraints = false
        playerNoticeLabel.font = .scaledSystemFont(ofSize: 14)
        playerNoticeLabel.textColor = AppPalette.text
        playerNoticeLabel.numberOfLines = 0
        playerNoticeLabel.translatesAutoresizingMaskIntoConstraints = false
        playerNoticeView.addSubview(playerNoticeLabel)
        videoContainer.addSubview(playerNoticeView)
        NSLayoutConstraint.activate([
            playerNoticeView.centerXAnchor.constraint(equalTo: videoContainer.centerXAnchor),
            playerNoticeView.bottomAnchor.constraint(equalTo: controlsContainer.topAnchor, constant: -12),
            playerNoticeView.leadingAnchor.constraint(greaterThanOrEqualTo: videoContainer.leadingAnchor, constant: 24),
            playerNoticeView.trailingAnchor.constraint(lessThanOrEqualTo: videoContainer.trailingAnchor, constant: -24),
            playerNoticeLabel.topAnchor.constraint(equalTo: playerNoticeView.topAnchor, constant: 10),
            playerNoticeLabel.bottomAnchor.constraint(equalTo: playerNoticeView.bottomAnchor, constant: -10),
            playerNoticeLabel.leadingAnchor.constraint(equalTo: playerNoticeView.leadingAnchor, constant: 16),
            playerNoticeLabel.trailingAnchor.constraint(equalTo: playerNoticeView.trailingAnchor, constant: -16),
        ])

        // 次の話の自動再生の数え下げカード (Web 版の右下のカードと同じ置き場所)。
        // 数え下げが始まるまで隠しておく。
        autoplayCard.backgroundColor = AppPalette.panel.withAlphaComponent(0.95)
        autoplayCard.layer.cornerRadius = 8
        autoplayCard.layer.shadowColor = UIColor.black.cgColor
        autoplayCard.layer.shadowOpacity = 0.4
        autoplayCard.layer.shadowRadius = 6
        autoplayCard.layer.shadowOffset = CGSize(width: 0, height: 2)
        autoplayCard.isHidden = true
        autoplayCard.translatesAutoresizingMaskIntoConstraints = false
        let autoplayHeaderLabel = UILabel()
        autoplayHeaderLabel.text = "次の話を再生します"
        autoplayHeaderLabel.font = .scaledSystemFont(ofSize: 12)
        autoplayHeaderLabel.textColor = AppPalette.metaText
        autoplayTitleLabel.font = .scaledSystemFont(ofSize: 14, weight: .bold)
        autoplayTitleLabel.textColor = AppPalette.text
        autoplayTitleLabel.numberOfLines = 1
        autoplayTitleLabel.lineBreakMode = .byTruncatingTail
        autoplayCountdownLabel.font = .scaledSystemFont(ofSize: 13)
        autoplayCountdownLabel.textColor = AppPalette.text
        let autoplayPlayButton = UIButton(type: .system)
        let autoplayCancelButton = UIButton(type: .system)
        if #available(iOS 26.0, *) {
            // iOS 26 以上では、OS 標準のガラス系ボタンにする
            // (「今すぐ再生」は色付きガラス、「キャンセル」は無色ガラス)。
            var playConfig = UIButton.Configuration.prominentGlass()
            playConfig.title = "今すぐ再生"
            playConfig.cornerStyle = .capsule
            playConfig.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
            playConfig.baseForegroundColor = .white
            playConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .scaledSystemFont(ofSize: 13, weight: .bold)
                return attributes
            }
            autoplayPlayButton.configuration = playConfig
            autoplayPlayButton.tintColor = AppPalette.accent
            var cancelConfig = UIButton.Configuration.glass()
            cancelConfig.title = "キャンセル"
            cancelConfig.cornerStyle = .capsule
            cancelConfig.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
            cancelConfig.baseForegroundColor = AppPalette.text
            cancelConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .scaledSystemFont(ofSize: 13)
                return attributes
            }
            autoplayCancelButton.configuration = cancelConfig
        } else {
            autoplayPlayButton.setTitle("今すぐ再生", for: .normal)
            autoplayPlayButton.setTitleColor(.white, for: .normal)
            autoplayPlayButton.titleLabel?.font = .scaledSystemFont(ofSize: 13, weight: .bold)
            autoplayPlayButton.backgroundColor = AppPalette.accent
            autoplayPlayButton.layer.cornerRadius = 14
            autoplayPlayButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
            autoplayCancelButton.setTitle("キャンセル", for: .normal)
            autoplayCancelButton.setTitleColor(AppPalette.text, for: .normal)
            autoplayCancelButton.titleLabel?.font = .scaledSystemFont(ofSize: 13)
            autoplayCancelButton.layer.cornerRadius = 14
            autoplayCancelButton.layer.borderWidth = 1
            autoplayCancelButton.layer.borderColor = AppPalette.metaText.cgColor
            autoplayCancelButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
        }
        autoplayPlayButton.addTarget(self, action: #selector(autoplayNowTapped), for: .touchUpInside)
        autoplayCancelButton.addTarget(self, action: #selector(autoplayCancelTapped), for: .touchUpInside)
        let autoplayButtonRow = UIStackView(arrangedSubviews: [
            autoplayCountdownLabel, UIView(), autoplayPlayButton, autoplayCancelButton,
        ])
        autoplayButtonRow.axis = .horizontal
        autoplayButtonRow.spacing = 10
        autoplayButtonRow.alignment = .center
        let autoplayStack = UIStackView(arrangedSubviews: [
            autoplayHeaderLabel, autoplayTitleLabel, autoplayButtonRow,
        ])
        autoplayStack.axis = .vertical
        autoplayStack.spacing = 8
        autoplayStack.isLayoutMarginsRelativeArrangement = true
        autoplayStack.layoutMargins = UIEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        autoplayStack.translatesAutoresizingMaskIntoConstraints = false
        autoplayCard.addSubview(autoplayStack)
        videoContainer.addSubview(autoplayCard)
        NSLayoutConstraint.activate([
            autoplayCard.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor, constant: -16),
            autoplayCard.bottomAnchor.constraint(equalTo: controlsContainer.topAnchor, constant: -16),
            autoplayCard.leadingAnchor.constraint(greaterThanOrEqualTo: videoContainer.leadingAnchor, constant: 16),
            autoplayCard.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
            autoplayStack.topAnchor.constraint(equalTo: autoplayCard.topAnchor),
            autoplayStack.bottomAnchor.constraint(equalTo: autoplayCard.bottomAnchor),
            autoplayStack.leadingAnchor.constraint(equalTo: autoplayCard.leadingAnchor),
            autoplayStack.trailingAnchor.constraint(equalTo: autoplayCard.trailingAnchor),
        ])

        // ハイライト横断再生の印 (Web 版と同じく映像の左上)。
        // 横断再生の対象になっている間だけ出す。
        reelBadgeView.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        reelBadgeView.layer.cornerRadius = 8
        reelBadgeView.isHidden = true
        reelBadgeView.translatesAutoresizingMaskIntoConstraints = false
        reelBadgeLabel.font = .scaledSystemFont(ofSize: 12.5, weight: .semibold)
        reelBadgeLabel.textColor = .white
        reelBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        reelBadgeView.addSubview(reelBadgeLabel)
        let reelCloseButton = UIButton(type: .system)
        reelCloseButton.setImage(UIImage(
            systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)),
            for: .normal)
        reelCloseButton.tintColor = .white
        reelCloseButton.accessibilityLabel = "ハイライト再生を終了する"
        reelCloseButton.addTarget(self, action: #selector(reelAbortTapped), for: .touchUpInside)
        reelCloseButton.translatesAutoresizingMaskIntoConstraints = false
        reelBadgeView.addSubview(reelCloseButton)
        videoContainer.addSubview(reelBadgeView)
        NSLayoutConstraint.activate([
            reelBadgeView.topAnchor.constraint(equalTo: videoContainer.topAnchor, constant: 12),
            reelBadgeView.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor, constant: 12),
            reelBadgeLabel.topAnchor.constraint(equalTo: reelBadgeView.topAnchor, constant: 6),
            reelBadgeLabel.bottomAnchor.constraint(equalTo: reelBadgeView.bottomAnchor, constant: -6),
            reelBadgeLabel.leadingAnchor.constraint(equalTo: reelBadgeView.leadingAnchor, constant: 10),
            reelCloseButton.leadingAnchor.constraint(equalTo: reelBadgeLabel.trailingAnchor, constant: 2),
            reelCloseButton.trailingAnchor.constraint(equalTo: reelBadgeView.trailingAnchor, constant: -2),
            reelCloseButton.centerYAnchor.constraint(equalTo: reelBadgeView.centerYAnchor),
            reelCloseButton.widthAnchor.constraint(equalToConstant: 28),
            reelCloseButton.heightAnchor.constraint(equalToConstant: 28),
        ])

        // 全画面の上部帯 (終了ボタン + 番組名)。全画面のときだけ出し、
        // 操作帯と一緒に透明度で出し入れする (setControlsVisible)。
        // 映像の入れ物の中で一番上に置く。
        fsExitButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)),
            for: .normal
        )
        fsExitButton.tintColor = .white
        fsExitButton.addTarget(self, action: #selector(exitFullscreen), for: .touchUpInside)
        fsExitButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            fsExitButton.widthAnchor.constraint(equalToConstant: 44),
            fsExitButton.heightAnchor.constraint(equalToConstant: 44),
        ])
        fsTitleLabel.text = program.title
        fsTitleLabel.textColor = .white
        fsTitleLabel.font = .scaledSystemFont(ofSize: 16, weight: .bold)
        fsTitleLabel.numberOfLines = 1
        fsTitleLabel.lineBreakMode = .byTruncatingTail
        fsTitleLabel.shadowColor = UIColor.black.withAlphaComponent(0.6)
        fsTitleLabel.shadowOffset = CGSize(width: 0, height: 1)
        fsTopGradient.translatesAutoresizingMaskIntoConstraints = false
        fsTopGradient.isHidden = true
        videoContainer.addSubview(fsTopGradient)
        fsTopBar.axis = .horizontal
        fsTopBar.spacing = 12
        fsTopBar.alignment = .center
        fsTopBar.addArrangedSubview(fsExitButton)
        fsTopBar.addArrangedSubview(fsTitleLabel)
        fsTopBar.translatesAutoresizingMaskIntoConstraints = false
        fsTopBar.isHidden = true
        videoContainer.addSubview(fsTopBar)
        NSLayoutConstraint.activate([
            fsTopGradient.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            fsTopGradient.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            fsTopGradient.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
            fsTopGradient.heightAnchor.constraint(equalToConstant: 66),
            fsTopBar.topAnchor.constraint(equalTo: videoContainer.safeAreaLayoutGuide.topAnchor, constant: 8),
            fsTopBar.leadingAnchor.constraint(equalTo: videoContainer.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            fsTopBar.trailingAnchor.constraint(equalTo: videoContainer.safeAreaLayoutGuide.trailingAnchor, constant: -12),
        ])

        // 小さい窓へ移る「⌄」ボタン。以前は上の帯 (ナビゲーション
        // バー) の左端にあったが、帯を外したため、映像の左上に
        // 重ねて出す。操作帯と一緒に透明度で出し入れし、置き場所は
        // 全画面の上部帯の左端にそろえる。小さい窓への受け口が
        // 無い開き方では出さない (出し分けは
        // refreshMinimizeOverlayButton)。
        minimizeOverlayButton.setImage(
            UIImage(systemName: "chevron.down",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)),
            for: .normal)
        minimizeOverlayButton.tintColor = .white
        minimizeOverlayButton.accessibilityLabel = "小さい窓にする"
        minimizeOverlayButton.addTarget(self, action: #selector(minimizeOverlayTapped), for: .touchUpInside)
        minimizeOverlayButton.translatesAutoresizingMaskIntoConstraints = false
        // 明るい映像の上でも絵が読めるよう、絵そのものに軽い影を
        // 付ける (小さい窓のボタンと同じ)。
        if let layer = minimizeOverlayButton.imageView?.layer {
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.55
            layer.shadowRadius = 2.5
            layer.shadowOffset = CGSize(width: 0, height: 1)
        }
        minimizeOverlayButton.isHidden = true
        videoContainer.addSubview(minimizeOverlayButton)
        NSLayoutConstraint.activate([
            minimizeOverlayButton.topAnchor.constraint(
                equalTo: videoContainer.safeAreaLayoutGuide.topAnchor, constant: 8),
            minimizeOverlayButton.leadingAnchor.constraint(
                equalTo: videoContainer.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            minimizeOverlayButton.widthAnchor.constraint(equalToConstant: 44),
            minimizeOverlayButton.heightAnchor.constraint(equalToConstant: 44),
        ])
        refreshMinimizeOverlayButton()

        // 時計は映像の右上に重ねて出す (操作の帯には入れない)。
        // 左上の「⌄」と高さをそろえ、出し入れも操作帯と一緒に
        // 透明度で行う (applyControlsVisibility)。文字の大きさと
        // 色は、時刻表示 (帯の左端) とそろえる。明るい映像の上でも
        // 読めるよう、文字に軽い影を付ける (「⌄」の絵の影と同じ考え)。
        clockLabel.font = .scaledMonospacedDigitSystemFont(ofSize: 13, weight: .regular)
        clockLabel.textColor = AppPalette.text
        clockLabel.shadowColor = UIColor.black.withAlphaComponent(0.65)
        clockLabel.shadowOffset = CGSize(width: 0, height: 1)
        clockLabel.isUserInteractionEnabled = false
        clockLabel.translatesAutoresizingMaskIntoConstraints = false
        videoContainer.addSubview(clockLabel)
        NSLayoutConstraint.activate([
            clockLabel.centerYAnchor.constraint(equalTo: minimizeOverlayButton.centerYAnchor),
            clockLabel.trailingAnchor.constraint(
                equalTo: videoContainer.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ])
        // 1秒ごとに表示を合わせる。
        updateClockLabel()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.updateClockLabel()
        }

        // MARK: 映像の下の情報欄 (Web 版パネル)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.backgroundColor = AppPalette.background
        view.addSubview(scrollView)

        // パネルの入れ物。情報欄と全く同じ場所に重ね、パネルを
        // 開いたときだけ情報欄と切り替える (映像は上に残る)。
        // 上端は情報欄の上端に付けるため、設定パネルの置き方で
        // 情報欄が下がるときは入れ物も一緒に下がる。
        panelContainer.translatesAutoresizingMaskIntoConstraints = false
        panelContainer.isHidden = true
        view.addSubview(panelContainer)
        NSLayoutConstraint.activate([
            panelContainer.topAnchor.constraint(equalTo: scrollView.topAnchor),
            panelContainer.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            panelContainer.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            panelContainer.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
        ])

        // コメント一覧の表。コメントカードから開くパネルの中に敷く
        // (パネルの組み立ては panelContent(for:) が担う)。
        // 行は本文 (13pt) + 右端に時刻 (Web 版コメント一覧の並び)。
        commentTableView.backgroundColor = AppPalette.background
        commentTableView.separatorColor = AppPalette.pressed
        commentTableView.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        commentTableView.contentInset = UIEdgeInsets(top: 4, left: 0, bottom: 8, right: 0)
        commentTableView.rowHeight = UITableView.automaticDimension
        commentTableView.estimatedRowHeight = 34
        commentTableView.dataSource = self
        commentTableView.delegate = self
        commentTableView.register(CommentListCell.self, forCellReuseIdentifier: CommentListCell.reuseIdentifier)
        commentTableView.translatesAutoresizingMaskIntoConstraints = false

        // シリーズタブの表。カードは録画一覧と同じ VideoCell を使い、
        // 面の形 (角丸と区切り線) も録画一覧に合わせる。地は情報欄と
        // 同じページ地で、区切り線はセル側の面が持つため表側は出さない。
        seriesTableView.backgroundColor = AppPalette.background
        seriesTableView.separatorStyle = .none
        seriesTableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
        seriesTableView.rowHeight = UITableView.automaticDimension
        seriesTableView.estimatedRowHeight = 96
        seriesTableView.dataSource = self
        seriesTableView.delegate = self
        seriesTableView.register(VideoCell.self, forCellReuseIdentifier: VideoCell.reuseID)
        seriesTableView.register(SeriesRowCell.self, forCellReuseIdentifier: SeriesRowCell.reuseID)
        seriesTableView.translatesAutoresizingMaskIntoConstraints = false
        seriesContainer.addSubview(seriesTableView)
        // シリーズの状態を伝える文字 (読み込み中・属していない・失敗)。
        // 表の上に重ねて、中央に出す。
        seriesStatusLabel.font = .scaledSystemFont(ofSize: 13)
        seriesStatusLabel.textColor = AppPalette.metaText
        seriesStatusLabel.textAlignment = .center
        seriesStatusLabel.numberOfLines = 0
        seriesStatusLabel.isHidden = true
        seriesStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        seriesContainer.addSubview(seriesStatusLabel)
        NSLayoutConstraint.activate([
            seriesTableView.topAnchor.constraint(equalTo: seriesContainer.topAnchor),
            seriesTableView.bottomAnchor.constraint(equalTo: seriesContainer.bottomAnchor),
            seriesTableView.leadingAnchor.constraint(equalTo: seriesContainer.leadingAnchor),
            seriesTableView.trailingAnchor.constraint(equalTo: seriesContainer.trailingAnchor),
            seriesStatusLabel.centerXAnchor.constraint(equalTo: seriesContainer.centerXAnchor),
            seriesStatusLabel.centerYAnchor.constraint(equalTo: seriesContainer.centerYAnchor),
            seriesStatusLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: seriesContainer.leadingAnchor, constant: 32),
            seriesStatusLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: seriesContainer.trailingAnchor, constant: -32),
        ])

        // Twitter パネルの中身。Twitter カードから開くシートの中に
        // 敷く。お知らせはこの画面のメッセージ表示へつなぐ。
        // 録画では局タグの初期値は無い (文脈は空)。
        twitterPanel.translatesAutoresizingMaskIntoConstraints = false
        twitterPanel.onNotice = { [weak self] text in
            self?.messageLabel.text = text
        }
        // 空表示 (取得中・0件・失敗で文を出し分ける)。
        commentEmptyLabel.textColor = AppPalette.metaText
        commentEmptyLabel.font = .scaledSystemFont(ofSize: 13)
        commentEmptyLabel.numberOfLines = 0
        commentEmptyLabel.textAlignment = .center
        updateCommentEmptyState()

        messageLabel.textColor = .systemYellow
        messageLabel.font = .scaledSystemFont(ofSize: 12.5)
        messageLabel.numberOfLines = 0
        messageLabel.isHidden = true

        // 番組名: パネルの見出し (19pt 太字)。[字] [再] などの印は、
        // Web 版と同じピンク地の印に描き分ける (題名の文字列のままにはしない)。
        infoTitleLabel.font = .scaledSystemFont(ofSize: 19, weight: .bold)
        infoTitleLabel.attributedText = decoratedProgramTitle(
            program.title, font: infoTitleLabel.font, textColor: AppPalette.text,
            lineHeightMultiple: 1.45)
        // YouTube の再生画面と同じく、番組名は2行まで。収まらない
        // ときは「…」で省略せず、右端を薄く消して見せる
        // (updateTitleFade。NEXT の行と同じやり方)。全文は説明でも出る。
        infoTitleLabel.numberOfLines = 2
        infoTitleLabel.lineBreakMode = .byWordWrapping

        // 説明は番組名のタップで開く (YouTube の再生画面と同じ
        // 出し方。以前は映像の下に説明カードを常時出していた)。
        // 題名の横に印は置かない。説明も詳細も無い録画では
        // タップも付けない (開く中身が無いため)。
        titleRowView.addArrangedSubview(infoTitleLabel)
        titleRowView.axis = .horizontal
        titleRowView.alignment = .top
        titleRowView.spacing = 8
        let hasDescriptionText = !(program.description?.isEmpty ?? true)
        let hasDetailText = program.detail?.contains { !$0.value.isEmpty } ?? false
        if hasDescriptionText || hasDetailText {
            titleRowView.addGestureRecognizer(
                UITapGestureRecognizer(target: self, action: #selector(openDescriptionSheet)))
            titleRowView.isAccessibilityElement = true
            titleRowView.accessibilityTraits = .button
            titleRowView.accessibilityLabel = program.title
            titleRowView.accessibilityHint = "説明を開きます"
        }

        // 局の並び: ロゴ 44x36 (角丸 3pt) + 「Ch: 番号 局名」14pt + 時刻 12.5pt。
        logoImageView.backgroundColor = AppPalette.placeholder
        logoImageView.contentMode = .scaleAspectFill
        logoImageView.clipsToBounds = true
        logoImageView.layer.cornerRadius = 4
        if let channel = program.channel {
            channelLabel.text = channel.channel_number.map { "Ch: \($0) \(channel.name)" } ?? channel.name
        } else {
            channelLabel.text = "チャンネル情報なし"
        }
        channelLabel.textColor = AppPalette.text
        channelLabel.font = .scaledSystemFont(ofSize: 14)
        channelLabel.numberOfLines = 1
        channelLabel.lineBreakMode = .byTruncatingTail
        programTimeLabel.text = programTimeText()
        programTimeLabel.textColor = AppPalette.metaText
        programTimeLabel.font = .scaledSystemFont(ofSize: 12.5)
        let channelTexts = UIStackView(arrangedSubviews: [channelLabel, programTimeLabel])
        channelTexts.axis = .vertical
        channelTexts.spacing = 2
        let broadcasterRow = UIStackView(arrangedSubviews: [logoImageView, channelTexts])
        broadcasterRow.axis = .horizontal
        broadcasterRow.spacing = 12
        broadcasterRow.alignment = .center
        NSLayoutConstraint.activate([
            logoImageView.widthAnchor.constraint(equalToConstant: 44),
            logoImageView.heightAnchor.constraint(equalToConstant: 36),
        ])
        loadChannelLogo()

        // 説明の本文は情報欄には出さない。番組名のタップで開く
        // シートの中で読む (シートの中身は makeDescriptionSheetContent)。

        // ジャンルの印: Web 版パネルと同じく「大分類 / 中分類」の印を流して並べる。
        // 地は background-lighten-2、角丸 4pt、字は 10.5pt、内側の余白は 3pt、
        // 印の間隔は横 4pt・行間 4pt。材料が無ければ行ごと出さない。
        genreFlowView.horizontalSpacing = 4
        genreFlowView.verticalSpacing = 4
        if let genres = program.genres, !genres.isEmpty {
            for genre in genres {
                let chip = BadgeLabel()
                chip.text = "\(genre.major) / \(genre.middle)"
                chip.font = .scaledSystemFont(ofSize: 10.5)
                chip.textColor = AppPalette.text
                chip.backgroundColor = AppPalette.pressed
                chip.layer.cornerRadius = 4
                chip.clipsToBounds = true
                chip.textInsets = UIEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
                genreFlowView.addSubview(chip)
            }
        } else {
            genreFlowView.isHidden = true
        }

        // 録画期間とコメント数の状態行: 12.5pt、色は text-darken-1。
        // コメント数は、過去ログコメントが取得できたときに後から足される。
        statusLabel.textColor = AppPalette.metaText
        statusLabel.font = .scaledSystemFont(ofSize: 12.5)
        statusLabel.numberOfLines = 0
        updateStatusText()

        // 詳細情報の節 (出演者など) は、説明のシートの中に説明の
        // 全文と一緒に並べる (makeDescriptionSheetContent が組み立てる)。
        // 情報欄そのものには出さない。

        // 操作の小さなボタン群 (Web 版パネルのボタンの形で直接並べる)。
        // 画質・モバイル回線向け画質・再生速度・音声のみ再生は、本家と
        // 同じく設定パネル (歯車) の中だけに置き、ここには出さない
        // (パネル側の行は buildSettingsPanelRows に同じ受け口がある)。
        protectButton.setTitle(currentProtected ? "保護を外す" : "保護する", for: .normal)
        protectButton.setImage(
            playerActionIcon(named: currentProtected
                ? "ic_fluent_lock_open_24_regular" : "ic_fluent_lock_closed_24_regular"),
            for: .normal)
        protectButton.addTarget(self, action: #selector(toggleProtection), for: .touchUpInside)
        mylistButton.addTarget(self, action: #selector(toggleMylist), for: .touchUpInside)
        updateMylistButtonTitle()
        watchedButton.setTitle("視聴済みにする", for: .normal)
        watchedButton.setImage(
            playerActionIcon(named: "ic_fluent_checkmark_circle_24_regular"), for: .normal)
        watchedButton.addTarget(self, action: #selector(markWatched), for: .touchUpInside)
        watchedButton.isHidden = recordingInProgress || (program.watched_ratio ?? 0) >= 1
        // おやすみタイマー (Web 版パネルのボタンと同じ)。絵は本家と
        // 同じ Fluent の timer-16-filled (18px) で、文と色は状態に
        // 合わせて updateSleepTimerButton で合わせる。
        sleepTimerButton.setImage(Self.sleepTimerChipIcon(), for: .normal)
        sleepTimerButton.addTarget(self, action: #selector(cycleSleepTimer), for: .touchUpInside)
        // ダウンロード (オフライン再生用)。出し分けと文言は
        // refreshDownloadButton で合わせる。
        downloadButton.setTitle("ダウンロード", for: .normal)
        downloadButton.setImage(
            playerActionIcon(named: "ic_fluent_arrow_download_24_regular"), for: .normal)
        downloadButton.addTarget(self, action: #selector(downloadButtonTapped), for: .touchUpInside)
        downloadButton.isHidden = true
        // 拡張版の再生画面まわりのボタン (Web 版パネルの並びに合わせ、
        // 前の話・次の話・場面一覧・しおりを追加・ダイジェスト再生・
        // コメント検索の順)。前後は有無が分かるまで隠し、場面一覧は
        // 場面の画像の材料が無い録画では出さず、ダイジェスト再生は
        // 見どころ区間が取れるまで出さない。
        prevEpisodeButton.setTitle("前の話", for: .normal)
        prevEpisodeButton.setImage(playerActionSymbol("backward.end.fill"), for: .normal)
        prevEpisodeButton.addTarget(self, action: #selector(goToPreviousEpisode), for: .touchUpInside)
        prevEpisodeButton.isHidden = true
        nextEpisodeButton.setTitle("次の話", for: .normal)
        nextEpisodeButton.setImage(
            playerActionIcon(named: "ic_fluent_next_20_filled"), for: .normal)
        nextEpisodeButton.addTarget(self, action: #selector(goToNextEpisode), for: .touchUpInside)
        nextEpisodeButton.isHidden = true
        sceneListButton.setTitle("場面一覧", for: .normal)
        sceneListButton.setImage(
            playerActionIcon(named: "ic_fluent_image_multiple_24_regular"), for: .normal)
        sceneListButton.addTarget(self, action: #selector(showSceneList), for: .touchUpInside)
        sceneListButton.isHidden = seekTileInfo == nil
        addBookmarkButton.setTitle("しおりを追加", for: .normal)
        addBookmarkButton.setImage(playerActionSymbol("bookmark.fill"), for: .normal)
        addBookmarkButton.addTarget(self, action: #selector(addBookmark), for: .touchUpInside)
        digestButton.setTitle("ダイジェスト再生", for: .normal)
        digestButton.setImage(playerActionSymbol("forward.fill"), for: .normal)
        digestButton.addTarget(self, action: #selector(toggleDigestPlayback), for: .touchUpInside)
        digestButton.isHidden = true
        commentSearchButton.setTitle("コメント検索", for: .normal)
        commentSearchButton.setImage(
            playerActionIcon(named: "ic_fluent_search_16_filled"), for: .normal)
        commentSearchButton.addTarget(self, action: #selector(showCommentSearch), for: .touchUpInside)
        nextReserveButton.setTitle("次回を予約", for: .normal)
        nextReserveButton.setImage(playerActionSymbol("calendar.badge.clock"), for: .normal)
        nextReserveButton.addTarget(self, action: #selector(reserveNextBroadcast), for: .touchUpInside)
        seriesReserveButton.setTitle("シリーズ予約", for: .normal)
        seriesReserveButton.setImage(playerActionSymbol("calendar"), for: .normal)
        seriesReserveButton.addTarget(self, action: #selector(createSeriesReservation), for: .touchUpInside)
        for button in [protectButton, mylistButton, watchedButton, sleepTimerButton,
                       prevEpisodeButton, nextEpisodeButton, sceneListButton, addBookmarkButton, digestButton, commentSearchButton,
                       nextReserveButton, seriesReserveButton, downloadButton] {
            stylePlayerCapsule(button)
        }
        updateSleepTimerButton()
        // 操作の並びは、YouTube の再生画面と同じカプセル形ボタンの
        // 横並び1行にする。入りきらない分は横スクロールで届く。
        // ボタンの出し分け (隠す条件) は従来どおりで、隠れたボタンは
        // 並びの側が自動で詰める。
        actionScrollView.showsHorizontalScrollIndicator = false
        actionScrollView.translatesAutoresizingMaskIntoConstraints = false
        actionButtonStack.axis = .horizontal
        actionButtonStack.spacing = 8
        actionButtonStack.alignment = .center
        actionButtonStack.translatesAutoresizingMaskIntoConstraints = false
        actionScrollView.addSubview(actionButtonStack)
        NSLayoutConstraint.activate([
            actionButtonStack.topAnchor.constraint(equalTo: actionScrollView.contentLayoutGuide.topAnchor),
            actionButtonStack.bottomAnchor.constraint(equalTo: actionScrollView.contentLayoutGuide.bottomAnchor),
            actionButtonStack.leadingAnchor.constraint(equalTo: actionScrollView.contentLayoutGuide.leadingAnchor),
            actionButtonStack.trailingAnchor.constraint(equalTo: actionScrollView.contentLayoutGuide.trailingAnchor),
            actionButtonStack.heightAnchor.constraint(equalTo: actionScrollView.frameLayoutGuide.heightAnchor),
        ])
        // ボタンの出し分けと並び (本家パネルの並びに合わせる):
        // マイリストに追加・(前の話・次の話)・場面一覧・しおりを追加・
        // ダイジェスト再生・コメント検索・次回を予約・シリーズ予約・
        // おやすみタイマーの順。保護・視聴済み・ダウンロードはアプリ
        // 側の追加分として、並びの末尾に置く。
        // 出し分けは従来どおり: 前の話・次の話、場面一覧、しおり、保護は
        // 改造版サーバーが要るため、それぞれの個別トグルの対象。
        // ダイジェスト再生とコメント検索はアプリだけで完結するため
        // 常時出す。次回を予約とシリーズ予約は予約機能と同じ条件
        // (後ろ側が EDCB のとき) に寄せ、常時出す (EDCB でないときは、
        // 実行時に予約機能と同じ知らせ文が出る)。
        var infoButtons: [UIButton]
        if isOfflineMode {
            // 端末内モードでは、サーバー前提のボタン (前後の話・場面
            // 一覧・しおり・ダイジェスト・コメント検索・予約・保護・
            // マイリスト・視聴済み・ダウンロード) は出さない。残るのは
            // おやすみタイマーだけ (再生速度は設定パネルの中にある)。
            infoButtons = [sleepTimerButton]
        } else {
            infoButtons = [mylistButton]
            if AppEdition.episodeNavigationEnabled {
                infoButtons += [prevEpisodeButton, nextEpisodeButton]
            }
            if AppEdition.bookmarksAndScenesEnabled {
                infoButtons += [sceneListButton, addBookmarkButton]
            }
            infoButtons += [digestButton, commentSearchButton,
                            nextReserveButton, seriesReserveButton, sleepTimerButton]
            if AppEdition.protectionEnabled {
                infoButtons += [protectButton]
            }
            infoButtons += [watchedButton, downloadButton]
        }
        for button in infoButtons {
            actionButtonStack.addArrangedSubview(button)
        }
        refreshDownloadButton()

        // パネルの入り口のカード (コメント・シリーズ・Twitter を
        // 1枚にまとめ、横スワイプで切り替える)。説明はカードでは
        // なく番組名のタップで開く形にした。出し分けは従来のタブの
        // 出し分けと同じ条件で、組み直しは refreshInfoTabVisibility
        // が担う。
        buildPanelCarousel()
        // 「次に観る」の欄は、番組情報の並びの末尾に置く (パネルの
        // 切り替えには関わらない)。中身が無ければ欄ごと隠れる。
        buildUpNextSection()

        // 情報欄の縦並び (YouTube の再生画面の順): 知らせ → 番組名 →
        // 局の並び → 操作のカプセル行 → 状態行 → ジャンル →
        // パネルのカード → 次に観る。操作は番組名の近くへ上げ、
        // 録画期間・ジャンルなどの詳細はその下に置く。
        let infoStack = UIStackView(arrangedSubviews: [
            messageLabel, titleRowView, broadcasterRow, actionScrollView,
            statusLabel, genreFlowView, panelCarousel, upNextContainer,
        ])
        infoStack.axis = .vertical
        infoStack.spacing = 12
        infoStack.isLayoutMarginsRelativeArrangement = true
        infoStack.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        infoStack.setCustomSpacing(12, after: titleRowView)
        infoStack.setCustomSpacing(12, after: broadcasterRow)
        infoStack.setCustomSpacing(14, after: actionScrollView)
        infoStack.setCustomSpacing(8, after: statusLabel)
        infoStack.setCustomSpacing(14, after: genreFlowView)
        scrollView.addSubview(infoStack)

        // 映像の高さは「幅なりの 16:9」と「情報欄の最低限 (120pt) を残して収まる高さ」の
        // 小さい方にする (横向きで 16:9 のまま広げると上下が画面からはみ出して
        // 切れて見えるため)。実際の値は viewDidLayoutSubviews で決める。
        let heightConstraint = videoContainer.heightAnchor.constraint(equalToConstant: 200)
        videoHeightConstraint = heightConstraint

        // 映像の枠・字幕・コメントは置き場所を変えないため、決まりは
        // 最初から有効にするだけ (全画面では入れ物が広がるのに合わせ、
        // 中身もそのまま広がる)。
        NSLayoutConstraint.activate([
            surfaceView.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            surfaceView.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor),
            surfaceView.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            surfaceView.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
            // 字幕の重ね物は映像の枠いっぱいに広げる。
            captionOverlayView.topAnchor.constraint(equalTo: surfaceView.topAnchor),
            captionOverlayView.bottomAnchor.constraint(equalTo: surfaceView.bottomAnchor),
            captionOverlayView.leadingAnchor.constraint(equalTo: surfaceView.leadingAnchor),
            captionOverlayView.trailingAnchor.constraint(equalTo: surfaceView.trailingAnchor),
            // コメントの重ね物は、映像の枠の外側 (操作帯の下) いっぱいに広げる。
            commentOverlay.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            commentOverlay.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor),
            commentOverlay.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            commentOverlay.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
        ])

        // 縦向きで設定を開いたときに後ろを薄暗くする覆い。設定
        // パネルより先に足し、パネルの下に重なるようにする。
        // 最初は隠しておき、下寄せの置き方で開いたときだけ出す。
        settingsCoverView.backgroundColor = UIColor(white: 0, alpha: 0.5)
        settingsCoverView.translatesAutoresizingMaskIntoConstraints = false
        settingsCoverView.isHidden = true
        settingsCoverView.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(settingsCoverTapped)))
        view.addSubview(settingsCoverView)
        NSLayoutConstraint.activate([
            settingsCoverView.topAnchor.constraint(equalTo: view.topAnchor),
            settingsCoverView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            settingsCoverView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            settingsCoverView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        // 再生中の設定パネル。一番上に出るよう、他の部品の後に足す。
        // 置き場所は3通り (横向きの通常画面では映像の下へ固定、
        // 縦向きの通常画面では画面の下に寄せて重ね、全画面では映像へ
        // 重ねる浮き箱) を控えに持ち、開閉と画面の形に合わせて
        // 入れ替える (applySettingsPanelPlacement)。
        settingsPanel.translatesAutoresizingMaskIntoConstraints = false
        settingsPanel.isHidden = true
        settingsPanel.clipsToBounds = true
        settingsPanel.onClose = { [weak self] in self?.closeSettingsPanel() }
        // 選択肢の一覧へ進む・戻ると中身の高さが変わるため、
        // 開いている間は置き場所の高さを追随させる。
        settingsPanel.onContentHeightChanged = { [weak self] in
            guard let self, self.settingsPanelOpen else { return }
            UIView.animate(withDuration: 0.25) {
                self.applySettingsPanelPlacement()
                self.view.layoutIfNeeded()
            }
        }
        view.addSubview(settingsPanel)
        let dockedHeight = settingsPanel.heightAnchor.constraint(equalToConstant: 0)
        settingsPanelDockedHeightConstraint = dockedHeight
        settingsPanelDockedConstraints = [
            settingsPanel.topAnchor.constraint(equalTo: videoContainer.bottomAnchor),
            settingsPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            settingsPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dockedHeight,
        ]
        let overlayHeight = settingsPanel.heightAnchor.constraint(equalToConstant: 0)
        settingsPanelOverlayHeightConstraint = overlayHeight
        let overlayWidth = settingsPanel.widthAnchor.constraint(equalToConstant: 320)
        settingsPanelOverlayWidthConstraint = overlayWidth
        settingsPanelOverlayConstraints = [
            // 全画面では、手本 (YouTube の再生設定) に寄せて中央に
            // 置いたカードにする。以前の右端の細い箱 (幅 210pt) では
            // 項目名が途中で切れた。幅は置き直しのときに画面の幅から
            // 決める (上限 480pt、左右に 24pt ずつ空ける)。
            overlayWidth,
            settingsPanel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            settingsPanel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            settingsPanel.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            settingsPanel.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            overlayHeight,
        ]
        let bottomHeight = settingsPanel.heightAnchor.constraint(equalToConstant: 0)
        settingsPanelBottomHeightConstraint = bottomHeight
        settingsPanelBottomConstraints = [
            // 縦向きの下寄せは、本家のスマホ縦の形 (画面の下側に
            // 重なり、後ろは暗い覆い、映像は上に出たまま) に合わせ、
            // 左右いっぱい・下はセーフエリア分・高さは中身に合わせる。
            settingsPanel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            settingsPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            settingsPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomHeight,
        ]
        // 情報欄の上端は、固定の出し方では設定パネルの下端に付け、
        // 下寄せと全画面では映像の下端に付ける。
        infoTopPanelConstraints = [
            scrollView.topAnchor.constraint(equalTo: settingsPanel.bottomAnchor),
        ]
        infoTopVideoConstraints = [
            scrollView.topAnchor.constraint(equalTo: videoContainer.bottomAnchor),
        ]

        // L字画面のクロップの調整パネル。設定パネルと全く同じ枠に
        // 重ねて出す (枠の決まりは設定パネル側が持つ)。
        cropPanel.translatesAutoresizingMaskIntoConstraints = false
        cropPanel.isHidden = true
        cropPanel.clipsToBounds = true
        cropPanel.onBack = { [weak self] in self?.closeCropPanel() }
        cropPanel.onValuesChanged = { [weak self] values in
            guard let self else { return }
            SettingsStore.shared.lshapedScreenCrop = values
            self.applyCropTransform()
        }
        view.addSubview(cropPanel)
        NSLayoutConstraint.activate([
            cropPanel.topAnchor.constraint(equalTo: settingsPanel.topAnchor),
            cropPanel.bottomAnchor.constraint(equalTo: settingsPanel.bottomAnchor),
            cropPanel.leadingAnchor.constraint(equalTo: settingsPanel.leadingAnchor),
            cropPanel.trailingAnchor.constraint(equalTo: settingsPanel.trailingAnchor),
        ])

        // 操作帯の高さは、本家 (DPlayer) と同じく帯 50pt + 下の
        // 余白 6pt の 56pt (refreshControlsHeight)。
        controlsHeightConstraint = controlsContainer.heightAnchor.constraint(equalToConstant: 56)
        // グラデーションは操作帯とシークバーの両方を覆う。
        gradientHeightConstraint = bottomGradient.heightAnchor.constraint(equalToConstant: 80)
        // 映像の入れ物の上端の決まりは控えに持ち、全画面へ移るときに
        // 画面いっぱいの決まり (下) へ切り替える。
        let containerTop = videoContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        videoContainerTopConstraint = containerTop
        videoContainerFullscreenConstraints = [
            videoContainer.topAnchor.constraint(equalTo: view.topAnchor),
            videoContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]
        // 操作帯の下端の決まりは2通り (縦向きはシークバーの上、
        // 全画面は映像の一番下)。最初は縦向きの置き方を有効にする
        // (入れ替えは applySeekBarPlacement)。
        let controlsBottomDocked = controlsContainer.bottomAnchor.constraint(
            equalTo: seekBarContainer.topAnchor)
        controlsBottomDockedConstraint = controlsBottomDocked
        controlsBottomFullscreenConstraint = controlsContainer.bottomAnchor.constraint(
            equalTo: videoContainer.bottomAnchor)
        NSLayoutConstraint.activate([
            containerTop,
            videoContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            heightConstraint,
            bottomGradient.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            bottomGradient.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
            bottomGradient.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor),
            gradientHeightConstraint!,
            controlsContainer.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            controlsContainer.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
            controlsBottomDocked,
            controlsHeightConstraint!,
            centerTransport.centerXAnchor.constraint(equalTo: videoContainer.centerXAnchor),
            centerTransport.centerYAnchor.constraint(equalTo: videoContainer.centerYAnchor),
            controlsStackView.leadingAnchor.constraint(equalTo: controlsContainer.leadingAnchor, constant: 16),
            controlsStackView.trailingAnchor.constraint(equalTo: controlsContainer.trailingAnchor, constant: -16),
            controlsStackView.bottomAnchor.constraint(equalTo: controlsContainer.bottomAnchor, constant: -6),
            // 情報欄は、映像 (固定の出し方では開いた設定パネル) の
            // 下から画面の下端までの間を使う。上端の決まりは置き方に
            // 合わせて入れ替えるため、ここには入れない。
            // パネルの中身 (コメント・シリーズ・Twitter) は入れ物の
            // 中に敷くため、ここには出てこない。
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            infoStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            infoStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            infoStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            infoStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            infoStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
        // 設定パネルの固定の決まりは、閉じている間 (高さ 0) も有効に
        // しておく (情報欄の上端がパネルの下端に付くため)。情報欄の
        // 上端も、最初は固定の出し方に合わせた決まりを有効にする
        // (置き方が替わるたびに入れ替える)。
        NSLayoutConstraint.activate(settingsPanelDockedConstraints)
        NSLayoutConstraint.activate(infoTopPanelConstraints)
        // シークバーはグラデーションより上に出す (グラデーションは
        // 操作を受けないため触る分には困らないが、下に置くと帯が
        // グラデーションの黒に沈んで見えにくくなる)。
        videoContainer.bringSubviewToFront(seekBarContainer)
    }

    /// 局ロゴを読み込む (取れなければ読み込み前の地のまま)。
    private func loadChannelLogo() {
        guard let channel = program.channel else { return }
        let channelID = channel.id
        Task { [weak self] in
            guard let data = try? await APIClient.shared.fetchChannelLogo(channelID: channelID),
                  let image = UIImage(data: data) else { return }
            self?.logoImageView.image = image
        }
    }

    /// 放送時刻の表示 (Web 版パネルの局の並びの時刻と同じ形。分数まで出す)。
    private func programTimeText() -> String {
        guard let start = program.startDate, let end = program.endDate else { return "" }
        let startFormatter = DateFormatter()
        startFormatter.dateFormat = "yyyy/MM/dd (E) HH:mm"
        startFormatter.locale = Locale(identifier: "ja_JP")
        startFormatter.timeZone = BroadcastTime.timeZone
        let endFormatter = DateFormatter()
        endFormatter.dateFormat = "HH:mm"
        endFormatter.locale = Locale(identifier: "ja_JP")
        endFormatter.timeZone = BroadcastTime.timeZone
        let minutes = TimeFormat.minutesText(durationSeconds: program.duration)
        return TimeFormat.apply28HourClock("\(startFormatter.string(from: start)) ～ \(endFormatter.string(from: end)) (\(minutes)分)")
    }

    /// 「録画期間: 〜」の状態行 (Web 版パネルと同じく秒まで出す)。
    /// 録画の開始・終了が取れないときは空 (行ごと隠す)。
    private func recordingStatusText() -> String? {
        guard let start = program.recorded_video.recordingStartDate else { return nil }
        let text = TimeFormat.recordingPeriodText(
            start: start,
            end: program.recorded_video.recordingEndDate ?? program.endDate,
            durationSeconds: program.recorded_video.duration
        )
        guard !text.isEmpty else { return nil }
        let partial = program.isPartiallyRecorded ? "(一部のみ録画)" : ""
        return "録画期間: \(partial)\n\(text)"
    }

    private func configure(_ button: UIButton, symbol: String, pointSize: CGFloat, action: Selector) {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        button.setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func makeQualityMenu() -> UIMenu {
        // 選択肢の表示は設定画面と同じく、データ量と平均ビットレート付き。
        // 数値は現在の区分の通信節約モードの有無で切り替わる。
        let dataSaver = SettingsStore.shared.dataSaverMode(media: .video, profile: profile)
        return UIMenu(children: SettingsStore.qualities.map { q in
            UIAction(title: SettingsStore.qualityDisplayName(q, dataSaverMode: dataSaver),
                     state: q == quality ? .on : .off) { [weak self] _ in
                self?.userSwitchQuality(q)
            }
        })
    }

    /// 利用者が画質を選んだときの切り替え。切り替えた画質は、現在の区分の
    /// 既定画質として設定へ書き戻す (次回も最後に選んだ画質で始まるように
    /// するため。Web 版 (改造) の効き方と同じ)。書き戻しは切り替え開始時点と、
    /// 切り替えが完了して再生が再開した時点の両方で行う
    /// (本番 Web 版の追加の直しに合わせた)。
    /// 音声のみの切り替えのような内部の画質変更は、ここを通らないので
    /// 書き戻しの対象にならない。
    private func userSwitchQuality(_ newQuality: String) {
        guard newQuality != quality else { return }
        SettingsStore.shared.setStreamingQuality(newQuality, media: .video, profile: profile)
        pendingQualityWriteBack = newQuality
        switchQuality(newQuality)
        // 設定パネルを開いていれば、値の表示も追いつかせる。
        refreshSettingsPanelRows()
    }

    @objc private func toggleProfile() {
        _ = switchProfile(to: profile == .cellular ? .wifi : .cellular)
    }

    /// 画質プロファイルを手で切り替える (Web 版プレイヤーの設定パネルの
    /// 「モバイル回線向け画質」トグルと同じ)。切り替えた瞬間に選択を
    /// 端末へ保存し (last_quality_profile_type)、次に開くときも引き継ぐ。
    /// 再生は、切り替え後の区分の既定画質で作り直す (再生中の画質は
    /// 引き継がない。Web 版の should_resume_quality: false と同じ)。
    /// 録画の位置は引き継ぐ。
    /// 戻り値は切り替え後に実際に使う画質。
    @discardableResult
    private func switchProfile(to newProfile: PlaybackProfile) -> String {
        guard newProfile != profile else { return quality }
        // 画質の切り替えと同じく、止めていた場合は作り直した後も
        // 止めたままにする。控えるのは再生部品の瞬間の状態では
        // なく再生の意図 (画質の切り替えと同じ理由)。
        let intentPlaying = playbackIntentPlaying
        profile = newProfile
        SettingsStore.shared.lastQualityProfileType = newProfile
        // 設定パネルを開いていれば、トグルの表示も追いつかせる。
        refreshSettingsPanelRows()
        let current = currentPosition()
        // プロファイル切り替え自体は画質の変更ではないので、書き戻しの
        // 控えは持たない。
        pendingQualityWriteBack = nil
        if audioOnly {
            // 音声のみの最中は、映像を戻したときの画質だけ新しい区分の
            // 既定に差し替え、流れ自体は最小画質のまま作り直す。
            qualityBeforeAudioOnly = SettingsStore.shared.streamingQuality(media: .video, profile: newProfile)
        } else {
            quality = SettingsStore.shared.streamingQuality(media: .video, profile: newProfile)
        }
        // 設定パネルを開いていれば、画質の表示も追いつかせる。
        refreshSettingsPanelRows()
        // 画質が変わるのでセッションも作り直す (画質切り替えと同じ)。
        sessionID = UUID().uuidString
        startPlayback(at: current.isFinite ? current : 0)
        if !intentPlaying {
            pauseEngine()
            updatePlayPauseIcon()
        }
        messageLabel.text = newProfile == .cellular
            ? "モバイル回線向けの画質プロファイルに切り替えました。"
            : "Wi-Fi 回線向けの画質プロファイルに切り替えました。"
        return quality
    }

    /// 再生速度を変える。再生中ならその場で効かせ、設定へ書き戻す
    /// (次回も同じ速度で始まる。Web 版 (改造) の効き方と同じ)。
    private func setPlaybackRate(_ rate: Double) {
        SettingsStore.shared.playbackRate = rate
        applyRateToEngines(rate)
        scheduleHideControls()
        // 設定パネルを開いていれば、値の表示も追いつかせる。
        refreshSettingsPanelRows()
        // 音声モードのパネルの速度の表示も追いつかせる。
        if audioPanelOpen {
            refreshAudioModeInfo()
        }
    }

    /// 速度を再生の仕組みへ効かせる (保存はしない)。長押しの
    /// 2倍速のような一時的な速度はこちらを使う。止まっている
    /// 仕組みには効かせない (再開時は playAtCurrentRate が
    /// 保存値に合わせる)。
    private func applyRateToEngines(_ rate: Double) {
#if canImport(VLCKit)
        if let vlcPlayer, vlcPlayer.isPlaying {
            vlcPlayer.rate = Float(rate)
        }
#endif
        if let player, player.rate != 0 {
            player.rate = Float(rate)
        }
        updateNowPlaying()
    }

    // MARK: - 再生速度のカード

    /// 再生速度のカードを用意する (初めて開くときに呼ぶ)。
    /// 画面の下から出るカードで、中身は、現在の倍率の表示、
    /// − と ＋ の丸ボタンに挟まれたスライダー、プリセットの
    /// 並び (YouTube と同じ形)。全画面の横向きでも、画面の
    /// 下端に寄せたカードのままにする。
    private func buildRateCard() {
        rateCardOverlay.isHidden = true
        rateCardOverlay.alpha = 0
        rateCardOverlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rateCardOverlay)
        rateCardDimView.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        rateCardDimView.translatesAutoresizingMaskIntoConstraints = false
        let dimTap = UITapGestureRecognizer(target: self, action: #selector(closePlaybackRateCard))
        rateCardDimView.addGestureRecognizer(dimTap)
        rateCardOverlay.addSubview(rateCardDimView)

        rateCard.backgroundColor = PlayerSettingsPanelView.floatingBackgroundColor
        rateCard.layer.cornerRadius = 16
        rateCard.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        rateCard.translatesAutoresizingMaskIntoConstraints = false
        rateCardOverlay.addSubview(rateCard)

        rateCardValueLabel.textColor = AppPalette.text
        rateCardValueLabel.font = .scaledSystemFont(ofSize: 20, weight: .semibold)
        rateCardValueLabel.textAlignment = .center
        rateCardValueLabel.translatesAutoresizingMaskIntoConstraints = false

        rateCardSlider.minimumValue = Float(SettingsStore.playbackRateRange.lowerBound)
        rateCardSlider.maximumValue = Float(SettingsStore.playbackRateRange.upperBound)
        rateCardSlider.minimumTrackTintColor = .white
        rateCardSlider.maximumTrackTintColor = AppPalette.pressed
        rateCardSlider.thumbTintColor = .white
        rateCardSlider.translatesAutoresizingMaskIntoConstraints = false
        rateCardSlider.addTarget(self, action: #selector(rateSliderChanged), for: .valueChanged)
        let sliderRow = UIStackView(arrangedSubviews: [
            makeRateStepButton(symbolName: "minus", action: #selector(rateStepDown)),
            rateCardSlider,
            makeRateStepButton(symbolName: "plus", action: #selector(rateStepUp)),
        ])
        sliderRow.axis = .horizontal
        sliderRow.alignment = .center
        sliderRow.spacing = 12
        sliderRow.translatesAutoresizingMaskIntoConstraints = false

        let presetRow = UIStackView()
        presetRow.axis = .horizontal
        presetRow.distribution = .fillEqually
        presetRow.spacing = 8
        presetRow.translatesAutoresizingMaskIntoConstraints = false
        ratePresetButtons = SettingsStore.playbackRatePresets.map { preset in
            let button = UIButton(type: .system)
            button.setTitle(preset == 1.0 ? "1.0 (通常)" : Self.ratePresetText(preset), for: .normal)
            button.titleLabel?.font = .scaledSystemFont(ofSize: 14, weight: .medium)
            button.layer.cornerRadius = 18
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.ratePresetTapped(preset) },
                             for: .touchUpInside)
            presetRow.addArrangedSubview(button)
            return button
        }

        let stack = UIStackView(arrangedSubviews: [rateCardValueLabel, sliderRow, presetRow])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        rateCard.addSubview(stack)

        NSLayoutConstraint.activate([
            rateCardOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            rateCardOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rateCardOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            rateCardOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            rateCardDimView.leadingAnchor.constraint(equalTo: rateCardOverlay.leadingAnchor),
            rateCardDimView.trailingAnchor.constraint(equalTo: rateCardOverlay.trailingAnchor),
            rateCardDimView.topAnchor.constraint(equalTo: rateCardOverlay.topAnchor),
            rateCardDimView.bottomAnchor.constraint(equalTo: rateCardOverlay.bottomAnchor),
            rateCard.leadingAnchor.constraint(equalTo: rateCardOverlay.leadingAnchor),
            rateCard.trailingAnchor.constraint(equalTo: rateCardOverlay.trailingAnchor),
            rateCard.bottomAnchor.constraint(equalTo: rateCardOverlay.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: rateCard.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: rateCard.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: rateCard.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: rateCard.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])
    }

    /// プリセットの文。整数の倍率は小数第1位まで、それ以外は
    /// そのままの形で出す (1.25、1.5 など)。
    private static func ratePresetText(_ rate: Double) -> String {
        rate == rate.rounded() ? String(format: "%.1f", rate) : "\(rate)"
    }

    /// カード両端の − と ＋ の丸ボタン。
    private func makeRateStepButton(symbolName: String, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: symbolName,
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)),
                        for: .normal)
        button.tintColor = AppPalette.text
        button.backgroundColor = AppPalette.pressed
        button.layer.cornerRadius = 18
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 36),
            button.heightAnchor.constraint(equalToConstant: 36),
        ])
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    /// 速度のカードを開く (設定パネルの「再生速度」から)。
    /// 設定パネルは閉じてから出す。
    private func openPlaybackRateCard() {
        // カードの用意は初めて開くときに済ませる (開いたときの
        // 用意からは外してある。切り分けのための遅らせ)。
        if !rateCardBuilt {
            buildRateCard()
            rateCardBuilt = true
        }
        closeSettingsPanel()
        refreshRateCard()
        view.bringSubviewToFront(rateCardOverlay)
        rateCardVisible = true
        rateCardOverlay.isHidden = false
        rateCard.transform = CGAffineTransform(translationX: 0, y: 12)
        UIView.animate(withDuration: 0.25) {
            self.rateCardOverlay.alpha = 1
            self.rateCard.transform = .identity
        }
    }

    @objc private func closePlaybackRateCard() {
        guard rateCardVisible else { return }
        rateCardVisible = false
        UIView.animate(withDuration: 0.2, animations: {
            self.rateCardOverlay.alpha = 0
        }, completion: { _ in
            if !self.rateCardVisible {
                self.rateCardOverlay.isHidden = true
            }
        })
    }

    /// カードの表示を、今の速度に合わせる。
    private func refreshRateCard() {
        let rate = SettingsStore.shared.playbackRate
        rateCardSlider.value = Float(rate)
        updateRateCardDisplay(rate: rate)
    }

    private func updateRateCardDisplay(rate: Double) {
        rateCardValueLabel.text = String(format: "%.2fx", rate)
        for (button, preset) in zip(ratePresetButtons, SettingsStore.playbackRatePresets) {
            let selected = abs(preset - rate) < 0.001
            button.backgroundColor = selected ? AppPalette.text : AppPalette.pressed
            button.setTitleColor(selected ? AppPalette.background : AppPalette.text, for: .normal)
        }
    }

    @objc private func rateSliderChanged() {
        let snapped = SettingsStore.snapPlaybackRate(Double(rateCardSlider.value))
            ?? SettingsStore.shared.playbackRate
        rateCardSlider.value = Float(snapped)
        setPlaybackRate(snapped)
        updateRateCardDisplay(rate: snapped)
    }

    @objc private func rateStepDown() {
        adjustRateCard(by: -SettingsStore.playbackRateStep)
    }

    @objc private func rateStepUp() {
        adjustRateCard(by: SettingsStore.playbackRateStep)
    }

    private func adjustRateCard(by delta: Double) {
        let current = SettingsStore.shared.playbackRate
        let next = SettingsStore.snapPlaybackRate(current + delta) ?? current
        setPlaybackRate(next)
        rateCardSlider.value = Float(next)
        updateRateCardDisplay(rate: next)
    }

    private func ratePresetTapped(_ preset: Double) {
        setPlaybackRate(preset)
        rateCardSlider.value = Float(preset)
        updateRateCardDisplay(rate: preset)
    }

    // MARK: - 音声モードのパネル

    /// 音声モードのパネルを用意する (初めて開くときにだけ呼ぶ)。
    /// 並びは音楽プレイヤーの形で、上から、頭 (つまみと閉じる
    /// ボタン)、大きなサムネイル (上げた状態のときだけ)、
    /// 番組名とチャンネル・日時、シークバー (両端に現在位置と
    /// 総時間)、中央の大きな操作、下段の補助の操作。
    /// 置き場所は映像の領域の下で、設定パネルより下に重なる
    /// (設定を開いたらパネルの前に出るように)。
    private func buildAudioPanel() {
        audioPanel.backgroundColor = AppPalette.background
        audioPanel.isHidden = true
        audioPanel.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(audioPanel, belowSubview: settingsCoverView)

        // 頭。中央につまみ、右に閉じるボタンを置く。ここの
        // ドラッグとタップで形を切り替える。
        audioPanelHeaderView.translatesAutoresizingMaskIntoConstraints = false
        audioPanel.addSubview(audioPanelHeaderView)
        let grabber = UIView()
        grabber.backgroundColor = AppPalette.metaText
        grabber.layer.cornerRadius = 2.5
        grabber.isUserInteractionEnabled = false
        grabber.translatesAutoresizingMaskIntoConstraints = false
        audioPanelHeaderView.addSubview(grabber)
        audioPanelCloseButton.setImage(
            UIImage(systemName: "xmark",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)),
            for: .normal)
        audioPanelCloseButton.tintColor = AppPalette.text
        audioPanelCloseButton.accessibilityLabel = "音声モードを閉じる"
        audioPanelCloseButton.addTarget(self, action: #selector(closeAudioPanel), for: .touchUpInside)
        audioPanelCloseButton.translatesAutoresizingMaskIntoConstraints = false
        audioPanelHeaderView.addSubview(audioPanelCloseButton)
        let headerTap = UITapGestureRecognizer(
            target: self, action: #selector(audioPanelHeaderTapped(_:)))
        audioPanelHeaderView.addGestureRecognizer(headerTap)
        audioPanelHeaderPan.addTarget(self, action: #selector(handleAudioPanelPan(_:)))
        audioPanelHeaderPan.delegate = self
        audioPanelHeaderView.addGestureRecognizer(audioPanelHeaderPan)
        NSLayoutConstraint.activate([
            grabber.centerXAnchor.constraint(equalTo: audioPanelHeaderView.centerXAnchor),
            grabber.centerYAnchor.constraint(equalTo: audioPanelHeaderView.centerYAnchor),
            grabber.widthAnchor.constraint(equalToConstant: 36),
            grabber.heightAnchor.constraint(equalToConstant: 5),
            // 閉じるボタンは44×44に広げ、右端は絵の中心の
            // 横位置が今までと変わらないよう2まで寄せる
            // (縦の中心は、頭の高さを広げた分だけ下がる)。
            audioPanelCloseButton.trailingAnchor.constraint(
                equalTo: audioPanelHeaderView.trailingAnchor, constant: -2),
            audioPanelCloseButton.centerYAnchor.constraint(
                equalTo: audioPanelHeaderView.centerYAnchor),
            audioPanelCloseButton.widthAnchor.constraint(equalToConstant: 44),
            audioPanelCloseButton.heightAnchor.constraint(equalToConstant: 44),
        ])

        audioScrollView.translatesAutoresizingMaskIntoConstraints = false
        audioPanel.addSubview(audioScrollView)
        audioContentView.translatesAutoresizingMaskIntoConstraints = false
        audioScrollView.addSubview(audioContentView)
        // 中身のドラッグはパネル側が先に判定し、スクロールは
        // パネル側が落ちてから動く (下向きのドラッグでパネルを
        // 動かせるようにするため)。
        audioPanelBodyPan.addTarget(self, action: #selector(handleAudioPanelPan(_:)))
        audioPanelBodyPan.delegate = self
        audioPanel.addGestureRecognizer(audioPanelBodyPan)
        audioScrollView.panGestureRecognizer.require(toFail: audioPanelBodyPan)

        // サムネイル (16:9)。取れなければ地の上に音符を出す。
        audioThumbnailBox.backgroundColor = AppPalette.panel
        audioThumbnailBox.layer.cornerRadius = 12
        audioThumbnailBox.clipsToBounds = true
        audioThumbnailBox.translatesAutoresizingMaskIntoConstraints = false
        audioThumbnailView.contentMode = .scaleAspectFill
        audioThumbnailView.clipsToBounds = true
        audioThumbnailView.translatesAutoresizingMaskIntoConstraints = false
        audioThumbnailPlaceholder.image = UIImage(
            systemName: "music.note",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 44, weight: .regular))
        audioThumbnailPlaceholder.tintColor = AppPalette.metaText
        audioThumbnailPlaceholder.contentMode = .center
        audioThumbnailPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        audioThumbnailBox.addSubview(audioThumbnailView)
        audioThumbnailBox.addSubview(audioThumbnailPlaceholder)
        NSLayoutConstraint.activate([
            audioThumbnailView.leadingAnchor.constraint(equalTo: audioThumbnailBox.leadingAnchor),
            audioThumbnailView.trailingAnchor.constraint(equalTo: audioThumbnailBox.trailingAnchor),
            audioThumbnailView.topAnchor.constraint(equalTo: audioThumbnailBox.topAnchor),
            audioThumbnailView.bottomAnchor.constraint(equalTo: audioThumbnailBox.bottomAnchor),
            audioThumbnailPlaceholder.centerXAnchor.constraint(equalTo: audioThumbnailBox.centerXAnchor),
            audioThumbnailPlaceholder.centerYAnchor.constraint(equalTo: audioThumbnailBox.centerYAnchor),
            audioThumbnailBox.heightAnchor.constraint(
                equalTo: audioThumbnailBox.widthAnchor, multiplier: 9.0 / 16.0),
        ])

        audioTitleLabel.textColor = AppPalette.text
        audioTitleLabel.font = .scaledSystemFont(ofSize: 18, weight: .semibold)
        audioTitleLabel.numberOfLines = 2
        audioTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        audioMetaLabel.textColor = AppPalette.metaText
        audioMetaLabel.font = .scaledSystemFont(ofSize: 13)
        audioMetaLabel.numberOfLines = 2
        audioMetaLabel.translatesAutoresizingMaskIntoConstraints = false

        // シークバーと、その両端の時刻表示をまとめた入れ物。
        let seekBox = audioSeekBox
        seekBox.translatesAutoresizingMaskIntoConstraints = false
        audioSeekSlider.minimumTrackTintColor = AppPalette.accent
        audioSeekSlider.maximumTrackTintColor = AppPalette.pressed
        audioSeekSlider.thumbTintColor = .white
        audioSeekSlider.translatesAutoresizingMaskIntoConstraints = false
        audioSeekSlider.addTarget(self, action: #selector(audioScrubBegan), for: .touchDown)
        audioSeekSlider.addTarget(self, action: #selector(audioScrubChanged), for: .valueChanged)
        audioSeekSlider.addTarget(self, action: #selector(audioScrubEnded),
                                  for: [.touchUpInside, .touchUpOutside, .touchCancel])
        seekBox.addSubview(audioSeekSlider)
        for label in [audioCurrentTimeLabel, audioDurationTimeLabel] {
            label.textColor = AppPalette.metaText
            label.font = .scaledMonospacedDigitSystemFont(ofSize: 12)
            label.text = "0:00"
            label.translatesAutoresizingMaskIntoConstraints = false
            seekBox.addSubview(label)
        }
        NSLayoutConstraint.activate([
            audioSeekSlider.topAnchor.constraint(equalTo: seekBox.topAnchor),
            audioSeekSlider.leadingAnchor.constraint(equalTo: seekBox.leadingAnchor),
            audioSeekSlider.trailingAnchor.constraint(equalTo: seekBox.trailingAnchor),
            audioCurrentTimeLabel.topAnchor.constraint(
                equalTo: audioSeekSlider.bottomAnchor, constant: 4),
            audioCurrentTimeLabel.leadingAnchor.constraint(equalTo: seekBox.leadingAnchor),
            audioCurrentTimeLabel.bottomAnchor.constraint(equalTo: seekBox.bottomAnchor),
            audioDurationTimeLabel.topAnchor.constraint(
                equalTo: audioSeekSlider.bottomAnchor, constant: 4),
            audioDurationTimeLabel.trailingAnchor.constraint(equalTo: seekBox.trailingAnchor),
            audioDurationTimeLabel.bottomAnchor.constraint(equalTo: seekBox.bottomAnchor),
        ])

        // 中央の大きな操作。並びは常に5つの枠 (前の話／戻す／
        // 再生／送る／次の話) で組み、再生ボタンが常に真ん中に
        // 来るようにする。前後の話が無いときは、その枠のボタン
        // をグレーアウトで出す (下の用意を参照)。
        audioPlayPauseButton.tintColor = .white
        audioPlayPauseButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_play", pointSize: 44,
                                        fallbackSystemName: "play.fill"),
            for: .normal)
        audioPlayPauseButton.addTarget(self, action: #selector(togglePlayPause), for: .touchUpInside)
        configureAudioSkipButton(audioSkipBackButton, label: audioSkipBackSecondsLabel,
                                 symbolName: "gobackward", action: #selector(skipBack))
        configureAudioSkipButton(audioSkipForwardButton, label: audioSkipForwardSecondsLabel,
                                 symbolName: "goforward", action: #selector(skipForward))
        audioPrevEpisodeButton.setImage(UIImage(
            systemName: "backward.end.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)), for: .normal)
        audioPrevEpisodeButton.tintColor = .white
        audioPrevEpisodeButton.accessibilityLabel = "前の話"
        audioPrevEpisodeButton.addTarget(self, action: #selector(goToPreviousEpisode), for: .touchUpInside)
        audioNextEpisodeButton.setImage(UIImage(
            systemName: "forward.end.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)), for: .normal)
        audioNextEpisodeButton.tintColor = .white
        audioNextEpisodeButton.accessibilityLabel = "次の話"
        audioNextEpisodeButton.addTarget(self, action: #selector(goToNextEpisode), for: .touchUpInside)
        // 前後の話が無いときも、ボタンは枠ごと出してグレーアウト
        // にする (隠すと並び全体の幅が変わり、再生ボタンが真ん中
        // からずれてしまうため。YouTube の外出先も同じ形)。
        // 有無の反映は refreshAudioModeInfo で行う。ここでは、
        // まだ有無が分かっていない初期状態として、押せない側に
        // 倒しておく。
        audioPrevEpisodeButton.isEnabled = false
        audioPrevEpisodeButton.alpha = 0.3
        audioNextEpisodeButton.isEnabled = false
        audioNextEpisodeButton.alpha = 0.3
        for (button, size) in [(audioPlayPauseButton, CGFloat(72)),
                               (audioSkipBackButton, CGFloat(56)),
                               (audioSkipForwardButton, CGFloat(56)),
                               (audioPrevEpisodeButton, CGFloat(48)),
                               (audioNextEpisodeButton, CGFloat(48))] {
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: size),
                button.heightAnchor.constraint(equalToConstant: size),
            ])
        }
        let transportRow = UIStackView(arrangedSubviews: [
            audioPrevEpisodeButton, audioSkipBackButton, audioPlayPauseButton,
            audioSkipForwardButton, audioNextEpisodeButton])
        transportRow.axis = .horizontal
        transportRow.alignment = .center
        // 間隔は12にする。前後の話まで全部出すと、ボタンの幅の
        // 合計 (276) と間隔 (12×4) で324になり、画面幅375ptから
        // 左右の余白 (24×2) を引いた327の中に収まる。
        transportRow.spacing = 12
        transportRow.translatesAutoresizingMaskIntoConstraints = false
        // 横並びの枠は中身の幅に合わせ、入れ物の中央に置く。
        // 並びは常に5つの枠で組むため中身の幅は変わらず、
        // 再生ボタンは常に入れ物の真ん中 (= パネルの真ん中)
        // に来る。
        let transportContainer = audioTransportContainer
        transportContainer.translatesAutoresizingMaskIntoConstraints = false
        transportContainer.addSubview(transportRow)
        NSLayoutConstraint.activate([
            transportRow.centerXAnchor.constraint(equalTo: transportContainer.centerXAnchor),
            transportRow.topAnchor.constraint(equalTo: transportContainer.topAnchor),
            transportRow.bottomAnchor.constraint(equalTo: transportContainer.bottomAnchor),
        ])

        // 下段の補助の操作 (映像と音声の切り替え・再生速度)。
        audioFormToggleButton.addTarget(self, action: #selector(toggleAudioForm), for: .touchUpInside)
        audioRateButton.addAction(
            UIAction { [weak self] _ in self?.openPlaybackRateCard() }, for: .touchUpInside)
        for button in [audioFormToggleButton, audioRateButton] {
            button.setTitleColor(AppPalette.text, for: .normal)
            button.titleLabel?.font = .scaledSystemFont(ofSize: 14, weight: .medium)
            button.backgroundColor = AppPalette.pressed
            button.layer.cornerRadius = 20
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 40).isActive = true
        }
        let bottomRow = UIStackView(arrangedSubviews: [audioFormToggleButton, audioRateButton])
        bottomRow.axis = .horizontal
        bottomRow.distribution = .fillEqually
        bottomRow.spacing = 12
        bottomRow.translatesAutoresizingMaskIntoConstraints = false

        // 操作のまとまりを下へ寄せるための空き (高さは
        // updateAudioPanelSpacers で決める。通常は0)。
        for spacer in [audioInfoSpacer, audioTransportSpacer, audioBottomSpacer] {
            spacer.isUserInteractionEnabled = false
            spacer.translatesAutoresizingMaskIntoConstraints = false
        }
        audioInfoSpacerHeight = audioInfoSpacer.heightAnchor.constraint(equalToConstant: 0)
        audioInfoSpacerHeight?.isActive = true
        audioTransportSpacerHeight = audioTransportSpacer.heightAnchor.constraint(equalToConstant: 0)
        audioTransportSpacerHeight?.isActive = true
        audioBottomSpacerHeight = audioBottomSpacer.heightAnchor.constraint(equalToConstant: 0)
        audioBottomSpacerHeight?.isActive = true

        // 中身の縦並び。間隔は、以前の全面の画面の並びと同じにする。
        let stack = audioPanelStack
        for arranged in [audioThumbnailBox, audioTitleLabel, audioMetaLabel,
                         audioInfoSpacer, seekBox, audioTransportSpacer,
                         transportContainer, audioBottomSpacer, bottomRow] {
            stack.addArrangedSubview(arranged)
        }
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        audioContentView.addSubview(stack)
        stack.setCustomSpacing(20, after: audioThumbnailBox)
        stack.setCustomSpacing(6, after: audioTitleLabel)
        stack.setCustomSpacing(28, after: audioMetaLabel)
        stack.setCustomSpacing(20, after: seekBox)
        stack.setCustomSpacing(28, after: transportContainer)

        let guide = audioContentView.safeAreaLayoutGuide
        let topConstraint = audioPanel.topAnchor.constraint(
            equalTo: view.topAnchor, constant: 0)
        audioPanelTopConstraint = topConstraint
        NSLayoutConstraint.activate([
            topConstraint,
            audioPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            audioPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            audioPanel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            audioPanelHeaderView.topAnchor.constraint(
                equalTo: audioPanel.safeAreaLayoutGuide.topAnchor),
            audioPanelHeaderView.leadingAnchor.constraint(equalTo: audioPanel.leadingAnchor),
            audioPanelHeaderView.trailingAnchor.constraint(equalTo: audioPanel.trailingAnchor),
            audioPanelHeaderView.heightAnchor.constraint(equalToConstant: 40),
            audioScrollView.topAnchor.constraint(equalTo: audioPanelHeaderView.bottomAnchor),
            audioScrollView.leadingAnchor.constraint(equalTo: audioPanel.leadingAnchor),
            audioScrollView.trailingAnchor.constraint(equalTo: audioPanel.trailingAnchor),
            audioScrollView.bottomAnchor.constraint(equalTo: audioPanel.bottomAnchor),
            audioContentView.leadingAnchor.constraint(equalTo: audioScrollView.contentLayoutGuide.leadingAnchor),
            audioContentView.trailingAnchor.constraint(equalTo: audioScrollView.contentLayoutGuide.trailingAnchor),
            audioContentView.topAnchor.constraint(equalTo: audioScrollView.contentLayoutGuide.topAnchor),
            audioContentView.bottomAnchor.constraint(equalTo: audioScrollView.contentLayoutGuide.bottomAnchor),
            audioContentView.widthAnchor.constraint(equalTo: audioScrollView.frameLayoutGuide.widthAnchor),
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -20),
        ])

        // サムネイルを取りに行く (取れなければ音符のまま)。
        // パネルの中と上の領域で、同じ絵を使う。
        if let record = offlineRecord,
           let url = OfflineVideoLibrary.shared.thumbnailURL(for: record),
           let image = UIImage(contentsOfFile: url.path) {
            applyAudioThumbnail(image)
        } else if !isOfflineMode {
            let videoID = program.id
            Task { [weak self] in
                guard let data = try? await APIClient.shared.fetchThumbnail(videoID: videoID),
                      let image = UIImage(data: data) else { return }
                self?.applyAudioThumbnail(image)
            }
        }
    }

    /// 取れたサムネイルを、パネルの中と上の領域の両方へ入れる。
    private func applyAudioThumbnail(_ image: UIImage) {
        audioThumbnailView.image = image
        audioThumbnailPlaceholder.isHidden = true
        audioAreaThumbnailView.image = image
        audioAreaThumbnailPlaceholder.isHidden = true
    }

    /// 音声モードの ±秒数ボタン (円形の矢印の絵の中央に、
    /// 設定「スキップ送り / 戻し」の秒数を重ねる)。
    private func configureAudioSkipButton(_ button: RippleButton, label: UILabel,
                                          symbolName: String, action: Selector) {
        button.setImage(UIImage(
            systemName: symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .regular)), for: .normal)
        button.tintColor = .white
        button.addTarget(self, action: action, for: .touchUpInside)
        label.textColor = .white
        label.font = .scaledSystemFont(ofSize: 10, weight: .bold)
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])
    }

    /// パネルの上端の位置 (画面の上端からの距離)。上げた状態は
    /// セーフエリアの上端、下げた状態は映像の下端。
    private func audioPanelTopOffset(raised: Bool) -> CGFloat {
        raised ? view.safeAreaInsets.top : videoContainer.frame.maxY
    }

    /// パネルの出し分けと位置を、今の状態に合わせる。
    /// 全画面と小さい窓の間は隠す (開閉と上げ下げの状態は保ち、
    /// 戻ればそのまま出し直す)。パネルの中のサムネイルは、
    /// 上げた状態のときだけ出す (下げた状態では上の領域の
    /// サムネイルが担う)。
    private func applyAudioPanelPlacement(animated: Bool) {
        guard audioPanelBuilt else { return }
        audioThumbnailBox.isHidden = !audioPanelRaised
        guard audioPanelOpen, !isFullscreen, !miniPlayerIsMiniAppearance else {
            audioPanel.isHidden = true
            return
        }
        audioPanel.isHidden = false
        audioPanelTopConstraint?.constant = audioPanelTopOffset(raised: audioPanelRaised)
        if animated {
            UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
        }
    }

    /// パネルの中身の空きの決め直し (配置のたびに呼ばれる)。
    /// 上げた形・下げた形のどちらでも、空きを3か所 (番組情報と
    /// シークバーの間、シークバーと操作の並びの間、操作の並び
    /// の下) へ配り、操作のまとまりの画面上の高さを YouTube の
    /// 外出先の物差しに合わせる。物差しは、利用者の画面写真
    /// から測った画面の高さに対する割合で、シークバーの位置が
    /// 約63%、操作の並びの中央が約76.5%、下段のボタンが約90%。
    /// シークバーは入れ物の上端を画面の61.5%に置くことで、
    /// 中のスライダーが約63%に来る。操作の並びは中央の位置で
    /// 合わせる。下段は、残りの空きを全部下に入れてパネルの
    /// 下端近くに置くことで、約90%に来る。両方の形で同じ
    /// 物差し (画面上の位置) を使うため、形を切り替えても
    /// 操作のまとまりの画面上の位置は動かない。全画面・小さい
    /// 窓の間は空きを入れない。中身が収まりきらないときも
    /// 入れない (その場合は今までどおりスクロールで届かせる)。
    private func updateAudioPanelSpacers() {
        guard audioPanelBuilt,
              let infoHeight = audioInfoSpacerHeight,
              let transportHeight = audioTransportSpacerHeight,
              let bottomHeight = audioBottomSpacerHeight else { return }
        let panelShown = audioPanelOpen
            && !isFullscreen && !miniPlayerIsMiniAppearance
        guard panelShown,
              audioPanelStack.bounds.width > 0,
              audioPanelHeaderView.bounds.height > 0 else {
            if infoHeight.constant != 0 { infoHeight.constant = 0 }
            if transportHeight.constant != 0 { transportHeight.constant = 0 }
            if bottomHeight.constant != 0 { bottomHeight.constant = 0 }
            return
        }
        // 今の形でのパネルの高さと、スクロールに使える高さ
        // (アニメーションの途中でも、最終形の値で計算する)。
        let panelTop = audioPanelTopOffset(raised: audioPanelRaised)
        let panelHeight = view.bounds.height - panelTop
        let scrollHeight = panelHeight
            - audioPanel.safeAreaInsets.top
            - audioPanelHeaderView.bounds.height
        // 空きを入れていないときの中身の高さ。
        let fitted = audioPanelStack.systemLayoutSizeFitting(
            CGSize(width: audioPanelStack.bounds.width,
                   height: UIView.layoutFittingCompressedSize.height))
        let natural = fitted.height - infoHeight.constant
            - transportHeight.constant - bottomHeight.constant
        // 中身が使える高さ (上下の余白 8 + 20 を引く)。
        let available = scrollHeight
            - audioContentView.safeAreaInsets.top
            - audioContentView.safeAreaInsets.bottom - 28
        let extra = available - natural
        guard extra > 0.5 else {
            if infoHeight.constant != 0 { infoHeight.constant = 0 }
            if transportHeight.constant != 0 { transportHeight.constant = 0 }
            if bottomHeight.constant != 0 { bottomHeight.constant = 0 }
            return
        }
        // シークバーの入れ物の上端が、画面の61.5%ほどの高さに
        // 来るよう、番組情報との間の空きを決める。届かない・
        // 行き過ぎる場合は、入れられる範囲に収める。
        let seekTop = audioSeekBox.convert(audioSeekBox.bounds, to: audioPanel).minY
        let seekTarget = view.bounds.height * 0.615 - panelTop
        let infoTarget = min(max(infoHeight.constant + seekTarget - seekTop, 0), extra)
        // 操作の並びの中央が、画面の76.5%ほどの高さに来るよう、
        // シークバーとの間の空きを決める。今の並びの位置は
        // 配置済みの状態で測り、この呼び出しで決める情報側の
        // 空きの増減も見込んで計算する (並びは情報側の空きの
        // 分だけ一緒に動くため)。
        let transportRect = audioTransportContainer.convert(
            audioTransportContainer.bounds, to: audioPanel)
        let transportCenterTarget = view.bounds.height * 0.765 - panelTop
        let transportDelta = (infoTarget - infoHeight.constant)
            + (transportCenterTarget - transportRect.midY)
        let transportTarget = min(
            max(transportHeight.constant + transportDelta, 0),
            extra - infoTarget)
        // 残りは全部、操作の並びの下へ入れる (下段のボタンを
        // パネルの下端近くに置く)。
        let bottomTarget = extra - infoTarget - transportTarget
        if abs(infoHeight.constant - infoTarget) > 0.5 {
            infoHeight.constant = infoTarget
        }
        if abs(transportHeight.constant - transportTarget) > 0.5 {
            transportHeight.constant = transportTarget
        }
        if abs(bottomHeight.constant - bottomTarget) > 0.5 {
            bottomHeight.constant = bottomTarget
        }
    }

    /// 音声モードのパネルを開く。入った最初の状態は、パネルが
    /// 上まで出た「完全な音声モード」(サムネイルの形で、映像の
    /// 領域は見えない)。設定パネルの「音声のみ」のボタンから
    /// 呼ばれる。再生は止めない。
    private func openAudioPanel() {
        if isFullscreen {
            exitFullscreen()
        }
        if !audioPanelBuilt {
            buildAudioPanel()
            audioPanelBuilt = true
        }
        let wasOpen = audioPanelOpen
        audioPanelOpen = true
        audioPanelRaised = true
        if !audioOnly {
            // サムネイルの形 = 音声のみ (配信は従来の音声のみの扱い)。
            toggleAudioOnly()
        }
        if wasOpen {
            applyAudioPanelPlacement(animated: true)
        } else {
            // 閉じた位置 (画面の下端) からせり上がる形で出す。
            audioPanel.isHidden = false
            audioThumbnailBox.isHidden = false
            audioPanelTopConstraint?.constant = view.bounds.height
            view.layoutIfNeeded()
            applyAudioPanelPlacement(animated: true)
        }
        refreshAudioModeInfo()
        updateAudioModeProgress()
        updatePlayPauseIcon()
    }

    /// 音声モードのパネルを閉じる。音声のみは解除され、通常の
    /// 映像ありの再生画面へ戻る。再生は止めない (画質の戻しは
    /// 従来の音声のみの扱いで、位置は引き継がれる)。
    @objc private func closeAudioPanel() {
        guard audioPanelOpen else { return }
        audioPanelOpen = false
        if audioOnly {
            toggleAudioOnly()
        }
        // 下へ滑らせてから隠す。滑り終わる前に開き直された
        // ときは、隠す片付けをしない。
        audioPanelTopConstraint?.constant = view.bounds.height
        UIView.animate(withDuration: 0.25, animations: {
            self.view.layoutIfNeeded()
        }) { [weak self] _ in
            guard let self, !self.audioPanelOpen else { return }
            self.audioPanel.isHidden = true
        }
    }

    /// 下段の切り替え。形の軸は1つだけで、上げた形
    /// (サムネイル) = 音声のみ、下げた形 = 映像あり。
    /// 下段のボタン・頭のタップ・スワイプは、すべてここを
    /// 通して形を切り替える。操作の並びはどちらの形でも
    /// そのまま保たれる。
    @objc private func toggleAudioForm() {
        setAudioForm(audioOnly: !audioOnly)
    }

    /// 形を指定して切り替える。音声のみの状態とパネルの
    /// 高さを必ず一緒に動かし、高さだけが音声のみの状態と
    /// ずれる組み合わせを作らない。サムネイルの形では
    /// パネルが上がり、映像の形ではパネルが下がって映像が
    /// 見える。
    private func setAudioForm(audioOnly newValue: Bool) {
        if newValue != audioOnly {
            toggleAudioOnly()
        }
        audioPanelRaised = newValue
        applyAudioPanelPlacement(animated: true)
    }

    /// パネルの頭のタップ。形の切り替えとして扱う
    /// (高さだけは動かさない)。閉じるボタンの上は、
    /// ボタンの受け口に任せる。
    @objc private func audioPanelHeaderTapped(_ gesture: UITapGestureRecognizer) {
        guard audioPanelOpen else { return }
        let location = gesture.location(in: audioPanelHeaderView)
        if audioPanelCloseButton.frame.contains(location) { return }
        toggleAudioForm()
    }

    /// パネルのドラッグ。指に付いて動き、離した位置と速さで
    /// 行き先を決める。行き先は形の切り替えとして扱う。
    /// 上げた形から中ほどより下まで下げたら映像の形になり、
    /// 下げた形から中ほどより上まで上げたらサムネイルの形
    /// (音声のみ) になる。下げた形でさらに下げたら、パネルを
    /// 閉じる (×ボタンと同じ)。
    @objc private func handleAudioPanelPan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        switch gesture.state {
        case .began:
            audioPanelDragging = true
            audioPanelDragBaseTop = audioPanelTopConstraint?.constant
                ?? audioPanelTopOffset(raised: audioPanelRaised)
        case .changed:
            let raisedTop = audioPanelTopOffset(raised: true)
            audioPanelTopConstraint?.constant = min(
                max(audioPanelDragBaseTop + translation.y, raisedTop),
                view.bounds.height)
        case .ended:
            audioPanelDragging = false
            let velocity = gesture.velocity(in: view)
            let currentTop = audioPanelTopConstraint?.constant
                ?? audioPanelTopOffset(raised: audioPanelRaised)
            let projected = currentTop + velocity.y * 0.15
            let raisedTop = audioPanelTopOffset(raised: true)
            let loweredTop = audioPanelTopOffset(raised: false)
            let middleTop = (raisedTop + loweredTop) / 2
            if audioPanelRaised {
                if projected > middleTop {
                    setAudioForm(audioOnly: false)
                } else {
                    applyAudioPanelPlacement(animated: true)
                }
            } else if projected > loweredTop + 80 {
                closeAudioPanel()
            } else if projected < middleTop {
                setAudioForm(audioOnly: true)
            } else {
                applyAudioPanelPlacement(animated: true)
            }
        case .cancelled, .failed:
            audioPanelDragging = false
            applyAudioPanelPlacement(animated: true)
        default:
            break
        }
    }

    /// 音声モードの形 (音声のみかどうか) に連動する表示を、
    /// 今の状態に合わせる。パネルの用意が済んでいないときは
    /// 何もしない (用意はパネルを初めて開くときに行う)。
    /// 再生そのものには触らない。
    private func updateAudioModeVisibility() {
        guard audioPanelBuilt else { return }
        // 上の領域のサムネイルは、音声のみの間だけ出す
        // (上げた状態ではパネルに覆われ、下げた状態で
        // 映像の代わりに見える)。
        audioAreaThumbnailView.isHidden = !audioOnly
        audioAreaThumbnailPlaceholder.isHidden =
            !audioOnly || audioAreaThumbnailView.image != nil
        // 下段の切り替えの文は、押した先の形を出す。
        audioFormToggleButton.setTitle(
            audioOnly ? "映像で見る" : "音声のみ", for: .normal)
        if audioPanelOpen {
            refreshAudioModeInfo()
            updateAudioModeProgress()
            updatePlayPauseIcon()
        }
    }

    /// 音声モードのパネルの番組情報と、設定に連動する表示
    /// (±秒数の数字、前後の話の出し分け、速度の文) を合わせる。
    private func refreshAudioModeInfo() {
        audioTitleLabel.text = program.title
        var metaParts: [String] = []
        if let channelName = program.channel?.name, !channelName.isEmpty {
            metaParts.append(channelName)
        }
        if let start = program.startDate {
            let startFormatter = DateFormatter()
            startFormatter.dateFormat = "yyyy/MM/dd (E) HH:mm"
            startFormatter.timeZone = BroadcastTime.timeZone
            var text = startFormatter.string(from: start)
            if let end = program.endDate {
                let endFormatter = DateFormatter()
                endFormatter.dateFormat = "HH:mm"
                endFormatter.timeZone = BroadcastTime.timeZone
                text += " 〜 " + endFormatter.string(from: end)
            }
            metaParts.append(text)
        }
        audioMetaLabel.text = metaParts.joined(separator: " ・ ")
        let seconds = SettingsStore.shared.skipSeconds
        audioSkipBackSecondsLabel.text = "\(seconds)"
        audioSkipForwardSecondsLabel.text = "\(seconds)"
        // 前後の話が無いときは、隠さずグレーアウトで出す
        // (並びの幅を変えず、再生ボタンを真ん中に保つため)。
        audioPrevEpisodeButton.isEnabled = previousEpisodeID != nil
        audioPrevEpisodeButton.alpha = previousEpisodeID != nil ? 1 : 0.3
        audioNextEpisodeButton.isEnabled = nextEpisodeID != nil
        audioNextEpisodeButton.alpha = nextEpisodeID != nil ? 1 : 0.3
        audioRateButton.setTitle(
            "再生速度 \(SettingsStore.playbackRateText(SettingsStore.shared.playbackRate))",
            for: .normal)
    }

    /// 音声モードのパネルの進み具合を、今の再生位置に合わせる
    /// (updateProgress から、パネルが開いている間だけ呼ばれる)。
    private func updateAudioModeProgress() {
        let current = currentPosition()
        guard current.isFinite else { return }
        let displayPosition = activeSeekDisplayTarget(realPosition: current) ?? current
        let duration = effectiveDuration
        if !isScrubbing {
            audioSeekSlider.value = duration > 0 ? Float(displayPosition / duration) : 0
        }
        audioCurrentTimeLabel.text = TimeFormat.hms(displayPosition)
        audioDurationTimeLabel.text = TimeFormat.hms(duration)
    }

    @objc private func audioScrubBegan() {
        isScrubbing = true
    }

    @objc private func audioScrubChanged() {
        let duration = effectiveDuration
        guard duration > 0 else { return }
        audioCurrentTimeLabel.text = TimeFormat.hms(Double(audioSeekSlider.value) * duration)
    }

    @objc private func audioScrubEnded() {
        isScrubbing = false
        let duration = effectiveDuration
        guard duration > 0 else { return }
        seek(to: Double(audioSeekSlider.value) * duration)
    }

    /// 設定されている再生速度で再生を始める。
    /// AVPlayer の play() は速度が 1倍に戻るため、再生の開始はここへ集約する
    /// (VLCKit 経路でも、再生を始めてから速度を合わせる順番は同じにする)。
    private func playAtCurrentRate() {
        // 割り込みの後など、音の仕組みが無効に戻っている場合に
        // 備え、再生の再開でも有効化する。
        PlaybackAudioSession.shared.activate()
        playbackIntentPlaying = true
        // 明示的に再生する操作が来たら、開始待ちへの「止める」印は消す
        // (開始の用意ができたときに、そのまま再生が始まるように)。
        pendingStartPause = false
        // 再生が再開されたら、次の話の自動再生の数え下げは取り消す
        // (Web 版も、再生が再開されたら数え下げを取り消す)。
        // 数え下げ前の「次の話の取り込み」がまだ終わっていない場合も、
        // 終わった出来事を古くして、応答が来ても数え下げを始めない。
        playbackEndEventID += 1
        cancelAutoplayCountdown()
#if canImport(VLCKit)
        if let vlcPlayer {
            vlcPlayer.play()
            let rate = SettingsStore.shared.playbackRate
            if rate != 1 {
                vlcPlayer.rate = Float(rate)
            }
            updatePlayPauseIcon()
            return
        }
#endif
        guard let player else { return }
        player.play()
        let rate = SettingsStore.shared.playbackRate
        if rate != 1 {
            player.rate = Float(rate)
        }
        updatePlayPauseIcon()
    }

    /// 再生を止める (再生の仕組みによらない)。
    private func pauseEngine() {
        // 止めるなら、長押しの2倍速も終える (表示と状態の片付け
        // だけ。速度は保存値が正で、再開時に合わせ直される)。
        cancelHoldSpeed()
        playbackIntentPlaying = false
#if canImport(VLCKit)
        // 利用者が止めたら、移動後の自動再開の印は消す
        // (止めたのに勝手に再開しないため)。
        vlcResumeAfterSeek = false
#endif
        // 開始の用意 (中継の URL の解決) を待っている間に止める操作が
        // 来たら、印を残す。仕組みがまだ無いのでここで止める対象は
        // まだ無く、開始の締め側で再生を始めないようにするために使う。
        if startResolutionInFlight {
            pendingStartPause = true
        }
#if canImport(VLCKit)
        if let vlcPlayer {
            vlcPlayer.pause()
            return
        }
#endif
        player?.pause()
    }

    @objc private func markWatched() {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.markWatched(videoID: program.id, duration: program.duration)
                self.watchedButton.isHidden = true
                self.actionButtonStack.setNeedsLayout()
                self.messageLabel.text = "視聴済みにしました。一覧に戻ると表示が更新されます。"
            } catch {
                self.messageLabel.text = "視聴済みにできませんでした。"
            }
        }
    }

    // MARK: - コメント (ニコニコ実況の過去ログ)

    /// 過去ログコメントを取りに行く (画面を開いたときに1回だけ)。
    /// 取れたら、件数を情報欄に出し、その時点の再生位置から流し始める。
    /// 取れなかった録画 (チャンネル情報が無い等) では、コメントなしのまま
    /// 再生を続ける (Web 版も取得できなければコメントなしで続ける)。
    private func loadJikkyoComments() {
        let videoID = program.id
        Task { [weak self] in
            guard let self else { return }
            guard let result = await APIClient.shared.fetchJikkyoComments(videoID: videoID) else {
                self.jikkyoLoadState = .failed("コメントを取得できませんでした。")
                self.updateCommentEmptyState()
                return
            }
            guard result.is_success else {
                let detail = result.detail.trimmingCharacters(in: .whitespacesAndNewlines)
                self.jikkyoLoadState = .failed(detail.isEmpty ? "コメントを取得できませんでした。" : detail)
                self.updateCommentEmptyState()
                return
            }
            // 盛り上がりの計算は、ミュートで取り除く前のコメント全体から
            // 行う (Web 版も同じ材料で計算する)。アプリだけで完結する
            // ため常時有効。
            self.buildExcitement(from: result.comments)
            // 一覧と流れる表示で共用する。時刻の昇順に並べ直しておく。
            // 設定のミュート (キーワード・ユーザー ID・機械的な判定) に
            // かかるコメントは、ここで取り除いてから両方へ渡す。
            let sorted = SyncedSettingsStore.shared.filteredComments(
                result.comments.sorted { $0.time < $1.time })
            self.jikkyoComments = sorted
            self.jikkyoLoadState = .loaded
            self.commentCount = sorted.count
            self.commentFollowIndex = -1
            self.updateStatusText()
            self.commentOverlay.setComments(sorted)
            self.commentTableView.reloadData()
            self.updateCommentEmptyState()
        }
    }

    /// 端末内モードの実況コメント。ダウンロード時に保存した副ファイル
    /// (配信再生で使う取得口の応答そのもの) から読む。放送時の
    /// 過去ログで後から増えることはないため、保存した一式で確定する。
    /// 盛り上がりの計算は端末内モードでは行わない (波形と
    /// ダイジェストは出さないため)。
    private func loadOfflineJikkyoComments() {
        guard let record = offlineRecord,
              let url = OfflineVideoLibrary.shared.commentsURL(for: record),
              let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode(JikkyoCommentsResponse.self, from: data),
              result.is_success else {
            jikkyoLoadState = .failed("コメントを取得できませんでした。")
            updateCommentEmptyState()
            return
        }
        let sorted = SyncedSettingsStore.shared.filteredComments(
            result.comments.sorted { $0.time < $1.time })
        jikkyoComments = sorted
        jikkyoLoadState = .loaded
        commentCount = sorted.count
        commentFollowIndex = -1
        updateStatusText()
        commentOverlay.setComments(sorted)
        commentTableView.reloadData()
        updateCommentEmptyState()
    }

    /// 情報欄の状態行 (録画期間・コメント数) を組み直す。
    /// 材料が無い行は出さず、全部なければ行ごと隠す。
    private func updateStatusText() {
        var lines: [String] = []
        if let recording = recordingStatusText() {
            lines.append(recording)
        }
        if let count = commentCount {
            lines.append("コメント数: \(count)")
        }
        statusLabel.text = lines.isEmpty ? nil : lines.joined(separator: "\n")
        statusLabel.isHidden = statusLabel.text == nil
        // コメントカードの件数も同じ材料で追いつかせる。
        updateCommentCardPreview()
    }

    /// コメント表示の切り替え。設定は端末に保存し、次回も同じ状態で始める
    /// (Web 版も端末側に保存する)。
    @objc private func toggleComments() {
        SettingsStore.shared.showComments.toggle()
        updateCommentButton()
        applyCommentDisplayState()
        scheduleHideControls()
    }

    /// コメント切り替えボタンの見た目を、現在の設定に合わせる。
    /// 絵は本家の再生部品の揃いで、オンとオフで絵自体が替わる
    /// (オフは斜線入りの絵)。明るさの出し分けは従来どおり。
    private func updateCommentButton() {
        let on = SettingsStore.shared.showComments
        commentButton.setImage(
            UIImage.bundledTemplateIcon(
                named: on ? "ic_dplayer_comment" : "ic_dplayer_comment_off", pointSize: 24,
                fallbackSystemName: on ? "text.bubble.fill" : "text.bubble"),
            for: .normal)
        commentButton.tintColor = .white
        commentButton.alpha = on ? 1 : 0.4
        commentButton.accessibilityLabel = on ? "コメント表示オン" : "コメント表示オフ"
    }

    /// コメントを流すかどうかを、重ね物へ反映する。
    /// 音声のみの間は映像が出ていないので、コメントも流さない。
    private func applyCommentDisplayState() {
        commentOverlay.setDisplayEnabled(SettingsStore.shared.showComments && !audioOnly)
    }

    // MARK: - 字幕

    /// 字幕表示の切り替え。設定は端末に保存し、次回も同じ状態で始める
    /// (コメント表示の切り替えと同じ考え方)。
    @objc private func toggleCaptions() {
        SettingsStore.shared.showCaptions.toggle()
        updateCaptionButton()
        applyCaptionDisplayState()
        scheduleHideControls()
    }

    /// 字幕切り替えボタンの見た目を、現在の設定に合わせる。
    /// 絵は本家の再生部品の字幕の絵で、オン・オフとも同じ絵を使い、
    /// 明るさで出し分ける (本家も絵は1種類で状態を切り替える)。
    private func updateCaptionButton() {
        let on = SettingsStore.shared.showCaptions
        captionButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_subtitle", pointSize: 24,
                                        fallbackSystemName: on ? "captions.bubble.fill" : "captions.bubble"),
            for: .normal)
        captionButton.tintColor = .white
        captionButton.alpha = on ? 1 : 0.4
        captionButton.accessibilityLabel = on ? "字幕表示オン" : "字幕表示オフ"
    }

    /// 字幕を出すかどうかを、重ね物へ反映する。
    /// 音声のみの間は映像が出ていないので、字幕も出さない。
    private func applyCaptionDisplayState() {
        captionOverlayView.isHidden = !(SettingsStore.shared.showCaptions && !audioOnly)
        if !captionOverlayView.isHidden {
            refreshCaptions()
        }
    }

    /// 字幕の絵を、いまの再生位置に合わせて更新する。
    /// 進み具合の更新 (0.5秒ごと) と、字幕の包みが届いたときに呼ばれる。
    private func refreshCaptions() {
        guard !captionOverlayView.isHidden else { return }
        if captionEngine.update(position: currentPosition()) {
            captionOverlayView.setImage(captionEngine.currentImage)
        }
        // 映像の描画側が字幕より上に重なることがあるため、通常画面では
        // 字幕を映像の枠の中で一番上に保つ。
        if captionOverlayView.superview === surfaceView {
            surfaceView.bringSubviewToFront(captionOverlayView)
        }
    }

    // MARK: - 情報欄のパネル (カードと入れ物)

    /// パネルを設定の出し分けで出すかどうか。番組情報は土台として
    /// 常に出す。追加パネル (シリーズ・Twitter) は、段階的な公開の
    /// 解放が済んだ端末でのみ出す (従来のタブの出し分けと同じ)。
    private func isInfoTabVisible(_ tab: InfoTab) -> Bool {
        switch tab {
        case .info: return true
        case .series: return SettingsStore.shared.extraPanelTabsUnlocked
            && SettingsStore.shared.panelShowSeriesTab
        case .comment: return SettingsStore.shared.panelShowCommentTab
        case .twitter: return SettingsStore.shared.extraPanelTabsUnlocked
            && SettingsStore.shared.panelShowTwitterTab
        }
    }

    /// パネルのカードの出し分けを、設定の出し分けに合わせ直す。
    /// 選択中のパネルが隠れたら、開いているシートを閉じて番組情報に
    /// 倒す (番組情報は常に出る)。
    private func refreshInfoTabVisibility() {
        refreshPanelCarousel()
        if !availableInfoTabs.contains(selectedInfoTab) || !isInfoTabVisible(selectedInfoTab) {
            if openPanel == selectedInfoTab {
                closePanelIfNeeded()
            }
            selectedInfoTab = .info
        }
    }

    /// パネルの入り口のカードを組み立てる。押すと、いま出ている
    /// カードのパネルを開く (カードを選ぶのと同じ入口)。
    private func buildPanelCarousel() {
        panelCarousel.onSelect = { [weak self] key in
            guard let self, let tab = InfoTab(rawValue: key) else { return }
            self.applyInfoTab(tab)
        }
        refreshPanelCarousel()
    }

    /// カードの中身を、手元にある情報から組み直す。並びはパネルを
    /// 開いた後の横スワイプ切替と同じ (swipePanelOrder)。出す
    /// パネルが無ければカードごと隠す。
    /// - コメント: 件数と、先頭のコメント (無ければ取得の状態)
    /// - シリーズ: 取得できたらシリーズの題名、無ければ定型の一文
    /// - Twitter: 定型の一文
    private func refreshPanelCarousel() {
        let items: [PanelCardCarouselView.Item] = swipePanelOrder().map { tab in
            switch tab {
            case .comment:
                return PanelCardCarouselView.Item(
                    key: tab.rawValue, title: "コメント",
                    accessory: commentCount.map { "\($0)" },
                    preview: commentPreviewText())
            case .series:
                return PanelCardCarouselView.Item(
                    key: tab.rawValue, title: "シリーズ",
                    accessory: nil,
                    preview: seriesTabSeriesTitle ?? "同じシリーズの録画")
            case .twitter:
                return PanelCardCarouselView.Item(
                    key: tab.rawValue, title: "Twitter",
                    accessory: nil, preview: "投稿とタイムライン")
            case .info:
                return PanelCardCarouselView.Item(
                    key: tab.rawValue, title: "", accessory: nil, preview: nil)
            }
        }
        panelCarousel.setItems(items)
        panelCarousel.isHidden = items.isEmpty
    }

    /// コメントカードの補助の行に出す文 (先頭のコメントか、
    /// 取得の状態に合わせた文)。
    private func commentPreviewText() -> String {
        if let first = jikkyoComments.first {
            return first.text
        }
        switch jikkyoLoadState {
        case .loading:
            return "コメントを取得しています…"
        case .failed:
            return "コメントを取得できませんでした"
        case .loaded:
            return "コメントはありません"
        }
    }

    /// コメントの件数と冒頭が変わったら、カードを出し直す。
    /// パネルが開いていたら、題名の件数も追いつかせる。
    private func updateCommentCardPreview() {
        refreshPanelCarousel()
        if openPanel == .comment {
            panelContainer.updateTitle(commentCount.map { "コメント \($0)" } ?? "コメント")
        }
    }

    /// パネルを切り替える。切り替えの状態は利用者設定に保存し、
    /// 次に開いたとき (と Web 版) に引き継ぐ (生放送側と同じ扱い)。
    /// 番組情報以外は、映像の下の領域をパネルの入れ物に切り替えて
    /// 出し、閉じたら番組情報に戻る。コメントを開いたときは、配置が
    /// 確定した時点で、その時点の再生位置のコメントが見えるよう
    /// 追随し直す。
    private func applyInfoTab(_ tab: InfoTab, save: Bool = true) {
        selectedInfoTab = tab
        if save {
            var settings = SyncedSettingsStore.shared.current
            if settings.videoPanelActiveTab != tab.rawValue {
                settings.videoPanelActiveTab = tab.rawValue
                SyncedSettingsStore.shared.update(settings)
            }
        }
        switch tab {
        case .info:
            closePanelIfNeeded()
        case .series:
            loadSeriesIfNeeded()
            presentPanel(for: .series)
        case .comment:
            commentFollowIndex = -1
            commentListManualScrollAt = nil
            presentPanel(for: .comment)
        case .twitter:
            presentPanel(for: .twitter)
        }
    }

    /// パネルの題名と中身 (タブごと)。中身のビューは入れ物へ移る。
    private func panelContent(for tab: InfoTab) -> (title: String, view: UIView)? {
        switch tab {
        case .info:
            return nil
        case .comment:
            return (commentCount.map { "コメント \($0)" } ?? "コメント", commentTableView)
        case .series:
            return (seriesTabSeriesTitle ?? "シリーズ", seriesContainer)
        case .twitter:
            return ("Twitter", twitterPanel)
        }
    }

    /// 横スワイプで行き来できるパネルの並び (カードの並び順で、
    /// 出し分けで出ているものだけ)。
    private func swipePanelOrder() -> [InfoTab] {
        [.comment, .series, .twitter].filter { isInfoTabVisible($0) }
    }

    /// パネルの頭の隣に出す名前 (固定の名前。中央の題名は
    /// コメント数やシリーズ名で変わるため、隣は固定で出す)。
    private func panelBaseTitle(for tab: InfoTab) -> String {
        switch tab {
        case .comment: return "コメント"
        case .series: return "シリーズ"
        case .twitter: return "Twitter"
        case .info: return ""
        }
    }

    /// パネルを、映像の下の領域を切り替えて開く。全画面・小さい窓の
    /// 間と、別の表示が重なっているときは開かない (開いたまま
    /// 小窓化するような破綻を避けるため)。
    private func presentPanel(for tab: InfoTab) {
        guard openPanel != tab, let content = panelContent(for: tab) else { return }
        guard !isFullscreen, !miniPlayerIsMiniAppearance,
              presentedViewController == nil else { return }
        openPanel = tab
        descriptionPanelOpen = false
        panelContainer.onClose = { [weak self] in
            guard let self, self.openPanel == tab else { return }
            self.applyInfoTab(.info)
        }
        panelContainer.showContent(title: content.title, contentView: content.view)
        // 横スワイプの行き来: 並びと現在位置を入れ物へ渡し、
        // 切り替えの知らせはカードを選ぶのと同じ入口で受ける。
        let order = swipePanelOrder()
        panelContainer.setPanelNavigation(
            titles: order.map { panelBaseTitle(for: $0) },
            currentIndex: order.firstIndex(of: tab) ?? 0)
        panelContainer.onSwipeToNeighbor = { [weak self] direction in
            guard let self, let current = self.openPanel else { return }
            let currentOrder = self.swipePanelOrder()
            guard let index = currentOrder.firstIndex(of: current) else { return }
            let next = index + direction
            guard currentOrder.indices.contains(next) else { return }
            self.applyInfoTab(currentOrder[next])
        }
        panelContainer.isHidden = false
        scrollView.isHidden = true
        if tab == .twitter {
            twitterPanel.setActive(true)
        }
        if tab == .comment {
            // 配置が確定してから、その時点の再生位置のコメントが
            // 見えるよう追随し直す。
            view.layoutIfNeeded()
            updateCommentListFollow(current: currentPosition(), force: true)
        }
    }

    /// 開いているパネル (と説明) を閉じ、番組情報に戻す。
    /// 何も開いていないときに呼ばれても、入れ物を畳んで情報欄を
    /// 出すだけ (害はない)。
    private func closePanelIfNeeded() {
        if openPanel == .twitter {
            twitterPanel.setActive(false)
        }
        openPanel = nil
        descriptionPanelOpen = false
        panelContainer.setPanelNavigation(titles: [], currentIndex: 0)
        panelContainer.clearContent()
        panelContainer.isHidden = true
        scrollView.isHidden = false
    }

    /// 説明のパネルを開く。番組名・説明の全文・詳細の節を、中の
    /// スクロールに並べる。出し方は他のパネルと同じく、映像の下の
    /// 領域の切り替え。
    /// 番組名のはみ出しに合わせて、右端を薄く消すマスクを付け外し
    /// する。題名が2行に収まらないときだけ、右端の約 16pt を透明へ
    /// 向かうグラデーションで消す (「…」の省略記号は使わない。
    /// NEXT の行のフェードと同じやり方・同じ度合い)。収まって
    /// いるときはマスクを付けない。判定は題名の幅が変わったとき
    /// だけ行い、マスクの形は配置のたびに合わせ直す。
    private func updateTitleFade() {
        let width = infoTitleLabel.bounds.width
        guard width > 0 else { return }
        if width != titleFadeCheckedWidth {
            titleFadeCheckedWidth = width
            // 行数の上限を外して測り直し、実際の表示高さと比べる。
            let savedLines = infoTitleLabel.numberOfLines
            infoTitleLabel.numberOfLines = 0
            let fullHeight = infoTitleLabel.sizeThatFits(
                CGSize(width: width, height: .greatestFiniteMagnitude)).height
            infoTitleLabel.numberOfLines = savedLines
            let overflows = fullHeight > infoTitleLabel.bounds.height + 1
            if overflows, infoTitleLabel.layer.mask == nil {
                infoTitleLabel.layer.mask = titleFadeMask
            } else if !overflows, infoTitleLabel.layer.mask != nil {
                infoTitleLabel.layer.mask = nil
            }
        }
        if infoTitleLabel.layer.mask != nil {
            titleFadeMask.frame = infoTitleLabel.bounds
            titleFadeMask.colors = [
                UIColor.white.cgColor, UIColor.white.cgColor, UIColor.clear.cgColor]
            titleFadeMask.locations = [
                0, NSNumber(value: Float(max(0, (width - 16) / width))), 1]
            titleFadeMask.startPoint = CGPoint(x: 0, y: 0.5)
            titleFadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        }
    }

    @objc private func openDescriptionSheet() {
        guard !isFullscreen, !miniPlayerIsMiniAppearance,
              presentedViewController == nil else { return }
        guard openPanel == nil, !descriptionPanelOpen else { return }
        descriptionPanelOpen = true
        panelContainer.onClose = { [weak self] in self?.closePanelIfNeeded() }
        // 説明は横スワイプの行き来の対象ではない (並びを空にする)。
        panelContainer.setPanelNavigation(titles: [], currentIndex: 0)
        panelContainer.showContent(
            title: "説明", contentView: makeDescriptionSheetContent())
        panelContainer.isHidden = false
        scrollView.isHidden = true
    }

    /// 説明のシートの中身 (番組名 → 説明の全文 → 詳細の節)。
    /// 詳細の節は、見出し (18pt) と本文 (12pt、行間 168% 相当) の組で、
    /// 並びは見出しの順 (材料は辞書で届くため順序を保てない。
    /// 予約詳細と同じ扱い)。材料が無い・本文が空の節は出さない。
    private func makeDescriptionSheetContent() -> UIView {
        let sheetScrollView = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 16
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 4, left: 20, bottom: 28, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        sheetScrollView.addSubview(stack)
        let titleLabel = UILabel()
        titleLabel.font = .scaledSystemFont(ofSize: 17, weight: .bold)
        titleLabel.attributedText = decoratedProgramTitle(
            program.title, font: titleLabel.font, textColor: AppPalette.text,
            lineHeightMultiple: 1.45)
        titleLabel.numberOfLines = 0
        stack.addArrangedSubview(titleLabel)
        if let description = program.description, !description.isEmpty {
            let bodyLabel = UILabel()
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 12 * 0.68
            bodyLabel.attributedText = NSAttributedString(string: description, attributes: [
                .font: UIFont.scaledSystemFont(ofSize: 12),
                .foregroundColor: AppPalette.metaText,
                .paragraphStyle: paragraph,
            ])
            bodyLabel.numberOfLines = 0
            stack.addArrangedSubview(bodyLabel)
        }
        if let detail = program.detail {
            for heading in detail.keys.sorted() {
                guard let body = detail[heading], !body.isEmpty else { continue }
                let headingLabel = UILabel()
                headingLabel.text = heading
                headingLabel.font = .scaledSystemFont(ofSize: 18, weight: .bold)
                headingLabel.textColor = AppPalette.text
                headingLabel.numberOfLines = 0
                let bodyLabel = UILabel()
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = 12 * 0.68
                bodyLabel.attributedText = NSAttributedString(string: body, attributes: [
                    .font: UIFont.scaledSystemFont(ofSize: 12),
                    .foregroundColor: AppPalette.metaText,
                    .paragraphStyle: paragraph,
                ])
                bodyLabel.numberOfLines = 0
                let section = UIStackView(arrangedSubviews: [headingLabel, bodyLabel])
                section.axis = .vertical
                section.spacing = 8
                stack.addArrangedSubview(section)
            }
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: sheetScrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: sheetScrollView.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: sheetScrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: sheetScrollView.contentLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: sheetScrollView.frameLayoutGuide.widthAnchor),
        ])
        return sheetScrollView
    }

    // MARK: シリーズタブ

    /// シリーズタブを開いたときに、同じシリーズの録画を読み込む。
    /// 一度読み込んだら、この画面の中では読み直さない。
    /// シリーズの ID が手元の情報に無いときは、録画の詳細を
    /// 取り直してから確かめる (一覧から渡された情報には ID が
    /// 入っているが、古い控えから開いた場合に備える)。
    private func loadSeriesIfNeeded() {
        guard seriesLoadState == .idle else { return }
        seriesLoadState = .loading
        updateSeriesStatus()
        let currentProgram = program
        Task { [weak self] in
            guard let self else { return }
            var seriesID = currentProgram.series_id
            if seriesID == nil {
                seriesID = (await APIClient.shared.fetchVideo(videoID: currentProgram.id))?.series_id
            }
            guard let seriesID else {
                self.seriesLoadState = .noSeries
                self.updateSeriesStatus()
                return
            }
            guard let series = await APIClient.shared.fetchSeries(seriesID: seriesID) else {
                self.seriesLoadState = .failed
                self.updateSeriesStatus()
                return
            }
            // 放送期間をまたいで1本にまとめ、同じ録画の重なりを除き、
            // 放送日時の古い順に並べる (録画一覧の並びに合わせる)。
            var seen: Set<Int> = []
            var programs: [RecordedProgram] = []
            for period in series.broadcast_periods {
                for item in period.recorded_programs where seen.insert(item.id).inserted {
                    programs.append(item)
                }
            }
            programs.sort {
                ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast)
            }
            self.seriesPrograms = programs
            self.seriesTabSeriesID = series.id
            self.seriesTabSeriesTitle = series.title
            self.seriesLoadState = .loaded
            self.seriesTableView.reloadData()
            self.updateSeriesStatus()
            // カードの補助の行とパネルの題名にも題名を反映する。
            self.refreshPanelCarousel()
            if self.openPanel == .series {
                self.panelContainer.updateTitle(series.title)
            }
        }
    }

    // MARK: 次に観る

    /// 「次に観る」の欄を組み立てる。見出しと、スクロールしない表
    /// (スクロールは情報欄側に任せ、表の高さは中身に合わせる)。
    /// 最初は中身が無いので、欄ごと隠しておく。
    private func buildUpNextSection() {
        upNextContainer.isHidden = true
        let headingLabel = UILabel()
        headingLabel.text = "次に観る"
        headingLabel.font = .scaledSystemFont(ofSize: 15, weight: .semibold)
        headingLabel.textColor = AppPalette.text
        headingLabel.translatesAutoresizingMaskIntoConstraints = false
        upNextContainer.addSubview(headingLabel)

        upNextTableView.backgroundColor = AppPalette.background
        upNextTableView.separatorStyle = .none
        // iOS 15 以降の既定では、セクション見出しの上に 22pt の余分な空きが付く
        // (録画一覧の表でも同じ理由で 0 にしている)。「次に観る」では段が 1 つしか
        // 無いときにその空きだけが残って見えるので、ここでも 0 にそろえる。
        // 段が無い場合はセクション自体を作らないため、場所は残らない。
        upNextTableView.sectionHeaderTopPadding = 0
        upNextTableView.rowHeight = UITableView.automaticDimension
        upNextTableView.estimatedRowHeight = 96
        upNextTableView.isScrollEnabled = false
        upNextTableView.dataSource = self
        upNextTableView.delegate = self
        upNextTableView.register(VideoCell.self, forCellReuseIdentifier: VideoCell.reuseID)
        upNextTableView.translatesAutoresizingMaskIntoConstraints = false
        upNextContainer.addSubview(upNextTableView)

        let heightConstraint = upNextTableView.heightAnchor.constraint(equalToConstant: 0)
        upNextTableHeightConstraint = heightConstraint
        NSLayoutConstraint.activate([
            // 見出しの上の空きは、情報エリアの並びの間隔 (12) だけに
            // する。ここに足し分があると、パネルのカードとの間だけ
            // 周りより広くなってしまう。
            headingLabel.topAnchor.constraint(equalTo: upNextContainer.topAnchor),
            headingLabel.leadingAnchor.constraint(equalTo: upNextContainer.leadingAnchor),
            headingLabel.trailingAnchor.constraint(equalTo: upNextContainer.trailingAnchor),
            upNextTableView.topAnchor.constraint(equalTo: headingLabel.bottomAnchor, constant: 8),
            // 表は左右に8ずつ広げて置く。行のセル (VideoCell) は
            // カードの左右に8の余白を内側に持つため、そのまま置くと
            // カードが情報エリアの標準 (左右16) より8内側に入って
            // しまう。広げた分で相殺し、カードの端をパネルの入り口
            // カードとそろえる。
            upNextTableView.leadingAnchor.constraint(equalTo: upNextContainer.leadingAnchor, constant: -8),
            upNextTableView.trailingAnchor.constraint(equalTo: upNextContainer.trailingAnchor, constant: 8),
            upNextTableView.bottomAnchor.constraint(equalTo: upNextContainer.bottomAnchor),
            heightConstraint,
        ])
    }

    /// 「次に観る」の中身を取りに行く (この画面では一度だけ)。
    /// ① 同じシリーズの他の回: シリーズタブと同じ集め方 (放送期間を
    /// またいでまとめ、重なりを除き、放送日時の昇順。今の回を除く
    /// ので、今の回の前後が並びから分かる)。
    /// ② 未視聴の最近の録画: 録画一覧の未視聴の定義 (割合が取れない
    /// ものと 0.9 未満のもの) で、新しい順に最大2ページ分から10件
    /// まで。①に出した回・今の回・録画中のものは除く。
    /// どちらも無ければ、欄は隠れたままにする (見出しも残さない)。
    /// 端末内 (オフライン) 再生では、材料も移動もサーバー前提のため
    /// 欄自体を出さない。
    private func loadUpNextIfNeeded() {
        guard !upNextLoadStarted else { return }
        upNextLoadStarted = true
        guard !isOfflineMode else { return }
        let currentProgram = program
        Task { [weak self] in
            guard let self else { return }
            var seriesOthers: [RecordedProgram] = []
            var seriesTitle: String?
            var seriesID = currentProgram.series_id
            if seriesID == nil {
                seriesID = (await APIClient.shared.fetchVideo(videoID: currentProgram.id))?.series_id
            }
            if let seriesID,
               let series = await APIClient.shared.fetchSeries(seriesID: seriesID) {
                var seen: Set<Int> = []
                var all: [RecordedProgram] = []
                for period in series.broadcast_periods {
                    for item in period.recorded_programs where seen.insert(item.id).inserted {
                        all.append(item)
                    }
                }
                all.sort {
                    ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast)
                }
                seriesOthers = all.filter { $0.id != currentProgram.id }
                seriesTitle = series.title
            }
            var unwatched: [RecordedProgram] = []
            let excludedIDs = Set(seriesOthers.map(\.id)).union([currentProgram.id])
            for page in 1...2 where unwatched.count < 10 {
                guard let response = try? await APIClient.shared.fetchVideos(
                    page: page, order: "desc") else { break }
                if response.recorded_programs.isEmpty { break }
                for item in response.recorded_programs {
                    guard unwatched.count < 10 else { break }
                    guard !excludedIDs.contains(item.id), !item.isRecording else { continue }
                    if let ratio = item.watched_ratio, ratio >= 0.9 { continue }
                    unwatched.append(item)
                }
            }
            guard !self.didLeaveScreen else { return }
            var sections: [(title: String, programs: [RecordedProgram])] = []
            if !seriesOthers.isEmpty {
                sections.append((seriesTitle ?? "同じシリーズの他の回", seriesOthers))
            }
            if !unwatched.isEmpty {
                sections.append(("未視聴の最近の録画", unwatched))
            }
            self.upNextSections = sections
            self.upNextContainer.isHidden = sections.isEmpty
            self.upNextTableView.reloadData()
            self.refreshUpNextTableHeight()
        }
    }

    /// 表の高さを中身に合わせ直す (表自体はスクロールさせないため)。
    private func refreshUpNextTableHeight() {
        upNextTableView.layoutIfNeeded()
        upNextTableHeightConstraint?.constant = upNextTableView.contentSize.height
    }

    /// 「次に観る」の行のサムネイルを取る。控えと取得中の一式は
    /// シリーズタブと共用し、取れたら両方の表の表示中の行を差し替える。
    private func loadUpNextThumbnail(for target: RecordedProgram, into cell: VideoCell) {
        if let cached = seriesThumbnailCache[target.id] {
            cell.setThumbnail(cached)
            return
        }
        if let record = OfflineVideoLibrary.shared.record(videoID: target.id),
           let url = OfflineVideoLibrary.shared.thumbnailURL(for: record),
           let data = try? Data(contentsOf: url),
           let image = UIImage(data: data) {
            seriesThumbnailCache[target.id] = image
            cell.setThumbnail(image)
            return
        }
        guard !seriesThumbnailLoading.contains(target.id) else { return }
        seriesThumbnailLoading.insert(target.id)
        Task { [weak self] in
            guard let self else { return }
            var image: UIImage?
            if let data = try? await APIClient.shared.fetchThumbnail(videoID: target.id) {
                image = UIImage(data: data)
            }
            self.seriesThumbnailLoading.remove(target.id)
            guard let image else { return }
            self.seriesThumbnailCache[target.id] = image
            for (sectionIndex, section) in self.upNextSections.enumerated() {
                if let row = section.programs.firstIndex(where: { $0.id == target.id }),
                   let visibleCell = self.upNextTableView.cellForRow(
                       at: IndexPath(row: row, section: sectionIndex)) as? VideoCell,
                   visibleCell.thumbnailProgramID == target.id {
                    visibleCell.setThumbnail(image)
                }
            }
            if let row = self.seriesPrograms.firstIndex(where: { $0.id == target.id }),
               let visibleCell = self.seriesTableView.cellForRow(
                   at: IndexPath(row: row, section: 0)) as? VideoCell,
               visibleCell.thumbnailProgramID == target.id {
                visibleCell.setThumbnail(image)
            }
        }
    }

    /// シリーズタブの状態の文字を、取得の状態に合わせて出し分ける。
    private func updateSeriesStatus() {
        switch seriesLoadState {
        case .idle, .loading:
            seriesStatusLabel.text = "読み込み中…"
        case .noSeries:
            seriesStatusLabel.text = "この録画にはシリーズ情報がありません。"
        case .failed:
            seriesStatusLabel.text = "シリーズの情報を取得できませんでした。"
        case .loaded:
            seriesStatusLabel.text = seriesPrograms.isEmpty
                ? "このシリーズの録画はまだありません。" : nil
        }
        // 状態の文字はシートの中の表に重なるため、シートが開いて
        // いるかどうかは出し分けに関係しない (閉じていれば見えない)。
        seriesStatusLabel.isHidden = seriesLoadState == .loaded && !seriesPrograms.isEmpty
    }

    /// シリーズ一覧のサムネイルを取る。取れたら、その録画を出して
    /// いる行だけ描き直す。
    private func loadSeriesThumbnail(for target: RecordedProgram, into cell: VideoCell) {
        if let cached = seriesThumbnailCache[target.id] {
            cell.setThumbnail(cached)
            return
        }
        if let record = OfflineVideoLibrary.shared.record(videoID: target.id),
           let url = OfflineVideoLibrary.shared.thumbnailURL(for: record),
           let data = try? Data(contentsOf: url),
           let image = UIImage(data: data) {
            seriesThumbnailCache[target.id] = image
            cell.setThumbnail(image)
            return
        }
        guard !seriesThumbnailLoading.contains(target.id) else { return }
        seriesThumbnailLoading.insert(target.id)
        Task { [weak self] in
            guard let self else { return }
            var image: UIImage?
            if let data = try? await APIClient.shared.fetchThumbnail(videoID: target.id) {
                image = UIImage(data: data)
            }
            self.seriesThumbnailLoading.remove(target.id)
            guard let image else { return }
            self.seriesThumbnailCache[target.id] = image
            if let row = self.seriesPrograms.firstIndex(where: { $0.id == target.id }),
               let visibleCell = self.seriesTableView.cellForRow(
                   at: IndexPath(row: row, section: 0)) as? VideoCell,
               visibleCell.thumbnailProgramID == target.id {
                visibleCell.setThumbnail(image)
            }
        }
    }

    /// コメント一覧の空表示を、取得の状態に合わせて出し分ける
    /// (Web 版コメントパネルの案内の文に合わせる)。
    private func updateCommentEmptyState() {
        // 取得の状態が変わる経路はここを通るため、コメントカードの
        // 表示も合わせて追いつかせる。
        updateCommentCardPreview()
        guard jikkyoComments.isEmpty else {
            commentTableView.backgroundView = nil
            return
        }
        switch jikkyoLoadState {
        case .loading:
            commentEmptyLabel.text = "まだコメントがありません。\nこの録画番組に対応する、ニコニコ実況の過去ログコメントを取得しています..."
        case .failed(let message):
            commentEmptyLabel.text = "コメントがありません。\n\(message)"
        case .loaded:
            commentEmptyLabel.text = "まだコメントがありません。\nこの録画番組に対応する、ニコニコ実況の過去ログコメントはありませんでした。"
        }
        if commentTableView.backgroundView == nil {
            let container = UIView()
            commentEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(commentEmptyLabel)
            NSLayoutConstraint.activate([
                commentEmptyLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                commentEmptyLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 32),
                commentEmptyLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -32),
            ])
            commentTableView.backgroundView = container
        }
    }

    /// コメント一覧の追随 (Web 版コメントパネルと同じ考え方: 再生位置を
    /// 過ぎた最後のコメントが一覧の下端に来るよう、自動でスクロールする)。
    /// 利用者が手でスクロールしている間と、その後しばらくは動かさない。
    private func updateCommentListFollow(current: Double, force: Bool = false) {
        guard openPanel == .comment, !jikkyoComments.isEmpty,
              commentTableView.bounds.height > 0,
              !commentTableView.isDragging, !commentTableView.isDecelerating else { return }
        if !force, let manualAt = commentListManualScrollAt,
           Date().timeIntervalSince(manualAt) < 4 { return }
        guard current.isFinite else { return }
        var target = -1
        for (index, comment) in jikkyoComments.enumerated() {
            if comment.time <= current { target = index } else { break }
        }
        guard target >= 0, target != commentFollowIndex else { return }
        let isJump = commentFollowIndex < 0 || abs(target - commentFollowIndex) > 20
        commentFollowIndex = target
        commentTableView.scrollToRow(
            at: IndexPath(row: target, section: 0), at: .bottom, animated: !isJump)
    }

    // MARK: - おやすみタイマー

    /// おやすみタイマーの切り替え (Web 版 SleepTimerManager の写し)。
    /// 押すたびに オフ → 15分 → 30分 → 60分 → 番組の終わりで停止 → オフ と巡り、
    /// 切り替えるたびに知らせを出す。分モードは残り時間を1秒ごとに減らし、
    /// 0 になったら再生を止める (Web 版と同じく、止めている間も減り続ける)。
    /// 「番組の終わりで停止」は、次の話の自動再生を止めるための印
    /// (Web 版と同じ)。自動再生の数え下げが始まらず、番組の
    /// 終わりでそのまま止まる。
    @objc private func cycleSleepTimer() {
        let modes = Self.sleepTimerModes
        applySleepTimerMode(modes[(sleepTimerModeIndex + 1) % modes.count])
    }

    /// おやすみタイマーの巡回の並び (情報欄のボタンはこの順に巡り、
    /// 設定パネルではこの中から直接選ぶ)。
    private static let sleepTimerModes = ["off", "15", "30", "60", "end"]

    /// おやすみタイマーの形を切り替える (巡回と、設定パネルからの
    /// 直接の選択で共用)。
    private func applySleepTimerMode(_ mode: String) {
        if let index = Self.sleepTimerModes.firstIndex(of: mode) {
            sleepTimerModeIndex = index
        }
        stopSleepTimerTicker()
        sleepTimerRemainingSeconds = nil
        switch mode {
        case "15", "30", "60":
            sleepTimerMode = .minutes
            sleepTimerRemainingSeconds = Int(mode)! * 60
            sleepTimerTicker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.tickSleepTimer()
            }
            messageLabel.text = "おやすみタイマー: \(mode) 分後に停止します"
        case "end":
            sleepTimerMode = .end
            messageLabel.text = "おやすみタイマー: この番組の終わりで停止します"
        default:
            sleepTimerMode = .off
            messageLabel.text = "おやすみタイマーをオフにしました"
        }
        updateSleepTimerButton()
        actionButtonStack.setNeedsLayout()
        refreshSettingsPanelRows()
    }

    /// 設定パネルに出す、おやすみタイマーの現在の値の文。
    private var sleepTimerValueText: String {
        switch sleepTimerMode {
        case .off:
            return "オフ"
        case .minutes:
            let remaining = sleepTimerRemainingSeconds ?? 0
            return String(format: "残り %d:%02d", remaining / 60, remaining % 60)
        case .end:
            return "番組の終わりで停止"
        }
    }

    /// 設定パネルのおやすみタイマーの選択肢 (巡回と同じ顔ぶれ)。
    private func makeSleepTimerMenu() -> UIMenu {
        let currentMode = Self.sleepTimerModes[sleepTimerModeIndex]
        let options: [(mode: String, title: String)] = [
            ("off", "オフ"), ("15", "15分"), ("30", "30分"), ("60", "60分"),
            ("end", "番組の終わりで停止"),
        ]
        return UIMenu(children: options.map { option in
            UIAction(title: option.title,
                     state: option.mode == currentMode ? .on : .off) { [weak self] _ in
                self?.applySleepTimerMode(option.mode)
            }
        })
    }

    /// 分モードの1秒ごとの処理。残り時間を減らし、0 になったら再生を止めて
    /// オフに戻す (Web 版の onTick と同じ)。
    private func tickSleepTimer() {
        guard var remaining = sleepTimerRemainingSeconds else { return }
        remaining -= 1
        if remaining <= 0 {
            sleepTimerRemainingSeconds = nil
            sleepTimerMode = .off
            sleepTimerModeIndex = 0
            stopSleepTimerTicker()
            pauseEngine()
            updatePlayPauseIcon()
            messageLabel.text = "おやすみタイマーで停止しました"
        } else {
            sleepTimerRemainingSeconds = remaining
        }
        updateSleepTimerButton()
        actionButtonStack.setNeedsLayout()
    }

    private func stopSleepTimerTicker() {
        sleepTimerTicker?.invalidate()
        sleepTimerTicker = nil
    }

    /// おやすみタイマーのボタンの文と色を、現在の状態に合わせる。
    /// 文は Web 版パネルと同じ: オフは「おやすみタイマー」、分モードは
    /// 「おやすみ (残り M:SS)」、終わりで停止は「おやすみ (番組の終わりで停止)」。
    /// 有効な間は Web 版と同じく primary の地に白い文字にする。
    /// おやすみタイマーのボタンの絵。本家と同じ Fluent の
    /// timer-16-filled の素材を、Web 版の大きさ (18px) に合わせて
    /// 出す。色はボタンの状態に付いてくるよう型 (template) で出し、
    /// updateSleepTimerButton の色替えが絵にも効くようにする。
    /// 素材が無いときは標準のタイマーの絵で受ける。
    private static func sleepTimerChipIcon() -> UIImage? {
        let base = UIImage(named: "ic_fluent_timer_16_filled")
            ?? UIImage(systemName: "timer",
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
        guard let base else { return nil }
        let target = CGSize(width: 18, height: 18)
        let scaled = UIGraphicsImageRenderer(size: target).image { _ in
            let scale = min(target.width / base.size.width, target.height / base.size.height)
            let size = CGSize(width: base.size.width * scale, height: base.size.height * scale)
            let origin = CGPoint(
                x: (target.width - size.width) / 2, y: (target.height - size.height) / 2)
            base.draw(in: CGRect(origin: origin, size: size))
        }
        return scaled.withRenderingMode(.alwaysTemplate)
    }

    private func updateSleepTimerButton() {
        switch sleepTimerMode {
        case .off:
            sleepTimerButton.setTitle("おやすみタイマー", for: .normal)
        case .minutes:
            let remaining = sleepTimerRemainingSeconds ?? 0
            sleepTimerButton.setTitle(
                String(format: "おやすみ (残り %d:%02d)", remaining / 60, remaining % 60),
                for: .normal)
        case .end:
            sleepTimerButton.setTitle("おやすみ (番組の終わりで停止)", for: .normal)
        }
        if sleepTimerMode == .off {
            sleepTimerButton.backgroundColor = AppPalette.panel
            sleepTimerButton.setTitleColor(AppPalette.metaText, for: .normal)
            sleepTimerButton.tintColor = AppPalette.metaText
        } else {
            sleepTimerButton.backgroundColor = AppPalette.accent
            sleepTimerButton.setTitleColor(.white, for: .normal)
            sleepTimerButton.tintColor = .white
        }
        // 設定パネルを開いていれば、そちらの値の文も追いつかせる
        // (分モードは1秒ごとに変わるため、文だけ差し替える)。
        settingsPanel.setValueText("sleepTimer", sleepTimerValueText)
    }

    @objc private func toggleProtection() {
        guard SettingsStore.shared.isLoggedIn else {
            // 未ログインなら、切り替えはせずログインへ案内する。
            let alert = UIAlertController(
                title: "ログインが必要です",
                message: "保護の切り替えには、設定タブで KonomiTV へのログインが必要です。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
            alert.addAction(UIAlertAction(title: "設定を開く", style: .default) { [weak self] _ in
                self?.mainTabBarController?.selectedIndex = 4
            })
            present(alert, animated: true)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let next = try await APIClient.shared.toggleProtection(videoID: program.id)
                self.currentProtected = next
                self.protectButton.setTitle(next ? "保護を外す" : "保護する", for: .normal)
                self.protectButton.setImage(
                    playerActionIcon(named: next
                        ? "ic_fluent_lock_open_24_regular" : "ic_fluent_lock_closed_24_regular"),
                    for: .normal)
                self.actionButtonStack.setNeedsLayout()
                self.messageLabel.text = next ? "保護しました。" : "保護を外しました。"
            } catch let error as APIError {
                self.messageLabel.text = error.protectionFailureMessage
            } catch {
                self.messageLabel.text = "保護を切り替えられませんでした。"
            }
        }
    }

    // MARK: - 再生

    /// 再生を始める (作り直す)。いま効いている画質が H.265 / HEVC かどうかで
    /// 再生の仕組みを出し分ける。画質の切り替えで H.264 ⇄ HEVC が切り替わったら、
    /// 仕組みごと作り直す (呼び出し側が位置を引き継いで渡す)。
    /// 中継の URL が要る経路では、解決を非同期に行い、画面を止めずに
    /// 待つ (用意ができたら開始する)。中継が必須の構成で用意が
    /// できなかった場合は、直接再生に落ちず失敗として知らせ、
    /// 再生ボタンで始め直せるようにする。
    private func startPlayback(at seconds: Double, isSessionRecovery: Bool = false) {
        startPlaybackCount += 1
        let startCount = startPlaybackCount
        // 小窓再生の最中に離れたまま残っている前の再生画面があったら、
        // 先に片付ける (2つの再生が重ならないようにするため)。
        // 片付け側の小窓再生の終了の合図が遅れて届いても、二重に
        // 片付けないよう、印は先に消しておく。
        if let retained = Self.retainedForPiP, retained !== self {
            Self.retainedForPiP = nil
            retained.leftScreenDuringPiP = false
            retained.stopPlayback()
        }
        // 生放送画面が小窓再生の最中に離れたまま残っていたら、
        // そちらも先に片付ける (2つの再生を重ねないため)。
        LivePlayerViewController.cleanupRetainedForPiP()
        // 新しい開始では、前の開始の fMP4 の控えと取り直しの予約は
        // 引き継がない (古い開始の失敗の受け皿が、新しい開始を
        // 邪魔しないようにするため)。
        fmp4StartContext = nil
        fmp4RetryWorkItem?.cancel()
        fmp4RetryWorkItem = nil
        fmp4StartWatchdog?.invalidate()
        fmp4StartWatchdog = nil
        fmp4PlaybackProgressed = false
        // 通常画質経路の開始の見張りも、新しい開始では止める
        // (締めで、この開始用に仕掛け直す)。
        avStartWatchdog?.invalidate()
        avStartWatchdog = nil
        // 新しい開始では、再生はまだ始まっていないものとして扱う
        // (開始前の移動の控えと、その反映の判定に使う)。
        playbackDidStart = false
        seekDisplayTarget = nil
        seekDisplayDeadline = nil
        // 新しい開始では、「開始後に利用者が自分で位置を動かした」
        // 印も戻す。開始位置の受け皿と補正の判定は、この開始を
        // 起点に見る。作り直しの開始 (画質の切り替え・追いかけ
        // 再生の復帰・セッションの作り直し等) で前の再生での移動の
        // 印が残っていると、作り直し先の開始位置へ移れなくなって
        // しまうため。
        userSeekedSinceStart = false
        // セッションの作り直しによる開始では、作り直しを試した印を
        // 引き継ぐ (作り直しが繰り返し起きないようにするため)。
        // それ以外の開始 (利用者の操作や画質の切り替えなど) では
        // 印を戻し、また作り直せるようにする。
        if !isSessionRecovery {
            keepAliveRecoveryAttempted = false
            keepAliveDeadNotified = false
        }
#if canImport(VLCKit)
        // 開始に失敗した作り直しを試した印も、新しい開始では戻す
        // (セッションの作り直しによる開始では引き継ぐ。作り直しが
        // 繰り返し起きないようにするため)。
        if !isSessionRecovery {
            vlcStartFailureRetried = false
        }
#endif
        // 端末内モードでは配信セッションを使わず、端末内の MP4 を
        // 再生する (入口を分ける。配信モードから同じ画面の中で
        // 切り替える作りにはしない)。
        if isOfflineMode {
            startOfflinePlayback(at: seconds)
            return
        }
        guard let url = APIClient.shared.playlistURL(videoID: program.id, quality: quality, profile: profile, sessionID: sessionID) else {
            messageLabel.text = "接続先が設定されていません。"
            return
        }
        // 新しい開始が来たら、前の開始待ちへの「止める」印は引き継がない
        // (この開始の後に来た止める操作だけが、この開始に効く)。
        pendingStartPause = false
        if isHEVCQuality(quality, profile: profile) {
            // H.265 / HEVC は、fMP4 形式で出せるかどうかを確かめてから
            // 再生の仕組みを決める (startHEVCPlayback)。
            startHEVCPlayback(url: url, at: seconds, startCount: startCount)
            return
        }
#if canImport(VLCKit)
        teardownVLCPlayback()
#endif
        if SettingsStore.shared.avPlaybackRequiresRelay {
            // 中継が必須の方式では、中継の URL を非同期に解決してから
            // 始める。用意できなかった場合は失敗として知らせる。
            startResolutionInFlight = true
            showStartLoadingMessage()
            StreamRelayServer.shared.relayURL(for: url) { [weak self] relayedURL in
                guard let self, !self.didLeaveScreen,
                      self.startPlaybackCount == startCount else { return }
                self.startResolutionInFlight = false
                self.clearStartLoadingMessage()
                guard let relayedURL else {
                    self.messageLabel.text = "中継の用意ができず、再生を開始できませんでした。再生ボタンでもう一度お試しください。"
                    self.pendingStartPause = false
                    self.pendingRelayRetryPosition = seconds
                    return
                }
                self.startAVPlayback(asset: AVURLAsset(url: relayedURL), at: seconds)
                self.pendingRelayRetryPosition = nil
                self.finishStartPlayback(at: seconds)
            }
            return
        }
        // ここへ来るのは認証方式が「なし」のときだけ (それ以外は
        // 上の分岐で中継経由になる)。付けるヘッダーは無いため、
        // 元の URL でそのまま材料を作る。
        startAVPlayback(asset: AVURLAsset(url: url), at: seconds)
        pendingRelayRetryPosition = nil
        finishStartPlayback(at: seconds)
    }

    /// H.265 / HEVC の開始。合言葉側の「本家サーバーの環境を
    /// 再現」がオンの間は、確かめを飛ばして直接 VLCKit の経路へ
    /// 行く。それ以外では、まず、サーバーが fMP4 形式で出せるか
    /// どうかを、合図 (segment_format=fmp4) つきでプレイリストを
    /// 取りに行って確かめる。初期化ファイルの行 (EXT-X-MAP) が
    /// あれば fMP4 で出せるということなので、標準の再生部品
    /// (AVPlayer) で再生する。無ければ従来どおり VLCKit で再生する
    /// (本家サーバー・10bit・映像構成が途中で変わる録画・録画中の
    /// 追いかけ再生は、サーバー側が従来の出し方で返すため、この
    /// 落ち方になる)。確かめる材料が取れなかったときも VLCKit に
    /// 落とす (従来の動きを保つため)。
    /// 確かめは非同期に行い、その間も画面は止めない。開始の用意を
    /// 待っている扱い (startResolutionInFlight) は、振り分け先の
    /// 開始が終わるまで続ける (待つ間に止める操作が来たら、開始の
    /// 締めで再生を始めないようにするため)。
    private func startHEVCPlayback(url: URL, at seconds: Double, startCount: Int) {
        // 合言葉側の「本家サーバーの環境を再現」がオンの間は、
        // fMP4 で出せるかの確かめを飛ばし、出せないものとして
        // 扱って、従来の VLCKit の経路へ直接行く。
        if SettingsStore.shared.upstreamServerPlaybackEnabled {
            startVLCPlaybackFlow(url: url, at: seconds, startCount: startCount)
            return
        }
        startResolutionInFlight = true
        showStartLoadingMessage()
        let videoID = program.id
        let probeQuality = quality
        let probeProfile = profile
        let probeSessionID = sessionID
        Task { [weak self] in
            guard let self else { return }
            let body = await APIClient.shared.fetchPlaylist(
                videoID: videoID, quality: probeQuality, profile: probeProfile,
                sessionID: probeSessionID, fmp4: true)
            guard !self.didLeaveScreen, self.startPlaybackCount == startCount else { return }
            if let body, body.contains("#EXT-X-MAP"),
               let fmp4URL = APIClient.shared.playlistURL(
                   videoID: videoID, quality: probeQuality, profile: probeProfile,
                   sessionID: probeSessionID, fmp4: true) {
                self.startFMP4Playback(url: fmp4URL, fallbackURL: url, at: seconds, startCount: startCount)
            } else {
                self.startVLCPlaybackFlow(url: url, at: seconds, startCount: startCount)
            }
        }
    }

    /// H.265 / HEVC を fMP4 形式で、標準の再生部品 (AVPlayer) で
    /// 再生する開始。通常画質の経路と同じ作りで、中継が必須の認証
    /// 方式では中継の URL を非同期に解決してから始める (用意が
    /// できなかった場合は、直接再生に落ちず失敗として知らせ、
    /// 再生ボタンで始め直せるようにする)。字幕は、通常画質と同じく
    /// 再生部品の受け取り口 (メタデータ) から受ける (fMP4 の中の
    /// 字幕データは emsg の形で届く想定)。
    /// 開始に失敗したときの受け皿 (取り直しと、従来の VLC 経路への
    /// 落ち方) のために、合図なしの URL (fallbackURL) と合わせて
    /// 開始の控えを置く。取り直しの開始では同じ通し番号で呼ばれる
    /// ため、控えは置き直さず、取り直し済みの印を保つ。
    private func startFMP4Playback(url: URL, fallbackURL: URL, at seconds: Double, startCount: Int) {
        if fmp4StartContext?.startCount != startCount {
            fmp4StartContext = FMP4StartContext(
                fmp4URL: url, fallbackURL: fallbackURL,
                seconds: seconds, startCount: startCount, retried: false)
        }
        // この試みの進み具合の判定は、この開始位置から数え直す
        // (取り直しの開始でも、その試みの開始位置が基準になる)。
        fmp4AttemptStartPosition = seconds
        fmp4PlaybackProgressed = false
#if canImport(VLCKit)
        teardownVLCPlayback()
#endif
        if SettingsStore.shared.avPlaybackRequiresRelay {
            startResolutionInFlight = true
            showStartLoadingMessage()
            StreamRelayServer.shared.relayURL(for: url) { [weak self] relayedURL in
                guard let self, !self.didLeaveScreen,
                      self.startPlaybackCount == startCount else { return }
                self.startResolutionInFlight = false
                self.clearStartLoadingMessage()
                guard let relayedURL else {
                    self.messageLabel.text = "中継の用意ができず、再生を開始できませんでした。再生ボタンでもう一度お試しください。"
                    self.pendingStartPause = false
                    self.pendingRelayRetryPosition = seconds
                    return
                }
                self.startAVPlayback(asset: AVURLAsset(url: relayedURL), at: seconds)
                self.pendingRelayRetryPosition = nil
                self.finishStartPlayback(at: seconds)
                self.armFMP4StartWatchdog(startCount: startCount)
            }
            return
        }
        startResolutionInFlight = false
        clearStartLoadingMessage()
        // ここへ来るのは認証方式が「なし」のときだけ (それ以外は
        // 上の分岐で中継経由になる)。
        startAVPlayback(asset: AVURLAsset(url: url), at: seconds)
        pendingRelayRetryPosition = nil
        finishStartPlayback(at: seconds)
        armFMP4StartWatchdog(startCount: startCount)
    }

    /// fMP4 経路で、再生位置が実際に進む前に再生部品の項目が失敗
    /// したときの受け皿。続きの位置から開始すると、再生部品の最初の
    /// 取りに行きは「続きの位置の区切り」になるが、サーバー側でその
    /// 区切りの用意が間に合わないと 422 が返ることがあり、再生部品は
    /// そのまま項目を失敗扱いにして取り直さない (実機で確認済み)。
    /// 受け皿が無いと、そのまま「再生を開始できませんでした。」で
    /// 行き止まりになる。まず少し待ってから再生部品でもう一度だけ
    /// 始め直し (用意が間に合えば新しい経路のまま開始できる)、
    /// それでも駄目なら同じセッション・同じ位置のまま従来の VLC
    /// 経路へ落とす。
    /// 対象は「再生位置が実際に進む前」の失敗だけ。「始まった」
    /// ことの判定は再生状態ではなく位置の進み具合で行う (状態だけ
    /// 先に「再生中」になり、位置が進まないまま失敗する形がある
    /// ため)。位置が進んだあとの失敗と、他の経路 (通常画質・生放送
    /// など) の開始失敗は扱わず、今までどおり呼び出し側の失敗表示に
    /// 任せる。扱えた場合は true を返す。
    private func handleFMP4StartFailureIfNeeded() -> Bool {
        guard !fmp4PlaybackProgressed,
              var context = fmp4StartContext,
              context.startCount == startPlaybackCount else { return false }
        if !context.retried {
            // 取り直しは1回だけ。少し待ってから始める (待つ間は
            // タイマーの予約だけで、画面の操作は止めない)。
            context.retried = true
            fmp4StartContext = context
            messageLabel.text = "再生の開始に失敗しました。少し待ってからもう一度試します。"
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.didLeaveScreen,
                      let context = self.fmp4StartContext,
                      context.startCount == self.startPlaybackCount,
                      !self.fmp4PlaybackProgressed else { return }
                self.fmp4RetryWorkItem = nil
                self.retryFMP4Playback(context: context)
            }
            fmp4RetryWorkItem?.cancel()
            fmp4RetryWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.fmp4RetryDelay, execute: work)
            return true
        }
        // 取り直しても駄目なら、従来の VLC 経路へ落とす。落ちたことが
        // 利用者に伝わるよう、知らせを出してから始める (開始側の
        // 読み込み表示は、知らせ欄が空でないため上書きしない。再生が
        // 始まったあとも知らせは残る)。
        fmp4StartContext = nil
        fmp4StartWatchdog?.invalidate()
        fmp4StartWatchdog = nil
        let position = pendingPreStartSeek ?? context.seconds
        pendingPreStartSeek = nil
        let intentPlaying = playbackIntentPlaying
        messageLabel.text = "新しい再生方式で開始できなかったため、従来の方式で再生します。"
        startVLCPlaybackFlow(url: context.fallbackURL, at: position, startCount: context.startCount)
        if !intentPlaying {
            // 止めていた場合は、落ちた先でも止めたままにする
            // (セッション作り直しの復旧と同じ扱い)。
            pauseEngine()
            updatePlayPauseIcon()
        }
        return true
    }

    /// fMP4 経路の取り直し。同じ合図つきの URL で、再生部品の項目を
    /// 作り直して始める。開始位置は、待っている間に利用者が指定した
    /// 移動先があればそちらを優先する。止めていた場合は、始め直した
    /// 後も止めたままにする (セッション作り直しの復旧と同じ扱い)。
    private func retryFMP4Playback(context: FMP4StartContext) {
        let position = pendingPreStartSeek ?? context.seconds
        pendingPreStartSeek = nil
        let intentPlaying = playbackIntentPlaying
        // 前の失敗の知らせは消し、開始側の読み込み表示に任せる。
        messageLabel.text = nil
        startFMP4Playback(url: context.fmp4URL, fallbackURL: context.fallbackURL,
                          at: position, startCount: context.startCount)
        if !intentPlaying {
            pauseEngine()
            updatePlayPauseIcon()
        }
    }

    /// fMP4 経路のこの試みで、再生位置が開始位置から意味のある幅
    /// だけ進んだかどうかを確認し、進んでいたら「始まった」印を
    /// 立てる。進み具合の定期観測 (0.5 秒ごと) から呼ばれる。
    /// 始まる前に利用者が指定した移動先がまだ反映待ちの間は判定
    /// しない (移動先へ実際に移ったあと、その位置を開始位置として
    /// 数え直す。反映前の位置と移動先との距離で誤らないため)。
    /// 印が立ったら、開始の見張りは役目を終えるため止める。
    private func refreshFMP4ProgressMark() {
        guard fmp4StartContext != nil, !fmp4PlaybackProgressed,
              pendingPreStartSeek == nil else { return }
        let current = currentPosition()
        if current.isFinite,
           current > fmp4AttemptStartPosition + Self.fmp4ProgressThreshold {
            fmp4PlaybackProgressed = true
            fmp4StartWatchdog?.invalidate()
            fmp4StartWatchdog = nil
        }
    }

    /// fMP4 経路の開始の見張りを仕掛ける。見張りの時点で再生位置が
    /// 開始位置から進んでいなければ、項目が失敗扱いになっていなく
    /// ても受け皿 (取り直し→駄目なら VLC へ) へつなぐ。材料が全部
    /// 届いたのに次へ進めず、失敗扱いにもならないまま固まる形への
    /// 備え (失敗表示すら出ないまま黒画面で止まってしまう)。
    /// 見張りはタイマーだけなので、待っている間も画面の操作は
    /// 止まらない。通常の開始では、位置が進んだ時点で見張りが
    /// 止まるため働かない。
    private func armFMP4StartWatchdog(startCount: Int) {
        fmp4StartWatchdog?.invalidate()
        fmp4StartWatchdog = Timer.scheduledTimer(
            withTimeInterval: Self.fmp4StartWatchdogDelay, repeats: false
        ) { [weak self] _ in
            guard let self, !self.didLeaveScreen,
                  self.startPlaybackCount == startCount,
                  let context = self.fmp4StartContext,
                  context.startCount == startCount else { return }
            self.fmp4StartWatchdog = nil
            // 進み具合は、見張りの時点の位置でも確かめ直す (定期
            // 観測が回っていない間に進んでいた場合に備える)。
            self.refreshFMP4ProgressMark()
            // 位置が進んでいたら、開始は成り立っている。利用者が
            // 止めている場合は、始まらないのが正常なので見張りは
            // 働かせない。取り直しが既に予約されている場合は、
            // そちらの開始で見張りも仕掛け直される。
            guard !self.fmp4PlaybackProgressed,
                  self.playbackIntentPlaying,
                  self.fmp4RetryWorkItem == nil else { return }
            if self.handleFMP4StartFailureIfNeeded() { return }
            // 受け皿でも扱えなかった場合は、真っ黒のまま無言に
            // せず、失敗を知らせる。
            self.messageLabel.text = "再生を開始できませんでした。"
        }
    }

    /// H.265 / HEVC を VLCKit で再生する開始 (従来の経路)。
    /// 中継経由が前提で、用意を非同期に待ってから始める。
    private func startVLCPlaybackFlow(url: URL, at seconds: Double, startCount: Int) {
#if canImport(VLCKit)
        startResolutionInFlight = true
        showStartLoadingMessage()
        StreamRelayServer.shared.relayURL(for: url) { [weak self] relayedURL in
            guard let self, !self.didLeaveScreen,
                  self.startPlaybackCount == startCount else { return }
            self.startResolutionInFlight = false
            self.clearStartLoadingMessage()
            if relayedURL == nil, SettingsStore.shared.vlcPlaybackRequiresRelay {
                // 中継が必須の構成で用意ができなかった場合は、直接再生に
                // 落ちず失敗として知らせる。開始位置を控えておく。
                self.messageLabel.text = "中継の用意ができず、再生を開始できませんでした。再生ボタンでもう一度お試しください。"
                self.pendingStartPause = false
                self.pendingRelayRetryPosition = seconds
                return
            }
            self.startVLCPlayback(url: url, relayedURL: relayedURL, at: seconds)
            self.pendingRelayRetryPosition = nil
            self.finishStartPlayback(at: seconds)
        }
#else
        // VLCKit が組み込まれていないビルドでは、fMP4 で出せない
        // H.265 / HEVC を映像として出せない (標準の再生部品では
        // 音だけになる)。その旨だけ知らせる。
        startResolutionInFlight = false
        clearStartLoadingMessage()
        messageLabel.text = "このビルドには H.265 / HEVC 再生の部品が組み込まれていません。"
#endif
    }

    /// 中継の用意を待つ間、知らせ欄が空いていれば読み込み中を出す
    /// (続きから再生する等の知らせが出ているときは、そちらを優先する)。
    private func showStartLoadingMessage() {
        if (messageLabel.text ?? "").isEmpty {
            messageLabel.text = Self.startLoadingMessage
        }
    }

    /// 読み込み中の知らせを出していたら消す
    /// (他の知らせに替わっていたら触らない)。
    private func clearStartLoadingMessage() {
        if messageLabel.text == Self.startLoadingMessage {
            messageLabel.text = nil
        }
    }

    /// 開始の締め (どちらの仕組みでも共通)。
    /// CM自動スキップの判定はこの開始位置から見張り、再生を始めて、
    /// ロック画面の表示とセッション維持を仕掛ける。
    private func finishStartPlayback(at seconds: Double) {
        lastObservedPosition = seconds
        // コメントの表示も開始位置に合わせる (その位置より前のコメントは流さない)。
        commentOverlay.reset(to: seconds)
        // 共通の視聴履歴への書き戻しの起点を、この開始に合わせる
        // (Web 版もプレイヤーを作るたびに30秒の数え直しになる)。
        let now = Date().timeIntervalSince1970
        playbackOpenedAt = now
        lastHistorySyncAt = now
        scheduleHistoryRegistration()
        // 開始の用意を待つ間に止める操作があった場合は、再生を始めず
        // 止めたままにする (画質の切り替えなどで、止めていたものを
        // 作り直したときの扱いを、開始が非同期になっても保つため)。
        if pendingStartPause {
            pendingStartPause = false
        } else {
            playAtCurrentRate()
        }
        // 通常画質 (AVPlayer) 経路では、開始の見張りを仕掛ける
        // (fMP4 経路は専用の見張りが、VLC 経路は再生部品側の
        // 見張りがあるため、対象は通常画質の開始だけ)。
        armAVStartWatchdog(startCount: startPlaybackCount, at: seconds)
        updatePlayPauseIcon()
        updateNowPlaying()
        startKeepAlive()
        scheduleHideControls()
    }

    /// 通常画質 (AVPlayer) 経路の開始の見張りを仕掛ける。
    /// 見張りは実時間のタイマーで、位置が進んでいるかどうかを
    /// 見る。進んでいなければ、再生の指示を出し直す (利用者が
    /// 再生ボタンを押し直すのと同じ立て直し)。出し直しは上限
    /// までで、それでも進まなければ失敗として知らせる。
    /// 利用者が止めている間は働かせない (始まらないのが正常)。
    /// 見張りはタイマーだけなので、待っている間も画面の操作は
    /// 止まらない。
    private func armAVStartWatchdog(startCount: Int, at seconds: Double) {
        avStartWatchdog?.invalidate()
        avStartWatchdog = nil
        avStartKickCount = 0
        // 判定の基準は、開始前に利用者が指定した移動先があれば
        // そちら (開始位置そのものより、実際に落ち着く先で見る)。
        avStartAttemptPosition = pendingPreStartSeek ?? seconds
        // 対象は、標準の再生部品で再生していて、fMP4 経路の
        // 開始でないものだけ (fMP4 経路は専用の見張りがいる)。
        guard player != nil,
              fmp4StartContext?.startCount != startCount else { return }
        scheduleAVStartWatchdog(startCount: startCount)
    }

    private func scheduleAVStartWatchdog(startCount: Int) {
        avStartWatchdog?.invalidate()
        avStartWatchdog = Timer.scheduledTimer(
            withTimeInterval: Self.avStartWatchdogDelay, repeats: false
        ) { [weak self] _ in
            guard let self, !self.didLeaveScreen,
                  self.startPlaybackCount == startCount else { return }
            self.avStartWatchdog = nil
            // 進み具合は、見張りの時点の位置で確かめる (位置が
            // 進んでいたら、開始は成り立っている)。
            let current = self.currentPosition()
            if current.isFinite,
               current > self.avStartAttemptPosition + Self.avStartProgressThreshold {
                return
            }
            // 利用者が止めている場合は、始まらないのが正常な
            // ため働かせない。
            guard self.playbackIntentPlaying else { return }
            if self.avStartKickCount < Self.avStartMaxKicks {
                self.avStartKickCount += 1
                // 診断の記録: 開始で固まったことと、立て直しの
                // 回数を残す。
                PlaybackDiagnostics.shared.log(
                    "avStartKick",
                    "count=\(self.avStartKickCount) position=\(PlaybackDiagnostics.secondsText(current))")
                self.playAtCurrentRate()
                self.scheduleAVStartWatchdog(startCount: startCount)
            } else {
                // 立て直しても進まなかった場合は、真っ黒のまま
                // 無言にせず、失敗を知らせる (他の経路の開始
                // 失敗と同じ文面)。
                self.messageLabel.text = "再生を開始できませんでした。"
            }
        }
    }

    /// 端末内モードの開始。端末内の MP4 を標準の再生部品で再生する。
    /// keep-alive・中継・画質切り替えは無く、小窓再生 (PiP) は
    /// 通常の AVPlayer 経路と同じく使える。字幕は副ファイルから
    /// 読み込んで、既存の字幕の仕組みへ流し込む。
    private func startOfflinePlayback(at seconds: Double) {
#if canImport(VLCKit)
        teardownVLCPlayback()
#endif
        guard let record = offlineRecord,
              let url = OfflineVideoLibrary.shared.videoURL(for: record) else {
            messageLabel.text = "端末内のファイルが見つかりませんでした。"
            return
        }
        startAVPlayback(asset: AVURLAsset(url: url), at: seconds)
        // 字幕は、再生部品の用意 (字幕の蓄えの初期化を含む) が終わった
        // あとで副ファイルから流し込む。
        loadOfflineCaptions()
        pendingRelayRetryPosition = nil
        finishOfflineStartPlayback(at: seconds)
    }

    /// 端末内モードの開始の締め。配信セッションの維持 (keep-alive) は
    /// 行わない。それ以外は通常の開始の締めと同じ (コメントの表示位置、
    /// 視聴履歴への書き戻しの起点、再生の開始、ロック画面の表示)。
    private func finishOfflineStartPlayback(at seconds: Double) {
        lastObservedPosition = seconds
        commentOverlay.reset(to: seconds)
        let now = Date().timeIntervalSince1970
        playbackOpenedAt = now
        lastHistorySyncAt = now
        scheduleHistoryRegistration()
        if pendingStartPause {
            pendingStartPause = false
        } else {
            playAtCurrentRate()
        }
        updatePlayPauseIcon()
        updateNowPlaying()
        scheduleHideControls()
    }

    /// 字幕の副ファイルを読み、包みを字幕の本体へ入れる。
    /// 副ファイルの読み解きは1回だけだが、包みの流し込みは開始の
    /// たびに行う (再生部品の用意で字幕の蓄えが初期化されるため)。
    /// 包みはすべて入れておき、再生位置に合わせた流し込みは字幕の
    /// 本体側 (update) が行う。シークでの流し直しも本体側の仕組みで
    /// 効く。
    /// 副ファイルの正は「字幕だけの小さな TS」で、配信の字幕と
    /// 同じ取り出し方 (TSID3Extractor) で包みと時刻印を取り出す。
    /// 時刻は TS の時刻印のまま扱う。TS として包みが取れなかった
    /// 場合は、読み分けとして JSON 形式の読み方へ落とす。
    private func loadOfflineCaptions() {
        guard let record = offlineRecord else { return }
        if !offlineCaptionsLoaded {
            offlineCaptionsLoaded = true
            // 控えはダウンロード時点の写しのため、字幕の副ファイルの
            // 有無は置き場の最新の控えで見直す (取り直しで後から
            // 足された場合に追いつくため)。
            let latestRecord = OfflineVideoLibrary.shared.record(videoID: record.videoID) ?? record
            // 副ファイルが無い場合は、サーバーから1回だけ取り直す
            // (ダウンロードのときに取り損ねていた場合の受け皿。
            // 通信できない環境では取れないまま字幕なしで続ける)。
            if OfflineVideoLibrary.shared.captionsURL(for: latestRecord) == nil,
               !offlineCaptionBackfillTried {
                offlineCaptionBackfillTried = true
                backfillOfflineCaptions(videoID: record.videoID)
            }
            if let url = OfflineVideoLibrary.shared.captionsURL(for: latestRecord),
               let data = try? Data(contentsOf: url) {
                let extractor = TSID3Extractor()
                extractor.feed(data)
                extractor.finish()
                offlineCaptionPackets = extractor.captionPackets
                offlineCaptionVideoFirstPTS = extractor.videoFirstPTS
                if offlineCaptionPackets.isEmpty {
                    offlineCaptionCues = ConvertedCaptionsParser.parse(data)
                }
            }
        }
        guard !offlineCaptionPackets.isEmpty || !offlineCaptionCues.isEmpty else { return }
        captionEngine.resetForNewPlayback()
        if !offlineCaptionPackets.isEmpty {
            captionEngine.ingestOfflinePackets(
                offlineCaptionPackets, videoFirstPTS: offlineCaptionVideoFirstPTS)
        } else {
            for cue in offlineCaptionCues {
                captionEngine.ingest(
                    position: cue.time,
                    payload: ConvertedCaptionsParser.unwrapPayload(cue.payload))
            }
        }
        refreshCaptions()
    }

    /// 字幕の副ファイルを取り直して置き場へ足す。取れたら控えにも
    /// ファイル名を足し、いまの再生へ字幕を読み直す。
    private func backfillOfflineCaptions(videoID: Int) {
        Task { [weak self] in
            guard let data = await APIClient.shared.fetchConvertedCaptions(videoID: videoID),
                  !data.isEmpty else { return }
            let library = OfflineVideoLibrary.shared
            // ファイル名は控えの本体ファイル名から派生させる
            // (接続先で区別した名前付け・旧い名前付けのどちらにも合う)。
            guard let existing = library.record(videoID: videoID) else { return }
            let fileName = existing.videoFileName.hasSuffix(".mp4")
                ? String(existing.videoFileName.dropLast(4)) + ".captions.ts"
                : existing.videoFileName + ".captions.ts"
            guard let url = library.fileURL(fileName: fileName),
                  (try? data.write(to: url, options: .atomic)) != nil else { return }
            if let current = library.record(videoID: videoID),
               current.captionsFileName == nil {
                var updated = current
                updated.captionsFileName = fileName
                updated.hasCaptions = true
                library.upsert(updated)
            }
            // 取り直している間に画面が替わっていたら、読み直しはしない。
            guard let self, self.isOfflineMode,
                  self.offlineRecord?.videoID == videoID else { return }
            self.offlineCaptionsLoaded = false
            self.loadOfflineCaptions()
        }
    }

    /// 視聴履歴への登録用タイマー。Web 版と同じく、視聴画面を開いて
    /// 30秒経ったら履歴に登録する (登録自体は WatchedHistorySync 側で、
    /// 既に項目があれば位置の更新として処理される)。
    private func scheduleHistoryRegistration() {
        historyRegistrationTimer?.invalidate()
        historyRegistrationTimer = nil
        guard WatchedHistorySync.isEnabled, !recordingInProgress else { return }
        historyRegistrationTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            guard let self else { return }
            let current = currentPosition()
            guard current.isFinite else { return }
            runHistorySync(current: current, registerIfNeeded: true)
        }
    }

    /// 指定した画質・区分の組み合わせが H.265 / HEVC かどうか。
    /// 判定は、サーバーへ実際に渡す画質名の組み立て (SettingsStore.apiQuality)
    /// を正本にし、"-hevc" が付く経路かどうかで見る (通信節約がオンのとき)。
    private func isHEVCQuality(_ base: String, profile: PlaybackProfile) -> Bool {
        SettingsStore.shared.apiQuality(base: base, media: .video, profile: profile)
            .contains("-hevc")
    }

    /// AVPlayer 経路の開始 (従来どおり)。
    /// 渡す材料 (asset) は呼び出し側で用意する。中継が必須の方式では、
    /// 中継の URL を非同期に解決してから材料を作って渡す (用意が
    /// できなかった場合は、呼び出し側が失敗として知らせる)。
    private func startAVPlayback(asset: AVURLAsset, at seconds: Double) {
        // 再生を始めるので、音の仕組みを有効化する (有効化は
        // 起動時ではなく、再生を始めるときに行う)。
        PlaybackAudioSession.shared.activate()
        // 診断の記録: この再生の開始を残す。VLC 経路と同じく、
        // URL はそのまま残さず、経路の種類 (中継の有無) と画質、
        // 開始位置だけにする (中継は端末内のサーバー経由のため、
        // 宛先が端末内かどうかで見分ける)。
        avDiagnosticsGeneration += 1
        let assetURL = asset.url
        let isRelay = !assetURL.isFileURL
            && (assetURL.host == "127.0.0.1" || assetURL.host == "localhost")
        PlaybackDiagnostics.shared.beginSession(
            generation: avDiagnosticsGeneration,
            detail: "route=av quality=\(quality) at=\(PlaybackDiagnostics.secondsText(seconds)) relay=\(isRelay ? "yes" : "no")\(assetURL.isFileURL ? " offline=yes" : "")")
        let item = AVPlayerItem(asset: asset)
        // 字幕データの受け取り口を、この再生項目へ付ける。
        attachCaptionMetadataOutput(to: item)
        // 再生が終わったことを知る見張り (次の話の自動再生と、
        // 追いかけ再生の先端到達の扱いに使う)。項目を作り直すたびに
        // 見張りも付け替える。
        if let itemEndObserver {
            NotificationCenter.default.removeObserver(itemEndObserver)
        }
        itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            self?.handlePlaybackEnded()
        }
        // 読み込みに失敗したら、真っ黒のまま無言にせず、その旨を表示する。
        itemStatusObservation?.invalidate()
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async {
                // 実行される時点で今の再生項目が別のものに替わっていたら、
                // 古い項目の失敗を今の再生の失敗として表示しない。
                guard let self, !self.didLeaveScreen,
                      self.player?.currentItem === item else { return }
                // fMP4 経路の開始失敗には受け皿がある (少し待ってからの
                // 取り直しと、従来の VLC 経路への落ち方)。そちらで
                // 扱えたら、ここでは失敗表示にしない。
                if self.handleFMP4StartFailureIfNeeded() { return }
                self.messageLabel.text = "再生を開始できませんでした。"
            }
        }
        if let player {
            player.replaceCurrentItem(with: item)
        } else {
            let newPlayer = AVPlayer(playerItem: item)
            // 既定の動きでは、止まりにくくなるまで映像がたまるのを
            // 待ってから再生が始まるため、出だしが遅くなる。届いた
            // 分から再生を始め、貯めは再生と同時に進める形にする
            // (貯めの量そのものは変えていない)。
            newPlayer.automaticallyWaitsToMinimizeStalling = false
            newPlayer.actionAtItemEnd = .pause
            player = newPlayer
            let layer = AVPlayerLayer(player: newPlayer)
            layer.videoGravity = .resizeAspect
            layer.frame = surfaceView.bounds
            // 音声のみの最中に仕組みが切り替わって作り直された場合も、
            // 映像を出したままにしない (切り替え側が隠すのは既存の層だけのため)。
            layer.isHidden = audioOnly
            surfaceView.layer.addSublayer(layer)
            playerLayer = layer
            // 小窓再生の受け口は、映像の層と一緒に用意する
            // (層が替わらない作り直しでは、受け口もそのまま使う)。
            setupPictureInPictureIfPossible(layer: layer)
            // 字幕の重ね物は、後から足した映像の層より上に保つ。
            surfaceView.bringSubviewToFront(captionOverlayView)
            timeObserver = newPlayer.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                queue: .main
            ) { [weak self] _ in
                self?.updateProgress()
            }
            // 一時停止中は上の定期観測が進まないため、再生状態の変化はこちらでも拾い、
            // 画面内のボタンとロック画面の表示を追随させる。
            timeControlObservation = newPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                guard let self else { return }
                // 診断の記録: 再生状態の移り変わりを残す (開始で
                // 「再生待ち」のまま固まる形の切り分け用。待ちの
                // 理由が取れればそれも残す)。
                let status = newPlayer.timeControlStatus
                let statusName = status == .playing ? "playing"
                    : status == .waitingToPlayAtSpecifiedRate ? "waiting" : "paused"
                var diagDetail = "status=\(statusName)"
                    + " rate=\(String(format: "%.2f", newPlayer.rate))"
                    + " position=\(PlaybackDiagnostics.secondsText(newPlayer.currentTime().seconds))"
                if status == .waitingToPlayAtSpecifiedRate,
                   let reason = newPlayer.reasonForWaitingToPlay {
                    diagDetail += " reason=\(reason.rawValue)"
                }
                PlaybackDiagnostics.shared.log("avState", diagDetail)
                self.updatePlayPauseIcon()
                self.updateNowPlaying()
                // 再生が実際に始まった合図。始まる前に利用者が指定した
                // 移動があれば、ここで反映する (開始位置の復元より優先)。
                // セッションの作り直しで復旧した場合に、古い失敗表示が
                // 残っていたら消す (VLCKit 経路の扱いに揃える)。
                if newPlayer.timeControlStatus == .playing {
                    self.playbackDidStart = true
                    // 再生が実際に始まった合図で、消去タイマーを必ず
                    // 仕掛ける。開いた直後は、画面の出入りや操作の
                    // 時点ではまだ再生が始まっておらず、再生中判定で
                    // 仕掛けられないままになるため、ここが要る。
                    // 外部機器の操作で再生が戻ったときも同じ合図で拾う。
                    self.scheduleHideControls()
                    if let pendingSeek = self.pendingPreStartSeek {
                        self.pendingPreStartSeek = nil
                        // fMP4 経路の試みでは、進み具合の判定の基準を
                        // 実際に移った先へ合わせる (移動先へ飛んだ
                        // だけで「始まった」ことにしないため)。
                        if self.fmp4StartContext?.startCount == self.startPlaybackCount {
                            self.fmp4AttemptStartPosition = pendingSeek
                        }
                        // 通常画質経路の開始の見張りも同じ扱いにする。
                        self.avStartAttemptPosition = pendingSeek
                        self.seek(to: pendingSeek)
                    }
                    if self.messageLabel.text == "再生を開始できませんでした。" {
                        self.messageLabel.text = nil
                    }
                }
                // 画質の切り替え後に再生が再開したら、切り替え完了時点の
                // 書き戻しを行う (開始時点で書き戻したのと同じ値を、
                // 完了の合図としてもう一度保存する)。
                if newPlayer.timeControlStatus == .playing,
                   let pending = self.pendingQualityWriteBack,
                   pending == self.quality {
                    SettingsStore.shared.setStreamingQuality(pending, media: .video, profile: self.profile)
                    self.pendingQualityWriteBack = nil
                }
            }
        }
        if seconds > 0 {
            player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        }
    }

#if canImport(VLCKit)
    /// VLCKit 経路の開始。プレイリストを VLC に渡す
    /// (TS に入った HEVC を読み解けるのはこちら)。
    /// 描き先は常に映像の枠 (surfaceView)。全画面はこの画面の中の
    /// 状態で、枠の置き場所は変わらないため、そのまま全画面に出る。
    ///
    /// 渡す URL は、アプリ内の中継 (StreamRelayServer) 経由にする。
    /// VLCKit には再生の取りに行く処理へ任意のヘッダーを付ける公式の
    /// 入口が無く、Cloudflare Access の合言葉が HLS の分割ファイルに
    /// 付かないため、外回線では開始すらできない (0.24 で実機確認済み)。
    /// 中継が合言葉付きで取りに行き、プレイリスト内の URL も中継経由に
    /// 書き換える。中継の URL の解決は、呼び出し側 (startPlayback) が
    /// 非同期に行ってから渡す。中継が必須でない構成で中継が使えない
    /// ときは元の URL (url) に落ち、中継が必須の構成で用意ができて
    /// いないときは、呼び出し側が失敗として知らせる (ここへは来ない)。
    private func startVLCPlayback(url: URL, relayedURL: URL?, at seconds: Double) {
        teardownAVPlayback()
        // 前の小窓再生の描き先も破棄する (最中だった場合は
        // ここで終える)。描き先の実物は、前のプレイヤーが保持
        // しているため、裏で止める処理が終わるまで残る。
        if let oldDrawable = vlcPiPDrawable {
            let wasPiPInProgress = oldDrawable.isActive || oldDrawable.isPending
            oldDrawable.dispose()
            vlcPiPDrawable = nil
            if wasPiPInProgress {
                pipInProgress = false
            }
        }
        // 前の再生部品を止める処理は裏へ渡す (止める呼び出しが終わるまで
        // 待つと、作り直しの間ずっと画面側が固まってしまうため)。
        if let oldPlayer = vlcPlayer {
            vlcPlayer = nil
            stopVLCPlayerInBackground(oldPlayer)
        }
        vlcTimeTimer?.invalidate()
        vlcStartWatchdog?.invalidate()
        vlcStartWatchdog = nil
        vlcDidStartPlaying = false
        vlcSawTimeUpdate = false
        vlcSawError = false
        vlcInterruptedWhilePlaying = false
        vlcSeekWatchTarget = nil
        vlcSeekWatchStartedAt = nil
        vlcResumeAfterSeek = false
        // 診断の記録用: 世代番号を進め、変化の記録の控えを戻す。
        vlcPlayerGeneration += 1
        diagLastWriteBackAllowed = nil
        diagLastHasVideoOut = nil
        diagPendingSeekFrom = nil
        let vlc = VLCMediaPlayer()
        // 描き先は、小窓再生 (PiP) の取り決めに沿った専用の
        // オブジェクトにする。映像自体は surfaceView の中へ
        // 描かれるため、全画面でも置き場所は変わらない。
        // 小窓再生の橋渡し (窓側の操作をこの画面の再生へ渡す)
        // もここで用意する。
        let pipDrawable = VLCPiPDrawable(hostView: surfaceView)
        // 小窓再生の自動開始は、音声のみの間だけ止める (映像の
        // 無い小窓が出てしまわないように)。
        pipDrawable.canAutoStartProvider = { [weak self] in self?.audioOnly == false }
        pipDrawable.timeProvider = { [weak self] in self?.currentPosition() ?? 0 }
        // 長さの渡し先 (窓側の移動の計算と長さ表示) も、シークの
        // 物差しに合わせる (時間軸がずれている間は既知の録画の
        // 長さになる。ずれていない間は従来どおり)。
        pipDrawable.durationProvider = { [weak self] in self?.seekDurationSeconds ?? 0 }
        pipDrawable.playingProvider = { [weak self] in self?.isCurrentlyPlaying() ?? false }
        pipDrawable.seekableProvider = { [weak self] in self?.vlcPlayer?.isSeekable ?? false }
        pipDrawable.playAction = { [weak self] in
            guard let self else { return }
            self.resumeByUserPlayAction()
            self.chaseUserPaused = false
            self.updatePlayPauseIcon()
        }
        pipDrawable.pauseAction = { [weak self] in
            guard let self else { return }
            self.pauseEngine()
            self.chaseUserPaused = true
            self.updatePlayPauseIcon()
        }
        pipDrawable.seekAction = { [weak self] target, completion in
            guard let self else { completion(); return }
            self.seek(to: target)
            completion()
        }
        pipDrawable.onStateChanged = { [weak self, weak pipDrawable] in
            guard let self, let pipDrawable,
                  self.vlcPiPDrawable === pipDrawable else { return }
            if pipDrawable.isPending || pipDrawable.isActive {
                self.pipInProgress = true
            }
        }
        pipDrawable.onRestoreInterface = { [weak self, weak pipDrawable] in
            guard let self, let pipDrawable,
                  self.vlcPiPDrawable === pipDrawable else { return }
            self.restoreFromVLCPiP()
        }
        pipDrawable.onStoppedAfterActive = { [weak self, weak pipDrawable] in
            guard let self, let pipDrawable,
                  self.vlcPiPDrawable === pipDrawable else { return }
            self.pipInProgress = false
            // 小窓再生の最中に画面を離れていて、画面へ戻る形で
            // 終わらなかった場合は、遅らせていた後片付けをここで
            // 行う (標準の再生部品の経路の受け口と同じ扱い)。
            if self.leftScreenDuringPiP {
                self.leftScreenDuringPiP = false
                Self.retainedForPiP = nil
                self.stopPlayback()
                return
            }
            // 画面へ戻ってきたときは、小窓に入る前に再生中だった
            // なら再生が続くようにする。終了の処理に紛れた一時
            // 停止で止まってしまった場合は、ここで再生し直す。
            // 窓の中のボタンで利用者が止めた場合は、止めたまま
            // にする (描き先側の判定に従う)。小窓の最中に最後まで
            // 再生し終わっていた場合と、失敗していた場合は、
            // 再生し直さない (終わりの判定と同じ物差しで見る)。
            let duration = self.effectiveDuration
            let reachedEnd = duration.isFinite && duration > 0
                && self.currentPosition() >= duration - 5
            if pipDrawable.shouldResumeAfterStop, !reachedEnd,
               !self.vlcSawError, self.playbackIntentPlaying,
               !self.isCurrentlyPlaying() {
                self.playAtCurrentRate()
                self.chaseUserPaused = false
                self.updatePlayPauseIcon()
            }
        }
        pipDrawable.onStartFailed = { [weak self, weak pipDrawable] in
            guard let self, let pipDrawable,
                  self.vlcPiPDrawable === pipDrawable else { return }
            self.pipInProgress = false
            self.messageLabel.text = "小窓再生を開始できませんでした。"
            // 開始待ちの間に画面を離れていた場合は、保持を解いて
            // 後片付けする (小窓は始まらなかったため、終わりの
            // 知らせは来ない)。
            if self.leftScreenDuringPiP {
                self.leftScreenDuringPiP = false
                Self.retainedForPiP = nil
                self.stopPlayback()
            }
        }
        vlcPiPDrawable = pipDrawable
        vlc.drawable = pipDrawable
        // VLCKit 4 ではメディアの用意が失敗することがある形
        // (戻り値が任意型) に変わった。用意できなければ再生を
        // 始めず、失敗として知らせる (開始の見張りと同じ文言)。
        guard let media = VLCMedia(url: relayedURL ?? url) else {
            messageLabel.text = "再生を開始できませんでした。"
            return
        }
        // 受け取りの溜めは録画用の多めの値にする (先読みを厚くして
        // 止まりにくくするため。値の根拠は vlcRecordedNetworkCaching の定義側)。
        media.addOption(":network-caching=\(Self.vlcRecordedNetworkCaching)")
        // 映像へのタップをマウスの左クリックとして扱い、再生/
        // 一時停止を切り替える再生部品側の仕様を止める (描画用の
        // ビューにタッチを受けさせない直しの保険。使う再生部品が
        // この指定を知らなければ、黙って無視されるだけ)。
        media.addOption(":mouse-pause-policy=disabled")
        // 続きの開始位置は、メディアの指定 (":start-time") では渡さない。
        // libVLC 4 では開始位置のずれとして扱われ、再生部品の長さが
        // 「全体 − 開始位置」、位置が開始位置を 0 とした相対値に
        // なってしまう (表示・視聴位置の書き戻し・CM 自動スキップ・
        // 字幕の位置合わせがすべてずれる)。さらに、再生開始の時点で
        // 途中位置へのシークが掛かる形になり、映像が出なくなる
        // ことがある。開始位置へは、先頭から開いて再生が始まった
        // 後に、開始位置の控え (vlcPendingStartPosition) から移る。
        // 字幕は、中継が区切りファイルから取り出す映像の時刻印で
        // 位置を合わせる作りのため、途中へ移っても合い方は崩れない
        // (プレイリストは今までどおり先頭から中継を通り、区切りの
        // 長さも全部渡る)。
        if audioOnly {
            media.addOption(":no-video")
        }
        // 認証の合言葉は、メディアの指定では付けない。":http-header"
        // は libVLC の取りに行く部品に存在しない指定で、黙って
        // 無視される (中継の側のコメントに経緯がある)。合言葉は
        // 中継が付け、中継が必須でない構成では付ける合言葉自体が
        // 無いため、この経路で困ることはない。
        // 状態の知らせは、プレイヤーごとの受け口で受ける。受け口が
        // 送り主を控えているため、届いた知らせが今のプレイヤーの
        // ものかを照合してから扱える (止めた後の遅れた知らせが、
        // 作り直した後の再生に当たらないようにするため)。
        let relay = VLCStateRelay(player: vlc, onState: { [weak self] sender, state in
            guard let self, sender === self.vlcPlayer else { return }
            self.handleVLCStateChanged(state)
        }, onBuffering: { [weak self] sender, progress in
            guard let self, sender === self.vlcPlayer else { return }
            self.vlcLastBufferingProgress = progress
            self.vlcLastBufferingAt = Date()
            // 診断の記録 (同じ値の繰り返しは記録側で間引く)。
            PlaybackDiagnostics.shared.logBuffering(progress)
            // 読み込みが完了したら、移動後の止まりの見張りは終える。
            if progress >= 1 {
                self.vlcSeekWatchTarget = nil
                self.vlcSeekWatchStartedAt = nil
            }
        })
        vlcStateRelay = relay
        vlc.delegate = relay
        vlc.media = media
        vlcPlayer = vlc
        // 再生を始めるので、音の仕組みを有効化する (有効化は
        // 起動時ではなく、再生を始めるときに行う)。
        PlaybackAudioSession.shared.activate()
        // 割り込み・出口の変更の受け先に、この画面を登録する
        // (VLC の経路は OS 側で面倒を見てもらえないため)。
        PlaybackAudioSession.shared.interruptionHandler = self
        // 診断の記録: この再生の開始を残す。URL はそのまま残さず、
        // 経路の種類 (VLC、中継の有無) と画質、開始位置だけにする
        // (中継の URL には合言葉類が含まれるため)。
        PlaybackDiagnostics.shared.beginSession(
            generation: vlcPlayerGeneration,
            detail: "route=vlc quality=\(quality) at=\(PlaybackDiagnostics.secondsText(seconds)) relay=\(relayedURL != nil ? "yes" : "no")")
        // 字幕: 蓄えを空にし直し、アプリ内の中継へ抜き取り口を登録する。
        // 中継は、プレイリストを通すときに区切りの長さを、区切りファイルを
        // 通すときに中身から取り出した字幕の包みを、こちらへ渡してくれる
        // (再生そのものには触れない)。渡し先ではメイン側で受ける。
        captionEngine.resetForNewPlayback()
        let captionVideoID = program.id
        StreamRelayServer.shared.setCaptionTap(StreamRelayServer.CaptionTap(
            pathMarker: "/api/streams/video/\(captionVideoID)/",
            onPlaylist: { [weak self] durations in
                DispatchQueue.main.async {
                    self?.captionEngine.ingestRelayPlaylist(durations: durations)
                }
            },
            onSegment: { [weak self] sequence, packets, videoFirstPTS in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.captionEngine.ingestRelaySegment(
                        sequence: sequence, packets: packets, videoFirstPTS: videoFirstPTS)
                    self.refreshCaptions()
                }
            }))
        // 開始の見張り: 30秒たっても再生が始まらなければ、その旨を表示する
        // (エラー状態になった場合はデリゲート側でもっと早く表示する)。
        // サーバーが混んでいて最初の分割ファイルが遅いことがあるため、
        // 短すぎる見張りは誤って表示してしまう。30秒はその境目。
        vlcStartWatchdog = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            guard let self, let vlcPlayer = self.vlcPlayer, !self.vlcDidStartPlaying else { return }
            if vlcPlayer.state != .playing && vlcPlayer.state != .paused {
                self.messageLabel.text = "再生を開始できませんでした。"
            }
        }
        // 開始位置の控え (進み具合の更新側で、位置が読めるように
        // なった最初の回に、この位置へ移るために使う)。
        vlcPendingStartPosition = seconds > 0 ? seconds : nil
        // 前の再生で保留していた開始位置の補正は、新しい開始では
        // 意味を持たないため破棄する。
        vlcPendingStartCorrection = nil
        // 進み具合の見張りは 0.5 秒ごとのタイマーで行う
        // (AVPlayer の定期観測にあたる)。
        vlcTimeTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.updateProgress()
        }
    }

    /// VLC の再生部品を止める。止める呼び出しは、終わるまで呼び出し側の
    /// 処理が返ってこない形のため、画面の切り替わりや作り直しの最中など
    /// 画面側の処理の中で呼ぶと、その間ずっと画面が固まってしまう。
    /// 部品への参照を呼び出し側で先に手放したうえで、止める処理自体は
    /// 裏へ渡し、画面側はすぐ返るようにする。
    private func stopVLCPlayerInBackground(_ player: VLCMediaPlayer) {
        // 状態の知らせの受け口は先に外す。受け口側でも送り主が
        // 今のプレイヤーかを照合しているが、止めた後の遅れた
        // 知らせは、ここで先に外しておくことで大半が届かなくなる。
        player.delegate = nil
        DispatchQueue.global(qos: .userInitiated).async {
            player.stop()
        }
    }

    /// VLCKit 経路の後片付け。
    private func teardownVLCPlayback() {
        // 画面ロックの抑止も戻す (この経路の再生は終わるため)。
        PlaybackAudioSession.shared.setVLCPlaybackKeepsScreenOn(false)
        // 割り込み・出口の変更の受け先も外す。
        if PlaybackAudioSession.shared.interruptionHandler === self {
            PlaybackAudioSession.shared.interruptionHandler = nil
        }
        vlcInterruptedWhilePlaying = false
        // 字幕の抜き取り口も解除する (中継は他の再生と共用ため、
        // 残しておくと関係ない経路でも読み取りが続いてしまう)。
        StreamRelayServer.shared.setCaptionTap(nil)
        vlcTimeTimer?.invalidate()
        vlcTimeTimer = nil
        vlcStartWatchdog?.invalidate()
        vlcStartWatchdog = nil
        vlcPendingStartPosition = nil
        vlcPendingStartCorrection = nil
        vlcResumeAfterSeek = false
        vlcSeekWatchTarget = nil
        vlcSeekWatchStartedAt = nil
        vlcStateRelay = nil
        // 小窓再生の描き先も破棄する (最中だった場合はここで
        // 終える)。小窓の最中に離れた画面の後片付けから呼ばれる
        // 場合は、終わりの知らせ側で印を消し終えている。
        if let oldDrawable = vlcPiPDrawable {
            let wasPiPInProgress = oldDrawable.isActive || oldDrawable.isPending
            oldDrawable.dispose()
            vlcPiPDrawable = nil
            if wasPiPInProgress {
                pipInProgress = false
            }
        }
        if let oldPlayer = vlcPlayer {
            vlcPlayer = nil
            stopVLCPlayerInBackground(oldPlayer)
        }
    }

    /// VLCKit 経路の移動。長さが取れているときは時刻で指定する。
    /// 割合での指定は、再生部品が知っている長さに対する割合として
    /// 解釈されるため、こちらの番組の長さで割ると移動先がずれる。
    /// 長さが取れていないとき (追いかけ再生で長さが定まらない
    /// 場合を含む) は、今までどおり番組の長さを使った割合で指定
    /// する (時刻での指定は、長さの定まらない流れでは黙って
    /// 失敗するため)。
    /// 時間軸がずれている間は、再生部品の長さ自体を信用できない
    /// ため、時刻での指定 (再生部品の長さで目標が丸まる) は使わず、
    /// 既知の録画の長さを物差しにした割合で指定する。ずれた長さで
    /// 目標を丸めると、ずれた時間軸の末尾へ飛んでしまうため。
    private func vlcSeek(to seconds: Double) {
        guard let vlcPlayer else { return }
        // 診断の記録: 移動の直前の長さと位置を残し、移動後の値は
        // 進み具合の更新側で、位置が動き始めたときに残す。
        let positionBefore = currentPosition()
        PlaybackDiagnostics.shared.log(
            "seek",
            "target=\(PlaybackDiagnostics.secondsText(seconds)) lengthBefore=\(PlaybackDiagnostics.secondsText(vlcLengthSeconds)) positionBefore=\(PlaybackDiagnostics.secondsText(positionBefore)) untrusted=\(isTimelineUntrusted ? "yes" : "no")")
        diagPendingSeekFrom = positionBefore
        if isTimelineUntrusted {
            let denom = seekDurationSeconds
            guard denom > 0 else { return }
            let clamped = max(0, min(seconds, denom))
            // VLCKit 4 では位置の型が Double (3系は Float)。
            vlcPlayer.position = clamped / denom
            armVLCSeekWatch(target: clamped)
            return
        }
        let length = vlcLengthSeconds
        if length.isFinite, length > 0 {
            let clamped = max(0, min(seconds, length))
            vlcPlayer.time = VLCTime(number: NSNumber(value: Int(clamped * 1000)))
            armVLCSeekWatch(target: clamped)
            return
        }
        let denom = effectiveDuration
        guard denom > 0 else { return }
        let clamped = max(0, min(seconds, denom))
        // VLCKit 4 では位置の型が Double (3系は Float)。
        vlcPlayer.position = clamped / denom
        armVLCSeekWatch(target: clamped)
    }

    /// VLCKit 経路で、開始位置へ移る処理 (進み具合の更新から呼ぶ)。
    /// 開始位置はメディアの指定では渡していないため (理由は
    /// 開始側のコメント参照)、先頭から始まった再生を、ここで
    /// 開始位置へ移す。再生が始まった合図の時点では再生部品の
    /// 位置がまだ空 (0) のため、その時点で比べると位置が定まって
    /// いない。時刻の更新が届いて位置が読めるようになった最初の
    /// 回でだけ比べ、開始位置と大きく違う場合だけ移る。控えは
    /// その最初の回で必ず消費するため、移るのは 1 回だけになる。
    /// この移動は開始に伴う内部の位置合わせなので、「利用者が
    /// 動かした」印は付けない (後から届く確定した続き位置が、
    /// 利用者の操作と間違われて捨てられないため)。
    private func applyVLCStartPositionFallbackIfNeeded() {
        guard let start = vlcPendingStartPosition, let vlcPlayer else { return }
        // 位置がまだ空の間は比べない (空は 0 として返ってくる
        // ため、時刻そのものが届いているかで見る)。
        guard vlcPlayer.time.intValue > 0 else { return }
        vlcPendingStartPosition = nil
        // 保留の間に利用者が自分で位置を動かしていたら、
        // その位置を優先して移らない (開始位置の補正と同じ)。
        guard start > 0, !userSeekedSinceStart else { return }
        if abs(currentPosition() - start) > 3 {
            // 移動が届くまでの間、時刻表示とシークバーは飛び先に
            // 合わせておく (利用者の移動で再生開始後に行う合わせと
            // 同じ。内部の移動では seek 側が控えを置かないため、
            // ここで置く)。
            seekDisplayTarget = start
            seekDisplayDeadline = Date().addingTimeInterval(Self.seekDisplayTimeout)
            seek(to: start, isUserInitiated: false)
        }
    }

    /// 移動後の止まりの見張りを仕掛ける。新しい移動のたびに、
    /// 試し直しの控えは消す。
    private func armVLCSeekWatch(target: Double) {
        vlcSeekWatchTarget = target
        vlcSeekWatchStartedAt = Date()
        vlcSeekWatchLastPosition = currentPosition()
        vlcSeekWatchRetried = false
    }

    /// VLCKit 経路で、移動した後に再生が再開しないままになる状態の
    /// 見張り (進み具合の更新から呼ぶ)。VLCKit 4 では、移動しても
    /// 状態は変わらない (止まった合図は来ない) ため、位置の進みと
    /// 読み込み具合で回復を判定する。8秒たっても回復しなければ、
    /// 同じ位置への移動と再生の再開を1回だけ試し、それでも駄目
    /// なら表示を出す。利用者が止めている間は発動しない (進まなく
    /// て当然のため。判定は発動のたびに行う)。
    private func updateVLCSeekWatchdog(current: Double) {
        guard let target = vlcSeekWatchTarget,
              let startedAt = vlcSeekWatchStartedAt else { return }
        guard playbackIntentPlaying, !didLeaveScreen else { return }
        // 回復の判定: 目標付近へ着いた、または位置が進み始めた
        // (移動が詰まっている間は、再生部品が時刻の更新を捨てる
        // ため、位置は止まったままになる)。
        if abs(current - target) <= 2 {
            vlcSeekWatchTarget = nil
            vlcSeekWatchStartedAt = nil
            return
        }
        if isCurrentlyPlaying(), abs(current - vlcSeekWatchLastPosition) >= 0.1 {
            vlcSeekWatchTarget = nil
            vlcSeekWatchStartedAt = nil
            return
        }
        vlcSeekWatchLastPosition = current
        guard Date().timeIntervalSince(startedAt) >= 8 else { return }
        if !vlcSeekWatchRetried {
            // 同じ位置へもう一度移動し、再生も試し直す。移動の
            // 仕掛け直しで試し直し済みの印が消えるため、印と
            // 見張りの開始時刻は移動の後に置き直す。
            vlcSeek(to: target)
            vlcSeekWatchRetried = true
            vlcSeekWatchStartedAt = Date()
            playAtCurrentRate()
        } else {
            vlcSeekWatchTarget = nil
            vlcSeekWatchStartedAt = nil
            messageLabel.text = "移動先で再生が再開できませんでした。"
        }
    }

    /// VLC が読み取った全体の長さ (秒)。取れないときは NaN。
    private var vlcLengthSeconds: Double {
        guard let vlcPlayer, let media = vlcPlayer.media else { return .nan }
        let ms = media.length.intValue
        return ms > 0 ? Double(ms) / 1000 : .nan
    }
#endif

    /// 字幕データの受け取り口を、AVPlayer の再生項目へ付ける。
    /// 届いた包みはファイル末尾の受け取り側で字幕の本体へ渡す。
    /// 再生を作り直すたびに、字幕の蓄えも空にし直す。
    private func attachCaptionMetadataOutput(to item: AVPlayerItem) {
        captionEngine.resetForNewPlayback()
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(self, queue: .main)
        item.add(output)
        captionMetadataOutput = output
    }

    /// AVPlayer 経路の後片付け。
    private func teardownAVPlayback() {
        // 開始の見張りも止める (片付けた再生への立て直しが
        // 残らないようにするため)。
        avStartWatchdog?.invalidate()
        avStartWatchdog = nil
        // 小窓再生の受け口も外す。最中なら先に終える (映像の層が
        // 無くなるため、そのままでは小窓だけ残ってしまう)。
        if let pipController {
            if pipController.isPictureInPictureActive {
                pipController.stopPictureInPicture()
            }
            self.pipController = nil
        }
        if let itemEndObserver {
            NotificationCenter.default.removeObserver(itemEndObserver)
            self.itemEndObserver = nil
        }
        if let player, let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        // 止める自体はその場で行う (音と映像はすぐ止まる)。
        player?.pause()
        playerLayer?.removeFromSuperlayer()
        playerLayer = nil
        // 再生部品の最後の手放しは裏へ渡す。再生部品と再生項目の
        // 解放は、メイン側で同期して走ると画面の反応を止める
        // ことがあるため (VLC の止める呼び出しを裏へ渡す扱いと
        // 同じ考え方)。裏の塊が参照を持ち続けるので、こちらで
        // 手放しても解放は裏で起きる。
        if let player {
            DispatchQueue.global(qos: .userInitiated).async {
                _ = player
            }
        }
        player = nil
        // 字幕データの受け取り口も外す (蓄えは次の再生の開始で空にする)。
        captionMetadataOutput = nil
    }

    /// 別の画面へ進んで戻ってきたときに、片付け済みの再生を作り直す。
    /// 離れる直前の位置から再開し、離れる前に止めていた場合は
    /// 作り直したあとも止めたままにする。コメントの流れる表示と
    /// ロック画面の受け口も、画面を開いたときと同じように用意し直す。
    private func resumePlaybackAfterReturn() {
        commentOverlay.start()
        beginNowPlaying()
        // 追いかけ再生の先端追従は、離れるときに止めている。戻ってきたら
        // 最新の録画状態を取り直し、まだ録画中なら追従を復旧する。
        // 離れている間に録画が終わっていたら、通常の録画へ移行する。
        // 端末内モードでは録画状態の取り直しはしない (追いかけ再生に
        // ならないため)。
        let generation = playbackGeneration
        let videoID = program.id
        if !isOfflineMode {
            Task { [weak self] in
            guard let self else { return }
            let latest = await APIClient.shared.fetchVideo(videoID: videoID)
            // 取り直しの間にまた画面を離れていたら、何もしない
            // (離れた先の状態は、戻ったときの取り直しが扱う)。
            guard !self.didLeaveScreen, self.playbackGeneration == generation else { return }
            if let latest {
                if latest.isRecording {
                    if self.recordingInProgress {
                        self.chaseFollowActive = true
                        self.chaseLastStatusPollAt = Date().timeIntervalSince1970
                        self.chaseStallSince = 0
                    }
                } else if self.recordingInProgress {
                    self.handleRecordingFinished()
                }
            } else if self.recordingInProgress {
                // 状態を取り直せなかったときは、録画中だった見込みの
                // まま追従を暫定で戻す。そのままでは通常の状態確認が
                // 追従を前提にしていて二度と試されず、追従が戻らない
                // ままになるため。次の状態確認 (間隔を待たずに行う)
                // で、録画が終わっていれば通常の録画へ移行する。
                self.chaseFollowActive = true
                self.chaseLastStatusPollAt = 0
                self.chaseStallSince = 0
            }
            }
        }
        startPlayback(at: positionBeforeLeave)
        if !wasPlayingBeforeLeave {
            pauseEngine()
            updatePlayPauseIcon()
        }
        // おやすみタイマー (分数指定) の刻みが止まっていたら回し直す。
        if sleepTimerRemainingSeconds != nil, sleepTimerTicker == nil {
            sleepTimerTicker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.tickSleepTimer()
            }
        }
    }

    private func stopPlayback() {
        playbackGeneration += 1
        // 「途中で止まった」表示の予約も消す (離れたあとに出ない
        // ようにするため)。
        midStopNoticeWorkItem?.cancel()
        midStopNoticeWorkItem = nil
        // fMP4 の開始失敗の取り直しの予約と控えも消す (離れたあとに
        // 古い開始の受け皿が動かないようにするため)。
        fmp4RetryWorkItem?.cancel()
        fmp4RetryWorkItem = nil
        fmp4StartContext = nil
        fmp4StartWatchdog?.invalidate()
        fmp4StartWatchdog = nil
        // 通常画質経路の開始の見張りも止める (離れたあとに
        // 古い開始の見張りが動かないようにするため)。
        avStartWatchdog?.invalidate()
        avStartWatchdog = nil
        commentOverlay.stop()
        cancelAutoplayCountdown()
        chaseFollowActive = false
        stopSleepTimerTicker()
        stopKeepAlive()
        pendingPreStartSeek = nil
        seekDisplayTarget = nil
        seekDisplayDeadline = nil
        historyRegistrationTimer?.invalidate()
        historyRegistrationTimer = nil
        // 離れるときは最後の再生位置を報告する (Web 版が破棄時に報告するのと同じ)。
        if hasActiveEngine {
            let current = currentPosition()
            // 戻ってきたときの作り直し用に、位置と再生中だったかを控える。
            if current.isFinite {
                positionBeforeLeave = current
                wasPlayingBeforeLeave = isCurrentlyPlaying()
            }
            // 端末内モードでは、最後の位置を端末内の控えへ書く
            // (サーバーの視聴状態への報告はしない)。
            if isOfflineMode, current.isFinite {
                OfflineVideoLibrary.shared.updatePosition(
                    videoID: program.id, position: current, updatedAt: Date())
            }
            // 送るのは、いまの位置と、まだ送れていない到達最大位置の
            // 大きい方。定期報告が失敗したあと巻き戻して離れても、
            // 到達した最大位置が失われないようにするため。
            // ただし、書き戻してよい状態でないときは、いまの位置は
            // 信用できないため対象から外し、定期報告で控えた到達
            // 最大位置 (書き戻しの関門を通った値) だけを送る。
            let reportTarget = isPositionWriteBackAllowed
                ? max(current, maxUnreportedPosition)
                : maxUnreportedPosition
            if !isOfflineMode, reportTarget.isFinite, reportTarget > lastReportedPosition {
                // 送れたときだけ「報告済みの位置」を進める。定期報告が
                // 失敗していた場合も、ここで最後の位置が送り直される。
                let videoID = program.id
                Task { [weak self] in
                    if (try? await APIClient.shared.reportWatched(
                        videoID: videoID, position: reportTarget)) != nil {
                        guard let self else { return }
                        self.lastReportedPosition = max(self.lastReportedPosition, reportTarget)
                        if self.maxUnreportedPosition <= reportTarget {
                            self.maxUnreportedPosition = -1
                        }
                    }
                }
            }
            // 共通の視聴履歴にも最後の位置を書き戻す (Web 版が破棄時に
            // 履歴の位置を更新するのと同じ)。視聴状態への報告とは別系統。
            // 書き戻してよい状態でないときは、いまの位置は保存しない
            // (定期の書き戻しと同じ関門)。
            if current.isFinite, WatchedHistorySync.isEnabled, !recordingInProgress,
               isPositionWriteBackAllowed {
                // まだ送られていない古い定期保存が、この最後の保存より
                // 後から送られて上書きしないよう、世代を進めて無効にする。
                historySyncEpoch += 1
                let videoID = program.id
                let registerIfNeeded = Date().timeIntervalSince1970 - playbackOpenedAt >= 30
                Task {
                    await WatchedHistorySync.syncPosition(
                        videoID: videoID, position: current, registerIfNeeded: registerIfNeeded)
                }
            }
        }
#if canImport(VLCKit)
        teardownVLCPlayback()
#endif
        teardownAVPlayback()
        NowPlayingManager.shared.end(owner: self)
        // 再生が終わるので、音の仕組みを無効化する (他のアプリへ
        // 再開してよいことを知らせる形)。
        PlaybackAudioSession.shared.deactivate()
    }

    /// 再生中は定期的に keep-alive を送り、サーバー側のセッションを維持する。
    /// 最初の1回は少し置いてから送る。開始直後は、再生部品がまだ再生
    /// リストを取りに行っておらず、サーバー側にセッションができて
    /// いないため、その時点で送っても無効になる。以前は開始直後＋
    /// 10秒ごとで、実質の初回がサーバー側の持ち時間 (約10秒) とほぼ
    /// 重なり、サーバー側の用意が遅れたときにセッションが先に切れて
    /// 再生が固まっていた。間隔は持ち時間の半分 (5秒) にし、1回の
    /// 失敗や遅れがあっても、次が持ち時間のうちに届くようにしている。
    private func startKeepAlive() {
        stopKeepAlive()
        keepAliveConsecutiveFailures = 0
        keepAliveFirstTimer = Timer.scheduledTimer(
            withTimeInterval: Self.keepAliveFirstDelay, repeats: false
        ) { [weak self] _ in
            guard let self else { return }
            self.sendKeepAlive()
            self.keepAliveTimer = Timer.scheduledTimer(
                withTimeInterval: Self.keepAliveInterval, repeats: true
            ) { [weak self] _ in
                self?.sendKeepAlive()
            }
        }
    }

    /// セッション維持の合図を止める。
    private func stopKeepAlive() {
        keepAliveFirstTimer?.invalidate()
        keepAliveFirstTimer = nil
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
    }

    private func sendKeepAlive() {
        let videoID = program.id
        let quality = quality
        let profile = profile
        let sentSessionID = sessionID
        Task { [weak self] in
            let accepted = await APIClient.shared.keepAlive(
                videoID: videoID, quality: quality, profile: profile, sessionID: sentSessionID)
            guard let self else { return }
            self.handleKeepAliveResult(accepted, sessionID: sentSessionID)
        }
    }

    /// 合図の結果を受ける。成功したら失敗の数えを戻す。失敗が続いたら、
    /// セッションが切れたものとして扱う。以前は結果を捨てていたため、
    /// 切れてもアプリは気づけず、再生中の見た目のまま固まっていた。
    private func handleKeepAliveResult(_ accepted: Bool, sessionID sentSessionID: String) {
        // 別のセッションに切り替わったあとや、画面を離れたあとに遅れて
        // 届いた結果は、今の再生のものとして扱わない。
        guard !didLeaveScreen, sentSessionID == sessionID else { return }
        if accepted {
            keepAliveConsecutiveFailures = 0
            return
        }
        keepAliveConsecutiveFailures += 1
        guard keepAliveConsecutiveFailures >= Self.keepAliveFailureLimit else { return }
        if !keepAliveRecoveryAttempted {
            keepAliveRecoveryAttempted = true
            rebuildDeadSession()
        } else if !keepAliveDeadNotified {
            // 作り直しても合図が届かないままなら、それ以上は繰り返さず、
            // 切れたことを知らせる (開始前の失敗表示は、開始の見張りと
            // 文面を揃える)。
            keepAliveDeadNotified = true
            messageLabel.text = playbackDidStart
                ? "再生中にサーバーとの接続が切れました。"
                : "再生を開始できませんでした。"
        }
    }

    /// 切れたセッションを作り直して、再生をやり直す。
    /// 位置は、いまの再生位置 (開始前なら、利用者が指定した移動先が
    /// あればそちら) を使う。止めていた場合は、作り直した後も止めた
    /// ままにする。
    private func rebuildDeadSession() {
        let intentPlaying = playbackIntentPlaying
        let position = pendingPreStartSeek ?? currentPosition()
        pendingPreStartSeek = nil
        // 古いセッション向けの合図は止める (新しい開始の締めで、新しい
        // セッション向けに仕掛け直される)。
        stopKeepAlive()
        sessionID = UUID().uuidString
        // 前の失敗表示は消し、開始側の読み込み表示に任せる。
        messageLabel.text = nil
        startPlayback(at: position.isFinite ? position : 0, isSessionRecovery: true)
        if !intentPlaying {
            pauseEngine()
            updatePlayPauseIcon()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 映像の高さ: 幅なりの 16:9 が情報欄の最低限 (120pt) を残して収まるならそのまま、
        // 収まらない (主に横向き) なら収まる高さまで縮める。
        // 映像自体は resizeAspect で全体が収まるため、切れることはない。
        // 全画面の間は高さの決まり自体を外しているため、ここでは触らない。
        // 全画面のスワイプで高さを指に付いて動かしている間も触らない。
        if !isFullscreen, !fullscreenSwipeDriving, let heightConstraint = videoHeightConstraint {
            let ideal = view.bounds.width * 9.0 / 16.0
            let available = view.bounds.height
                - view.safeAreaInsets.top
                - view.safeAreaInsets.bottom
                - 120
            let target = max(120, min(ideal, available))
            if abs(heightConstraint.constant - target) > 0.5 {
                heightConstraint.constant = target
            }
        }
        // 映像の層は常に映像の枠の中にあり、枠の大きさに合わせる
        // (全画面で枠が広がったときも同じ)。
        if playerLayer?.superlayer === surfaceView.layer {
            playerLayer?.frame = surfaceView.bounds
        }
        bandView.setNeedsDisplay()
        // 「次に観る」の表はスクロールさせないため、画面の幅が変わったら
        // 高さを中身に合わせ直す (行の折り返しが変わるため)。
        if !upNextSections.isEmpty {
            refreshUpNextTableHeight()
        }
        updateTitleFade()
        // 全画面で設定パネルを開いている間は、高さの上限 (画面の
        // 55%) を画面の大きさに追いつかせる (回転で高さが変わるため)。
        if isFullscreen, settingsPanelOpen,
           let heightConstraint = settingsPanelOverlayHeightConstraint {
            let target = min(panelContentHeight, view.bounds.height * 0.55)
            if abs(heightConstraint.constant - target) > 0.5 {
                heightConstraint.constant = target
            }
        }
        // 全画面でないときに縦向きと横向きを行き来したら、設定
        // パネルの置き方 (下寄せ/固定) も画面の形に合わせて
        // 決め直す。開いている間だけが対象 (閉じている間は、次に
        // 開くときに決め直される)。
        if !isFullscreen, settingsPanelOpen,
           settingsPanelUsesBottomPlacement != settingsPanelBottomApplied {
            applySettingsPanelPlacement()
        }
        // クロップの変形は枠の大きさで決まるため、配置のたびに
        // 掛け直す (回転や全画面の切り替えで大きさが変わるため)。
        applyCropTransform()
        // 音声モードのパネルが開いている間は、上端の位置を
        // 今の上げ下げの状態に追随させる (回転や映像の高さの
        // 変更で、下げた位置がずれるため)。ドラッグ中は触らない。
        if audioPanelOpen, audioPanelBuilt, !audioPanelDragging, !isFullscreen,
           let topConstraint = audioPanelTopConstraint {
            let target = audioPanelTopOffset(raised: audioPanelRaised)
            if abs(topConstraint.constant - target) > 0.5 {
                topConstraint.constant = target
            }
        }
        // 上げた形での操作のまとまりの置き場所 (空きの広さ) も、
        // 配置に合わせて決め直す。
        updateAudioPanelSpacers()
    }

    // MARK: - 再生の仕組みによらない読み取り口

    /// どちらかの仕組みで再生の用意ができているか。
    private var hasActiveEngine: Bool {
        if player != nil { return true }
#if canImport(VLCKit)
        if vlcPlayer != nil { return true }
#endif
        return false
    }

    deinit {
        // 後片付け (stopPlayback) を通らずに解放される経路でも、
        // タイマーが空回りし続けないよう、全部のタイマーを止める。
        // タイマーの受け手は [weak self] のため落ちはしないが、
        // 止めないと実行ループに残り続けてしまう。
        clockTimer?.invalidate()
        hideTimer?.invalidate()
        vlcTimeTimer?.invalidate()
        vlcStartWatchdog?.invalidate()
        fmp4StartWatchdog?.invalidate()
        avStartWatchdog?.invalidate()
        keepAliveTimer?.invalidate()
        keepAliveFirstTimer?.invalidate()
        historyRegistrationTimer?.invalidate()
        sleepTimerTicker?.invalidate()
        autoplayTimer?.invalidate()
        midStopNoticeWorkItem?.cancel()
        fmp4RetryWorkItem?.cancel()
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
    }

    /// 時計の表示を今の状態に合わせる (1秒ごとにタイマーから呼ぶ)。
    /// 表示範囲の設定が録画を含まないときは隠す。同期設定の
    /// 「元の放送時刻を再生位置に合わせて表示」がオンのときだけ
    /// 放送時の時刻 (録画開始時刻+再生位置) にし、それ以外は
    /// 現在時刻。書式は時:分:秒のみ (年月日は出さない)。
    private func updateClockLabel() {
        let scope = SettingsStore.shared.playerClockScope
        clockLabel.isHidden = !(scope == .both || scope == .recordedOnly)
        var date = Date()
        var showsBroadcastTime = false
        if SyncedSettingsStore.shared.current.showOriginalBroadcastTimeDuringPlayback,
           let start = program.recorded_video.recordingStartDate ?? program.startDate {
            let position = currentPosition()
            if position.isFinite {
                date = start.addingTimeInterval(position)
                showsBroadcastTime = true
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        if showsBroadcastTime {
            // 放送時の時刻を出すときだけ日本時間に固定する。
            // 現在時刻を出すときは、現地の時刻が正しいため
            // 端末のタイムゾーンのままにする。
            formatter.timeZone = BroadcastTime.timeZone
        }
        clockLabel.text = TimeFormat.apply28HourClock(formatter.string(from: date))
    }

    /// 現在の再生位置 (秒)。
    private func currentPosition() -> Double {
#if canImport(VLCKit)
        if let vlcPlayer {
            let ms = vlcPlayer.time.intValue
            return ms > 0 ? Double(ms) / 1000 : 0
        }
#endif
        return player?.currentTime().seconds ?? 0
    }

    /// いま再生中かどうか。
    private func isCurrentlyPlaying() -> Bool {
#if canImport(VLCKit)
        if let vlcPlayer { return vlcPlayer.isPlaying }
#endif
        return (player?.rate ?? 0) != 0
    }

    /// ロック画面の表示に渡す再生速度 (止まっているときは 0)。
    private func currentRateValue() -> Double {
#if canImport(VLCKit)
        if let vlcPlayer {
            return vlcPlayer.isPlaying ? Double(vlcPlayer.rate) : 0
        }
#endif
        return Double(player?.rate ?? 0)
    }

    /// 再生側が読み取った全体の長さ (秒)。定まらないときは NaN
    /// (録画中の追いかけ再生では HLS 側の長さが定まらないため)。
    private var currentItemDurationSeconds: Double {
#if canImport(VLCKit)
        if vlcPlayer != nil { return vlcLengthSeconds }
#endif
        return player?.currentItem?.duration.seconds ?? .nan
    }

    // MARK: - 進み具合の表示

    /// シークバーの最大値。HLS 側の長さが取れればそれ、取れなければ番組の長さを使う
    /// (録画中の追いかけ再生では HLS 側の長さが定まらないため)。
    private var effectiveDuration: Double {
        let d = currentItemDurationSeconds
        if d.isFinite, d > 0 {
            return d
        }
        return program.duration
    }

    /// 表示を飛び先に合わせる控えが効いている間は、その位置を返す。
    /// 再生部品の実位置が飛び先へ近づいたら (または待ちの期限が
    /// 過ぎたら) 控えを解いて nil を返す (実位置を表示する)。
    private func activeSeekDisplayTarget(realPosition: Double) -> Double? {
        guard let target = seekDisplayTarget else { return nil }
        if abs(realPosition - target) <= 2
            || Date() > (seekDisplayDeadline ?? .distantPast) {
            seekDisplayTarget = nil
            seekDisplayDeadline = nil
            return nil
        }
        return target
    }

    /// 時刻表示を「現在時刻 / 全体の長さ」の1つの文字列へ組み直す。
    /// 区切りの前後は文字列の中の半角スペース1つで固定のため、
    /// 秒・分・時の桁数が増えても間隔は広がらない。
    private func refreshTimeDisplay() {
        playbackTimeLabel.text = "\(timeCurrentText) / \(timeDurationText)"
    }

    private func updateProgress() {
        guard hasActiveEngine else { return }
        updateCaptureButton()
        let current = currentPosition()
        if current.isFinite {
            // fMP4 経路の試みでは、位置の進み具合から「始まった」
            // 印を立てる (開始失敗の受け皿の条件に使う)。
            refreshFMP4ProgressMark()
            // 表示は、利用者が指定した移動先に合わせる。再生が始まる
            // 前は開始前の移動先、始まってからは飛び先へ移るまでの間
            // の合わせ分 (再生部品の位置はまだ古いままなので、そのまま
            // 出すと、止まったまま固まったように見えてしまう)。
            let displayPosition = (!playbackDidStart ? pendingPreStartSeek : nil)
                ?? activeSeekDisplayTarget(realPosition: current)
                ?? current
            timeCurrentText = TimeFormat.hms(displayPosition)
            refreshTimeDisplay()
            if !isScrubbing {
                let duration = effectiveDuration
                seekSlider.value = duration > 0 ? Float(displayPosition / duration) : 0
            }
            // 音声モードのパネルも、進み具合に追随させる
            // (映像の形で開いている間も同じ)。
            if audioPanelOpen {
                updateAudioModeProgress()
            }
            applyCMAutoSkipIfNeeded(current: current)
            applyDigestSkipIfNeeded(current: current)
            updateHighlightReel(current: current)
            updateChaseFollow(current: current)
            updateStallRecovery(current: current)
#if canImport(VLCKit)
            if vlcPlayer != nil {
                // 位置が読める時刻の更新が届いた印 (開始前に
                // 止まった場合に「一度も始まっていない」ことの
                // 判定に使う。比べ方は開始位置の受け皿と同じ)。
                if let vlcPlayer, vlcPlayer.time.intValue > 0 {
                    // 診断の記録: 最初の時刻の更新が届いたときの
                    // 位置と長さを、1回だけ残す。
                    if !vlcSawTimeUpdate {
                        PlaybackDiagnostics.shared.log(
                            "firstTimeUpdate",
                            "position=\(PlaybackDiagnostics.secondsText(current)) length=\(PlaybackDiagnostics.secondsText(vlcLengthSeconds))")
                        // 診断の記録: 再生の開始時点の描画用のビュー
                        // と内側のビューの状態を残す (シーク後の
                        // 合わせ直し直前の記録と比べるため)。
                        vlcPiPDrawable?.logRenderingState(reason: "start")
                    }
                    vlcSawTimeUpdate = true
                }
                applyVLCStartPositionFallbackIfNeeded()
                updateVLCSeekWatchdog(current: current)
                // 診断の記録: 移動の後に位置が動き始めたら、移動後の
                // 長さと位置を1回だけ残す (動かない場合は残らない
                // こと自体が材料になる)。
                if let seekFrom = diagPendingSeekFrom, abs(current - seekFrom) > 1.0 {
                    PlaybackDiagnostics.shared.log(
                        "seekMoved",
                        "length=\(PlaybackDiagnostics.secondsText(vlcLengthSeconds)) position=\(PlaybackDiagnostics.secondsText(current))")
                    diagPendingSeekFrom = nil
                    // シークの完了後は、描画用のビューの大きさが
                    // 映像の枠とずれたまま (拡大して端が切れた
                    // 表示) 残ることがあるため、映像の枠へ合わせ
                    // 直す (合わせ直しの中身と理由は VLCPiPDrawable
                    // 側の resyncRenderingLayoutAfterSeek の
                    // コメント参照)。開始直後の続き位置への移動も、
                    // この地点を通るため同じように拾える。
                    // 合わせ直しを実行した記録は、実行前後の
                    // 大きさとあわせて描き先側が残す。
                    vlcPiPDrawable?.resyncRenderingLayoutAfterSeek()
                }
                // 診断の記録: 書き戻しの関門の開閉と、映像出力の
                // 有無の変化 (変わったときだけ残す)。
                let writeBackAllowed = isPositionWriteBackAllowed
                if diagLastWriteBackAllowed != writeBackAllowed {
                    diagLastWriteBackAllowed = writeBackAllowed
                    PlaybackDiagnostics.shared.log(
                        "writeBackGuard",
                        writeBackAllowed ? "open"
                            : "closed length=\(PlaybackDiagnostics.secondsText(currentItemDurationSeconds)) known=\(PlaybackDiagnostics.secondsText(recordedDurationSeconds)) position=\(PlaybackDiagnostics.secondsText(current))")
                }
                if let vlcPlayer {
                    let hasVideo = vlcPlayer.hasVideoOut
                    if diagLastHasVideoOut != hasVideo {
                        diagLastHasVideoOut = hasVideo
                        PlaybackDiagnostics.shared.log(
                            "videoOut", hasVideo ? "yes" : "no")
                    }
                }
            }
#endif
            updateCommentListFollow(current: current)
            // 端末内モードでは、サーバーの視聴状態への報告はしない
            // (書き戻しは共通の視聴履歴への同期だけにする)。
            if !isOfflineMode {
                reportWatchedPositionIfNeeded(current: current)
            }
            syncWatchedHistoryIfNeeded(current: current)
            saveOfflinePositionIfNeeded(current: current)
            refreshCaptions()
        }
        let duration = effectiveDuration
        let itemDuration = currentItemDurationSeconds
        timeDurationText = recordingInProgress && !itemDuration.isFinite
            ? "録画中"
            : TimeFormat.hms(duration)
        refreshTimeDisplay()
        bandView.duration = duration
        bandView.setNeedsDisplay()
        updatePlayPauseIcon()
        updateNowPlaying()
    }

    /// CM自動スキップ。再生中に CM 区間の開始を跨いだ瞬間だけ、区間の終わりへ飛ばす
    /// (改造側の仕様確認済み)。シークで区間の真ん中へ入った直後や、区間の中から
    /// 再開した場合は発動しない。番組最後の区間への特別扱いもしない。
    private func applyCMAutoSkipIfNeeded(current: Double) {
        let previous = lastObservedPosition
        lastObservedPosition = current
        // 時間軸がずれている間は、位置を信用できないため発動
        // しない (書き戻しの関門と同じ物差し)。位置の見張り自体
        // は続けるため、ずれが直った直後に「開始を跨いだ」と
        // 誤って発動することはない。
        guard SettingsStore.shared.cmAutoSkip,
              isCurrentlyPlaying(), !isScrubbing,
              !isTimelineUntrusted else { return }
        for section in program.cmSections {
            // 開始を跨いでいて、区間の中にいて、位置の進みが連続している
            // (シークの飛びではない) ときだけ発動する。0.5秒間隔のチェックで
            // 速度2倍でも進みは約1秒なので、2秒を上限にしている。
            if previous < section.start_time,
               current >= section.start_time,
               current < section.end_time,
               current - previous <= 2.0 {
                seek(to: section.end_time)
                break
            }
        }
    }

    /// 端末内モードの再生位置を、端末内の控えへ随時書く (約5秒間隔)。
    /// オンライン時は、共通の視聴履歴への書き戻し (syncWatchedHistoryIfNeeded)
    /// も通常と同じ間隔で並行して行われる。
    private func saveOfflinePositionIfNeeded(current: Double) {
        guard let record = offlineRecord, current.isFinite else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastOfflinePositionSavedAt >= 5 else { return }
        lastOfflinePositionSavedAt = now
        OfflineVideoLibrary.shared.updatePosition(
            videoID: record.videoID, position: current, updatedAt: Date())
    }

    /// 位置を書き戻してよい状態かどうか。視聴履歴への書き戻しと、
    /// 視聴状態への到達位置の報告の、共通の関門。
    /// 再生部品が返す長さが既知の録画の長さと大きくずれている間は、
    /// 再生部品の時間軸自体がずれている (開始位置への移動で原点が
    /// 移る等) 可能性が高く、そのときの位置を書き戻すと、ずれた
    /// 数値が保存されて次回の開始位置になってしまう (一度ずれた
    /// 数値が次の開始位置を決める形で、事故が増えていく)。
    /// あわせて、開始位置の控えが残っている間 (開始位置への移動が
    /// まだ落ち着いていない間) の位置も書き戻さない。
    /// 位置が既知の長さを超えている間も、あり得ない位置として
    /// 書き戻さない (時間軸のずれの出方の一つ)。
    private var isPositionWriteBackAllowed: Bool {
#if canImport(VLCKit)
        // 開始位置への移動が落ち着くまでは書き戻さない。
        if vlcPlayer != nil, vlcPendingStartPosition != nil { return false }
#endif
        let playerLength = currentItemDurationSeconds
        // 再生側の長さが定まらない間 (録画中の追いかけ再生など) は
        // 物差しが無いため、従来どおり書き戻す。
        guard playerLength.isFinite, playerLength > 0 else { return true }
        let knownLength = recordedDurationSeconds
        guard knownLength > 0 else { return true }
        // 位置が既知の長さを超えている間も、ずれている扱いに
        // する。境目は長さの判定と同じ (既知の長さの 2% と 10 秒
        // の大きい方) で、末尾付近のわずかな行き過ぎでは閉じない。
        // あわせて、再生側の長さも超えていることを条件にする。
        // 追いかけ再生では、画面を開いた時点の既知の長さより先へ
        // 進むのが正常だが、その場合は再生側の長さも一緒に伸びて
        // いて位置はその内側にあるため、誤って閉じることはない
        // (録画が終わった後も、既知の長さは開いた時点の控えの
        // ままなので、この条件が無いと誤って閉じてしまう)。
        let position = currentPosition()
        if position.isFinite,
           position > knownLength + max(knownLength * 0.02, 10),
           position > playerLength + max(playerLength * 0.02, 10) {
            return false
        }
        // 見るのは「既知の長さより大きく短い」場合だけ。時間軸の
        // ずれでは、長さは開始位置の分 (数十秒から数百秒) だけ
        // 短くなる。一方、再生側の長さが既知の長さより長くなる
        // のは、追いかけ再生で録画が伸びた分が、画面を開いた
        // 時点の番組情報の控えに反映されていない場合であり、
        // 位置の物差しは絶対値のままなので書き戻してよい。
        // 許す短さの境目は、既知の長さの 2% と 10 秒の大きい方。
        // 配信の分割ファイルの長さの合計と録画の長さの差は実測で
        // 1% 未満に収まるため、この境目で分けられる。
        return knownLength - playerLength <= max(knownLength * 0.02, 10)
    }

    /// 時間軸がずれている間かどうか。物差しは書き戻しの関門と
    /// 共通 (関門が閉じている間が、ずれている間)。
    /// ずれている間は、位置を信用できないため、シークの計算に
    /// 再生部品の長さを使わず、位置を元に自動で動く処理
    /// (CM 自動スキップ、ダイジェスト再生の自動移動) も止める。
    private var isTimelineUntrusted: Bool { !isPositionWriteBackAllowed }

    /// シークの計算に使う全体の長さ。ずれている間は、再生部品が
    /// 返す長さではなく既知の録画の長さを使う (ずれた長さで目標を
    /// 丸めたり割合を計算したりすると、ずれた時間軸の上でさらに
    /// 遠くへ飛んでしまうため)。ずれていない間は従来どおり
    /// effectiveDuration と同じ。
    private var seekDurationSeconds: Double {
        guard isTimelineUntrusted else { return effectiveDuration }
        let known = recordedDurationSeconds
        return known > 0 ? known : program.duration
    }

    /// 共通の視聴履歴への定期的な書き戻し。Web 版のリズムに合わせ、
    /// 再生中は10秒間隔で位置を更新する (登録は30秒後のタイマー側)。
    /// 30秒より前は、履歴に項目がある場合だけ更新し、無い場合は
    /// 手順側で送らずに終わる。失敗しても再生は続ける (利用者には見せない)。
    private func syncWatchedHistoryIfNeeded(current: Double) {
        guard WatchedHistorySync.isEnabled, !recordingInProgress else { return }
        guard isCurrentlyPlaying() else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastHistorySyncAt >= 10 else { return }
        runHistorySync(current: current, registerIfNeeded: now - playbackOpenedAt >= 30)
    }

    /// 書き戻しを1回分動かす。動いている間は重ねて動かさない
    /// (次の間隔で、その時点の位置で送り直される)。
    /// lastHistorySyncAt は、動かした時点で進める。
    /// 定期の書き戻し・登録・録画終了時の書き戻しはすべてここを
    /// 通るため、書き戻しの関門 (isPositionWriteBackAllowed) は
    /// ここに置く。
    private func runHistorySync(current: Double, registerIfNeeded: Bool) {
        guard isPositionWriteBackAllowed else { return }
        guard !historySyncInFlight else { return }
        historySyncInFlight = true
        lastHistorySyncAt = Date().timeIntervalSince1970
        let videoID = program.id
        let epoch = historySyncEpoch
        Task { [weak self] in
            guard let self else { return }
            // 画面を離れるときの最後の保存で世代が進んでいたら、この
            // 古い位置の保存は送らない (保存自体は共通の順番待ちで
            // 直列化されているが、順番待ちに入る前の取りこぼしを防ぐ)。
            if self.historySyncEpoch == epoch {
                await WatchedHistorySync.syncPosition(
                    videoID: videoID, position: current, registerIfNeeded: registerIfNeeded)
            }
            self.historySyncInFlight = false
        }
    }

    /// 視聴進捗の定期報告。Web 版の報告の間隔に合わせる
    /// (10秒以上進んだら最大5秒に1回、それ以外も20秒に1回は送る)。
    /// サーバーは到達した最大位置だけを残すので、戻し見をしても状態は後退しない。
    private func reportWatchedPositionIfNeeded(current: Double) {
        // 書き戻してよい状態でないときは、到達した最大位置への
        // 蓄えも含めて何もしない。ずれた位置を蓄えると、後の定期
        // 報告や、画面を離れるときの最後の報告で送られてしまう
        // ため (録画の長さを超える到達位置が残った実例がある)。
        guard isPositionWriteBackAllowed else { return }
        // 到達した最大位置は、送れたかどうかによらず控えておく。
        // 報告が失敗したあと巻き戻すと、いまの位置だけでは最大位置が
        // 分からなくなり、二度と送られなくなってしまうため。
        if current.isFinite, current > maxUnreportedPosition {
            maxUnreportedPosition = current
        }
        // 送る位置は、いまの位置ではなく、まだ送れていない最大位置。
        let target = maxUnreportedPosition
        guard target > lastReportedPosition else { return }
        let now = Date().timeIntervalSince1970
        let advanced = target - lastReportAttemptPosition
        let elapsed = now - lastReportedAt
        guard (advanced >= 10 && elapsed >= 5) || (advanced > 0 && elapsed >= 20) else { return }
        lastReportAttemptPosition = target
        lastReportedAt = now
        let videoID = program.id
        Task { [weak self] in
            guard let self else { return }
            if (try? await APIClient.shared.reportWatched(videoID: videoID, position: target)) != nil {
                // 送れたときだけ「報告済みの位置」を進める。失敗した
                // 位置は報告済みにならないため、次回の報告や画面を
                // 離れるときの最後の報告で送り直される。
                self.lastReportedPosition = max(self.lastReportedPosition, target)
                if self.maxUnreportedPosition <= target {
                    self.maxUnreportedPosition = -1
                }
            } else {
                // 失敗したら、試みた位置を送れた位置まで戻しておく。
                // そうしないと「進んだ量」の判定で進んだことになり、
                // 間隔が開いても同じ位置が送り直されなくなる。
                self.lastReportAttemptPosition = self.lastReportedPosition
            }
        }
    }

    private func updatePlayPauseIcon() {
        // 移動の確定直後で、再生部品がまだ飛び先へ移っている最中は、
        // 再生の意図がある間は「再生中」の見た目にする (止まったまま
        // 固まったように見せないため)。
        let playing = isCurrentlyPlaying()
            || (playbackIntentPlaying
                && activeSeekDisplayTarget(realPosition: currentPosition()) != nil)
        playPauseButton.setImage(
            UIImage.bundledTemplateIcon(
                named: playing ? "ic_dplayer_pause" : "ic_dplayer_play", pointSize: 40,
                fallbackSystemName: playing ? "pause.fill" : "play.fill"),
            for: .normal
        )
        // 音声モードのパネルの再生・停止ボタンも同じ絵に合わせる。
        audioPlayPauseButton.setImage(
            UIImage.bundledTemplateIcon(
                named: playing ? "ic_dplayer_pause" : "ic_dplayer_play", pointSize: 44,
                fallbackSystemName: playing ? "pause.fill" : "play.fill"),
            for: .normal
        )
        // 止まっている間は操作帯を出したままにする (Web 版も停止中は消えない)。
        if !playing {
            setControlsVisible(true)
        }
        // 常駐の入れ物 (小さい窓) のボタンの絵も合わせる。
        miniPlayerPlayStateDidChange?()
    }

    // MARK: - 操作帯の出し入れ

    @objc private func toggleControls() {
        setControlsVisible(!controlsVisible)
        if controlsVisible {
            scheduleHideControls()
        }
    }

    private func setControlsVisible(_ visible: Bool) {
        // 進み具合の更新のたびに呼ばれるため、状態が変わるときだけ動かす。
        guard visible != controlsVisible else { return }
        controlsVisible = visible
        applyControlsVisibility(animated: true)
        updateExcitementStripVisibility()
        if isFullscreen {
            setNeedsStatusBarAppearanceUpdate()
        }
        if !visible {
            hideTimer?.invalidate()
            hideTimer = nil
        }
    }

    /// 操作帯の重ね物へ、いまの出し分けを反映する。
    /// 小さい窓の間は、操作帯の状態が「出す」でも重ね物は一切
    /// 出さない (小さい窓の中で一時停止すると、停止中は操作帯を
    /// 出したままにする決まりで、元の操作バーやシークバーが
    /// 縮んで出てきてしまうため)。小さい窓の操作は、入れ物側の
    /// 専用ボタン (一時停止/再開と×) だけにする。
    /// 字幕とコメントの重ね物は対象外 (小さい窓でも出す仕様のまま)。
    /// 透明度だけでなく操作の受け付けも止める (小さい窓では
    /// 入れ物側で中身への操作を止めているが、二重に止めておく)。
    private func applyControlsVisibility(animated: Bool) {
        let shown = controlsVisible && !miniPlayerIsMiniAppearance
        let updates = {
            self.bottomGradient.alpha = shown ? 1 : 0
            self.controlsContainer.alpha = shown ? 1 : 0
            self.centerTransport.alpha = shown ? 1 : 0
            // シークバーも操作帯と一緒に透明度で出し入れする
            // (つまみは操作表示中だけ出る)。
            self.seekBarContainer.alpha = shown ? 1 : 0
            // 全画面の上部帯も、操作帯と一緒に透明度で出し入れする
            // (全画面でないときは隠したままなので、透明度は効かない)。
            self.fsTopGradient.alpha = shown ? 1 : 0
            self.fsTopBar.alpha = shown ? 1 : 0
            // 映像の左上の「⌄」も、操作帯と一緒に透明度で出し
            // 入れする (隠すかどうか自体は
            // refreshMinimizeOverlayButton が決める)。
            self.minimizeOverlayButton.alpha = shown ? 1 : 0
            // 映像の右上の時計も、操作帯と一緒に透明度で出し入れ
            // する (出すかどうか自体は表示範囲の設定が決め、
            // updateClockLabel が isHidden で持つ)。
            self.clockLabel.alpha = shown ? 1 : 0
        }
        if animated {
            UIView.animate(withDuration: 0.25, animations: updates)
        } else {
            updates()
        }
        controlsContainer.isUserInteractionEnabled = shown
        centerTransport.isUserInteractionEnabled = shown
        seekBarContainer.isUserInteractionEnabled = shown
        fsTopBar.isUserInteractionEnabled = shown
        minimizeOverlayButton.isUserInteractionEnabled = shown
            && miniPlayerMinimizeRequested != nil && !isFullscreen
    }

    /// 再生中だけ、しばらく触らなければ操作帯を消すタイマーを仕掛け直す。
    private func scheduleHideControls() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard isCurrentlyPlaying(), !isScrubbing else { return }
        hideTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            self?.setControlsVisible(false)
        }
    }

    // MARK: - 再生中の設定パネル

    /// いまの設定パネルが、縦向きの下寄せの置き方になるかどうか
    /// (全画面でなく、画面が縦長なとき)。
    private var settingsPanelUsesBottomPlacement: Bool {
        !isFullscreen && view.bounds.height >= view.bounds.width
    }

    /// 下寄せの閉じた位置へのずらし (パネルの高さ分だけ下へずらし、
    /// 画面の下端の外へ出す)。パネルの高さがまだ決まっていない
    /// ときは、高さの決まりの値から出す。
    private var settingsPanelBottomClosedOffset: CGFloat {
        if settingsPanel.bounds.height > 0 {
            return settingsPanel.bounds.height
        }
        if let constant = settingsPanelBottomHeightConstraint?.constant, constant > 0 {
            return constant
        }
        return view.bounds.height * 0.4
    }

    /// 後ろの暗い覆いが押されたとき (本家と同じく、設定を閉じる)。
    @objc private func settingsCoverTapped() {
        closeSettingsPanel()
    }

    /// 設定ボタンの受け口。開いていれば閉じ、閉じていれば開く。
    /// 開いている間も再生は背後で続く (画面遷移はしない)。
    /// クロップの調整パネルが出ている間は、両方まとめて閉じる。
    @objc private func toggleSettingsPanel() {
        if cropPanelOpen {
            closeSettingsPanel()
            return
        }
        if settingsPanelOpen {
            closeSettingsPanel()
            return
        }
        settingsPanelOpen = true
        // 開くときは、グループや選択肢の表示は1段目へ戻してから
        // 組み直す (閉じたときの表示のまま開かないように)。
        settingsPanel.resetNavigation()
        refreshSettingsPanelRows()
        settingsPanel.isHidden = false
        applySettingsPanelPlacement()
        setControlsVisible(true)
        scheduleHideControls()
        if settingsPanelUsesBottomPlacement {
            // 下寄せは、本家と同じく下からせり上がる形で出し、
            // 後ろの暗い覆いは薄く出しながら重ねる。枠を先に
            // 確定させてから、閉じた位置のずらしを掛けて動かす
            // (クロップの調整パネルも同じ枠のため一緒に動く)。
            view.layoutIfNeeded()
            let closed = CGAffineTransform(
                translationX: 0, y: settingsPanelBottomClosedOffset)
            settingsPanel.transform = closed
            cropPanel.transform = closed
            settingsCoverView.alpha = 0
            UIView.animate(withDuration: 0.25) {
                self.settingsPanel.transform = .identity
                self.cropPanel.transform = .identity
                self.settingsCoverView.alpha = 1
                self.view.layoutIfNeeded()
            }
        } else {
            UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
        }
    }

    /// 設定パネルを閉じる (パネルの閉じるボタンからも呼ばれる)。
    /// クロップの調整パネルが出ていれば一緒に閉じる。
    private func closeSettingsPanel() {
        guard settingsPanelOpen else { return }
        settingsPanelOpen = false
        cropPanelOpen = false
        if settingsPanelUsesBottomPlacement {
            // 下寄せは下へ滑らせてから隠し、後ろの暗い覆いも
            // 一緒に薄く消す。滑り終わる前に開き直されたときは、
            // 隠す片付けをしない。
            applySettingsPanelPlacement()
            let closed = CGAffineTransform(
                translationX: 0, y: settingsPanelBottomClosedOffset)
            UIView.animate(withDuration: 0.25, animations: {
                self.settingsPanel.transform = closed
                self.cropPanel.transform = closed
                self.settingsCoverView.alpha = 0
            }, completion: { _ in
                guard !self.settingsPanelOpen else { return }
                self.cropPanel.isHidden = true
                self.settingsPanel.isHidden = true
                self.settingsCoverView.isHidden = true
                self.settingsCoverView.alpha = 1
            })
        } else {
            cropPanel.isHidden = true
            settingsPanel.isHidden = true
            applySettingsPanelPlacement()
            UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
        }
        scheduleHideControls()
    }

    /// パネルに出ている中身の高さ (クロップの調整パネルを重ねて
    /// いる間はそちら)。
    private var panelContentHeight: CGFloat {
        cropPanelOpen ? cropPanel.contentHeight : settingsPanel.contentHeight
    }

    /// L字画面のクロップの調整パネルを開く (設定パネルに重ねる)。
    /// スライダーを動かすと、その場で映像の切り取りが変わる
    /// (パネル側の onValuesChanged から applyCropTransform が走る)。
    private func openCropPanel() {
        cropPanel.setValues(SettingsStore.shared.lshapedScreenCrop)
        cropPanelOpen = true
        cropPanel.isHidden = false
        applySettingsPanelPlacement()
        setControlsVisible(true)
        scheduleHideControls()
        UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
    }

    /// クロップの調整パネルを閉じて、設定パネルに戻る。
    private func closeCropPanel() {
        guard cropPanelOpen else { return }
        cropPanelOpen = false
        cropPanel.isHidden = true
        refreshSettingsPanelRows()
        UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
        scheduleHideControls()
    }

    /// L字画面のクロップを映像まわりへ反映する。映像の枠と実況
    /// コメントの重ね物へ同じ変形を掛け、字幕 (映像の枠の中) と
    /// コメントも映像と一緒に切り取る。クロップが効いている間は
    /// 映像の入れ物で範囲外を隠す (拡大した分が情報欄へはみ出さ
    /// ないように)。
    private func applyCropTransform() {
        let values = SettingsStore.shared.lshapedScreenCrop
        values.applyTransform(to: surfaceView)
        values.applyTransform(to: commentOverlay)
        videoContainer.clipsToBounds = !values.isIdentityTransform
    }

    /// 設定パネルの置き方を、画面の形に合わせて決め直す。
    /// 全画面では映像へ重ねて出す (映像を確認しながら操作できる
    /// よう、画面の下側へ寄せた浮きパネルにし、中身はスクロール
    /// できる)。全画面の見出し帯に重ならないよう、上端は見出し帯の
    /// 下までに収める。縦向きの通常画面では、本家のスマホ縦の形に
    /// 合わせ、画面の下に寄せて重ねる (高さは中身に合わせ、後ろは
    /// 暗い覆いで薄暗くし、映像は上に出たままにする。情報欄は映像の
    /// 下に付けたまま動かさず、開いている間のスクロールの位置も
    /// 保たれる)。横向きの通常画面では映像の下へ固定する (映像は
    /// 覆わず、情報欄がその分下がる)。
    private func applySettingsPanelPlacement() {
        if isFullscreen {
            settingsPanelBottomApplied = false
            NSLayoutConstraint.deactivate(settingsPanelDockedConstraints)
            NSLayoutConstraint.deactivate(settingsPanelBottomConstraints)
            NSLayoutConstraint.deactivate(infoTopVideoConstraints)
            NSLayoutConstraint.activate(infoTopPanelConstraints)
            // 下寄せのずらしが残っていると浮き箱の位置がずれるため、
            // 置き方が替わるときは戻す。暗い覆いは、開いている間だけ
            // 浮いたカードの後ろに敷く (下の if 側で出し分ける)。
            settingsPanel.transform = .identity
            cropPanel.transform = .identity
            settingsCoverView.alpha = 1
            // 中央のカードの形 (角丸 12pt、地は本家の設定箱と同じ
            // 半透明の黒)。クロップの調整パネルも同じ枠に重なる
            // ため、地を揃える。
            settingsPanel.layer.cornerRadius = 12
            settingsPanel.backgroundColor = PlayerSettingsPanelView.floatingBackgroundColor
            cropPanel.backgroundColor = PlayerSettingsPanelView.floatingBackgroundColor
            if settingsPanelOpen {
                settingsPanelOverlayWidthConstraint?.constant =
                    min(480, view.bounds.width - 48)
                settingsPanelOverlayHeightConstraint?.constant =
                    min(panelContentHeight, view.bounds.height * 0.8)
                NSLayoutConstraint.activate(settingsPanelOverlayConstraints)
                // 浮いたカードの外側を触ったら閉じられるよう、後ろへ
                // 暗い覆いを敷く (覆いのタップで閉じる。下寄せと
                // 同じ受け口)。覆い・設定パネル・クロップの調整
                // パネルの順に前面へ出す。
                settingsCoverView.isHidden = false
                view.bringSubviewToFront(settingsCoverView)
                view.bringSubviewToFront(settingsPanel)
                view.bringSubviewToFront(cropPanel)
            } else {
                settingsCoverView.isHidden = true
                NSLayoutConstraint.deactivate(settingsPanelOverlayConstraints)
            }
        } else if settingsPanelUsesBottomPlacement {
            settingsPanelBottomApplied = true
            NSLayoutConstraint.deactivate(settingsPanelDockedConstraints)
            NSLayoutConstraint.deactivate(settingsPanelOverlayConstraints)
            NSLayoutConstraint.deactivate(infoTopPanelConstraints)
            NSLayoutConstraint.activate(infoTopVideoConstraints)
            NSLayoutConstraint.activate(settingsPanelBottomConstraints)
            settingsPanelBottomHeightConstraint?.constant =
                min(panelContentHeight, view.bounds.height * 0.62)
            // 下寄せの地は、本家のスマホ縦の箱と同じテーマの
            // 背景色。角丸は付けない。クロップの調整パネルも
            // 同じ枠に重なるため、地を揃える。
            settingsPanel.layer.cornerRadius = 0
            settingsPanel.backgroundColor = AppPalette.background
            cropPanel.backgroundColor = AppPalette.background
            if settingsPanelOpen {
                // 暗い覆い・設定パネル・クロップの調整パネルの
                // 順に前面へ出す (覆いが後ろの画面全体を薄暗くし、
                // パネルがその上に重なる)。
                settingsCoverView.isHidden = false
                view.bringSubviewToFront(settingsCoverView)
                view.bringSubviewToFront(settingsPanel)
                view.bringSubviewToFront(cropPanel)
            }
        } else {
            settingsPanelBottomApplied = false
            NSLayoutConstraint.deactivate(settingsPanelOverlayConstraints)
            NSLayoutConstraint.deactivate(settingsPanelBottomConstraints)
            NSLayoutConstraint.deactivate(infoTopVideoConstraints)
            NSLayoutConstraint.activate(infoTopPanelConstraints)
            settingsPanel.transform = .identity
            cropPanel.transform = .identity
            settingsCoverView.isHidden = true
            settingsCoverView.alpha = 1
            settingsPanel.layer.cornerRadius = 0
            settingsPanel.backgroundColor = AppPalette.panel
            cropPanel.backgroundColor = AppPalette.panel
            NSLayoutConstraint.activate(settingsPanelDockedConstraints)
            settingsPanelDockedHeightConstraint?.constant =
                settingsPanelOpen ? min(panelContentHeight, 336) : 0
        }
    }

    /// 設定パネルの行を、今の状態で組み直す。
    private func refreshSettingsPanelRows() {
        settingsPanel.setRows(buildSettingsPanelRows())
        if settingsPanelOpen {
            applySettingsPanelPlacement()
        }
    }

    /// 設定パネルの中身。情報欄のボタン群と同じ受け口へつなぎ、
    /// 状態の持ち方は今までと変えない。最下部はプレイヤーの再起動。
    private func buildSettingsPanelRows() -> [PlayerSettingsPanelView.Row] {
        let store = SettingsStore.shared
        let qualityRow = PlayerSettingsPanelView.Row(
            key: "quality", title: "画質", control: .value(
                text: SettingsStore.qualityDisplayName(
                    quality, dataSaverMode: store.dataSaverMode(media: .video, profile: profile)),
                menu: makeQualityMenu()))
        let profileRow = PlayerSettingsPanelView.Row(
            key: "profile", title: "モバイル回線向け画質", control: .toggle(
                isOn: profile == .cellular,
                onChange: { [weak self] on in
                    guard let self, on != (self.profile == .cellular) else { return }
                    self.toggleProfile()
                    self.refreshSettingsPanelRows()
                }))
        let rateRow = PlayerSettingsPanelView.Row(
            key: "rate", title: "再生速度", control: .disclosure(
                text: SettingsStore.playbackRateText(store.playbackRate),
                handler: { [weak self] in self?.openPlaybackRateCard() }))
        // 音声のみはトグルではなくボタン。押すと設定パネルを
        // 閉じて、音声モードのパネルがサムネイルの形 (パネルが
        // 上まで出た状態) で開く。戻る操作はパネル側の切り替えと
        // 閉じる操作が担う。
        let audioOnlyRow = PlayerSettingsPanelView.Row(
            key: "audioOnly", title: "音声のみ再生", control: .button(
                text: nil,
                handler: { [weak self] in
                    guard let self else { return }
                    self.closeSettingsPanel()
                    self.openAudioPanel()
                }))
        let repeatRow = PlayerSettingsPanelView.Row(
            key: "repeat", title: "リピート再生", control: .toggle(
                isOn: store.repeatPlayback,
                onChange: { on in
                    SettingsStore.shared.repeatPlayback = on
                }))
        let commentsRow = PlayerSettingsPanelView.Row(
            key: "comments", title: "実況コメント表示", control: .toggle(
                isOn: store.showComments,
                onChange: { [weak self] on in
                    guard let self, on != SettingsStore.shared.showComments else { return }
                    self.toggleComments()
                }))
        let captionsRow = PlayerSettingsPanelView.Row(
            key: "captions", title: "字幕表示", control: .toggle(
                isOn: store.showCaptions,
                onChange: { [weak self] on in
                    guard let self, on != SettingsStore.shared.showCaptions else { return }
                    self.toggleCaptions()
                }))
        let sleepTimerRow = PlayerSettingsPanelView.Row(
            key: "sleepTimer", title: "おやすみタイマー", control: .value(
                text: sleepTimerValueText,
                menu: makeSleepTimerMenu()))
        let captureSaveModeRow = PlayerSettingsPanelView.Row(
            key: "captureSaveMode", title: "キャプチャの保存先", control: .value(
                text: SyncedSettingsStore.shared.current.captureSaveMode.title,
                menu: makeCaptureSaveModeMenu()))
        let captureCaptionModeRow = PlayerSettingsPanelView.Row(
            key: "captureCaptionMode", title: "キャプチャの字幕", control: .value(
                text: SyncedSettingsStore.shared.current.captureCaptionMode.title,
                menu: makeCaptureCaptionModeMenu()))
        let lshapedCropRow = PlayerSettingsPanelView.Row(
            key: "lshapedCrop", title: "L字画面のクロップ", control: .disclosure(
                text: SettingsStore.shared.lshapedScreenCropEnabled ? "オン" : "オフ",
                handler: { [weak self] in self?.openCropPanel() }))
        let restartRow = PlayerSettingsPanelView.Row(
            key: "restart", title: "プレイヤーを再起動", control: .action(
                handler: { [weak self] in self?.restartPlayer() }))
        // 1段目は、よく使うものだけに絞る (YouTube の再生設定と
        // 同じ形)。残りは「その他」に括り、並び順は従来のまま
        // 保つ。
        var topRows = [qualityRow, rateRow, captionsRow, audioOnlyRow]
        var moreRows = [profileRow, repeatRow, commentsRow, sleepTimerRow,
                        captureSaveModeRow, captureCaptionModeRow,
                        lshapedCropRow, restartRow]
        if isOfflineMode {
            // 端末内モードでは、画質・プロファイル・音声のみの行は
            // 出さない (配信セッションが無いため)。括り方は同じ。
            topRows.removeAll { ["quality", "audioOnly"].contains($0.key) }
            moreRows.removeAll { $0.key == "profile" }
        }
        topRows.append(PlayerSettingsPanelView.Row(
            key: "more", title: "その他", control: .group(rows: moreRows)))
        return topRows
    }

    /// ダウンロードボタンの表示を、いまの状態に合わせる。
    /// 拡張オプションの「オフライン再生」が入っていないときと、
    /// サーバーに変換の口が無い (または未確認の) ときは出さない。
    /// ダウンロード済み・進行中は、状態が分かる文言の押せない表示にする。
    private func refreshDownloadButton() {
        guard !isOfflineMode else {
            downloadButton.isHidden = true
            return
        }
        guard AppEdition.offlineEnabled else {
            downloadButton.isHidden = true
            return
        }
        if OfflineVideoLibrary.shared.contains(videoID: program.id) {
            downloadButton.setTitle("ダウンロード済み", for: .normal)
            downloadButton.isEnabled = false
            downloadButton.isHidden = false
            return
        }
        if let phase = OfflineDownloadManager.shared.phase(for: program.id) {
            switch phase {
            case .waitingConversion:
                downloadButton.setTitle("変換待ち…", for: .normal)
            case .converting(let progress):
                downloadButton.setTitle(
                    progress.map { "変換中… \(Int($0))%" } ?? "変換中…", for: .normal)
            case .downloading(let fraction):
                downloadButton.setTitle("ダウンロード中… \(Int(fraction * 100))%", for: .normal)
            case .failed:
                downloadButton.setTitle("ダウンロード (再試行)", for: .normal)
                downloadButton.isEnabled = true
                downloadButton.isHidden = false
                return
            }
            downloadButton.isEnabled = false
            downloadButton.isHidden = false
            return
        }
        if OfflineDownloadManager.shared.conversionAPIAvailable == true {
            downloadButton.setTitle("ダウンロード", for: .normal)
            downloadButton.isEnabled = true
            downloadButton.isHidden = false
        } else {
            downloadButton.isHidden = true
        }
    }

    @objc private func downloadButtonTapped() {
        OfflineDownloadUI.startDownloadFlow(program: program, presenter: self)
    }

    /// キャプチャの保存先の選択肢 (同期設定 capture_save_mode)。
    /// アプリでは端末内にも必ず残るため、ここで変わるのは
    /// サーバーへも送るかどうか。
    private func makeCaptureSaveModeMenu() -> UIMenu {
        let current = SyncedSettingsStore.shared.current.captureSaveMode
        return UIMenu(children: CaptureSaveMode.allCases.map { mode in
            UIAction(title: mode.title, state: mode == current ? .on : .off) { [weak self] _ in
                var settings = SyncedSettingsStore.shared.current
                settings.captureSaveMode = mode
                SyncedSettingsStore.shared.update(settings)
                self?.refreshSettingsPanelRows()
            }
        })
    }

    /// キャプチャの字幕の合成方法の選択肢 (同期設定
    /// capture_caption_mode)。再生中の設定パネルからも確認・変更
    /// できるように置く。
    private func makeCaptureCaptionModeMenu() -> UIMenu {
        let current = SyncedSettingsStore.shared.current.captureCaptionMode
        return UIMenu(children: CaptureCaptionMode.allCases.map { mode in
            UIAction(title: mode.title, state: mode == current ? .on : .off) { [weak self] _ in
                var settings = SyncedSettingsStore.shared.current
                settings.captureCaptionMode = mode
                SyncedSettingsStore.shared.update(settings)
                self?.refreshSettingsPanelRows()
            }
        })
    }

    /// プレイヤーの再起動 (設定パネルの最下部と、操作帯のボタン)。
    /// 今の配信を作り直して現在位置から再生し直す、手動の受け皿。
    /// 自動の作り直し
    /// (セッション維持の合図の失敗で働く rebuildDeadSession) とは別に、
    /// 利用者が自分で押せる入口として置く。止めていた場合は、
    /// 作り直した後も止めたままにする。
    @objc private func restartPlayer() {
        guard !didLeaveScreen else { return }
        let intentPlaying = playbackIntentPlaying
        let position = pendingPreStartSeek ?? currentPosition()
        pendingPreStartSeek = nil
        stopKeepAlive()
        // 新しいセッションとして始めるため、合図の失敗の数えも戻す。
        keepAliveConsecutiveFailures = 0
        keepAliveRecoveryAttempted = false
        keepAliveDeadNotified = false
        sessionID = UUID().uuidString
        messageLabel.text = nil
        startPlayback(at: position.isFinite ? position : 0, isSessionRecovery: true)
        if !intentPlaying {
            pauseEngine()
            updatePlayPauseIcon()
        }
        showPlayerNotice("プレイヤーを再起動しました。")
        setControlsVisible(true)
        scheduleHideControls()
    }

    // MARK: - キャプチャ

    /// 撮影できる状態かどうか。音声のみ・小窓再生の間は映像が
    /// 得られないため対象外にする。撮影の間も再生は止めない。
    private var canCaptureVideo: Bool {
        guard !audioOnly, !captureController.isCapturing, !pipInProgress else { return false }
#if canImport(VLCKit)
        if let vlcPlayer { return vlcPlayer.hasVideoOut }
#endif
        return (player?.currentItem?.presentationSize.width ?? 0) > 0
    }

    private func updateCaptureButton() {
        let enabled = canCaptureVideo
        captureButton.isEnabled = enabled
        captureButton.alpha = enabled ? 1 : 0.35
    }

    @objc private func captureVideo() {
        guard canCaptureVideo else { return }
        let capturedAt = Date()
        let filePosition = currentPosition()
        // 再生位置は、録画ファイルの先頭ではなく番組の開始から
        // 数えた秒で記録する (本家の EXIF の決まり)。録画開始の
        // 余白ぶんを差し引く。
        let programOffset: Double = {
            if let start = program.startDate,
               let recordingStart = program.recorded_video.recordingStartDate {
                return start.timeIntervalSince(recordingStart)
            }
            return program.recordingStartMargin
        }()
        let metadata = CaptureMetadata(
            capturedAt: capturedAt,
            playbackPosition: max(0, filePosition - programOffset),
            networkID: program.network_id, serviceID: program.service_id,
            eventID: program.event_id, title: program.title,
            description: program.description,
            startTime: program.start_time, endTime: program.end_time,
            duration: program.duration)
        let generation = playbackGeneration
        let item = player?.currentItem
        var request = VideoCaptureController.Request(
            playerItem: item,
            caption: SettingsStore.shared.showCaptions
                ? captionEngine.currentCaptionImage : nil,
            superimpose: captionEngine.currentSuperimposeImage,
            metadata: metadata, capturedAt: capturedAt,
            channelName: program.channel?.name ?? "",
            videoID: program.id, filePosition: filePosition,
            isCurrent: { [weak self] in
                guard let self, !self.didLeaveScreen,
                      self.playbackGeneration == generation,
                      !self.pipInProgress else { return false }
                return self.player?.currentItem === item
            })
#if canImport(VLCKit)
        request.vlcPlayer = vlcPlayer
#endif
        captureController.capture(request)
        updateCaptureButton()
    }

    // MARK: - 拡張版の再生画面まわりの機能

    /// 映像の上に知らせを出して、少し経ったら消す (生放送一覧の知らせと同じ出方)。
    private func showPlayerNotice(_ text: String) {
        playerNoticeLabel.text = text
        playerNoticeDismissWork?.cancel()
        // 小さい窓の間は、知らせを映像の中に出さない (文だけ控えて
        // おく)。切り取られた小さい枠に知らせ文が入り込むと、その分
        // 映像が見切れて見えるため。
        guard !miniPlayerIsMiniAppearance else {
            playerNoticeView.alpha = 0
            return
        }
        UIView.animate(withDuration: 0.2) { self.playerNoticeView.alpha = 1 }
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.3) { self?.playerNoticeView.alpha = 0 }
        }
        playerNoticeDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    // MARK: 前の話・次の話

    /// 前の話・次の話の有無を、単体取得の応答で確かめる
    /// (改造サーバーは単体取得の応答にだけ前後の ID を付ける)。
    /// ボタンは、有ることが分かったものだけ出す。
    private func loadEpisodeNeighbors() {
        let videoID = program.id
        Task { [weak self] in
            guard let self,
                  let latest = await APIClient.shared.fetchVideo(videoID: videoID) else { return }
            self.previousEpisodeID = latest.previous_episode_id
            self.nextEpisodeID = latest.next_episode_id
            self.prevEpisodeButton.isHidden = latest.previous_episode_id == nil
            self.nextEpisodeButton.isHidden = latest.next_episode_id == nil
            self.actionButtonStack.setNeedsLayout()
            // 音声モードのパネルの前後の話の出し分けも合わせる。
            self.updateAudioModeVisibility()
        }
    }

    @objc private func goToPreviousEpisode() {
        navigateToEpisode(id: previousEpisodeID)
    }

    @objc private func goToNextEpisode() {
        navigateToEpisode(id: nextEpisodeID)
    }

    /// 指定した録画の再生画面へ移る。番組データを取り直してから開く
    /// (開き先でも前後の確認などが要るため)。
    private func navigateToEpisode(id: Int?) {
        guard let id, !isNavigatingToEpisode else { return }
        // 手で別の話へ移る操作でも「終わった」出来事は古くなる
        // (取り込み中の次の話で自動再生を始めないため)。
        playbackEndEventID += 1
        // 移動が終わるまでは前後のボタンを押せないようにし、連打で
        // 複数の再生画面が積まれないようにする。
        isNavigatingToEpisode = true
        prevEpisodeButton.isEnabled = false
        nextEpisodeButton.isEnabled = false
        let generation = playbackGeneration
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.isNavigatingToEpisode = false
                self.prevEpisodeButton.isEnabled = true
                self.nextEpisodeButton.isEnabled = true
            }
            if let target = await APIClient.shared.fetchVideo(videoID: id) {
                // 取得の間に画面を離れていたら、古い画面からは移らない。
                guard !self.didLeaveScreen, self.playbackGeneration == generation else { return }
                self.navigationController?.pushViewController(
                    PlayerViewController(program: target), animated: true)
            } else if !self.didLeaveScreen {
                self.messageLabel.text = "番組を取得できませんでした。"
            }
        }
    }

    // MARK: マイリスト

    /// マイリストボタンの文面と印を、いまの登録状態に合わせる
    /// (Web 版パネルと同じ: 追加済みはチェックの印で「マイリストに追加済み」、
    /// 未追加は＋の印で「マイリストに追加」)。
    private func updateMylistButtonTitle() {
        let inMylist = SyncedSettingsStore.shared.isInMylist(videoID: program.id)
        mylistButton.setTitle(inMylist ? "マイリストに追加済み" : "マイリストに追加", for: .normal)
        // 絵は Web 版と同じ意味の素材 (追加 = plus、追加済み = check)。
        // アイコンと文字の間は stylePlayerCapsule 側の共通値で持つ。
        mylistButton.setImage(
            playerActionIcon(named: inMylist ? "ic_mylist_check" : "ic_mylist_plus")
                ?? UIImage(systemName: inMylist ? "checkmark" : "plus",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)),
            for: .normal)
    }

    /// マイリストへの追加・削除を切り替える。マイリストは視聴履歴と揃えて、
    /// ログイン中かつ「設定をデバイス間で同期する」がオンのときだけ働く。
    /// その条件を満たさないときは切り替えず、知らせで案内する。
    @objc private func toggleMylist() {
        guard SyncedSettingsStore.isSyncEnabled else {
            showPlayerNotice(SettingsStore.shared.isLoggedIn
                ? "マイリストを使うには、「設定をデバイス間で同期する」をオンにしてください。"
                : "マイリストを使うには、ログインが必要です。")
            return
        }
        let videoID = program.id
        Task { [weak self] in
            guard let self else { return }
            // 他の画面や Web 版での変更に追いついてから切り替える
            // (古い控えで切り替えると、別の登録を巻き戻しかねないため)。
            _ = await SyncedSettingsStore.shared.refreshFromServer()
            let added = SyncedSettingsStore.shared.toggleMylist(videoID: videoID)
            self.updateMylistButtonTitle()
            self.showPlayerNotice(added ? "マイリストに追加しました。" : "マイリストから削除しました。")
        }
    }

    // MARK: しおり

    /// いまの再生位置にしおりを足す (表示名は付けない。Web 版と同じ)。
    @objc private func addBookmark() {
        let position = currentPosition()
        guard position.isFinite else { return }
        let videoID = program.id
        Task { [weak self] in
            guard let self else { return }
            if await APIClient.shared.createBookmark(
                videoID: videoID, position: position, label: "") != nil {
                self.showPlayerNotice("しおりを追加しました (\(TimeFormat.hms(position)))")
            } else {
                self.showPlayerNotice("しおりの追加に失敗しました。")
            }
        }
    }

    // MARK: 場面一覧・コメント検索

    @objc private func showSceneList() {
        let sceneList = SceneListViewController(
            program: program, highlightSegments: highlightSegments)
        sceneList.onSeek = { [weak self] time in
            self?.seek(to: time)
        }
        present(sceneList, animated: true)
    }

    @objc private func showCommentSearch() {
        // 検索の対象は、再生画面が取得済みのコメントの一覧
        // (ミュート設定で取り除いた分は含まれない)。
        let search = CommentSearchViewController(comments: jikkyoComments)
        search.onSeek = { [weak self] time in
            self?.seek(to: time)
        }
        present(search, animated: true)
    }

    // MARK: 次回を予約・シリーズ予約

    /// 次回の放送を番組表から探し、既定の録画設定でそのまま予約する
    /// (Web 版パネルの「次回を予約」と同じ手順)。
    /// 検索キーワードは番組名からマークと話数表記を除いたもの、
    /// チャンネルはこの番組のものに固定する。候補は未来の放送で、
    /// この録画と同じ放送でないものから、開始が一番早いものを選ぶ。
    @objc private func reserveNextBroadcast() {
        guard !isReservingNext else { return }
        isReservingNext = true
        let source = program
        Task { [weak self] in
            guard let self else { return }
            defer { self.isReservingNext = false }
            let condition = ReservationConditions.buildSeriesSearchCondition(
                title: source.title, seriesTitle: source.series_title,
                networkID: source.network_id, serviceID: source.service_id,
                transportStreamID: source.channel?.transport_stream_id)
            do {
                let result = try await APIClient.shared.searchPrograms(condition: condition)
                let now = Date()
                let candidates = result.programs
                    .filter { candidate in
                        guard let start = candidate.startDate, start > now else { return false }
                        // この録画と同じ放送 (イベント) は次回ではないため除く。
                        if let eventID = source.event_id, let candidateEventID = candidate.event_id {
                            return candidateEventID != eventID
                        }
                        return true
                    }
                    .sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
                guard let next = candidates.first else {
                    self.showPlayerNotice("次回の放送が見つかりませんでした。")
                    return
                }
                // 既定の録画設定が取れなかったら、代用の設定では作らず
                // 失敗として知らせる (下の catch で表示される)。
                let recordSettings = try await APIClient.shared.fetchDefaultRecordSettings()
                try await APIClient.shared.addReservation(
                    programID: next.id, recordSettings: recordSettings)
                if let start = next.startDate {
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "ja_JP")
                    formatter.dateFormat = "M/d H:mm"
                    formatter.timeZone = BroadcastTime.timeZone
                    self.showPlayerNotice(
                        "次回「\(next.title)」(\(formatter.string(from: start))〜) を予約しました。")
                } else {
                    self.showPlayerNotice("次回「\(next.title)」を予約しました。")
                }
            } catch {
                self.showPlayerNotice(Self.noticeMessage(
                    from: error, fallback: "次回の放送を予約できませんでした。"))
            }
        }
    }

    /// シリーズ予約 (キーワード自動予約の条件) を作る。以後は同じ
    /// シリーズが自動で予約される (Web 版パネルの「シリーズ予約」と同じ)。
    @objc private func createSeriesReservation() {
        guard !isCreatingSeries else { return }
        isCreatingSeries = true
        let source = program
        Task { [weak self] in
            guard let self else { return }
            defer { self.isCreatingSeries = false }
            let recordSettings: RecordSettings
            do {
                recordSettings = try await APIClient.shared.fetchDefaultRecordSettings()
            } catch {
                // 既定の録画設定が取れなかったら、代用の設定では
                // 作らず、その旨を知らせて終わる。
                self.showPlayerNotice("録画設定を取得できなかったため、シリーズ予約は作成していません。")
                return
            }
            let result = await ReservationConditions.addSeriesReservation(
                title: source.title, seriesTitle: source.series_title,
                networkID: source.network_id, serviceID: source.service_id,
                transportStreamID: source.channel?.transport_stream_id,
                recordSettings: recordSettings)
            switch result {
            case .created(let keyword):
                self.showPlayerNotice(
                    "シリーズ予約を作成しました。以後の「\(keyword)」は自動で予約されます。")
                // 作成の結果に合わせて条件の有無を取り直し、
                // ボタンの出し分けに反映する。
                await self.refreshSeriesCondition()
            case .duplicate:
                self.showPlayerNotice("このシリーズの自動予約はすでに作成されています。")
                await self.refreshSeriesCondition()
            case .failed(let error):
                self.showPlayerNotice(Self.noticeMessage(
                    from: error, fallback: "シリーズ予約を作成できませんでした。"))
            }
        }
    }

    /// シリーズ予約のボタンの出し分け。条件が特定できている間は
    /// 「シリーズ予約を削除」にし、押したときの動きも削除に切り替える。
    private func updateSeriesReserveButton() {
        seriesReserveButton.removeTarget(self, action: nil, for: .touchUpInside)
        if seriesCondition != nil {
            seriesReserveButton.setTitle("シリーズ予約を削除", for: .normal)
            seriesReserveButton.addTarget(
                self, action: #selector(deleteSeriesReservation), for: .touchUpInside)
        } else {
            seriesReserveButton.setTitle("シリーズ予約", for: .normal)
            seriesReserveButton.addTarget(
                self, action: #selector(createSeriesReservation), for: .touchUpInside)
        }
        actionButtonStack.setNeedsLayout()
    }

    /// この番組のシリーズ予約の条件を取り直し、ボタンの出し分けに
    /// 反映する。特定できなかった場合 (取得の失敗・一致なし・
    /// 複数一致) は、条件が無いものとして「シリーズ予約」の表示に倒す。
    private func refreshSeriesCondition() async {
        seriesCondition = await ReservationConditions.findCreatingCondition(
            title: program.title, seriesTitle: program.series_title,
            networkID: program.network_id, serviceID: program.service_id,
            transportStreamID: program.channel?.transport_stream_id)
        updateSeriesReserveButton()
    }

    /// シリーズ予約 (キーワード自動予約の条件) を消す。確認を挟んで
    /// から条件を削除する。条件を消しても、その条件で作られた
    /// 録画予約はそのまま残る (サーバー側の仕様)。
    @objc private func deleteSeriesReservation() {
        guard let condition = seriesCondition,
              !isDeletingSeries, !isCreatingSeries else { return }
        let search = condition.program_search_condition
        let keywordText = search.keyword.isEmpty
            ? "キーワード指定なし" : "「\(search.keyword)」"
        let hasChannel = !(search.service_ranges?.isEmpty ?? true)
        let channelText = hasChannel
            ? (program.channel?.name ?? "このチャンネル") : "全チャンネル"
        let alert = UIAlertController(
            title: "シリーズ予約を削除しますか？",
            message: "キーワード自動予約（\(keywordText)・\(channelText)）の条件を削除します。\nすでに作成された録画予約はそのまま残ります。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "削除する", style: .destructive) { [weak self] _ in
            self?.performSeriesDelete(condition: condition)
        })
        present(alert, animated: true)
    }

    private func performSeriesDelete(condition: ReservationCondition) {
        guard !isDeletingSeries else { return }
        isDeletingSeries = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isDeletingSeries = false }
            do {
                try await APIClient.shared.deleteReservationCondition(id: condition.id)
                self.seriesCondition = nil
                self.updateSeriesReserveButton()
                self.showPlayerNotice(
                    "シリーズ予約を削除しました。すでに作成された録画予約はそのまま残ります。")
            } catch {
                self.showPlayerNotice(Self.noticeMessage(
                    from: error, fallback: "シリーズ予約を削除できませんでした。"))
            }
        }
    }

    /// サーバーからの文が入っている失敗はその文を、それ以外は予備の文を返す。
    private static func noticeMessage(from error: Error, fallback: String) -> String {
        if let apiError = error as? APIError, case .message(let text) = apiError {
            return text
        }
        return fallback
    }

    // MARK: 盛り上がりの波形とダイジェスト再生

    /// 実況コメント (ミュートで取り除く前の全体) から盛り上がりの密度と
    /// 見どころ区間を計算し、波形の帯を操作帯へ差し込む。
    /// コメントが50件に満たない録画では、帯も見どころも出さない (Web 版と同じ)。
    private func buildExcitement(from rawComments: [JikkyoComment]) {
        guard rawComments.count >= minCommentsForHighlights else { return }
        let density = computeCommentDensity(
            positions: rawComments.map { $0.time }, duration: program.duration)
        let segments = extractHighlightSegments(density: density)
        excitementDensity = density
        highlightSegments = segments
        excitementStrip.densities = density.densities
        excitementStrip.segments = segments
        excitementStrip.duration = density.duration
        // 帯はシークバーの直上に重ねて置いてあり、シーク操作中だけ
        // 出す (出し分けは updateExcitementStripVisibility)。
        updateExcitementStripVisibility()
        if !segments.isEmpty {
            digestButton.isHidden = false
            actionButtonStack.setNeedsLayout()
        }
    }

    /// 盛り上がりの波形の帯の出し分け。材料が揃っていて、シーク操作中
    /// で、操作帯が出ているときだけ出す。全画面では、設定「全画面でも
    /// 盛り上がり波形を表示する」がオフならシーク中も出さない
    /// (設定の意味は今までどおり)。
    private func updateExcitementStripVisibility() {
        let show = isScrubbing && controlsVisible && excitementDensity != nil
            && (!isFullscreen || SettingsStore.shared.showExcitementInFullscreen)
        if excitementStrip.isHidden == show {
            excitementStrip.isHidden = !show
        }
    }

    @objc private func toggleDigestPlayback() {
        setDigestPlayback(!digestPlaybackEnabled)
        showPlayerNotice(digestPlaybackEnabled
            ? "ダイジェスト再生を開始しました"
            : "ダイジェスト再生を終了しました")
    }

    /// ダイジェスト再生の入り切りと、ボタンの見た目 (入っている間は
    /// Web 版と同じくピンクの地に白い文字で、文にも (ON) を付ける)。
    private func setDigestPlayback(_ enabled: Bool) {
        digestPlaybackEnabled = enabled
        digestButton.setTitle(enabled ? "ダイジェスト再生（ON）" : "ダイジェスト再生", for: .normal)
        if enabled {
            digestButton.backgroundColor = AppPalette.accent
            digestButton.setTitleColor(.white, for: .normal)
        } else {
            digestButton.backgroundColor = AppPalette.panel
            digestButton.setTitleColor(AppPalette.metaText, for: .normal)
        }
        actionButtonStack.setNeedsLayout()
    }

    /// ダイジェスト再生の見張り (Web 版と同じく 300ミリ秒に間引く)。
    /// 再生位置が見どころ区間の外にあれば、次の区間の開始へ飛ばす。
    /// 区間がもう無ければ、ダイジェスト再生を終える。
    private func applyDigestSkipIfNeeded(current: Double) {
        // 時間軸がずれている間は、位置を元に自動で飛ばさない
        // (CM 自動スキップと同じ扱い)。
        guard digestPlaybackEnabled, !highlightSegments.isEmpty,
              !isTimelineUntrusted else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastDigestCheckAt >= 0.3 else { return }
        lastDigestCheckAt = now
        guard isCurrentlyPlaying(), !isScrubbing else { return }
        if highlightSegments.contains(where: { current >= $0.start && current < $0.end }) {
            return
        }
        if let next = highlightSegments.first(where: { $0.start > current }) {
            seek(to: next.start)
            showPlayerNotice("盛り上がりシーンへスキップしました")
        } else {
            setDigestPlayback(false)
            showPlayerNotice("ダイジェスト再生が終了しました")
        }
    }

    // MARK: 再生の終わり (次の話の自動再生・追いかけ再生の先端到達)

    /// 再生できる範囲の末端 (秒)。録画中の追いかけ再生では、番組全体の
    /// 長さではなく「いま録れているところまで」が末端になる。
    private var seekableEndSeconds: Double {
#if canImport(VLCKit)
        if vlcPlayer != nil {
            let length = vlcLengthSeconds
            if length.isFinite, length > 0 { return length }
        }
#endif
        if let ranges = player?.currentItem?.seekableTimeRanges,
           let last = ranges.last?.timeRangeValue {
            let end = (last.start + last.duration).seconds
            if end.isFinite, end > 0 { return end }
        }
        let itemDuration = currentItemDurationSeconds
        if itemDuration.isFinite, itemDuration > 0 { return itemDuration }
        return program.duration
    }

    /// 再生が終わったときの扱い。
    /// 追いかけ再生の先端到達なら先端への復帰を、おやすみタイマーの
    /// 「番組の終わりで停止」が入っていれば停止の知らせを、
    /// それ以外で次の話があれば自動再生の数え下げを始める。
    /// 先端追従とおやすみタイマーは常時有効で、次の話の自動再生だけが
    /// 拡張オプションのトグルの対象 (前の話・次の話と同じ)。
    private func handlePlaybackEnded() {
        guard !didLeaveScreen, hasActiveEngine else { return }
        if chaseFollowActive {
            recoverChasePlayback()
            return
        }
        if sleepTimerMode == .end {
            showPlayerNotice("おやすみタイマーのため、ここで停止します")
            return
        }
        // リピート再生が入っていれば、次の話へは進まず、先頭から
        // 再生し直す (Web 版プレイヤーのリピートと同じ扱い)。
        if SettingsStore.shared.repeatPlayback {
            seek(to: 0)
            playAtCurrentRate()
            return
        }
        guard AppEdition.episodeNavigationEnabled, let nextID = nextEpisodeID else { return }
        let generation = playbackGeneration
        let endEventID = playbackEndEventID
        Task { [weak self] in
            guard let self else { return }
            guard let next = await APIClient.shared.fetchVideo(videoID: nextID) else { return }
            // 取得の間に画面を離れていたら、数え下げを始めない。
            // 取得の間に巻き戻して再生を再開したり、別の話へ移ったり
            // していた場合も、その「終わった」出来事は古くなっている
            // ので数え下げは始めない (終わりの扱いも応答時点で確かめる)。
            guard !self.didLeaveScreen, self.playbackGeneration == generation,
                  self.playbackEndEventID == endEventID,
                  self.sleepTimerMode != .end,
                  !self.isCurrentlyPlaying() else { return }
            self.startAutoplayCountdown(nextProgram: next)
        }
    }

    /// 次の話の自動再生の数え下げを始める (Web 版と同じ10秒)。
    private func startAutoplayCountdown(nextProgram: RecordedProgram) {
        guard !didLeaveScreen else { return }
        autoplayNextProgram = nextProgram
        autoplayRemainingSeconds = 10
        autoplayTitleLabel.text = nextProgram.title
        autoplayCountdownLabel.text = "あと \(autoplayRemainingSeconds) 秒"
        autoplayCard.isHidden = false
        setControlsVisible(true)
        autoplayTimer?.invalidate()
        autoplayTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, !self.didLeaveScreen else { return }
            self.autoplayRemainingSeconds -= 1
            if self.autoplayRemainingSeconds <= 0 {
                self.navigateToAutoplayNext()
            } else {
                self.autoplayCountdownLabel.text = "あと \(self.autoplayRemainingSeconds) 秒"
            }
        }
    }

    /// 数え下げを取り消してカードを隠す。
    private func cancelAutoplayCountdown() {
        autoplayTimer?.invalidate()
        autoplayTimer = nil
        autoplayNextProgram = nil
        autoplayCard.isHidden = true
    }

    @objc private func autoplayNowTapped() {
        navigateToAutoplayNext()
    }

    @objc private func autoplayCancelTapped() {
        cancelAutoplayCountdown()
    }

    /// 数え下げの終わり (または「今すぐ再生」) で、次の話の再生画面へ移る。
    private func navigateToAutoplayNext() {
        guard !didLeaveScreen, let next = autoplayNextProgram else { return }
        cancelAutoplayCountdown()
        navigationController?.pushViewController(
            PlayerViewController(program: next), animated: true)
    }

    // MARK: ハイライト横断再生

    /// ハイライト横断再生の対象かどうかを開くときに確かめる。
    /// 順番の先頭がこの録画なら対象にし、別の録画が開かれた場合は
    /// 横断再生自体を取り消す (Web 版と同じ)。
    private func setupHighlightReel() {
        let store = HighlightReelStore.shared
        guard store.isActive, let item = store.currentItem else { return }
        if item.videoID == program.id {
            reelActive = true
            updateReelBadge()
        } else {
            store.clear()
        }
    }

    /// 左上の印の表示を、順番の進み具合に合わせる。
    private func updateReelBadge() {
        let store = HighlightReelStore.shared
        guard reelActive, store.isActive else {
            reelBadgeView.isHidden = true
            return
        }
        reelBadgeLabel.text = "ハイライト再生中 \(store.index + 1)/\(store.items.count)"
        reelBadgeView.isHidden = false
    }

    /// 印の取り消しボタン。横断再生をやめて、知らせを出す
    /// (Web 版と同じ文面)。再生自体はそのまま続ける。
    @objc private func reelAbortTapped() {
        HighlightReelStore.shared.clear()
        reelActive = false
        updateReelBadge()
        showPlayerNotice("ハイライト再生を終了しました")
    }

    /// 横断再生の見張り (進み具合の更新から呼ばれ、Web 版と同じ
    /// 500ミリ秒に間引く)。区間の終わり (0.25秒手前) に達したら
    /// 次の区間へ進む: 同じ録画ならその場で移動し、別の録画なら
    /// その再生画面を開く。最後の区間が終わったら、キューを破棄して
    /// 止め、終わったことを知らせる。
    private func updateHighlightReel(current: Double) {
        // 一時停止中は進めない (CM自動スキップ等の見張いと揃える)。
        // 条件が無いと、区間の終わり近くで止めただけで次へ進んでしまう。
        guard reelActive, isCurrentlyPlaying(), !didLeaveScreen else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastReelCheckAt >= 0.5 else { return }
        lastReelCheckAt = now
        let store = HighlightReelStore.shared
        guard let item = store.currentItem, item.videoID == program.id else { return }
        guard current >= item.end - 0.25 else { return }
        proceedToNextReelItem()
    }

    /// 横断再生を次の区間へ進める。別の録画の区間は、取り込めてから
    /// キューを進める。先にキューを進めてから取り込みに失敗すると、
    /// キューの指す録画と画面の録画が食い違い、見張りが「この画面の
    /// 区間ではない」として止まってしまうため。取り込めなかった区間は
    /// 飛ばして次へ進み、もう区間が無ければ横断再生を終える
    /// (知らせの文面と、キューや印の状態を食い違わせない)。
    private func proceedToNextReelItem() {
        let store = HighlightReelStore.shared
        guard let next = store.nextItem else {
            // 最後の区間が終わった。キューを破棄して止める。
            store.advance()
            reelActive = false
            updateReelBadge()
            pauseEngine()
            showPlayerNotice("ハイライト再生が終了しました")
            return
        }
        if next.videoID == program.id {
            store.advance()
            seek(to: next.start)
            updateReelBadge()
            return
        }
        // 取得中は重ねない。見張りは0.5秒ごとに呼ばれるため、
        // 印が無いと同じ区間の取得が繰り返し走り、遅れて返った
        // 応答が別の区間まで進めてしまうことがある。
        guard !reelFetchInFlight else { return }
        reelFetchInFlight = true
        let nextID = next.videoID
        // 照合は録画の ID だけでなく、キューの中での区間の番号まで
        // 含める (同じ録画の区間が続く場合、ID だけでは別の区間と
        // 見分けが付かないため)。
        let nextIndex = store.index + 1
        let generation = playbackGeneration
        Task { [weak self] in
            guard let self else { return }
            let nextProgram = await APIClient.shared.fetchVideo(videoID: nextID)
            self.reelFetchInFlight = false
            // 取得の間に画面を離れたり、世代が変わったり、横断再生が
            // 取り消されたり、キューの次の区間が別のものに変わって
            // いたら、この取得の結果では進めない (成功・失敗とも)。
            guard !self.didLeaveScreen, self.playbackGeneration == generation,
                  self.reelActive,
                  HighlightReelStore.shared.index + 1 == nextIndex,
                  HighlightReelStore.shared.nextItem?.videoID == nextID else { return }
            if let nextProgram {
                HighlightReelStore.shared.advance()
                self.navigationController?.pushViewController(
                    PlayerViewController(program: nextProgram), animated: true)
            } else {
                // 取り込めなかった区間は飛ばして、次へ進む。
                HighlightReelStore.shared.advance()
                self.showPlayerNotice("次の録画を取り込めなかったため、その区間を飛ばしました")
                self.proceedToNextReelItem()
            }
        }
    }

    // MARK: 追いかけ再生の先端追従

    /// 先端追従の見張り (進み具合の更新から呼ばれる)。
    /// 確認は2秒に間引き、録画が続いているかの確認は30秒ごとに行う。
    /// 先端 (いま録れているところ) に追いついたら1回だけ知らせ、
    /// 先端で止まったまま6秒続いたら、先端へ戻して再生を作り直す。
    private func updateChaseFollow(current: Double) {
        guard chaseFollowActive, hasActiveEngine, !didLeaveScreen else { return }
        let now = Date().timeIntervalSince1970
        if now - chaseLastStatusPollAt >= 30 {
            chaseLastStatusPollAt = now
            pollChaseRecordingStatus()
        }
        guard now - chaseLastTickAt >= 2 else { return }
        chaseLastTickAt = now
        let edge = seekableEndSeconds
        guard edge.isFinite, edge > 0 else { return }
        if current >= edge - 3 {
            if !chaseEdgeNoticeShown {
                chaseEdgeNoticeShown = true
                showPlayerNotice("録画の先端に追いつきました。そのまま流れ続けます")
            }
            // 再生中のはずなのに位置が進まない状態が続いたら、止まったものとみなす。
            if !chaseUserPaused, isCurrentlyPlaying() {
                if abs(current - chaseStallPosition) < 0.1 {
                    if chaseStallSince == 0 {
                        chaseStallSince = now
                    } else if now - chaseStallSince >= 6 {
                        recoverChasePlayback()
                    }
                } else {
                    chaseStallPosition = current
                    chaseStallSince = 0
                }
            }
        } else {
            chaseStallPosition = current
            chaseStallSince = 0
        }
    }

    /// 録画がまだ続いているかをサーバーへ確かめる。
    /// 終わっていたら先端追従をやめる (以降は通常の録画として扱う)。
    private func pollChaseRecordingStatus() {
        let videoID = program.id
        let generation = playbackGeneration
        Task { [weak self] in
            guard let self else { return }
            let latest = await APIClient.shared.fetchVideo(videoID: videoID)
            // 確かめている間に画面を離れていたら、応答は捨てる。
            // 離れるときに止めた履歴の登録タイマーが、録画の完了を
            // きっかけに裏で作り直されてしまうため。戻ってきた場合は
            // 復帰時の取り直しが録画の完了を扱う。
            guard !self.didLeaveScreen, self.playbackGeneration == generation else { return }
            if let latest, !latest.isRecording, self.recordingInProgress {
                self.handleRecordingFinished()
            }
        }
    }

    /// 録画が終わったときの移行を一か所にまとめる。先端追従をやめ、
    /// 録画中かどうかで止めていた視聴履歴の書き戻しや登録を始め、
    /// 「視聴済みにする」ボタンの表示も通常の録画に合わせる。
    private func handleRecordingFinished() {
        recordingInProgress = false
        chaseFollowActive = false
        watchedButton.isHidden = (program.watched_ratio ?? 0) >= 1
        // 登録用のタイマーはここから30秒で仕掛け直す。すでに30秒以上
        // 見ている場合は、定期の書き戻し側が登録も含めて行う。
        scheduleHistoryRegistration()
        if hasActiveEngine {
            let current = currentPosition()
            if current.isFinite {
                runHistorySync(current: current,
                               registerIfNeeded: Date().timeIntervalSince1970 - playbackOpenedAt >= 30)
            }
        }
    }

    /// 先端へ戻して再生を作り直す (Web 版の、先端へ戻して流れを
    /// 読み直す復帰にあたる)。利用者が自分で止めている間は再開しない。
    /// 続けて起きすぎないよう、復帰は5秒に1回までに間引く。
    private func recoverChasePlayback() {
        let now = Date().timeIntervalSince1970
        guard now - chaseLastRecoveryAt >= 5 else { return }
        chaseLastRecoveryAt = now
        chaseStallSince = 0
        guard !chaseUserPaused, !didLeaveScreen else { return }
        let edge = seekableEndSeconds
        let target = (edge.isFinite && edge > 1.5) ? edge - 0.5 : currentPosition()
        startPlayback(at: target)
    }

    /// 通常再生で、利用者が止めていないのに再生が止まったままに
    /// なる状態への見張り (定期観測から呼ぶ。AVPlayer／VLCKit の
    /// 両経路に効く)。
    /// 読み込みの枯渇 (バッファ不足) で再生部品が止まると、届いた
    /// 分から再生を始める設定 (automaticallyWaitsToMinimizeStalling
    /// を切っている) では、データが届いても自動では再開しない。
    /// 再生の意図 (playbackIntentPlaying) が残っている間だけ、
    /// 止まったままの状態が続いたら再生を試し直す。利用者が止めた
    /// ときは意図が消えているため、ここでは何もしない (勝手に
    /// 戻さない)。追いかけ再生の間は、先端追従側の復帰に任せる。
    private func updateStallRecovery(current: Double) {
        guard playbackIntentPlaying, playbackDidStart,
              !isScrubbing, !didLeaveScreen,
              !chaseFollowActive, autoplayNextProgram == nil
        else {
            stallLastPosition = -1
            stallLastProgressAt = 0
            return
        }
#if canImport(VLCKit)
        // VLCKit 経路で「止まった」状態になっている場合は、止まりの
        // 意味分け (状態の知らせ側) が扱いを決めるため、ここでは
        // 再開を試さない (止まった再生部品へ再生を指示すると、
        // 先頭から再生し直してしまうため)。
        if let vlcPlayer, vlcPlayer.state == .stopped {
            stallLastPosition = -1
            stallLastProgressAt = 0
            return
        }
#endif
        let now = Date().timeIntervalSince1970
        if abs(current - stallLastPosition) >= 0.1 {
            // 位置が進んでいる。止まっていない (再生部品の速度の
            // 値だけ残って位置が進まない状態も、こちらで止まった
            // ものとして扱うため、判定は位置の進みだけで行う)。
            stallLastPosition = current
            stallLastProgressAt = now
            return
        }
        // 止まったまま。終わり付近は本当に終わったものとして扱い、
        // 戻さない (自動再生の数え下げ中も、上の条件で外している)。
        let duration = effectiveDuration
        if duration.isFinite, duration > 0, current >= duration - 5 {
            return
        }
        if stallLastProgressAt == 0 {
            stallLastProgressAt = now
            return
        }
        // 2.5秒以上止まっていたら、再生を試し直す。試し直しは
        // 5秒に1回までに間引く (追いかけ再生の復帰と同じ)。
        guard now - stallLastProgressAt >= 2.5,
              now - stallLastRecoveryAt >= 5 else { return }
        stallLastRecoveryAt = now
        playAtCurrentRate()
    }

    // MARK: - ロック画面の「再生中」表示

    /// ロック画面やコントロールセンターへの表示と、そちらからの操作の受け付けを始める。
    /// 操作は画面内のボタンと同じ処理へつなぐので、状態がずれない。
    private func beginNowPlaying() {
        NowPlayingManager.shared.begin(owner: self, handlers: .init(
            play: { [weak self] in
                self?.resumeByUserPlayAction()
                self?.chaseUserPaused = false
            },
            pause: { [weak self] in
                self?.pauseEngine()
                self?.updatePlayPauseIcon()
                self?.chaseUserPaused = true
            },
            togglePlayPause: { [weak self] in
                self?.togglePlayPause()
            },
            skipForward: { [weak self] in
                self?.skipForward()
            },
            skipBackward: { [weak self] in
                self?.skipBack()
            },
            seekTo: { [weak self] position in
                self?.seek(to: position)
                self?.scheduleHideControls()
            },
            // 車のナビやイヤホンの「次へ／前へ」は、画面のチャプター移動ボタンと同じ処理へつなぐ。
            // チャプターが無い録画ではボタンも押せないので、その場合は受け付けない。
            nextChapter: program.chapterBoundaries.isEmpty ? nil : { [weak self] in
                self?.nextChapter()
            },
            previousChapter: program.chapterBoundaries.isEmpty ? nil : { [weak self] in
                self?.prevChapter()
            }
        ))
        updateNowPlaying()
        // サムネイルをアートワークとして取りに行く (取れなければ無しで出す)。
        let videoID = program.id
        Task { [weak self] in
            guard let self,
                  let data = try? await APIClient.shared.fetchThumbnail(videoID: videoID),
                  let image = UIImage(data: data) else { return }
            NowPlayingManager.shared.setArtwork(owner: self, image: image)
        }
    }

    private func updateNowPlaying() {
        guard hasActiveEngine else { return }
        let current = currentPosition()
        NowPlayingManager.shared.updateRecorded(
            owner: self,
            title: program.title,
            subtitle: program.channel?.name,
            elapsed: current.isFinite ? max(0, current) : 0,
            duration: effectiveDuration,
            rate: currentRateValue()
        )
    }

    // MARK: - 操作

    /// 利用者の再生操作で再生を始める (画面の再生ボタン、小窓の
    /// 再生ボタン、ロック画面の再生が対象)。
    /// VLC 経路で再生部品が止まった状態 (.stopped) のときは、
    /// 止まった部品へ play() を送らず、作り直して開き直す。
    /// 止まった部品を使い回すと、壊れたメディアや時間軸がそのまま
    /// 残ることがあるため (開始前に止まった場合に、再生を押し直す
    /// と壊れたままの部品の使い回しになっていた実例がある)。
    /// 再生中・一時停止からの再開は対象ではなく、従来どおり
    /// play() で始める。
    /// 小窓再生の最中は対象にしない。作り直すと小窓自体が
    /// 終わってしまうため、従来どおり play() で再開する。
    private func resumeByUserPlayAction() {
#if canImport(VLCKit)
        if let vlcPlayer, vlcPlayer.state == .stopped,
           !pipInProgress, !didLeaveScreen {
            rebuildStoppedVLCPlayback()
            return
        }
#endif
        playAtCurrentRate()
    }

    @objc private func togglePlayPause() {
        // 中継の用意ができずに開始できなかった場合は、再生ボタンで
        // 始め直す (開始位置は、失敗したときに控えたものを使う)。
        if !hasActiveEngine, let retryPosition = pendingRelayRetryPosition {
            pendingRelayRetryPosition = nil
            startPlayback(at: retryPosition)
            return
        }
        guard hasActiveEngine else { return }
        if isCurrentlyPlaying() {
            pauseEngine()
            // 利用者が自分で止めた間は、追いかけ再生の先端追従で
            // 勝手に再開しない。
            chaseUserPaused = true
        } else {
            resumeByUserPlayAction()
            chaseUserPaused = false
        }
        updatePlayPauseIcon()
        scheduleHideControls()
    }

    /// 位置を動かす。
    /// isUserInitiated が false の移動は、開始位置の指定に伴う内部の
    /// 位置合わせ (再生部品が開始位置を効かせなかった場合の受け皿)
    /// で、「利用者が動かした」印は付けない。印が付くと、保留中の
    /// 確定した続き位置まで「利用者が動かした」扱いになり、捨て
    /// られてしまうため。
    private func seek(to seconds: Double, isUserInitiated: Bool = true) {
        // 位置が動いたら「終わった」出来事は古くなる。終わった直後の
        // 次の話の取り込みが終わっても、自動再生は始めない。
        playbackEndEventID += 1
        // 利用者 (または自動の移動) が位置を動かした印。開始直後に
        // 並行して確かめている続きの位置が遅れて返ってきても、
        // 動かした後の位置を上書きしないために使う。
        if isUserInitiated {
            userSeekedSinceStart = true
        }
        // 目標の丸めは、シークの物差し (seekDurationSeconds) で
        // 行う。時間軸がずれている間は既知の録画の長さが物差しに
        // なるため、ずれた長さの末尾に丸められることはない。
        let clamped = max(0, min(seconds, seekDurationSeconds))
        // 再生が始まる前の移動は、再生部品へ送っても届かず捨てられて
        // しまうため、移動先を控えておく。再生が始まったときに反映し、
        // 開始位置の復元 (受け皿・補正) より優先する。
        if isUserInitiated, !playbackDidStart {
            pendingPreStartSeek = clamped
        }
        // 再生が始まってからの移動では、再生部品の位置が飛び先へ移る
        // までの間、表示だけ先に飛び先へ合わせる (古い位置で止まった
        // ままに見えないようにするため)。
        if isUserInitiated, playbackDidStart {
            seekDisplayTarget = clamped
            seekDisplayDeadline = Date().addingTimeInterval(Self.seekDisplayTimeout)
        }
        // CM自動スキップの判定は移動先から見張る
        // (シークで CM 区間の真ん中へ入った直後は発動させないため)。
        lastObservedPosition = clamped
        // コメントの表示も移動先に合わせる (移動先より前のコメントは流さない)。
        commentOverlay.reset(to: clamped)
        // 字幕も移動先に合わせる。移動が完了して位置が定まってから
        // 合わせるため、少し置いてから更新する (進み具合の更新でも
        // 位置の飛びとして拾われ、そちらでも合わせ直される)。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.refreshCaptions()
        }
        // 移動の前後で、再生・停止の状態を保つ。再生中に移動したら、
        // 移動先でも再生を再開する (移動後に止まったままになることが
        // あるため)。止まっているときに移動したら、止まったままにする。
        // 「再生中だったか」は、利用者の操作による移動かどうか
        // ではなく、再生部品が実際に再生していたかで決める。
        // 開始位置への移動のような内部の移動でも、再生中に
        // 行われたなら移動先で再生を続ける必要がある (操作に
        // よる移動かどうかで落とすと、内部の移動のたびに
        // 移動先で止まったままになってしまうため)。止めて
        // いる間の移動では再生部品自体が止まっているため、
        // ここは false になり、止めたままになる。
        let wasPlaying = isCurrentlyPlaying()
#if canImport(VLCKit)
        if vlcPlayer != nil {
            vlcResumeAfterSeek = wasPlaying
            vlcSeek(to: clamped)
            return
        }
#endif
        player?.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: CMTime(seconds: 0.5, preferredTimescale: 600),
            toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)
        ) { [weak self] _ in
            // 移動が終わった時点で止まっていたら、移動前に再生して
            // いた場合だけ再開する。その間に利用者が止めていたら、
            // そちらを優先する。
            DispatchQueue.main.async {
                guard let self, wasPlaying, self.playbackIntentPlaying,
                      !self.isCurrentlyPlaying() else { return }
                self.playAtCurrentRate()
            }
        }
    }

    /// ダブルタップシークの量の表示を用意する (buildLayout から
    /// 呼ぶ)。映像の半分の中央に、丸い囲みと矢印と秒数のラベルを
    /// 置く (操作は受けない)。
    private func buildSeekIndicator(_ indicator: UIView, label: UILabel,
                                    symbolName: String, sideMultiplier: CGFloat) {
        indicator.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        indicator.layer.cornerRadius = 46
        indicator.isUserInteractionEnabled = false
        indicator.alpha = 0
        indicator.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: UIImage(
            systemName: symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .semibold)))
        icon.tintColor = .white
        icon.contentMode = .center
        icon.translatesAutoresizingMaskIntoConstraints = false
        label.textColor = .white
        label.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        indicator.addSubview(icon)
        indicator.addSubview(label)
        videoContainer.addSubview(indicator)
        NSLayoutConstraint.activate([
            indicator.widthAnchor.constraint(equalToConstant: 92),
            indicator.heightAnchor.constraint(equalToConstant: 92),
            indicator.centerYAnchor.constraint(equalTo: videoContainer.centerYAnchor),
            NSLayoutConstraint(item: indicator, attribute: .centerX, relatedBy: .equal,
                               toItem: videoContainer, attribute: .trailing,
                               multiplier: sideMultiplier, constant: 0),
            icon.centerXAnchor.constraint(equalTo: indicator.centerXAnchor),
            icon.topAnchor.constraint(equalTo: indicator.topAnchor, constant: 18),
            icon.widthAnchor.constraint(equalToConstant: 36),
            icon.heightAnchor.constraint(equalToConstant: 36),
            label.centerXAnchor.constraint(equalTo: indicator.centerXAnchor),
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 2),
        ])
    }

    /// 映像のダブルタップ。左半分で戻し、右半分で送り (YouTube と
    /// 同じ形)。設定「スキップ送り / 戻し」の秒数ずつ動き、短い
    /// 間隔で同じ向きへ続けると、移動量が積み上がる。タップした
    /// 側に、合計の秒数を短時間だけ出す。
    @objc private func handleVideoDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        guard hasActiveEngine, !miniPlayerIsMiniAppearance else { return }
        let location = gesture.location(in: surfaceView)
        let direction = location.x >= surfaceView.bounds.midX ? 1 : -1
        let step = Double(SettingsStore.shared.skipSeconds)
        let now = Date()
        let chaining = doubleTapSeekDirection == direction
            && doubleTapSeekTarget != nil
            && doubleTapSeekLastAt.map { now.timeIntervalSince($0) <= 0.8 } == true
        let base = chaining ? (doubleTapSeekTarget ?? currentPosition()) : currentPosition()
        let accumulated = chaining ? doubleTapSeekAccumulated + step : step
        let target = base + Double(direction) * step
        doubleTapSeekDirection = direction
        doubleTapSeekTarget = target
        doubleTapSeekAccumulated = accumulated
        doubleTapSeekLastAt = now
        seek(to: target)
        showDoubleTapSeekIndicator(direction: direction, totalSeconds: accumulated)
        scheduleHideControls()
    }

    /// ダブルタップシークの量の表示を、タップした側に出して
    /// 短時間で消す。反対側が出ていれば消す。
    private func showDoubleTapSeekIndicator(direction: Int, totalSeconds: Double) {
        let indicator = direction > 0 ? seekIndicatorForwardView : seekIndicatorBackView
        let label = direction > 0 ? seekIndicatorForwardLabel : seekIndicatorBackLabel
        let other = direction > 0 ? seekIndicatorBackView : seekIndicatorForwardView
        other.layer.removeAllAnimations()
        other.alpha = 0
        label.text = "\(Int(totalSeconds.rounded()))秒"
        indicator.layer.removeAllAnimations()
        indicator.alpha = 1
        UIView.animate(withDuration: 0.25, delay: 0.55, options: [.beginFromCurrentState]) {
            indicator.alpha = 0
        }
    }

    /// 「2倍速」の表示を用意する (映像の上部中央の小さな囲み。
    /// 左上の「⌄」と右上の時計の間に出すため、どちらにも重ならない)。
    private func buildHoldSpeedIndicator() {
        holdSpeedIndicator.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        holdSpeedIndicator.layer.cornerRadius = 14
        holdSpeedIndicator.alpha = 0
        holdSpeedIndicator.isUserInteractionEnabled = false
        holdSpeedIndicator.translatesAutoresizingMaskIntoConstraints = false
        holdSpeedLabel.text = "2倍速"
        holdSpeedLabel.textColor = .white
        holdSpeedLabel.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        holdSpeedLabel.translatesAutoresizingMaskIntoConstraints = false
        holdSpeedIndicator.addSubview(holdSpeedLabel)
        videoContainer.addSubview(holdSpeedIndicator)
        NSLayoutConstraint.activate([
            holdSpeedIndicator.topAnchor.constraint(
                equalTo: videoContainer.topAnchor, constant: 12),
            holdSpeedIndicator.centerXAnchor.constraint(
                equalTo: videoContainer.centerXAnchor),
            holdSpeedLabel.leadingAnchor.constraint(
                equalTo: holdSpeedIndicator.leadingAnchor, constant: 12),
            holdSpeedLabel.trailingAnchor.constraint(
                equalTo: holdSpeedIndicator.trailingAnchor, constant: -12),
            holdSpeedLabel.topAnchor.constraint(
                equalTo: holdSpeedIndicator.topAnchor, constant: 6),
            holdSpeedLabel.bottomAnchor.constraint(
                equalTo: holdSpeedIndicator.bottomAnchor, constant: -6),
        ])
    }

    private func setHoldSpeedIndicatorVisible(_ visible: Bool) {
        UIView.animate(withDuration: 0.15) {
            self.holdSpeedIndicator.alpha = visible ? 1 : 0
        }
    }

    /// 小窓再生 (PiP) の最中かどうか (経路ごとに見て合わせる)。
    private var isAnyPiPActive: Bool {
        if pipController?.isPictureInPictureActive == true { return true }
#if canImport(VLCKit)
        if vlcPiPDrawable?.isActive == true { return true }
#endif
        return false
    }

    /// 映像の長押し。再生中だけ、押している間は2倍速にし、
    /// 離したら長押し前の速度へ戻す (YouTube と同じ形)。
    /// 一時的な速度なので、保存値は書き換えない。受けるか
    /// どうかの判定は gestureRecognizerShouldBegin で行う。
    @objc private func handleVideoLongPress(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            beginHoldSpeed()
        case .ended, .cancelled, .failed:
            endHoldSpeed()
        default:
            break
        }
    }

    private func beginHoldSpeed() {
        guard !holdSpeedActive, isCurrentlyPlaying() else { return }
        let savedRate = SettingsStore.shared.playbackRate
        // すでに2倍以上なら、押しても速度を下げない。
        guard savedRate < 2.0 else { return }
        rateBeforeHold = savedRate
        holdSpeedActive = true
        applyRateToEngines(2.0)
        setHoldSpeedIndicatorVisible(true)
    }

    /// 長押しの2倍速を終える。長押し前の速度へ戻し、表示を消す。
    private func endHoldSpeed() {
        guard holdSpeedActive else { return }
        holdSpeedActive = false
        setHoldSpeedIndicatorVisible(false)
        let restoreRate = rateBeforeHold ?? SettingsStore.shared.playbackRate
        rateBeforeHold = nil
        applyRateToEngines(restoreRate)
    }

    /// 2倍速の状態だけを片付ける (再生が止まったときなど、
    /// 速度を効かせ直す意味が無い場面用。速度は保存値が正で、
    /// 再開時は playAtCurrentRate が合わせる)。
    private func cancelHoldSpeed() {
        guard holdSpeedActive else { return }
        holdSpeedActive = false
        rateBeforeHold = nil
        setHoldSpeedIndicatorVisible(false)
    }

    /// 設定「スキップ送り / 戻し」の秒数だけ戻る。ボタンは無く、
    /// ロック画面などのリモート操作と、音声モードのパネルの
    /// ボタンから呼ばれる。
    @objc private func skipBack() {
        guard hasActiveEngine else { return }
        seek(to: currentPosition() - Double(SettingsStore.shared.skipSeconds))
        scheduleHideControls()
    }

    /// 設定「スキップ送り / 戻し」の秒数だけ進む。呼び元は
    /// skipBack と同じ。
    @objc private func skipForward() {
        guard hasActiveEngine else { return }
        seek(to: currentPosition() + Double(SettingsStore.shared.skipSeconds))
        scheduleHideControls()
    }

    @objc private func prevChapter() {
        guard hasActiveEngine else { return }
        let current = currentPosition()
        // 現在位置より手前にある一番近い境目へ。無ければ先頭へ。
        let target = program.chapterBoundaries.filter { $0 < current - 1.0 }.last ?? 0
        seek(to: target)
        scheduleHideControls()
    }

    @objc private func nextChapter() {
        guard hasActiveEngine else { return }
        let current = currentPosition()
        if let target = program.chapterBoundaries.first(where: { $0 > current + 0.5 }) {
            seek(to: target)
        }
        scheduleHideControls()
    }

    @objc private func scrubBegan() {
        isScrubbing = true
        wasPlayingBeforeScrub = isCurrentlyPlaying()
        pauseEngine()
        hideTimer?.invalidate()
        hideTimer = nil
        // 波形の帯はシーク操作中だけ出す。
        updateExcitementStripVisibility()
        // プレビューを出し、タイル画像がまだなら取りに行く (初回だけ)。
        showSeekPreview()
        ensureSpriteLoading()
    }

    @objc private func scrubChanged() {
        // バーの割合から目標を出す計算も、シークの物差しを使う
        // (時間軸がずれている間は既知の録画の長さが物差し)。
        let target = Double(seekSlider.value) * seekDurationSeconds
        timeCurrentText = TimeFormat.hms(target)
        refreshTimeDisplay()
        updateSeekPreview(target: target)
    }

    @objc private func scrubEnded() {
        isScrubbing = false
        updateExcitementStripVisibility()
        seekPreviewView.isHidden = true
        let target = Double(seekSlider.value) * seekDurationSeconds
        seek(to: target)
        if wasPlayingBeforeScrub {
            playAtCurrentRate()
#if canImport(VLCKit)
            // バーを動かすために一時的に止めていただけなので、飛び先で
            // 止まったままになってしまった場合は、スキップと同じく
            // 再開の対象にする。
            vlcResumeAfterSeek = true
#endif
            chaseUserPaused = false
        }
        scheduleHideControls()
    }

    // MARK: - シーク中のプレビュー

    /// 番組データにタイル情報があるかどうか。無い録画 (解析前・録画中など)
    /// ではプレビューの映像は出さず、時刻だけ出す。
    private var seekTileInfo: ThumbnailTileInfo? {
        guard let tile = program.recorded_video.thumbnail_info?.tile,
              tile.isUsableForTiles
        else { return nil }
        return tile
    }

    /// プレビューを出し、いまの指の位置で中身を合わせる。
    private func showSeekPreview() {
        seekPreviewView.isHidden = false
        // 横位置の計算に使う幅を先に確定させる。
        videoContainer.layoutIfNeeded()
        updateSeekPreview(target: Double(seekSlider.value) * effectiveDuration)
    }

    /// プレビューの時刻・横位置・映像を、指の位置に合わせて直す。
    /// 映像の切り出しはタイルが切り替わったときだけ (指の動きのたびには
    /// 行わない)。タイル画像が届いていなければ時刻だけ出す。
    private func updateSeekPreview(target: Double) {
        seekPreviewTimeLabel.text = TimeFormat.hms(target)
        // 横位置: つまみの中心に合わせ、映像の枠からはみ出さない範囲に収める。
        let track = seekSlider.trackRect(forBounds: seekSlider.bounds)
        let thumb = seekSlider.thumbRect(forBounds: seekSlider.bounds, trackRect: track, value: seekSlider.value)
        let thumbCenter = seekSlider.convert(CGPoint(x: thumb.midX, y: 0), to: videoContainer).x
        let halfWidth = videoContainer.bounds.width / 2
        if halfWidth > 0 {
            let limit = max(0, halfWidth - seekPreviewView.bounds.width / 2 - 4)
            seekPreviewCenterConstraint?.constant = min(max(thumbCenter - halfWidth, -limit), limit)
        }
        // 映像: 対象のタイルが前回と違えば切り出し直す。
        guard let tile = seekTileInfo, let sprite = spriteCGImage else {
            seekPreviewImageView.isHidden = true
            return
        }
        // タイル番号は安全な計算で求める (間隔が極端に小さい値でも
        // 整数への変換で落ちない)。位置が使えない値なら映像は出さない。
        guard let index = tile.tileIndex(at: target) else {
            seekPreviewImageView.image = nil
            seekPreviewImageView.isHidden = true
            return
        }
        if index != seekPreviewTileIndex {
            seekPreviewTileIndex = index
            if let rect = tile.cropRect(
                tileIndex: index, imageWidth: sprite.width, imageHeight: sprite.height),
               let cropped = sprite.cropping(to: rect) {
                seekPreviewImageView.image = UIImage(
                    cgImage: cropped, scale: spriteImage?.scale ?? 1, orientation: .up)
            } else {
                // 切り出せなかったら、前のタイルの映像が残らないよう消す。
                seekPreviewImageView.image = nil
            }
        }
        seekPreviewImageView.isHidden = seekPreviewImageView.image == nil
    }

    /// タイル画像を取りに行く (シークを始めたときに1回だけ)。
    /// 取得と読み解きは裏で行い、再生そのものは止めない。
    /// 届いた絵の寸法がタイル情報と合わない場合 (サーバーが既定の画像を
    /// 返した場合など) は、プレビューの映像は出さない。
    private func ensureSpriteLoading() {
        guard let tile = seekTileInfo, spriteLoadState == .idle else { return }
        spriteLoadState = .loading
        let videoID = program.id
        Task { [weak self] in
            guard let self else { return }
            guard let data = await APIClient.shared.fetchTiledThumbnail(videoID: videoID) else {
                self.spriteLoadState = .failed
                return
            }
            let image = await Task.detached(priority: .userInitiated) {
                UIImage(data: data)
            }.value
            guard let image, let cgImage = image.cgImage,
                  cgImage.width == tile.image_width, cgImage.height == tile.image_height
            else {
                self.spriteLoadState = .failed
                return
            }
            self.spriteImage = image
            self.spriteCGImage = cgImage
            self.spriteLoadState = .loaded
            self.seekPreviewTileIndex = -1
            // シークが続いていれば、その位置の映像をすぐ出す。
            if self.isScrubbing {
                self.updateSeekPreview(target: Double(self.seekSlider.value) * self.effectiveDuration)
            }
        }
    }

    private func switchQuality(_ newQuality: String) {
        guard newQuality != quality else { return }
        // 止めている間の切り替えで勝手に再開しないよう、作り直す前に
        // 再生の意図を控え、止めていた場合は作り直した後も止める。
        // 控えるのは再生部品の瞬間の状態ではなく意図の方にする
        // (作り直しの最中は再生部品の状態が揺れるため、瞬間の
        // 状態で決めると、再生中でも止め直されてしまうことが
        // ある。プレイヤーの再起動やセッション作り直しの復旧
        // など、他の作り直しでも同じ物差しを使っている)。
        let intentPlaying = playbackIntentPlaying
        let current = currentPosition()
        quality = newQuality
        // 画質が変わるとサーバー側のストリームが別物になるため、セッションも作り直す。
        sessionID = UUID().uuidString
        // 設定パネルを開いていれば、画質の表示も追いつかせる。
        refreshSettingsPanelRows()
        startPlayback(at: current.isFinite ? current : 0)
        if !intentPlaying {
            pauseEngine()
            updatePlayPauseIcon()
        }
    }

    // MARK: - 全画面 (再生画面の中の状態)

    /// 全画面ボタンの見た目を、全画面かどうかで切り替える
    /// (入るときは広げる矢印、戻すときは縮める矢印)。
    private func updateFullscreenEnterButton() {
        // 絵は本家の再生部品の全画面の絵で、入る・戻すとも同じ絵
        // (本家も絵は切り替えない)。状態の区別は案内の文で付ける。
        fullscreenEnterButton.setImage(
            UIImage.bundledTemplateIcon(named: "ic_dplayer_full", pointSize: 24,
                                        fallbackSystemName: isFullscreen
                                            ? "arrow.down.right.and.arrow.up.left"
                                            : "arrow.up.left.and.arrow.down.right"),
            for: .normal)
        fullscreenEnterButton.tintColor = .white
        fullscreenEnterButton.accessibilityLabel = isFullscreen ? "全画面を終了する" : "全画面にする"
    }

    @objc private func toggleFullscreen() {
        if isFullscreen {
            exitFullscreen()
        } else {
            enterFullscreen()
        }
    }

    /// 全画面のスワイプ。YouTube の実物に合わせ、指に付いて途中
    /// まで動き、境目を越えた時点で切り替わりが決まる形にする。
    /// 境目は2通りあり、引く距離 (48pt) を越えたときと、速い
    /// 弾き (550pt/秒以上で 12pt 以上引いたとき) のどちらでも
    /// 決まる (以前は距離 140pt だけで、実機で「難しすぎる」と
    /// 報告があったため判定を緩めた)。
    /// - 入る側 (通常表示で上へ引く): 映像の高さが指に付いて
    ///   広がる。境目を越えたら、その場で enterFullscreen へ
    ///   切り替える (回転は切り替え側の動きが引き受ける)。
    ///   境目未満で離したら、高さを元の値へ戻す。
    /// - 終える側 (全画面で下へ引く): 映像の入れ物が指に付いて
    ///   縮む。境目を越えたら、その場で exitFullscreen へ切り
    ///   替える。境目未満で離したら、縮みを元へ戻す。
    /// 入り方 (ボタン/スワイプ) によらず、状態の切り替えは
    /// enterFullscreen / exitFullscreen に一本化されているため、
    /// ボタンで入ってスワイプで戻る (その逆も) でずれない。
    @objc private func handleFullscreenSwipe(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        let velocity = gesture.velocity(in: view)
        switch gesture.state {
        case .began:
            fullscreenSwipeCommitted = false
            if !isFullscreen {
                fullscreenSwipeDriving = true
                fullscreenSwipeStartHeight = videoHeightConstraint?.constant
                    ?? view.bounds.width * 9 / 16
            }
        case .changed:
            guard !fullscreenSwipeCommitted else { return }
            if isFullscreen {
                let drag = max(translation.y, 0)
                if fullscreenSwipeShouldCommit(
                    translation: translation, velocity: velocity) {
                    fullscreenSwipeCommitted = true
                    // 縮みは短く元へ戻しつつ、切り替え (回転) 側の
                    // 動きへ渡す。
                    UIView.animate(withDuration: 0.2) {
                        self.videoContainer.transform = .identity
                    }
                    exitFullscreen()
                } else {
                    let scale = 1 - 0.5 * min(
                        drag / fullscreenSwipeShrinkDistance, 1)
                    videoContainer.transform = CGAffineTransform(
                        scaleX: scale, y: scale)
                }
            } else {
                let extra = max(-translation.y, 0)
                let maxHeight = view.bounds.height
                    - view.safeAreaInsets.top - view.safeAreaInsets.bottom
                videoHeightConstraint?.constant = min(
                    fullscreenSwipeStartHeight + extra, maxHeight)
                if fullscreenSwipeShouldCommit(
                    translation: translation, velocity: velocity) {
                    fullscreenSwipeCommitted = true
                    fullscreenSwipeDriving = false
                    enterFullscreen()
                }
            }
        case .ended, .cancelled:
            guard !fullscreenSwipeCommitted else { return }
            // 離した瞬間の速い弾きでも切り替える (ドラッグの途中で
            // 境目に届かなかった弾きの受け口)。システムに取り消
            // されたとき (.cancelled) は切り替えない。
            if gesture.state == .ended,
               fullscreenSwipeShouldCommit(
                translation: translation, velocity: velocity) {
                fullscreenSwipeCommitted = true
                if isFullscreen {
                    UIView.animate(withDuration: 0.2) {
                        self.videoContainer.transform = .identity
                    }
                    exitFullscreen()
                } else {
                    fullscreenSwipeDriving = false
                    enterFullscreen()
                }
                return
            }
            if isFullscreen {
                UIView.animate(withDuration: 0.25) {
                    self.videoContainer.transform = .identity
                }
            } else if fullscreenSwipeDriving {
                let startHeight = fullscreenSwipeStartHeight
                UIView.animate(withDuration: 0.25, animations: {
                    self.videoHeightConstraint?.constant = startHeight
                    self.view.layoutIfNeeded()
                }) { _ in
                    self.fullscreenSwipeDriving = false
                }
            }
        default:
            break
        }
    }

    /// 全画面のスワイプで切り替わりが決まったかどうか。引く距離
    /// が境目を越えたときと、その向きへの速い弾き (距離は最小限
    /// 以上、速さは十分、横の成分より縦がはっきり勝つ) の
    /// どちらでも決まる。向きは全画面かどうかで決まる (入る側は
    /// 上、終える側は下)。
    private func fullscreenSwipeShouldCommit(
        translation: CGPoint, velocity: CGPoint
    ) -> Bool {
        let drag = isFullscreen
            ? max(translation.y, 0) : max(-translation.y, 0)
        if drag >= fullscreenSwipeThreshold { return true }
        let directionalVelocity = isFullscreen ? velocity.y : -velocity.y
        return drag >= fullscreenSwipeFlickMinDistance
            && directionalVelocity >= fullscreenSwipeFlickVelocity
            && abs(velocity.y) > abs(velocity.x) * 1.5
    }

    /// 全画面へ移る。別の画面へは移らず、この画面のまま、映像の
    /// 入れ物を画面いっぱいに広げ、情報欄などを隠し、横向きを要求
    /// する。映像の枠も、コメント・字幕・波形の重ね物も、置き場所を
    /// 変えないため、再生は途切れず、付け替えで操作が固まることも
    /// ない。画質やプロファイルの切り替えで再生の仕組みが替わっても、
    /// 描き先は同じ枠のままなので、そのまま全画面で作り直せる。
    private func enterFullscreen() {
        guard !isFullscreen else { return }
        isFullscreen = true
        // ナビゲーションバーは、この画面の間は常時隠している
        // (viewWillAppear / viewWillDisappear で出し入れする)。
        // パネルが開いていたら閉じる (全画面では情報欄は出さない。
        // パネル類は入れ物の中にあるため、隠す対象は情報欄の
        // スクロールだけ)。
        closePanelIfNeeded()
        scrollView.isHidden = true
        videoContainerTopConstraint?.isActive = false
        videoHeightConstraint?.isActive = false
        NSLayoutConstraint.activate(videoContainerFullscreenConstraints)
        fsTopGradient.isHidden = false
        fsTopBar.isHidden = false
        // 全画面では左上は上部帯の終了ボタンが使うため、「⌄」は隠す。
        minimizeOverlayButton.isHidden = true
        refreshControlsHeight()
        // シークバーは全画面の置き方 (ボタンの列より上) へ。
        applySeekBarPlacement()
        // 設定パネルが開いていれば、全画面の置き方 (映像への重ね) へ
        // 切り替える。波形の帯の出し分けも全画面の条件で見直す。
        applySettingsPanelPlacement()
        // 音声モードのパネルは全画面では隠す (開閉の状態は保ち、
        // 全画面を終えたら出し直す)。
        applyAudioPanelPlacement(animated: false)
        updateExcitementStripVisibility()
        updateFullscreenEnterButton()
        setControlsVisible(true)
        scheduleHideControls()
        setNeedsStatusBarAppearanceUpdate()
        // 横向きへの回転を明示的に促す (iOS 16 以降の作法)。
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
        }
        view.setNeedsLayout()
    }

    /// 全画面を終え、通常の並びへ戻す。向きは、端末の向きへ戻す
    /// 要求を出す (入るときの横向きへの要求は、戻す要求を出さないと
    /// 残り続けるため)。
    @objc private func exitFullscreen() {
        guard isFullscreen else { return }
        isFullscreen = false
        // ナビゲーションバーは引き続き隠したまま (この画面の間は
        // 常時隠す。戻すのは viewWillDisappear)。
        // 情報欄は常に出す (パネル類はシートの中にある)。
        scrollView.isHidden = false
        NSLayoutConstraint.deactivate(videoContainerFullscreenConstraints)
        videoContainerTopConstraint?.isActive = true
        videoHeightConstraint?.isActive = true
        fsTopGradient.isHidden = true
        fsTopBar.isHidden = true
        // 「⌄」は通常の並びに戻ったら出し直す。
        refreshMinimizeOverlayButton()
        refreshControlsHeight()
        // シークバーは通常の置き方 (映像の下の縁) へ戻す。
        applySeekBarPlacement()
        // 設定パネルが開いていれば、通常画面の置き方 (縦向きでは
        // 下寄せ、横向きでは映像の下へ固定) へ戻す。波形の帯の
        // 出し分けも通常画面の条件で見直す。
        applySettingsPanelPlacement()
        // 音声モードのパネルが開いていれば出し直す。
        applyAudioPanelPlacement(animated: false)
        updateExcitementStripVisibility()
        updateFullscreenEnterButton()
        setNeedsStatusBarAppearanceUpdate()
        restoreOrientationAfterFullscreen()
        view.setNeedsLayout()
    }

    /// 操作帯の高さを決め直す。帯は本家 (DPlayer) と同じく
    /// 50pt + 下の余白 6pt の 56pt。グラデーションは、帯に
    /// シークバーの分 (24pt) を足した高さまで覆う (縦向きでは
    /// 帯の下にシークバー、全画面では帯の上にシークバーが来る
    /// ため、どちらの置き方でも合計は同じ)。
    private func refreshControlsHeight() {
        let height: CGFloat = 56
        controlsHeightConstraint?.constant = height
        gradientHeightConstraint?.constant = height + 24
    }

    /// シークバーと操作帯の置き場所を、画面の形に合わせて
    /// 入れ替える (本家の組み方)。縦向き・全画面でないときは、
    /// シークバーが映像の下の縁に幅いっぱいで重なり、操作帯は
    /// その上に来る。全画面では、操作帯が一番下に来て、シーク
    /// バーはボタンの列より上 (底から 54pt) に、左右 18pt 内側へ
    /// 寄せて来る。シーク中のプレビューも、シークバーの上に来る
    /// よう下端の付け先を入れ替える。盛り上がりの帯はシークバー
    /// の入れ物の上端と左右に付いているため、どちらの置き方でも
    /// シークバーに付いてくる。プレビューの横位置はつまみの位置
    /// から計算するため、そのまま付いてくる。
    private func applySeekBarPlacement() {
        if isFullscreen {
            seekBarBottomDockedConstraint?.isActive = false
            seekBarLeadingDockedConstraint?.isActive = false
            seekBarTrailingDockedConstraint?.isActive = false
            controlsBottomDockedConstraint?.isActive = false
            seekPreviewBottomDockedConstraint?.isActive = false
            seekBarBottomFullscreenConstraint?.isActive = true
            seekBarLeadingFullscreenConstraint?.isActive = true
            seekBarTrailingFullscreenConstraint?.isActive = true
            controlsBottomFullscreenConstraint?.isActive = true
            seekPreviewBottomFullscreenConstraint?.isActive = true
        } else {
            seekBarBottomFullscreenConstraint?.isActive = false
            seekBarLeadingFullscreenConstraint?.isActive = false
            seekBarTrailingFullscreenConstraint?.isActive = false
            controlsBottomFullscreenConstraint?.isActive = false
            seekPreviewBottomFullscreenConstraint?.isActive = false
            seekBarBottomDockedConstraint?.isActive = true
            seekBarLeadingDockedConstraint?.isActive = true
            seekBarTrailingDockedConstraint?.isActive = true
            controlsBottomDockedConstraint?.isActive = true
            seekPreviewBottomDockedConstraint?.isActive = true
        }
    }

    // MARK: - 小窓再生 (PiP)

    /// 小窓再生の受け口を用意する。標準の再生部品の映像の層が
    /// できたときに呼ぶ。対応していない端末では用意しない。
    /// 小窓再生はボタンではなく出入りが自動 (アプリを閉じたら
    /// 小窓、戻ったら画面内) のため、自動開始も有効にしておく。
    /// 音声のみの間は自動開始を止める (映像の無い小窓が出て
    /// しまわないように)。
    private func setupPictureInPictureIfPossible(layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = !audioOnly
        pipController = controller
    }

    /// 小窓再生の最中にアプリへ戻ってきて、この画面が見えている
    /// ときは、小窓を終えて映像を画面の中へ戻す (YouTube と同じ
    /// 出入りの形。位置と再生・停止の状態はそのまま保たれる)。
    /// 別の画面が出ているときや、画面を離れたまま小窓再生が
    /// 続いているときは、小窓のままにする。
    private func restorePiPToInlineIfNeeded() {
        guard view.window != nil,
              navigationController?.topViewController === self
                || miniPlayerIsMiniAppearance else { return }
#if canImport(VLCKit)
        if vlcPlayer != nil, let vlcPiPDrawable,
           vlcPiPDrawable.isActive || vlcPiPDrawable.isPending {
            // 終わりの知らせ側で、再生が止まったままにならない
            // ようにする既存の処理がそのまま働く。
            vlcPiPDrawable.stop()
            return
        }
#endif
        if let pipController, pipController.isPictureInPictureActive {
            // 戻す操作の受け口は呼ばれない終わり方だが、再生は
            // そのまま画面の中で続く (止まることはない)。
            pipController.stopPictureInPicture()
        }
    }

    /// 小窓再生の最中に離れたまま残っている録画再生画面があれば
    /// 片付ける (別の再生画面が再生を始めるときに呼ぶ。
    /// 2つの再生を重ねないため)。
    static func cleanupRetainedForPiP() {
        guard let retained = retainedForPiP else { return }
        retainedForPiP = nil
        retained.leftScreenDuringPiP = false
        retained.stopPlayback()
    }

    /// VLCKit 経路の小窓再生から画面へ戻すときの処理。
    /// 標準の再生部品の経路の戻す受け口と同じ考え方で、画面が
    /// そのまま残っていればそのまま戻し、最中に離れて画面の
    /// 積み重ねから外れていた場合は、表示中のタブへこの画面を
    /// 押し込んでから戻す。戻せたら、離れた扱いの印と保持の
    /// 控えを消す (再生はそのまま続く)。
    private func restoreFromVLCPiP() {
        if let navigation = navigationController, view.window != nil {
            if navigation.topViewController !== self {
                navigation.popToViewController(self, animated: false)
            }
            leftScreenDuringPiP = false
            Self.retainedForPiP = nil
            return
        }
        guard let navigation = topNavigationControllerForPiPRestore() else { return }
        leftScreenDuringPiP = false
        Self.retainedForPiP = nil
        navigation.pushViewController(self, animated: false)
    }

    /// 小窓から画面へ戻すときに、この画面を押し込む先。
    /// 表示中のタブの画面の積み重ねを使う。
    private func topNavigationControllerForPiPRestore() -> UINavigationController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        guard let root = window?.rootViewController else { return nil }
        if let tabBar = root as? MainTabBarController {
            return tabBar.selectedTabViewController
        }
        if let navigation = root as? UINavigationController {
            return navigation
        }
        return root.navigationController
    }

    /// 音声のみ: 映像だけを隠し、最小画質に切り替えて通信量を抑える。切ると元の画質に戻す。
    /// 操作帯は映像の上に重なっているため、隠すのは映像の描画だけにする
    /// (帯ごと隠すと、止める操作もできなくなる)。
    /// VLCKit 経路では、画質切り替えで作り直すときに映像なし (:no-video) で
    /// つなぎ直すので、描画自体が出ない (生放送の音声のみと同じ)。
    @objc private func toggleAudioOnly() {
        audioOnly.toggle()
        playerLayer?.isHidden = audioOnly
        if audioOnly {
            qualityBeforeAudioOnly = quality
            switchQuality(SettingsStore.audioOnlyQuality)
        } else {
            switchQuality(qualityBeforeAudioOnly
                ?? SettingsStore.shared.streamingQuality(media: .video, profile: profile))
            qualityBeforeAudioOnly = nil
        }
        // 音声のみの間はコメントを流さず、戻したら再開する。
        applyCommentDisplayState()
        // 字幕も同じく、音声のみの間は出さず、戻したら再開する。
        applyCaptionDisplayState()
        // 小窓再生は映像を出す仕組みのため、音声のみの間は
        // 自動開始を止める (映像の無い小窓が出てしまわないように)。
        pipController?.canStartPictureInPictureAutomaticallyFromInline = !audioOnly
        // 音声モードのパネルの出し分けも合わせる (見た目だけの
        // 切り替えで、再生はそのまま続く)。
        updateAudioModeVisibility()
    }
}

// MARK: - 小窓再生の受け口

extension PlayerViewController: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        pipInProgress = true
    }

    func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        pipInProgress = false
        // 小窓再生の最中に画面を離れていて、画面へ戻る形で終わら
        // なかった場合は、遅らせていた後片付けをここで行う
        // (位置の報告やセッションの終了は、この時点の位置で行う)。
        // 画面へ戻っていた場合は、戻す側で印を消してあるため
        // ここでは何もしない。
        if leftScreenDuringPiP {
            leftScreenDuringPiP = false
            Self.retainedForPiP = nil
            stopPlayback()
        }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        pipInProgress = false
        messageLabel.text = "小窓再生を開始できませんでした。"
    }

    /// 小窓から画面へ戻す操作があったときの受け口。
    /// 画面がそのまま残っていればそのまま戻し、最中に離れて
    /// 画面の積み重ねから外れていた場合は、表示中のタブへ
    /// この画面を押し込んでから戻す。戻せたら、離れた扱いの
    /// 印を消し、保持の控えも外す (再生はそのまま続く)。
    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        if let navigation = navigationController, view.window != nil {
            // 別の画面に覆われていたら、この画面まで戻してから知らせる。
            if navigation.topViewController !== self {
                navigation.popToViewController(self, animated: false)
            }
            completionHandler(true)
            return
        }
        guard let navigation = topNavigationControllerForPiPRestore() else {
            completionHandler(false)
            return
        }
        // 戻す先で別の再生画面が再生していたら、そちらを片付けて
        // から戻す (2つの再生を重ねないため)。
        if let top = navigation.topViewController as? PlayerViewController, top !== self {
            top.stopPlayback()
        }
        didLeaveScreen = false
        leftScreenDuringPiP = false
        Self.retainedForPiP = nil
        navigation.pushViewController(self, animated: false)
        completionHandler(true)
    }
}

#if canImport(VLCKit)
// MARK: - 割り込み・出口の変更 (VLC 経路)

extension PlayerViewController: PlaybackInterruptionHandling {
    /// イヤホンを抜くなどで音の出口の機器が外れたら、再生を
    /// 止める (スピーカーから急に音が出てしまわないように)。
    /// 止める経路は通常の一時停止と同じにし、ボタンの表示も
    /// 合わせる。
    func playbackRouteDeviceBecameUnavailable() {
        guard vlcPlayer != nil, isCurrentlyPlaying() else { return }
        pauseEngine()
        updatePlayPauseIcon()
    }

    /// 割り込み (通話など) が始まったら、再生中だった場合だけ
    /// 止めておく。割り込みが終わったときの再開の判定のために、
    /// 再生中だったかを控える。
    func playbackInterruptionBegan() {
        vlcInterruptedWhilePlaying = vlcPlayer != nil && isCurrentlyPlaying()
        if vlcInterruptedWhilePlaying {
            pauseEngine()
            updatePlayPauseIcon()
        }
    }

    /// 割り込みが終わったら、割り込みの前に再生していて、OS が
    /// 再開を勧めている場合だけ再生に戻す (再開の経路の中で、
    /// 音の仕組みも有効化し直される)。それ以外は止めたままに
    /// する。表示は一時停止の時点で実際の状態と合っている。
    func playbackInterruptionEnded(shouldResume: Bool) {
        let resume = vlcInterruptedWhilePlaying && shouldResume
        vlcInterruptedWhilePlaying = false
        if resume {
            playAtCurrentRate()
        }
    }
}

/// VLCKit の知らせの受け口 (プレイヤーごとに1つ作る)。
/// VLCKit 4 の知らせには送り主が付いてこないため、受け口が自分の
/// プレイヤーを控えておき、知らせと一緒に画面側へ渡す。画面側は
/// 今のプレイヤーと照合してから扱うため、古いプレイヤーの遅れた
/// 知らせが新しい再生に当たらなくなる。delegate は弱い参照のため、
/// 画面側がこの受け口を保持する。
/// 知らせは再生部品の鍵を持ったまま呼ばれるため、受け口の中では
/// 再生部品への問い合わせはせず、メイン側へ渡すだけにする。
private final class VLCStateRelay: NSObject, VLCMediaPlayerDelegate {
    weak var player: VLCMediaPlayer?
    private let onState: (VLCMediaPlayer, VLCMediaPlayerState) -> Void
    private let onBuffering: ((VLCMediaPlayer, Float) -> Void)?

    init(player: VLCMediaPlayer,
         onState: @escaping (VLCMediaPlayer, VLCMediaPlayerState) -> Void,
         onBuffering: ((VLCMediaPlayer, Float) -> Void)? = nil) {
        self.player = player
        self.onState = onState
        self.onBuffering = onBuffering
    }

    func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        guard let player else { return }
        let onState = self.onState
        DispatchQueue.main.async { onState(player, newState) }
    }

    func mediaPlayerBufferingChanged(_ progress: Float) {
        guard let player, let onBuffering else { return }
        DispatchQueue.main.async { onBuffering(player, progress) }
    }
}

extension PlayerViewController {
    /// VLC 側の状態変化に、画面内のボタンとロック画面の表示を追随させる
    /// (生放送と同じ作り)。再生が始まった合図では、開始位置の指定が
    /// 効いていなかった場合の受け皿の移動と、画質の切り替え完了時点の
    /// 書き戻しも行う (AVPlayer 経路の再生状態の観測にあたる)。
    /// 知らせは受け口 (VLCStateRelay) 経由で届き、送り主が今の
    /// プレイヤーであることは受け口側で照合済み。ここはメイン側で
    /// 呼ばれる。
    /// 「再生が途中で止まりました。」の表示を予約する。
    /// 途中で止まった知らせが届いた時点ではまだ出さず、少し
    /// (2秒) 待って、その間に再生が戻らなければ出す。小窓再生
    /// の開始・終了・復帰で描き先が切り替わるときの一時的な
    /// 止まりでは、待つ間に再生が戻るため表示は出ない。
    private func scheduleMidStopNotice() {
        midStopNoticeWorkItem?.cancel()
        guard let player = vlcPlayer else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.midStopNoticeWorkItem = nil
            // 予約したときと同じプレイヤーのままで、画面を離れて
            // おらず、再生が戻っていない場合だけ表示する。
            guard self.vlcPlayer === player, !self.didLeaveScreen,
                  !self.isCurrentlyPlaying() else { return }
            self.messageLabel.text = "再生が途中で止まりました。"
        }
        midStopNoticeWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: workItem)
    }

    /// 「再生が途中で止まりました。」の表示の予約を取り消す。
    private func cancelMidStopNotice() {
        midStopNoticeWorkItem?.cancel()
        midStopNoticeWorkItem = nil
    }

    /// 開始に失敗した VLC 再生を、位置を引き継いで作り直す
    /// (再生が一度も始まっていないのに止まった場合の受け皿)。
    /// 引き継ぐ位置は、再生が始まった合図での移動の優先順位と
    /// 同じく、利用者が指定した移動先、開始位置の補正 (サーバーで
    /// 確定した続き位置)、開始位置の控えの順で決める。セッションも
    /// 作り直す (切れたセッションの作り直しと同じ扱い)。止めて
    /// いた場合は、作り直した後も止めたままにする。
    private func rebuildVLCPlaybackAfterStartFailure() {
        // 診断の記録: 作り直しの発生を残す。
        PlaybackDiagnostics.shared.log("rebuild", "reason=startFailure")
        let intentPlaying = playbackIntentPlaying
        let position = pendingPreStartSeek ?? vlcPendingStartCorrection
            ?? vlcPendingStartPosition ?? currentPosition()
        pendingPreStartSeek = nil
        // 古いセッション向けの合図は止める (新しい開始の締めで、
        // 新しいセッション向けに仕掛け直される)。
        stopKeepAlive()
        sessionID = UUID().uuidString
        // 前の失敗表示は消し、開始側の読み込み表示に任せる。
        messageLabel.text = nil
        startPlayback(at: position.isFinite ? position : 0, isSessionRecovery: true)
        if !intentPlaying {
            pauseEngine()
            updatePlayPauseIcon()
        }
    }

    /// 止まった状態の VLC 再生を、位置を引き継いで作り直す
    /// (利用者の再生操作で、止まった部品を開き直す場合の受け皿。
    /// 入口は resumeByUserPlayAction)。
    /// セッションも作り直す (切れたセッションの作り直しと同じ
    /// 扱い)。引き継ぐ位置は今の位置だが、末尾まで再生し終わった
    /// 後の止まりでは先頭から始める (止まった部品への play() が
    /// 先頭から開き直す動きに合わせる)。
    /// この経路は再生を始める操作から来るため、作り直した後は
    /// 再生が始まる (止めたままにはしない)。
    private func rebuildStoppedVLCPlayback() {
        // 診断の記録: 作り直しの発生を残す。
        PlaybackDiagnostics.shared.log("rebuild", "reason=userPlayOnStopped")
        let position = currentPosition()
        let duration = effectiveDuration
        let target = (duration.isFinite && duration > 0 && position >= duration - 5)
            ? 0 : position
        pendingPreStartSeek = nil
        // 古いセッション向けの合図は止める (新しい開始の締めで、
        // 新しいセッション向けに仕掛け直される)。
        stopKeepAlive()
        sessionID = UUID().uuidString
        // 前の失敗表示は消し、開始側の読み込み表示に任せる。
        messageLabel.text = nil
        cancelMidStopNotice()
        startPlayback(at: target.isFinite ? target : 0, isSessionRecovery: true)
    }

    /// 診断の記録用: 状態の知らせの名前。
    private static func vlcStateName(_ state: VLCMediaPlayerState) -> String {
        switch state {
        case .nothingSpecial: return "nothingSpecial"
        case .opening: return "opening"
        case .playing: return "playing"
        case .paused: return "paused"
        case .stopped: return "stopped"
        case .stopping: return "stopping"
        case .error: return "error"
        default: return "other(\(state.rawValue))"
        }
    }

    private func handleVLCStateChanged(_ newState: VLCMediaPlayerState) {
        // 診断の記録: 状態の移り変わりを残す。
        PlaybackDiagnostics.shared.log("state", Self.vlcStateName(newState))
        // VLC の経路では、映像を再生している間は画面が自動で
        // 消えないようにする (一時停止・終了・音声のみの間は戻す)。
        PlaybackAudioSession.shared.setVLCPlaybackKeepsScreenOn(
            (newState == .playing || newState == .opening) && !audioOnly)
        // 小窓再生の窓側へ、再生の状態が変わったことを知らせ
        // 直す (窓側の表示が今の状態に追いつくように)。
        vlcPiPDrawable?.invalidatePlaybackState()
        if newState == .playing {
            vlcDidStartPlaying = true
            playbackDidStart = true
            // 再生が実際に始まった合図で、消去タイマーを必ず
            // 仕掛ける (AVPlayer 経路の再生状態の観測と同じ。
            // シークの最中に再生判定が落ちて仕掛け直しに失敗
            // しても、再生へ戻ったこの合図で仕掛け直される)。
            scheduleHideControls()
            vlcResumeAfterSeek = false
            vlcStartWatchdog?.invalidate()
            vlcStartWatchdog = nil
            // 見張りが先に失敗を表示していた場合は、始まったので消す。
            if messageLabel.text == "再生を開始できませんでした。" {
                messageLabel.text = nil
            }
            // 「途中で止まった」表示の予約は、再生が戻ったので
            // 取り消す。出ていた場合も、戻った以上は消す。
            cancelMidStopNotice()
            if messageLabel.text == "再生が途中で止まりました。" {
                messageLabel.text = nil
            }
            // 準備が終わった時点の移動は、どれか一方にまとめる
            // (全部効かせると何度も飛んで見えるため)。優先順位は、
            // 再生が始まる前に利用者が指定した移動先、保留していた
            // 開始位置の補正 (サーバーで確定した続き位置)、仮の
            // 開始位置の受け皿の順。
            if let pendingSeek = pendingPreStartSeek {
                pendingPreStartSeek = nil
                vlcPendingStartCorrection = nil
                vlcPendingStartPosition = nil
                seek(to: pendingSeek)
            } else if let correction = vlcPendingStartCorrection {
                vlcPendingStartCorrection = nil
                vlcPendingStartPosition = nil
                // 保留の間に利用者が自分で位置を動かしていたら、
                // その位置を優先して移らない。
                if !userSeekedSinceStart {
                    seek(to: correction)
                }
            }
            // 開始位置の受け皿 (vlcPendingStartPosition) はここでは
            // 扱わない。この合図の時点では再生部品の位置がまだ空
            // (0) のため、比べるとほぼ毎回「効いていない」ことに
            // なって移り直してしまう。位置が読めるようになった
            // 最初の時刻の更新で比べる (進み具合の更新側)。
            if let pending = pendingQualityWriteBack,
               pending == quality {
                SettingsStore.shared.setStreamingQuality(pending, media: .video, profile: profile)
                pendingQualityWriteBack = nil
            }
        } else if newState == .paused {
            // 移動 (シーク) の直前に再生していたのに、移動先で
            // 止まったままになってしまった場合は、再生を再開する。
            // 利用者が自分で止めたときは印が消えているため、
            // ここには入らない。
            if vlcResumeAfterSeek, playbackIntentPlaying,
               !didLeaveScreen {
                vlcResumeAfterSeek = false
                playAtCurrentRate()
            }
        } else if newState == .stopped {
            vlcResumeAfterSeek = false
            vlcSeekWatchTarget = nil
            vlcSeekWatchStartedAt = nil
            // VLCKit 4 には「最後まで再生した」という状態が無い。
            // 最後まで再生したときも、途中で流れが切れたときも、
            // 同じ「止まった」になる (切れた場合はエラーを経由しない
            // こともある) ため、こちらで意味を分ける。
            // なお、画面側が止める場合は先に delegate を外して
            // あるため、その知らせはここへは来ない。
            if vlcSawError {
                // エラーの後に届いた止まり。失敗の表示はエラーの
                // 側で済んでいるため、終わりとしては扱わない
                // (履歴の保存や次の話への移動を走らせない)。
            } else if chaseFollowActive {
                // 追いかけ再生中は、一瞬の詰まりでも止まりが届く。
                // 即「終わり」にはせず、録画の状態を取り直して
                // から決める。利用者が止めている間は作り直さない
                // (セッションの維持の側の復旧に任せる)。
                if playbackIntentPlaying {
                    let generation = playbackGeneration
                    let videoID = program.id
                    Task { [weak self] in
                        guard let self else { return }
                        let latest = await APIClient.shared.fetchVideo(videoID: videoID)
                        guard !self.didLeaveScreen,
                              self.playbackGeneration == generation,
                              self.chaseFollowActive else { return }
                        if let latest, !latest.isRecording {
                            // 録画が終わっていたなら、通常の終わりの
                            // 扱いへ進む。
                            self.handleRecordingFinished()
                            self.handlePlaybackEnded()
                        } else {
                            // まだ録画中 (取り直せなかった場合も含む)
                            // は、切れたセッションとして作り直す。
                            self.rebuildDeadSession()
                        }
                    }
                }
            } else if !vlcDidStartPlaying, !vlcSawTimeUpdate {
                // 再生が一度も始まっていない止まりは、再生の終了
                // ではなく開始の失敗として扱う。再生部品が、開く
                // ときの確認 (末尾の分割ファイルを取りに行く動き)
                // のまま再生を始めずに止まることがあり、その場合
                // はどの分岐にも入らず、真っ黒なまま無言になって
                // いた。再生部品を作り直して1回だけ自動でやり直す
                // (止まった部品へ再生を押し直すと、壊れたままの
                // 部品の使い回しになってしまうため)。
                // 利用者が止めている間は、始まらないのが正常な
                // ため対象にしない。
                if playbackIntentPlaying, !didLeaveScreen {
                    // 診断の記録: 開始前に止まったことと、作り直し
                    // を試したかどうかを残す。
                    PlaybackDiagnostics.shared.log(
                        "stoppedBeforeStart",
                        "retried=\(vlcStartFailureRetried ? "yes" : "no")")
                    if !vlcStartFailureRetried {
                        vlcStartFailureRetried = true
                        rebuildVLCPlaybackAfterStartFailure()
                    } else {
                        // 作り直しても始まらなかった場合は、開始の
                        // 失敗として知らせる (真っ黒のまま無言に
                        // しない)。開始の見張りと同じ文面。
                        messageLabel.text = "再生を開始できませんでした。"
                    }
                }
            } else if currentPosition() >= effectiveDuration - 5 {
                // 末尾付近での止まりは、最後まで再生したものとして
                // 扱う (物差しは 3系のときと同じ)。
                handlePlaybackEnded()
            } else if vlcDidStartPlaying, !didLeaveScreen {
                // 途中で流れが切れた止まり。ただし、小窓再生の
                // 開始・終了・復帰で描き先が切り替わるときにも
                // 一時的に止まりの知らせが届き、すぐ再生が戻る
                // ことがある。すぐには出さず、少し待っても再生
                // が戻らなければ表示する (真っ黒のまま無言に
                // しないための表示を、誤って出し続けないため)。
                scheduleMidStopNotice()
            }
        } else if newState == .error {
            vlcResumeAfterSeek = false
            vlcSawError = true
            vlcSeekWatchTarget = nil
            vlcSeekWatchStartedAt = nil
            // 失敗の表示は、開始前と開始後で分ける。開始前は開始の
            // 失敗として、開始後は途中で止まったこととして知らせる
            // (真っ黒のまま無言にしない)。
            vlcStartWatchdog?.invalidate()
            vlcStartWatchdog = nil
            if !vlcDidStartPlaying {
                messageLabel.text = "再生を開始できませんでした。"
            } else if !didLeaveScreen {
                messageLabel.text = "再生中にエラーが発生し、再生が止まりました。"
            }
        }
        updatePlayPauseIcon()
        updateNowPlaying()
    }
}
#endif

// MARK: - 字幕データの受け取り (通常画質)

extension PlayerViewController: AVPlayerItemMetadataOutputPushDelegate {
    /// AVPlayer から時刻つきデータが届いたときに呼ばれる (メイン側で受ける)。
    /// 配信の字幕データは ID3 の PRIV フレームで届き、再生部品が渡す値は
    /// 宛先名を含まない「字幕の中身」そのもの (識別子は id3/PRIV) という
    /// 届き方を実機で確認済み (2026-11-23、版0.41 で受信34件すべて一致)。
    /// 包みの位置は、届いた組の開始時刻をそのまま使う。
    /// 取り出した包みは字幕の本体へ渡し、その場で表示にも反映する。
    func metadataOutput(_ output: AVPlayerItemMetadataOutput,
                        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        guard captionMetadataOutput != nil, !groups.isEmpty else { return }
        var ingested = false
        for group in groups {
            let start = group.timeRange.start.seconds
            let position = start.isFinite ? start : currentPosition()
            for item in group.items {
                if let payload = captionPayload(from: item) {
                    captionEngine.ingest(position: position, payload: payload)
                    ingested = true
                }
            }
        }
        if ingested {
            refreshCaptions()
        }
    }

    /// 受け取った項目から、字幕の中身を取り出す。
    /// 値は中身そのものが入っている形が実機で確定しているが、
    /// 宛先名が付いた形で届く場合に備え、先頭の宛先名は取り除く。
    /// 中身の形 (先頭 0x80/0x81 + 0xFF 0xF0) に合わないものは、
    /// 字幕ではないとして捨てる。
    private func captionPayload(from item: AVMetadataItem) -> Data? {
        guard let bytes = metadataItemBytes(item) else { return nil }
        var payload = bytes
        var ownerPrefix = Data()
        ownerPrefix.append(contentsOf: "aribb24.js".utf8)
        ownerPrefix.append(0)
        if payload.starts(with: ownerPrefix) {
            payload = Data(payload.dropFirst(ownerPrefix.count))
        }
        guard payload.count >= 3 else { return nil }
        let head = [UInt8](payload.prefix(3))
        guard (head[0] == 0x80 || head[0] == 0x81), head[1] == 0xFF, head[2] == 0xF0 else {
            return nil
        }
        return payload
    }

    /// 受け取った項目からバイト列を取り出す。
    /// データ値があればそれを、無ければ値そのもの (データとして入っている
    /// 場合) や文字列値を使う。
    private func metadataItemBytes(_ item: AVMetadataItem) -> Data? {
        if let dataValue = item.dataValue {
            return dataValue
        }
        if let valueData = item.value as? NSData {
            return valueData as Data
        }
        if let stringValue = item.stringValue {
            return stringValue.data(using: .utf8)
        }
        return nil
    }
}

// MARK: - コメント一覧の表の受け口

extension PlayerViewController: UITableViewDataSource, UITableViewDelegate {

    /// シリーズタブの先頭に、シリーズの詳細への入口の行を出すかどうか。
    /// 話の一覧が出ているとき (取得できて、録画が1件以上あるとき) だけ出す。
    private var showsSeriesDetailLink: Bool {
        seriesLoadState == .loaded && !seriesPrograms.isEmpty && seriesTabSeriesID != nil
    }

    /// シリーズタブの行番号から、話の並びの位置へ直す (入口の行の分を引く)。
    private func seriesEpisodeIndex(forRow row: Int) -> Int {
        row - (showsSeriesDetailLink ? 1 : 0)
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        if tableView === upNextTableView {
            return upNextSections.count
        }
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if tableView === upNextTableView {
            guard upNextSections.indices.contains(section) else { return 0 }
            return upNextSections[section].programs.count
        }
        if tableView === seriesTableView {
            return seriesPrograms.count + (showsSeriesDetailLink ? 1 : 0)
        }
        return jikkyoComments.count
    }

    /// 「次に観る」の区切りの見出し (シリーズ名／未視聴の最近の録画)。
    /// 他の表には見出しは無いので nil を返す。
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard tableView === upNextTableView,
              upNextSections.indices.contains(section) else { return nil }
        let headerView = UIView()
        headerView.backgroundColor = AppPalette.background
        let label = UILabel()
        label.text = upNextSections[section].title
        label.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = AppPalette.metaText
        label.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(label)
        NSLayoutConstraint.activate([
            // 表を左右に8広げてある分、文字は8内側から始める。
            // これで小見出しの左端が、見出し・パネルの入り口カードと
            // 同じ位置 (情報エリアの標準の左右16) にそろう。
            label.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
        ])
        return headerView
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard tableView === upNextTableView else { return 0 }
        return 30
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if tableView === upNextTableView {
            // 「次に観る」の行は、録画一覧と同じカードで出す
            // (シリーズタブの行と同じ組み立て)。
            guard upNextSections.indices.contains(indexPath.section) else {
                return UITableViewCell()
            }
            let section = upNextSections[indexPath.section]
            guard section.programs.indices.contains(indexPath.row) else {
                return UITableViewCell()
            }
            let cell = tableView.dequeueReusableCell(
                withIdentifier: VideoCell.reuseID, for: indexPath) as! VideoCell
            let target = section.programs[indexPath.row]
            cell.configure(with: target)
            cell.configureGroupPosition(
                VideoCell.groupPosition(row: indexPath.row, count: section.programs.count))
            cell.configureCardMenu(nil)
            cell.configureMylistButton(style: nil)
            loadUpNextThumbnail(for: target, into: cell)
            return cell
        }
        if tableView === seriesTableView {
            // 先頭は、シリーズの詳細への入口の行 (シリーズの行の形で、
            // 題名と進む印だけ)。話の行とは別の面にする。
            if showsSeriesDetailLink, indexPath.row == 0 {
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: SeriesRowCell.reuseID, for: indexPath) as! SeriesRowCell
                cell.configureAsDetailLink(title: seriesTabSeriesTitle ?? "")
                cell.configureGroupPosition(.single)
                return cell
            }
            // シリーズタブの行は、録画一覧と同じカードで出す。
            // メニューとマイリストのボタンはこの一覧では出さない
            // (行を押すとその録画の再生へ移るだけの作り)。
            let episodeIndex = seriesEpisodeIndex(forRow: indexPath.row)
            guard seriesPrograms.indices.contains(episodeIndex) else {
                return UITableViewCell()
            }
            let cell = tableView.dequeueReusableCell(
                withIdentifier: VideoCell.reuseID, for: indexPath) as! VideoCell
            let target = seriesPrograms[episodeIndex]
            cell.configure(with: target)
            cell.configureGroupPosition(
                VideoCell.groupPosition(row: episodeIndex, count: seriesPrograms.count))
            cell.configureCardMenu(nil)
            cell.configureMylistButton(style: nil)
            loadSeriesThumbnail(for: target, into: cell)
            return cell
        }
        // 行を選ぶ処理側と同じく、範囲の確認をしてから取り出す
        // (配列の差し替えと表の更新がずれたときに落ちないため)。
        guard jikkyoComments.indices.contains(indexPath.row) else {
            return UITableViewCell()
        }
        let cell = tableView.dequeueReusableCell(
            withIdentifier: CommentListCell.reuseIdentifier, for: indexPath) as! CommentListCell
        let comment = jikkyoComments[indexPath.row]
        cell.configure(text: comment.text, timeText: TimeFormat.hms(comment.time))
        return cell
    }

    /// 行を押したら、そのコメントの時刻へ移動する (Web 版コメント一覧と
    /// 同じ)。移動後は、その行から追随を続ける。
    /// シリーズタブの行を押したら、その録画の再生へ切り替える
    /// (前後の話への移動と同じ運び方)。
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if tableView === upNextTableView {
            // 「次に観る」の行を押したら、その録画の再生へ切り替える
            // (前後の話への移動と同じ運び方)。
            guard upNextSections.indices.contains(indexPath.section) else { return }
            let section = upNextSections[indexPath.section]
            guard section.programs.indices.contains(indexPath.row) else { return }
            let target = section.programs[indexPath.row]
            guard target.id != program.id else { return }
            navigateToEpisode(id: target.id)
            return
        }
        if tableView === seriesTableView {
            // 先頭の入口の行は、シリーズの詳細へ進む。
            if showsSeriesDetailLink, indexPath.row == 0, let seriesID = seriesTabSeriesID {
                navigationController?.pushViewController(
                    SeriesDetailViewController(seriesID: seriesID), animated: true)
                return
            }
            let episodeIndex = seriesEpisodeIndex(forRow: indexPath.row)
            guard seriesPrograms.indices.contains(episodeIndex) else { return }
            let target = seriesPrograms[episodeIndex]
            guard target.id != program.id else { return }
            navigateToEpisode(id: target.id)
            return
        }
        guard jikkyoComments.indices.contains(indexPath.row) else { return }
        commentFollowIndex = indexPath.row
        commentListManualScrollAt = nil
        seek(to: jikkyoComments[indexPath.row].time)
    }

    /// 利用者が一覧を手でスクロールしたら、しばらく追随を止める
    /// (Web 版も手動スクロール中は自動で動かさない)。
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if scrollView === commentTableView {
            commentListManualScrollAt = Date()
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if scrollView === commentTableView {
            commentListManualScrollAt = Date()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if scrollView === commentTableView {
            commentListManualScrollAt = Date()
        }
    }
}

/// コメント一覧の1行 (Web 版コメント一覧と同じ: 本文 13pt の左寄せ +
/// 右端に時刻 13pt の薄い色)。本文は折り返して全部出す。
private final class CommentListCell: UITableViewCell {
    static let reuseIdentifier = "CommentListCell"

    private let bodyLabel = UILabel()
    private let timeLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = AppPalette.background
        // 押したときの地は Web 版の hover に相当する一段明るい面にする。
        let selectedBackground = UIView()
        selectedBackground.backgroundColor = AppPalette.pressed
        selectedBackgroundView = selectedBackground

        bodyLabel.font = .scaledSystemFont(ofSize: 13)
        bodyLabel.textColor = AppPalette.text
        bodyLabel.numberOfLines = 0
        timeLabel.font = .scaledMonospacedDigitSystemFont(ofSize: 13, weight: .regular)
        timeLabel.textColor = AppPalette.metaText
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [bodyLabel, timeLabel])
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -7),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String, timeText: String) {
        bodyLabel.text = text
        timeLabel.text = timeText
    }
}

// MARK: - 常駐の入れ物 (ミニプレーヤー) からの読み取り口

extension PlayerViewController: MiniPlayerPlayable {
    /// 映像の入れ物。入れ物側が、小さい窓で映像の部分だけを
    /// 切り取るための測り先として使う。
    var miniPlayerVideoView: UIView { videoContainer }

    /// 実際に映像が描かれている範囲 (自分の view の座標系)。
    /// 入れ物側が小さい窓の切り取りを合わせる測り先。
    /// 映像の入れ物 (videoContainer) は操作帯などの重ね物を含む
    /// 広い枠のため、切り取りには映像そのものの範囲を使う。
    /// どの経路でも取る手段が無いときは、入れ物の枠で代用する。
    var miniPlayerPictureRect: CGRect {
        // AVPlayer 経路: 映像の層が実際に絵を描く範囲を使う
        // (層の枠の中で上下左右に黒帯が付く場合は、その内側)。
        // 層の枠は surfaceView の bounds に合わせてあるため、
        // 層の座標系は surfaceView の座標系と同じとして変換する。
        if let layer = playerLayer, layer.superlayer === surfaceView.layer, !layer.isHidden {
            let rect = layer.videoRect
            if rect.width > 1, rect.height > 1 {
                return surfaceView.convert(rect, to: view)
            }
        }
        // VLC 経路: 描き先 (surfaceView) に足された子ビューのうち、
        // 字幕の重ね物でない方 (VLC の描画ビュー) の枠を使う。
        for subview in surfaceView.subviews where subview !== captionOverlayView {
            let rect = surfaceView.convert(subview.frame, to: view)
            if rect.width > 1, rect.height > 1 { return rect }
        }
        return videoContainer.frame
    }

    /// 全画面の最中かどうか。入れ物側は、全画面の間は
    /// 小さい窓への引っ張りを受け付けないために使う。
    var miniPlayerIsFullscreen: Bool { isFullscreen }

    /// いま再生中かどうか (小さい窓のボタンの絵の出し分け用)。
    var miniPlayerIsPlaying: Bool { isCurrentlyPlaying() }

    /// 小さい窓の再生/一時停止ボタンから呼ばれる操作。
    /// 画面側の真ん中のボタンと同じ処理に集約する。
    func miniPlayerTogglePlayPause() {
        togglePlayPause()
    }

    /// 小さい窓が閉じられるとき、入れ物側から先に呼ばれる。
    /// 画面の取り外しは入れ物側が次の描画の合間へ回すため、
    /// 再生を止める処理 (位置の報告を含む) はここで済ませる。
    /// 取り外しのときに viewDidDisappear からも同じ処理が
    /// 呼ばれるが、再生部品を手放したあとなら二度目は何も
    /// しない (報告も、止まっている位置で一度だけ送られる)。
    func miniPlayerStopForClose() {
        stopPlayback()
    }

    /// 小さい窓へ移ったこと・広げた状態へ戻ったことを、入れ物側から
    /// 知らせる受け口。小さい窓の間は、映像の中の一時的な重ね物
    /// (知らせ・横断再生の印・次の話の数え下げカード) を隠して、
    /// 切り取りを映像だけに合わせる。広げた状態へ戻したら、
    /// 隠す前の出し分けへ戻す。
    /// あわせて、映像の上の操作帯の重ね物 (操作バー・真ん中の
    /// 送り戻し・シークバー・全画面の上部帯) も、小さい窓の間は
    /// 一切出さない (applyControlsVisibility)。字幕とコメントの
    /// 重ね物は対象外で、小さい窓でも従来どおり出す。
    /// あわせて、映像の下の情報欄 (スクロールする情報・コメント・
    /// シリーズの一覧と、その切り替え帯) も小さい窓の間は隠す。
    /// 情報欄の先頭にある「前回視聴した続きから再生します」の文
    /// (messageLabel) は映像の上の知らせとは別の物で、第2弾の
    /// 受け口の対象に入っておらず、切り取りが映像の下へ少しでも
    /// はみ出すと、その文と番組名が小さい窓に入り込んでいた
    /// (0.3 の実機で確認)。情報欄ごと隠せば、切り取りの誤差が
    /// 残っても映像より下の物は窓に入らない。
    /// 映像の左上の「⌄」ボタンの出し分けをそろえる。出せるのは、
    /// 小さい窓への受け口があり、全画面でないときだけ (全画面では
    /// 上部帯の終了ボタンが左上にあるため、重ねない)。
    /// 濃さと受け付けは操作帯の出し分け (applyControlsVisibility)
    /// に合わせる。
    private func refreshMinimizeOverlayButton() {
        minimizeOverlayButton.isHidden = miniPlayerMinimizeRequested == nil || isFullscreen
        let shown = controlsVisible && !miniPlayerIsMiniAppearance
        minimizeOverlayButton.alpha = shown ? 1 : 0
        minimizeOverlayButton.isUserInteractionEnabled = shown
            && miniPlayerMinimizeRequested != nil && !isFullscreen
    }

    @objc private func minimizeOverlayTapped() {
        miniPlayerMinimizeRequested?()
    }

    func miniPlayerSetMiniAppearance(_ mini: Bool) {
        guard mini != miniPlayerIsMiniAppearance else { return }
        miniPlayerIsMiniAppearance = mini
        if mini {
            playerNoticeDismissWork?.cancel()
            playerNoticeDismissWork = nil
            playerNoticeView.alpha = 0
            // パネルや説明が開いたまま小さい窓になると、入れ物が
            // 小さい窓の上に残って破綻するため、先に閉じる。選択中の
            // パネルは番組情報へ戻す (保存はしない。小窓化のたびに
            // 既定が書き換わらないように)。
            if openPanel != nil || descriptionPanelOpen {
                selectedInfoTab = .info
                closePanelIfNeeded()
            }
            // 情報欄は丸ごと隠す (パネル類は入れ物の中にあるため、
            // 隠す対象は情報欄のスクロールだけ)。
            miniPlayerOverlayHiddenStates = [
                reelBadgeView, autoplayCard, scrollView,
            ].map { (view: $0, wasHidden: $0.isHidden) }
            for entry in miniPlayerOverlayHiddenStates {
                entry.view.isHidden = true
            }
            // 操作帯の重ね物も、小さい窓の間は一切出さない
            // (出し分けの状態自体は変えず、反映だけ止める)。
            applyControlsVisibility(animated: false)
        } else {
            for entry in miniPlayerOverlayHiddenStates {
                entry.view.isHidden = entry.wasHidden
            }
            miniPlayerOverlayHiddenStates = []
            // 操作帯の重ね物は、広げた状態の出し分けへ戻す。
            applyControlsVisibility(animated: false)
        }
        // 音声モードのパネルは、小さい窓の間は隠す (上げた状態
        // のままだと、窓の範囲にパネルが入り込んでしまうため。
        // 開閉の状態は保ち、広げたら出し直す)。
        applyAudioPanelPlacement(animated: false)
    }
}

extension UIViewController {
    /// 横向き固定の全画面を閉じたあと、向きを端末の向きへ戻す。
    /// 入るときの横向きへの要求 (requestGeometryUpdate) はシーン側に残り続け、
    /// 閉じただけでは誰も戻しを要求しないため、アプリ全体が横向きのままになる。
    /// そこで、閉じ終わったあとの画面側で、許可する向きの再評価と、
    /// 現在の端末の向きに合った向きの要求を行う。
    func restoreOrientationAfterFullscreen() {
        setNeedsUpdateOfSupportedInterfaceOrientations()
        restoreOrientation(on: view.window?.windowScene)
    }

    /// 指定した画面 (ウィンドウシーン) へ、端末の向きに合った向きへの
    /// 戻しを要求する。自分の窓がすでに無い場合 (全画面のまま画面を
    /// 離れたとき) は、控えておいたシーンを渡して使う。
    func restoreOrientation(on scene: UIWindowScene?) {
        // 端末の向きと画面の向きは、横向きでは左右が逆に対応する。
        // それ以外 (縦・うつ伏せ等) は縦へ戻す。
        let mask: UIInterfaceOrientationMask
        switch UIDevice.current.orientation {
        case .landscapeLeft:
            mask = .landscapeRight
        case .landscapeRight:
            mask = .landscapeLeft
        default:
            mask = .portrait
        }
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
    }
}

extension PlayerViewController: UIGestureRecognizerDelegate {
    /// 全画面のスワイプの受け付け判定。向きがはっきり勝つとき
    /// だけ受ける (通常表示の下向きは、小さい窓への引き下げが
    /// 使うため、上向きだけを全画面に割り当てる)。
    /// 向きの判定は、速さが出ていれば速さ、無ければ移動量で
    /// 行う。速さだけを見ると、ゆっくり動き出す指は最初の一
    /// 判定で落ちて、その触り全体が反応しなくなる (実機で
    /// 何度も試すことになっていた一因)。
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === audioPanelHeaderPan {
            // 音声モードのパネルの頭のドラッグは、縦向きの
            // 動きだけを受ける。
            let velocity = audioPanelHeaderPan.velocity(in: view)
            return abs(velocity.y) > abs(velocity.x)
        }
        if gestureRecognizer === audioPanelBodyPan {
            // 音声モードのパネルの中身のドラッグは、中身の
            // スクロールと取り合う。頭の範囲は頭用が担うため
            // 受けない。下向きはスクロールを先頭まで戻し
            // 切ったときだけ受け、上向きは中身が収まっていて
            // スクロールが要らないときだけ受ける (背の低い
            // 画面で中身をスクロールする操作を奪わないため)。
            let location = audioPanelBodyPan.location(in: audioPanel)
            if audioPanelHeaderView.frame.contains(location) {
                return false
            }
            let velocity = audioPanelBodyPan.velocity(in: view)
            guard abs(velocity.y) > abs(velocity.x) else { return false }
            let atTop = audioScrollView.contentOffset.y <= 0.5
            if velocity.y > 0 {
                return atTop
            }
            let scrollable = audioScrollView.contentSize.height
                > audioScrollView.bounds.height + 0.5
            return atTop && !scrollable
        }
        if gestureRecognizer === videoDoubleTapGesture {
            // 小さい窓の間は、入れ物側のダブルタップ (大きさの
            // 切り替え) が担うため、こちらは受けない。
            return !miniPlayerIsMiniAppearance
        }
        if gestureRecognizer === videoLongPressGesture {
            // 長押しの2倍速は、再生中だけ受ける。一時停止中・
            // 小さい窓の間・音声モードの間・小窓再生 (PiP) の
            // 間は対象外。すでに2倍以上のときは、押しても
            // 下げないため受けない。全画面のスワイプが始まって
            // いる指も受けない (引く動きの途中では発動させない)。
            guard hasActiveEngine, isCurrentlyPlaying(),
                  !miniPlayerIsMiniAppearance, !audioOnly,
                  !isAnyPiPActive,
                  SettingsStore.shared.playbackRate < 2.0,
                  fullscreenSwipePan.state != .began,
                  fullscreenSwipePan.state != .changed
            else { return false }
            return true
        }
        if gestureRecognizer === fullscreenSwipePan, holdSpeedActive {
            // 長押しの2倍速が効いている指では、全画面の
            // スワイプを始めない (その指は2倍速が使っている)。
            return false
        }
        guard gestureRecognizer === fullscreenSwipePan else { return true }
        let velocity = fullscreenSwipePan.velocity(in: view)
        let translation = fullscreenSwipePan.translation(in: view)
        let useVelocity = abs(velocity.x) > 1 || abs(velocity.y) > 1
        let dx = useVelocity ? velocity.x : translation.x
        let dy = useVelocity ? velocity.y : translation.y
        if isFullscreen {
            return dy > 0 && dy > abs(dx) * 1.1
        }
        return dy < 0 && -dy > abs(dx) * 1.1
    }
}
