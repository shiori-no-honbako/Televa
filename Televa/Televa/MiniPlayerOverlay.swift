import UIKit

/// 小さい窓の入れ物に載る再生画面の共通の受け口。
/// 録画 (PlayerViewController) と生放送 (VLCKit の画面と、HLS の
/// AVPlayer の画面) で、入れ物側が要る読み取りと操作だけをそろえる。
/// 入れ物はこの受け口だけを見て動き、再生画面の種類は区別しない。
protocol MiniPlayerPlayable: UIViewController {
    /// 実際に映像が描かれている範囲 (自分の view の座標系)。
    /// 入れ物が小さい窓の切り取りを合わせる測り先。
    var miniPlayerPictureRect: CGRect { get }
    /// 全画面の最中かどうか (全画面の間は小さい窓への引っ張りを
    /// 受け付けないために使う)。
    var miniPlayerIsFullscreen: Bool { get }
    /// いま再生中かどうか (小さい窓のボタンの絵の出し分け用)。
    var miniPlayerIsPlaying: Bool { get }
    /// 小さい窓の再生/一時停止ボタンから呼ばれる操作。
    func miniPlayerTogglePlayPause()
    /// 小さい窓へ移ったこと・広げた状態へ戻ったことを、入れ物側から
    /// 知らせる受け口。
    func miniPlayerSetMiniAppearance(_ mini: Bool)
    /// 小さい窓が閉じられるとき、入れ物側から先に再生を止める
    /// ための受け口。入れ物はこの呼び出しのあと、画面の取り外し
    /// 自体は次の描画の合間へ回すため、止める処理はここで済ませる
    /// (音と映像は閉じた時点で止まる)。既定では何もしない
    /// (画面が離れるときの後片付けに任せる)。
    func miniPlayerStopForClose()
    /// 再生・一時停止の状態が変わったことの知らせ先 (入れ物が付ける)。
    var miniPlayerPlayStateDidChange: (() -> Void)? { get set }
    /// 映像の左上の「⌄」が押されたときの知らせ先 (入れ物が付ける)。
    /// 受け口が無い開き方 (入れ物を介さない) では「⌄」自体を出さない。
    var miniPlayerMinimizeRequested: (() -> Void)? { get set }
}

extension MiniPlayerPlayable {
    /// 既定では、閉じるときに先行して止めることはしない
    /// (画面が離れるときの後片付けで止まる)。
    func miniPlayerStopForClose() {}
}

/// 再生画面を、タブ全体の上に居続けさせるための入れ物。
///
/// 今までは再生画面を各タブのナビゲーションへ押し込む作りで、
/// 画面を閉じたりタブを離れたりすると再生が止まっていた。
/// ここでは再生画面専用のナビゲーションを1つ持ち、タブを束ねる
/// 画面 (MainTabBarController) の子として常駐させる。タブの
/// 切り替えや一覧の行き来では、この入れ物には触らないため、
/// 再生は止まらない。
///
/// 状態は2つ。「広げた状態」では入れ物が画面いっぱいで、再生画面が
/// そのまま見える。「小さい窓」では入れ物が右下の小さい枠になり、
/// 中の再生画面は映像の部分だけが見えるよう、大きさと位置を
/// ずらして枠で切り取る (再生画面自体の組み立ては変えない)。
/// 切り替えは、映像の部分を下へ引っ張る操作 (広げた状態) と、
/// 小さい窓のタップ・上への引っ張り (小さい窓) で行う。
/// 小さい窓は、引っ張って好きな場所へ動かすこともでき、離すと
/// 一番近い隅へ吸着する。広げるのは、ほぼ動いていない押し
/// (タップ) だけ。小さい窓の大きさは、指2本のつまみで
/// 変えられ、選んだ大きさは端末に覚える。
/// 小さい窓のボタン (再生/一時停止と閉じる) は、収まった直後に
/// 出て、再生中はしばらく触らないと薄れて消える (一時停止中は
/// 出したままにする)。消えている間のタップは、ボタンの位置を
/// 含めて「広げる」に統一する (YouTube の小窓と同じ扱い)。
/// 途中で指を離したら、進み具合と勢いで近い方へ収まる。
/// アニメーションの間も操作は止めない (allowUserInteraction)。
final class MiniPlayerOverlayController: NSObject {
    /// 収まる先の状態。広げた状態 = false、小さい窓 = true。
    /// 切り替えの途中でも、最後に決めた収まり先を入れておく
    /// (ジェスチャの受け付け判定に使う)。
    private(set) var isMini = false
    /// 入れ物が生きている (再生画面を持っている) かどうか。
    var isActive: Bool { navigationController != nil }
    /// いま前面に出ている再生画面 (向きの申告の転送先などに使う)。
    var topPlayerViewController: MiniPlayerPlayable? { currentPlayer }

    private weak var host: MainTabBarController?
    /// 外側の枠。影だけを担い、中身は clipView で切り取る。
    private let wrapperView = UIView()
    private let clipView = UIView()
    /// 小さい窓のときにだけ出す操作 (再生/一時停止と閉じる)。
    private let miniPlayPauseButton = UIButton(type: .system)
    private let miniCloseButton = UIButton(type: .system)
    private var navigationController: UINavigationController?
    /// 閉じた再生画面の入れ物で、取り外しを次の描画の合間へ
    /// 回しているもの。取り外しが済むまで保持しておく。
    private var retiringNavigationControllers: [UINavigationController] = []
    /// いま前面に出ている再生画面。操作の知らせ先と、映像の枠の
    /// 測り先。前の話・次の話やチャンネル切り替えで再生画面が
    /// 積まれたり入れ替わったりしたら付け替える。
    private weak var currentPlayer: MiniPlayerPlayable?

    /// 映像そのものが描かれている範囲の位置と大きさ (再生画面の
    /// ナビゲーションの座標系)。測り先は映像の入れ物ではなく、
    /// 映像が実際に描かれている範囲 (再生画面側の
    /// miniPlayerPictureRect) にする。入れ物の枠で切り取ると、
    /// 枠と映像の範囲のずれの分だけ、映像の下の情報欄が小さい
    /// 窓に入り込んだ (0.3 の実機で確認)。
    /// 測るタイミングは2通りある。縮小・拡大の動きの間は、
    /// 広げた配置で測った値を使う。収まった小さい窓では、
    /// 収まった配置そのもので測り直して使う (refreshMiniLayout)。
    /// 広げた配置で測った値は、収まった配置での実際の範囲と
    /// 少しずれることがあり、そのずれが小さい窓の中で映像が
    /// 上に寄る形で残った (実機 0.9 で確認。再生画面側の
    /// 組み立ては、入れ物の画面内での位置で変わるセーフエリア
    /// 加算に依存する作りで、ずれの出どころの候補になっている)。
    private var videoRectInNavView: CGRect = .zero
    /// 切り替えの最中かどうか。最中は、持ち主の画面のレイアウト
    /// 追随 (hostDidLayout) で配置を作り直さない (アニメーションの
    /// 途中の値を上書きしてしまうため)。終わった時点で一度合わせ直す。
    private var isTransitioning = false
    /// 下スワイプで消える動きの最中かどうか。最中は入れ物が
    /// 下部バーの後ろに回っているため、最前面へ戻す処理
    /// (bringToFront) を止める。片付け (removeSession) で戻す。
    private var isSwipeDismissing = false
    /// 引っ張り操作の開始時点の進み具合 (0 = 広げた、1 = 小さい窓)。
    private var dragStartProgress: CGFloat = 0
    /// 引っ張りの最中に下部バーの出し分けを切り替えたかどうか。
    private var dragBarStateApplied = false

    /// 小さい窓のボタンが薄れて消えているかどうか。YouTube の
    /// 小窓と同じく、再生中はボタンを出しっぱなしにせず、
    /// 収まった直後や触った直後にだけ出し、しばらく触らなければ
    /// 滑らかに薄れて消える。一時停止中は、再生ボタンが要るため
    /// 出したままにする。実際の濃さは、進み具合で決まる濃さ
    /// (values の chromeAlpha) に、この印での薄れ具合
    /// (miniChromeFadeFactor) を掛けて決める。
    private var miniChromeFaded = false
    /// ボタンを薄れさせる予約。収まるたび・触るたびに張り直す。
    private var miniChromeFadeWorkItem: DispatchWorkItem?
    /// ボタンを出してから薄れ始めるまでの待ち時間。
    private let miniChromeFadeDelay: TimeInterval = 2.5
    /// 薄れ具合の倍率 (消えている間は 0、出ている間は 1)。
    private var miniChromeFadeFactor: CGFloat { miniChromeFaded ? 0 : 1 }

    /// 小さい窓を吸着させる隅。初期値は右下。窓を引っ張って
    /// 離した位置に一番近い隅へ移る。
    private enum MiniAnchor {
        case topLeft, topRight, bottomLeft, bottomRight
    }
    private var miniAnchor: MiniAnchor = .bottomRight
    /// 今回の引っ張りが「小さい窓の移動」かどうか。収まった
    /// 小さい窓からの引っ張りは、進み具合ではなく窓そのものを
    /// 指に付いて動かす (収まりかけの途中からの引っ張りは、
    /// 従来どおり進み具合で引き継ぐ)。
    private var miniMoveDrag = false
    /// 小さい窓の移動を始めた時点の、窓の枠の左上。
    private var miniDragStartOrigin: CGPoint = .zero

    private let panGesture = UIPanGestureRecognizer()
    /// 左端から右へのスワイプ (広げた状態で、小さい窓へ収める)。
    /// 下へ引く動きと同じ進み具合の仕組みを使い、横方向へ読み替える。
    private let edgePanGesture = UIScreenEdgePanGestureRecognizer()
    private let tapGesture = UITapGestureRecognizer()
    private let doubleTapGesture = UITapGestureRecognizer()
    private let pinchGesture = UIPinchGestureRecognizer()

    /// 端にたたまれている側 (左/右)。たたまれていないときは nil。
    /// たたんでも再生は止めない (窓を画面の外へ退かし、矢印の
    /// ハンドルだけを端に残す)。閉じて再生を止めるのは、従来
    /// どおり×ボタンと下方向のはじきだけ。
    private var collapsedToLeft: Bool?
    private var isEdgeCollapsed: Bool { collapsedToLeft != nil }
    /// たたんだ時点の窓の中心の高さ (ハンドルの置き場所の基準)。
    private var collapsedCenterY: CGFloat = 0
    /// 端のハンドル (たたまれている間だけ出す)。
    private let edgeHandleView = UIView()
    private let edgeHandleChevron = UIImageView()
    private let edgeHandleTapGesture = UITapGestureRecognizer()
    private let edgeHandlePanGesture = UIPanGestureRecognizer()

    /// 小さい窓の幅 (画面の幅に対する割合)。つまんで拡縮でき、
    /// 選んだ大きさは端末に覚えて次回もその大きさにする。
    /// 範囲は 0.4〜0.9 (YouTube の小窓と同じくらいの範囲)。
    private var miniWidthFraction: CGFloat = 0.55
    private static let miniWidthFractionKey = "Televa.MiniPlayer.WidthFraction"
    /// つまみ始めた時点の幅の割合 (拡縮の基準)。
    private var pinchStartFraction: CGFloat = 0.55

    /// 引っ張りで端から端まで動かす距離の目安 (pt)。
    private let dragDistance: CGFloat = 280
    /// 引っ張り距離のうち、縮小の形がほぼ決まる前半の割合。
    /// ここを過ぎた分の距離は、小さい窓が指に付いて動く時間に
    /// 充てる (YouTube の引き下げの手触り: 早い段階で「小さい
    /// 窓だけ」の姿になり、あとは指について移動する)。
    private let shrinkPortion: CGFloat = 0.45

    // MARK: - 組み立て

    /// 持ち主の画面へ入れ物を組み込む。最初は隠しておく。
    func attach(to host: MainTabBarController) {
        self.host = host
        wrapperView.isHidden = true
        wrapperView.layer.shadowColor = UIColor.black.cgColor
        wrapperView.layer.shadowRadius = 16
        wrapperView.layer.shadowOffset = CGSize(width: 0, height: 6)
        wrapperView.layer.shadowOpacity = 0
        clipView.clipsToBounds = true
        clipView.backgroundColor = .black
        // 小さい窓の間だけ、明るい地の上でも輪郭が分かるよう細い
        // 枠線を出す (濃さは進み具合に合わせて切り替え側で決める)。
        // iOS 26 以上では、Liquid Glass の縁の光として明るい色にする。
        if #available(iOS 26.0, *) {
            clipView.layer.borderColor = UIColor.white.withAlphaComponent(0.45).cgColor
        } else {
            clipView.layer.borderColor = UIColor.separator.cgColor
        }
        // 枠の大きさはアニメーションで直接動かすため、切り取り役も
        // 自動レイアウトではなくフレームで合わせる (setWrapperFrame)。
        wrapperView.addSubview(clipView)
        setUpMiniChrome()
        host.view.addSubview(wrapperView)

        // 覚えている小窓の大きさがあれば読み込む。
        if let saved = UserDefaults.standard.object(forKey: Self.miniWidthFractionKey) as? Double {
            miniWidthFraction = min(max(CGFloat(saved), 0.4), 0.9)
        }
        panGesture.addTarget(self, action: #selector(handlePan(_:)))
        panGesture.delegate = self
        // 引っ張りは指1本だけに限る (指2本は拡縮のつまみに回す)。
        panGesture.maximumNumberOfTouches = 1
        // 引っ張りが始まったら、触っていた部品 (小さい窓のボタン等)
        // への触りは取り消す。ボタンの上で掴んで動かした場合に、
        // ボタンが押されたことにならず、窓の移動が優先される。
        panGesture.cancelsTouchesInView = true
        wrapperView.addGestureRecognizer(panGesture)
        edgePanGesture.addTarget(self, action: #selector(handleEdgePan(_:)))
        edgePanGesture.delegate = self
        edgePanGesture.edges = .left
        edgePanGesture.maximumNumberOfTouches = 1
        edgePanGesture.cancelsTouchesInView = true
        wrapperView.addGestureRecognizer(edgePanGesture)
        pinchGesture.addTarget(self, action: #selector(handlePinch(_:)))
        pinchGesture.delegate = self
        wrapperView.addGestureRecognizer(pinchGesture)
        tapGesture.addTarget(self, action: #selector(handleTap(_:)))
        tapGesture.delegate = self
        // つまんだ操作を、広げるタップと取り違えない。
        tapGesture.require(toFail: pinchGesture)
        // 1 回タップは、2 回タップでないことが分かってから広げる
        // (わずかな待ちが入る。ユーザーの了承済み)。
        tapGesture.require(toFail: doubleTapGesture)
        wrapperView.addGestureRecognizer(tapGesture)
        doubleTapGesture.addTarget(self, action: #selector(handleDoubleTap(_:)))
        doubleTapGesture.delegate = self
        doubleTapGesture.numberOfTapsRequired = 2
        wrapperView.addGestureRecognizer(doubleTapGesture)
        setUpEdgeHandle()
        host.view.addSubview(edgeHandleView)
    }

    /// 端のハンドルを組み立てる (たたまれている間だけ出す、
    /// 矢印だけの小さい出っ張り)。
    private func setUpEdgeHandle() {
        edgeHandleView.backgroundColor = AppPalette.panel.withAlphaComponent(0.92)
        edgeHandleView.isHidden = true
        edgeHandleView.isAccessibilityElement = true
        edgeHandleView.accessibilityLabel = "小さい窓を戻す"
        edgeHandleView.accessibilityTraits = .button
        edgeHandleChevron.tintColor = AppPalette.text
        edgeHandleChevron.contentMode = .center
        edgeHandleView.addSubview(edgeHandleChevron)
        edgeHandleTapGesture.addTarget(self, action: #selector(handleEdgeHandleTap(_:)))
        edgeHandleView.addGestureRecognizer(edgeHandleTapGesture)
        edgeHandlePanGesture.addTarget(self, action: #selector(handleEdgeHandlePan(_:)))
        edgeHandleView.addGestureRecognizer(edgeHandlePanGesture)
    }

    /// ハンドルの置き場所と矢印の向きを、今の状態に合わせる。
    private func layoutEdgeHandle() {
        guard let host, let toLeft = collapsedToLeft else { return }
        let bounds = host.view.bounds
        let width: CGFloat = 26
        let height: CGFloat = 64
        let topLimit = host.view.safeAreaInsets.top + 8
        let windowBottom = host.view.window?.safeAreaInsets.bottom ?? 0
        let bottomLimit = bounds.height - (UIScale.value(56) + windowBottom) - 8 - height
        let y = min(max(collapsedCenterY - height / 2, topLimit),
                    max(bottomLimit, topLimit))
        edgeHandleView.frame = CGRect(
            x: toLeft ? 0 : bounds.width - width, y: y, width: width, height: height)
        edgeHandleView.layer.cornerRadius = 10
        edgeHandleView.layer.maskedCorners = toLeft
            ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        edgeHandleChevron.image = UIImage(
            systemName: toLeft ? "chevron.right" : "chevron.left",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))
        edgeHandleChevron.frame = edgeHandleView.bounds
    }

    /// 小さい窓の操作 (再生/一時停止と閉じる) を組み立てる。
    /// 映像の上に重ねる小さいボタンだけにし、それ以外の操作は
    /// 広げた状態の再生画面側に任せる。
    /// 見た目は YouTube の小窓にそろえ、地 (円盤) は付けず、
    /// 白い絵だけに軽い影を付けて映像の上に直接置く。当たり判定は
    /// 指で押しやすい 44pt 四方のまま、見えない形で保つ
    /// (置き場所は setWrapperFrame で決める)。
    private func setUpMiniChrome() {
        for button in [miniPlayPauseButton, miniCloseButton] {
            button.tintColor = .white
            button.alpha = 0
            button.isEnabled = false
            clipView.addSubview(button)
        }
        miniCloseButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)),
            for: .normal)
        miniCloseButton.accessibilityLabel = "再生を閉じる"
        miniCloseButton.addTarget(self, action: #selector(miniCloseTapped), for: .touchUpInside)
        miniPlayPauseButton.accessibilityLabel = "再生・一時停止"
        miniPlayPauseButton.addTarget(self, action: #selector(miniPlayPauseTapped), for: .touchUpInside)
        refreshMiniPlayPauseIcon()
        // 明るい映像の上でも絵が読めるよう、絵そのものに軽い影を
        // 付ける (地の代わり)。
        for button in [miniPlayPauseButton, miniCloseButton] {
            guard let layer = button.imageView?.layer else { continue }
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.55
            layer.shadowRadius = 2.5
            layer.shadowOffset = CGSize(width: 0, height: 1)
        }
    }

    /// 枠の大きさを決め、切り取り役と小さい窓の操作の置き場所も
    /// 合わせる。アニメーションの間は、この呼び出し自体を
    /// アニメーションの対象に含めて一緒に動かす。
    private func setWrapperFrame(_ frame: CGRect) {
        wrapperView.frame = frame
        clipView.frame = CGRect(origin: .zero, size: frame.size)
        // 置き場所は YouTube の小窓と同じ: 再生/一時停止は左上の
        // 内側、閉じるは右上の内側。
        miniCloseButton.frame = CGRect(x: frame.width - 48, y: 4, width: 44, height: 44)
        miniPlayPauseButton.frame = CGRect(x: 4, y: 4, width: 44, height: 44)
    }

    /// 入れ物を最前面へ持ってくる (持ち主のレイアウトのたびに呼ばれる。
    /// 下部バーより前面に残すため)。下スワイプで消える動きの間は、
    /// バーの後ろにいるのが正しいため前面へは戻さない。
    func bringToFront() {
        guard !isSwipeDismissing,
              let host, wrapperView.superview === host.view else { return }
        host.view.bringSubviewToFront(wrapperView)
        // たたまれている間は、ハンドルも最前面に保つ。
        if isEdgeCollapsed {
            host.view.bringSubviewToFront(edgeHandleView)
        }
    }

    /// 入れ物を下部バーの後ろへ回す。下スワイプで消える動きの
    /// 間だけ使い、落ちていく窓がバーの後ろを通るようにする
    /// (YouTube の実物の見え方)。通常の表示・移動では呼ばない。
    private func sendBehindBar() {
        guard let host, wrapperView.superview === host.view else { return }
        let bar = host.bottomBarView
        guard bar.superview === host.view else { return }
        host.view.insertSubview(wrapperView, belowSubview: bar)
    }

    // MARK: - 再生の開始・終了

    /// 再生画面を入れ物で開く。すでに別の再生があれば、先に
    /// 片付けてから (前の再生は止まる) 新しい方を広げた状態で出す。
    func present(player: MiniPlayerPlayable, host: MainTabBarController) {
        self.host = host
        if isActive {
            removeSession()
        }
        let navigation = UINavigationController(rootViewController: player)
        navigation.delegate = self
        // 中身の大きさ・位置は入れ物側で決めるため、親の大きさへの
        // 自動追随は切っておく (追随すると縮小の計算と取り合う)。
        navigation.view.autoresizingMask = []
        navigationController = navigation
        // 広げた状態での戻り先は「小さい窓にする」。上の帯
        // (ナビゲーションバー) は再生画面側で隠す形になったため、
        // 「⌄」は映像の左上に重ねて再生画面側が出す。押されたら
        // 小さい窓にする受け口は bindPlayer で渡す。
        bindPlayer(player)

        host.addChild(navigation)
        clipView.addSubview(navigation.view)
        // 小さい窓の操作は再生画面より前面に残す。
        clipView.bringSubviewToFront(miniPlayPauseButton)
        clipView.bringSubviewToFront(miniCloseButton)
        navigation.didMove(toParent: host)

        isMini = false
        miniAnchor = .bottomRight
        wrapperView.isHidden = false
        bringToFront()
        layoutExpanded()
        measureVideoRect()
        host.setPlayerOverlayExpanded(true)
        // 出現は、少し下からせり上がる + 透けの組み合わせにする。
        // 操作はアニメーションの間も止めない。
        let targetFrame = wrapperView.frame
        setWrapperFrame(targetFrame.offsetBy(dx: 0, dy: 60))
        wrapperView.alpha = 0
        isTransitioning = true
        UIView.animate(withDuration: 0.28, delay: 0, options: [.allowUserInteraction]) {
            self.setWrapperFrame(targetFrame)
            self.wrapperView.alpha = 1
        } completion: { _ in
            self.isTransitioning = false
            self.hostDidLayout()
        }
    }

    /// 再生を止めて入れ物を片付ける。小さい窓の「×」から呼ぶ。
    /// 再生画面を取り外すと、画面が離れたときの後片付け
    /// (再生の停止と位置の報告) が再生画面側でそのまま走る。
    func close() {
        cancelMiniChromeFade()
        guard let closing = navigationController else { return }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.allowUserInteraction]) {
            self.wrapperView.alpha = 0
            self.setWrapperFrame(self.wrapperView.frame.offsetBy(dx: 0, dy: 40))
        } completion: { _ in
            // 閉じ終わる前に別の再生が始まっていたら、そちらは
            // 片付けない (対象を取り違えないため)。
            if self.navigationController === closing {
                self.removeSession()
            }
        }
    }

    /// 別の再生 (生放送など) が開かれるときに、いまの再生を
    /// その場で止めて片付ける。再生は常に1つだけにそろえるため、
    /// 生放送の再生画面が開く経路から呼ばれる。閉じる動きは
    /// 付けない (新しい再生画面の上に、小さい窓の残像が
    /// 浮いたままにならないように)。片付けた後に小さい窓が
    /// 復活することもない (中身を外してしまうため)。
    func closeSession() {
        guard isActive else { return }
        removeSession()
    }

    /// 入れ物の中身を外す (アニメーションなし)。
    ///
    /// 閉じる操作の反応を止めないため、2段に分ける。まず再生を
    /// 止め (音と映像はこの時点で止まる)、入れ物の状態を閉じた
    /// 形へ切り替える。再生画面そのものの取り外しは、画面の
    /// 階層の片付け (画面が離れるときの後片付けと、画面一式の
    /// 解放) がメイン側でまとめて走るため、次の描画の合間へ
    /// 回し、閉じる動きや閉じた直後の操作と重ならないように
    /// する。取り外しの間に別の再生が始まっても、取り外すのは
    /// 控えた古い入れ物だけ (新しい方には触らない)。
    private func removeSession() {
        isSwipeDismissing = false
        cancelMiniChromeFade()
        miniChromeFaded = false
        // たたんだ状態とハンドルも一緒に片付ける。
        collapsedToLeft = nil
        edgeHandleView.isHidden = true
        guard let navigation = navigationController else { return }
        currentPlayer?.miniPlayerPlayStateDidChange = nil
        currentPlayer?.miniPlayerMinimizeRequested = nil
        currentPlayer?.miniPlayerSetMiniAppearance(false)
        // 再生は閉じた時点で止める (取り外しを後へ回しても、
        // 音と映像が残らないように)。
        currentPlayer?.miniPlayerStopForClose()
        currentPlayer = nil
        navigationController = nil
        wrapperView.isHidden = true
        wrapperView.alpha = 1
        isMini = false
        host?.setPlayerOverlayExpanded(false)
        // 画面の取り外しは次の描画の合間へ回す。
        retiringNavigationControllers.append(navigation)
        DispatchQueue.main.async { [weak self, navigation] in
            navigation.willMove(toParent: nil)
            navigation.view.removeFromSuperview()
            navigation.removeFromParent()
            self?.retiringNavigationControllers.removeAll { $0 === navigation }
        }
    }

    // MARK: - 状態の切り替え

    /// 広げた状態から小さい窓へ収める。
    func minimize() {
        guard isActive, !isMini else { return }
        // 切り取りの基準は、開いた直後ではなく、いまの落ち着いた
        // 配置で測り直してから使う (開いた直後の測り値は、画面の
        // 組み立てが落ち着く前の値になり、そのずれが小さい窓での
        // 映像の見切れに直結したため)。
        if !isTransitioning {
            layoutExpanded()
            measureVideoRect()
        }
        isMini = true
        host?.setPlayerOverlayExpanded(false)
        animateProgress(to: 1)
    }

    /// 小さい窓から広げた状態へ戻す。
    func expand() {
        guard isActive, isMini else { return }
        // たたまれているときは、まず元の隅へ戻す (広げるのは
        // 戻ってから、通常のタップで行う)。
        if isEdgeCollapsed {
            restoreFromEdge()
            return
        }
        isMini = false
        host?.setPlayerOverlayExpanded(true)
        animateProgress(to: 0)
    }

    /// 進み具合 (0 = 広げた、1 = 小さい窓) から、縮小の形の
    /// 進み具合へ換算する。引っ張り距離の前半 (shrinkPortion)
    /// で形をほぼ決め、残りの距離は形を変えず、小さい窓が
    /// 指に付いて動く時間に充てる。形の進みは緩やかに
    /// 収まる曲線にする。
    private func shrinkAmount(forProgress progress: CGFloat) -> CGFloat {
        let t = min(max(progress / shrinkPortion, 0), 1)
        return 1 - (1 - t) * (1 - t)
    }

    /// 進み具合 (0 = 広げた、1 = 小さい窓) に合わせて、枠と中身の
    /// 大きさ・位置を決める値を計算する。枠の大きさと中身の
    /// 縮み具合は、進み具合そのものではなく、換算した
    /// 「縮小の形の進み具合」(shrinkAmount) で決める。
    private func values(forProgress progress: CGFloat)
        -> (frame: CGRect, scale: CGFloat, center: CGPoint, chromeAlpha: CGFloat) {
        let expanded = expandedFrame
        let mini = miniFrame
        let shrink = shrinkAmount(forProgress: progress)
        let frame = CGRect(
            x: lerp(expanded.minX, mini.minX, shrink),
            y: lerp(expanded.minY, mini.minY, shrink),
            width: lerp(expanded.width, mini.width, shrink),
            height: lerp(expanded.height, mini.height, shrink))
        // 映像の幅が枠の幅に合うよう、中身全体を縮める。
        let videoWidth = max(videoRectInNavView.width, 1)
        let scale = frame.width / videoWidth
        // 映像の左上が枠の左上に合うよう、中身の中心を置く。
        let navBounds = navigationController?.view.bounds ?? .zero
        let center = CGPoint(
            x: scale * (navBounds.width / 2 - videoRectInNavView.minX),
            y: scale * (navBounds.height / 2 - videoRectInNavView.minY))
        // 小さい窓の操作は、形がほぼ決まってから出す。
        let chromeAlpha = min(max((shrink - 0.55) / 0.45, 0), 1)
        return (frame, scale, center, chromeAlpha)
    }

    /// 計算した値をそのまま反映する (引っ張りの最中用)。
    private func applyProgress(_ progress: CGFloat) {
        guard let navigation = navigationController else { return }
        let value = values(forProgress: progress)
        setWrapperFrame(value.frame)
        clipView.layer.cornerRadius = 12 * progress
        clipView.layer.borderWidth = 0.5 * progress
        wrapperView.layer.shadowOpacity = Float(0.35 * progress)
        navigation.view.transform = CGAffineTransform(scaleX: value.scale, y: value.scale)
        navigation.view.center = value.center
        miniPlayPauseButton.alpha = value.chromeAlpha * miniChromeFadeFactor
        miniCloseButton.alpha = value.chromeAlpha * miniChromeFadeFactor
    }

    /// 収まり先までアニメーションで移る。バネの動きにし、
    /// 途中でも次の操作を受け付ける (allowUserInteraction と
    /// beginFromCurrentState で、引っ張り直しができる)。
    /// バネは行き過ぎない強さ (damping 1.0) にし、引っ張りの
    /// 途中で離したときは指の勢い (initialVelocity、進み具合の
    /// 割合/秒) を引き継ぐ。以前は damping 0.86・勢いなしで、
    /// 離した瞬間に急に引っ張り戻されるように感じた (実機の指摘)。
    /// 収まりの速さ自体も速すぎるとの指摘で、時間は当初の 0.5 秒
    /// から 3 割ほど長くした (バネの柔らかさと勢いの引き継ぎは
    /// そのまま。指に付いてくる途中の反応も変えていない)。
    private func animateProgress(
        to target: CGFloat, initialVelocity: CGFloat = 0,
        completion: (() -> Void)? = nil
    ) {
        guard let navigation = navigationController else { return }
        let value = values(forProgress: target)
        let buttonsEnabled = target == 1
        isTransitioning = true
        // 広げる側へ向かうときは、薄れの状態を持ち越さない
        // (次に小さい窓へ収まるときは、ボタンが出た状態から始める)。
        if target == 0 {
            cancelMiniChromeFade()
            miniChromeFaded = false
        }
        // 小さい窓へ向かう間と小さい窓の間は、中身への操作を受けない
        // (窓のタップが再生画面側のボタンにも届いてしまうため)。
        // 広げる場合は、収まった時点で受け付けを戻す。
        if target == 1 {
            navigation.view.isUserInteractionEnabled = false
        } else {
            // 広げる場合は、情報欄などの出し分けを動きの始めから
            // 戻しておく (収まった時点で戻すと、映像の下だけ
            // 遅れて現れて見えるため)。
            currentPlayer?.miniPlayerSetMiniAppearance(false)
        }
        UIView.animate(
            withDuration: 0.65, delay: 0,
            usingSpringWithDamping: 1.0, initialSpringVelocity: initialVelocity,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.setWrapperFrame(value.frame)
            self.clipView.layer.cornerRadius = 12 * target
            self.clipView.layer.borderWidth = 0.5 * target
            self.wrapperView.layer.shadowOpacity = Float(0.35 * target)
            navigation.view.transform = CGAffineTransform(scaleX: value.scale, y: value.scale)
            navigation.view.center = value.center
            self.miniPlayPauseButton.alpha = value.chromeAlpha * self.miniChromeFadeFactor
            self.miniCloseButton.alpha = value.chromeAlpha * self.miniChromeFadeFactor
        } completion: { finished in
            self.isTransitioning = false
            if finished {
                self.miniPlayPauseButton.isEnabled = buttonsEnabled
                self.miniCloseButton.isEnabled = buttonsEnabled
                // 収まった先に合わせて、再生画面側の一時的な重ね物
                // (知らせなど) の出し分けを切り替える。
                self.currentPlayer?.miniPlayerSetMiniAppearance(target == 1)
                if target == 0 {
                    navigation.view.isUserInteractionEnabled = true
                }
                if target == 1 {
                    // 収まった配置そのもので測り直して当て直す
                    // (refreshMiniLayout)。動きの間は広げた配置の
                    // 測り値で目標を作っているため、ここで収まった
                    // 状態の値へ差し替える。ずれが残っていた場合は、
                    // 収まりの余韻として短く滑らかに寄せる。
                    self.isTransitioning = true
                    UIView.animate(
                        withDuration: 0.26, delay: 0,
                        options: [.allowUserInteraction, .beginFromCurrentState]
                    ) {
                        self.refreshMiniLayout()
                    } completion: { corrected in
                        // 途中で掴み直された場合は、そちらが
                        // 切り替え中フラグを持ち続ける。
                        if corrected {
                            self.isTransitioning = false
                            // 小さい窓に収まったので、ボタンを
                            // 出し直し、薄れる予約を張る。
                            self.revealMiniChrome()
                        }
                    }
                } else {
                    // 切り替えの間に画面の大きさが変わっていた
                    // 場合に備え、収まった配置で一度合わせ直す。
                    self.hostDidLayout()
                }
            }
            completion?()
        }
    }

    // MARK: - 寸法

    /// 広げた状態の枠 = 持ち主の画面いっぱい。
    private var expandedFrame: CGRect {
        host?.view.bounds ?? .zero
    }

    /// 小さい窓の枠 (今の吸着先の隅)。
    private var miniFrame: CGRect { miniFrame(for: miniAnchor) }

    /// 指定した隅へ吸着させたときの小さい窓の枠。画面の端には
    /// 張り付けず、左右に 16pt、上下に 12pt の間を空ける (下は
    /// 下部バー (中身 56 + 機器の下端分) の上、上は機器の上端
    /// セーフエリアの下)。幅は、つまんで選んだ大きさ
    /// (miniWidthFraction、初期値は画面の 55%)。
    /// 高さは 16:9 決め打ちにせず、測った映像の枠の縦横比に合わせる。
    /// 枠と中身の縦横比が食い違うと、その分だけ映像が上下に見切れる
    /// ため (実機で確認済みの不具合)。
    private func miniFrame(for anchor: MiniAnchor) -> CGRect {
        guard let host else { return .zero }
        let bounds = host.view.bounds
        let width = bounds.width * miniWidthFraction
        let aspect: CGFloat = videoRectInNavView.width > 1
            ? videoRectInNavView.height / videoRectInNavView.width
            : 9.0 / 16.0
        let height = width * aspect
        let x: CGFloat
        switch anchor {
        case .topLeft, .bottomLeft:
            x = 16
        case .topRight, .bottomRight:
            x = bounds.width - width - 16
        }
        let y: CGFloat
        switch anchor {
        case .topLeft, .topRight:
            y = host.view.safeAreaInsets.top + 12
        case .bottomLeft, .bottomRight:
            let windowBottom = host.view.window?.safeAreaInsets.bottom ?? 0
            let barHeight = UIScale.value(56) + windowBottom
            y = bounds.height - barHeight - height - 12
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// 広げた状態 (中身の変換なし) で、映像そのものの範囲の位置を
    /// 測って控える。測り先は、映像の入れ物ではなく、映像が実際に
    /// 描かれている範囲 (AVPlayer は層が絵を描く範囲、VLC は描画
    /// ビューの枠) にする。
    private func measureVideoRect() {
        guard let navigation = navigationController,
              let player = currentPlayer, let playerView = player.view else { return }
        navigation.view.layoutIfNeeded()
        let rect = player.miniPlayerPictureRect
        videoRectInNavView = playerView.convert(rect, to: navigation.view)
    }

    /// 広げた状態の配置にそろえる (変換なし・枠いっぱい)。
    private func layoutExpanded() {
        guard let navigation = navigationController, let host else { return }
        cancelMiniChromeFade()
        miniChromeFaded = false
        let bounds = host.view.bounds
        setWrapperFrame(bounds)
        clipView.layer.cornerRadius = 0
        clipView.layer.borderWidth = 0
        wrapperView.layer.shadowOpacity = 0
        navigation.view.transform = .identity
        navigation.view.bounds = CGRect(origin: .zero, size: bounds.size)
        navigation.view.center = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
        miniPlayPauseButton.alpha = 0
        miniCloseButton.alpha = 0
        miniPlayPauseButton.isEnabled = false
        miniCloseButton.isEnabled = false
    }

    /// 持ち主の画面のレイアウトへの追随 (回転など)。
    /// 広げた状態なら枠を合わせ直して測り直す。小さい窓では、
    /// 収まった配置そのもので測り直して当て直す
    /// (refreshMiniLayout)。
    ///
    /// 測り直しの扱いは2度の実機確認で変遷した。0.7 では、
    /// 完了処理の測り直しが「下部バーの出し分けが変わる途中・
    /// 持ち主のレイアウトの途中」という違う配置状態で走り、
    /// 映像が大きく跳ねた。そこで前回は「収まった後は広げた
    /// 配置の測り値を凍結する」にしたが、広げた配置の値と
    /// 収まった配置での実際の範囲との小さいずれが残り、
    /// 小さい窓の中で映像が少し上に寄った (0.9)。
    /// 今回は、測り直しを「収まった状態が安定してから、測る
    /// ことと当てることを一息に行う」形に限る。測った範囲を
    /// そのまま窓へ写すため、窓の中では映像が窓いっぱいに
    /// 入ることが作りとして保証される (窓の高さは、測った
    /// 映像の縦横比から決まる)。
    func hostDidLayout() {
        guard isActive, !isTransitioning,
              navigationController != nil else { return }
        if isEdgeCollapsed {
            // たたまれている間は、窓を同じ端の外に置いたままにし、
            // ハンドルの置き場所だけ合わせ直す (回転など)。
            let frame = miniFrame
            let toLeft = collapsedToLeft == true
            let x = toLeft ? -frame.width - 8 : (host?.view.bounds.width ?? 0) + 8
            setWrapperFrame(CGRect(
                x: x, y: frame.minY, width: frame.width, height: frame.height))
            layoutEdgeHandle()
            return
        }
        if isMini {
            refreshMiniLayout()
        } else {
            layoutExpanded()
            measureVideoRect()
        }
    }

    /// 収まった小さい窓の配置を、その場の配置で測り直して
    /// 当て直す。先にいまの控えで小さい窓の配置を当てて
    /// (枠を小さい窓の位置に置いて) から、その状態で再生画面
    /// 側の組み立てを落ち着かせて測り直し、もう一度当てる。
    /// 測ることと当てることが同じ配置状態でそろうため、
    /// 広げた配置とのずれは窓の見た目に残らない。
    private func refreshMiniLayout() {
        // 画面の大きさ自体が変わっていたら (回転など)、中身の
        // 割り当てを新しい大きさへ合わせ直してから進む。
        if let navigation = navigationController, let host {
            let size = host.view.bounds.size
            if navigation.view.bounds.size != size {
                navigation.view.transform = .identity
                navigation.view.bounds = CGRect(origin: .zero, size: size)
                navigation.view.center = CGPoint(x: size.width / 2, y: size.height / 2)
            }
        }
        applyProgress(1)
        measureVideoRect()
        applyProgress(1)
        miniPlayPauseButton.isEnabled = true
        miniCloseButton.isEnabled = true
    }

    /// 前面の再生画面への知らせ先を付け替える。
    private func bindPlayer(_ player: MiniPlayerPlayable?) {
        currentPlayer?.miniPlayerPlayStateDidChange = nil
        currentPlayer?.miniPlayerMinimizeRequested = nil
        if let old = currentPlayer, old !== player {
            // 前面でなくなった再生画面は、広げた状態の出し分けへ
            // 戻しておく (前面へ戻ってきたときに付け直す)。
            old.miniPlayerSetMiniAppearance(false)
        }
        currentPlayer = player
        player?.miniPlayerPlayStateDidChange = { [weak self] in
            self?.refreshMiniPlayPauseIcon()
            self?.updateMiniChromeForPlayState()
        }
        // 映像の左上の「⌄」が押されたら小さい窓にする。
        player?.miniPlayerMinimizeRequested = { [weak self] in
            self?.minimize()
        }
        // 前面の再生画面が替わったら、小さい窓かどうかも引き継ぐ。
        player?.miniPlayerSetMiniAppearance(isMini)
        refreshMiniPlayPauseIcon()
        // 前の話・次の話で前面が替わったときも、ボタンは出し直す
        // (新しい再生が始まったことが分かるように)。
        if isMini {
            revealMiniChrome()
        }
    }

    /// 小さい窓の再生/一時停止の絵を、再生中かどうかで切り替える。
    private func refreshMiniPlayPauseIcon() {
        let playing = currentPlayer?.miniPlayerIsPlaying ?? false
        miniPlayPauseButton.setImage(
            UIImage(systemName: playing ? "pause.fill" : "play.fill",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold)),
            for: .normal)
    }

    @objc private func miniPlayPauseTapped() {
        currentPlayer?.miniPlayerTogglePlayPause()
        refreshMiniPlayPauseIcon()
        updateMiniChromeForPlayState()
    }

    // MARK: - 小さい窓のボタンの薄れ

    /// 小さい窓のボタンを出し直し、再生中なら薄れる予約を
    /// 張り直す。収まった直後 (出し入れ・移動・拡縮の完了時) と、
    /// 再生状態が切り替わったときに呼ぶ。一時停止中は予約が
    /// 張られないため、ボタンは出たままになる。
    private func revealMiniChrome() {
        cancelMiniChromeFade()
        if miniChromeFaded {
            miniChromeFaded = false
            if isMini {
                // 薄れの途中・消えた後なら、見た目を滑らかに戻す。
                // 広げた状態では濃さは進み具合側が決めるため、
                // ここでは印を戻すだけにする。
                UIView.animate(withDuration: 0.25, delay: 0,
                               options: [.allowUserInteraction, .beginFromCurrentState]) {
                    self.miniPlayPauseButton.alpha = 1
                    self.miniCloseButton.alpha = 1
                }
            }
        }
        if isMini {
            miniPlayPauseButton.isEnabled = true
            miniCloseButton.isEnabled = true
            miniPlayPauseButton.isUserInteractionEnabled = true
            miniCloseButton.isUserInteractionEnabled = true
        }
        scheduleMiniChromeFade()
    }

    /// 薄れる予約を張り直す。意味があるのは「小さい窓で
    /// 収まっていて、再生中」のときだけ (一時停止中はボタンを
    /// 出したままにするため、予約は張らない)。
    private func scheduleMiniChromeFade() {
        cancelMiniChromeFade()
        guard isMini, currentPlayer?.miniPlayerIsPlaying == true else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.fadeOutMiniChrome()
        }
        miniChromeFadeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + miniChromeFadeDelay, execute: item)
    }

    private func cancelMiniChromeFade() {
        miniChromeFadeWorkItem?.cancel()
        miniChromeFadeWorkItem = nil
    }

    /// ボタンを滑らかに薄れさせる。消えた後はボタンへの触りを
    /// 通すようにし、見えないボタンが小窓のタップ (広げる) を
    /// 邪魔しないようにする。
    private func fadeOutMiniChrome() {
        guard isMini, !isTransitioning, !miniChromeFaded,
              currentPlayer?.miniPlayerIsPlaying == true else { return }
        miniChromeFaded = true
        UIView.animate(withDuration: 0.35, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.miniPlayPauseButton.alpha = 0
            self.miniCloseButton.alpha = 0
        } completion: { _ in
            // 消えたままなら、ボタンへの触りを通す (出し直されて
            // いたら触りは戻っているため触らない)。
            if self.miniChromeFaded {
                self.miniPlayPauseButton.isEnabled = false
                self.miniCloseButton.isEnabled = false
                self.miniPlayPauseButton.isUserInteractionEnabled = false
                self.miniCloseButton.isUserInteractionEnabled = false
            }
        }
    }

    /// 再生/一時停止の切り替わりに合わせて、ボタンの出し方を
    /// 追随させる。一時停止したらボタンを出したままにし、
    /// 再生が始まったら出し直してから薄れる予約を張る
    /// (どちらも revealMiniChrome の予約の張り分けで決まる)。
    private func updateMiniChromeForPlayState() {
        guard isMini, !isTransitioning else { return }
        revealMiniChrome()
    }

    @objc private func miniCloseTapped() {
        close()
    }

    // MARK: - ジェスチャ

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, isMini else { return }
        expand()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, isMini,
              !isEdgeCollapsed, !isTransitioning else { return }
        toggleMiniSize()
    }

    /// 小さい窓の大きさを、最小 (画面幅の 40%) と最大 (90%) の
    /// 間で行き来させる。真ん中 (65%) 以上なら最小へ、未満なら
    /// 最大へ。選んだ大きさは、つまみで変えたときと同じく
    /// 端末に覚える。
    private func toggleMiniSize() {
        let target: CGFloat = miniWidthFraction >= 0.65 ? 0.4 : 0.9
        miniWidthFraction = target
        cancelMiniChromeFade()
        miniChromeFaded = false
        isTransitioning = true
        UIView.animate(
            withDuration: 0.38, delay: 0,
            usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.applyProgress(1)
        } completion: { finished in
            if finished {
                self.isTransitioning = false
                UserDefaults.standard.set(
                    Double(target), forKey: Self.miniWidthFractionKey)
                self.refreshMiniLayout()
                self.revealMiniChrome()
            }
        }
    }

    @objc private func handleEdgeHandleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        restoreFromEdge()
    }

    @objc private func handleEdgeHandlePan(_ gesture: UIPanGestureRecognizer) {
        guard let toLeft = collapsedToLeft else { return }
        let translation = gesture.translation(in: edgeHandleView)
        // 端から内側へ引っ張ったら、タップと同じく元の隅へ戻す。
        let inward = toLeft ? translation.x : -translation.x
        if inward > 12 {
            restoreFromEdge()
        }
    }

    /// 小さい窓を画面の端へたたむ。窓を端の外へ滑らせて退かし、
    /// 矢印のハンドルだけを端に残す。再生は止めない (この窓の
    /// 目的は、再生したまま一覧を操作することなので、YouTube の
    /// 無料版のように止めることはしない)。
    private func collapseMiniToEdge(toLeft: Bool, velocity: CGPoint) {
        guard let host else {
            isTransitioning = false
            return
        }
        collapsedToLeft = toLeft
        collapsedCenterY = wrapperView.frame.midY
        cancelMiniChromeFade()
        let frame = wrapperView.frame
        let targetX = toLeft ? -frame.width - 8 : host.view.bounds.width + 8
        let distance = abs(targetX - frame.minX)
        let speed = max(abs(velocity.x), 500)
        let duration = min(max(Double(distance / speed), 0.18), 0.32)
        isTransitioning = true
        UIView.animate(withDuration: duration, delay: 0,
                       options: [.curveEaseOut, .allowUserInteraction]) {
            self.setWrapperFrame(CGRect(
                x: targetX, y: frame.minY, width: frame.width, height: frame.height))
        } completion: { finished in
            if finished {
                self.isTransitioning = false
                self.layoutEdgeHandle()
                self.edgeHandleView.isHidden = false
                self.bringToFront()
            }
        }
    }

    /// たたんだ小さい窓を、元の隅 (吸着先) へ戻す。
    private func restoreFromEdge() {
        guard isEdgeCollapsed else { return }
        collapsedToLeft = nil
        edgeHandleView.isHidden = true
        let target = miniFrame
        isTransitioning = true
        UIView.animate(
            withDuration: 0.38, delay: 0,
            usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.setWrapperFrame(target)
        } completion: { finished in
            if finished {
                self.isTransitioning = false
                // 戻った位置で測り直して当て直し、映像が窓いっぱいに
                // 戻った状態で終える (吸着の収まりと同じ手順)。
                self.refreshMiniLayout()
                self.revealMiniChrome()
            }
        }
    }

    /// 小さい窓の拡縮 (指2本のつまみ)。縦横比は映像のまま
    /// (高さは測った映像の範囲から決まる)。拡縮の間も、窓は
    /// 吸着中の隅に収まったまま大きさだけが変わり、画面の外へ
    /// 出ない。離したら、その大きさを端末に覚える。
    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard isActive, isMini, let host else { return }
        switch gesture.state {
        case .began:
            isTransitioning = true
            wrapperView.layer.removeAllAnimations()
            // 触っている間はボタンを出したままにする (薄れる
            // 予約は取り消し、消えていたら印を戻す。見た目は
            // この後の applyProgress で戻る)。
            cancelMiniChromeFade()
            miniChromeFaded = false
            miniPlayPauseButton.layer.removeAllAnimations()
            miniCloseButton.layer.removeAllAnimations()
            pinchStartFraction = wrapperView.frame.width
                / max(host.view.bounds.width, 1)
        case .changed:
            miniWidthFraction = min(max(pinchStartFraction * gesture.scale, 0.4), 0.9)
            // 隅に収めた枠へ当て直し、中の映像の写し方も合わせる
            // (収まったときの refreshMiniLayout と同じ手順で、
            // 位置は隅の決まった場所に保つ)。
            applyProgress(1)
            measureVideoRect()
            applyProgress(1)
        case .ended, .cancelled:
            UserDefaults.standard.set(
                Double(miniWidthFraction), forKey: Self.miniWidthFractionKey)
            isTransitioning = false
            refreshMiniLayout()
            // 拡縮が収まったので、ボタンを出し直して薄れる
            // 予約を張り直す。
            revealMiniChrome()
        default:
            break
        }
    }

    /// 引っ張りの掴み始め (下へ引く動きと左端スワイプで共通)。
    /// 切り替えの途中だったら、見えている位置から引き継ぐ
    /// (枠の表示上の大きさから進み具合を逆算する)。
    /// allowsMiniMove は、収まった小さい窓を掴んだときに「窓の
    /// 移動」へつなぐかどうか (下へ引く動きだけが対象で、
    /// 左端スワイプは広げた状態からしか始めない)。
    private func beginProgressDrag(allowsMiniMove: Bool) {
        isTransitioning = true
        // 引っ張りの間はボタンを出したままにする (薄れる
        // 予約は取り消し、消えていたら印を戻す。見た目は
        // この後の applyProgress で戻る)。
        cancelMiniChromeFade()
        miniChromeFaded = false
        miniPlayPauseButton.layer.removeAllAnimations()
        miniCloseButton.layer.removeAllAnimations()
        wrapperView.layer.removeAllAnimations()
        navigationController?.view.layer.removeAllAnimations()
        let presentationWidth = wrapperView.layer.presentation()?.frame.width ?? wrapperView.frame.width
        let expandedWidth = max(expandedFrame.width, 1)
        let miniWidth = max(miniFrame.width, 1)
        // 幅の割合は「縮小の形の進み具合」そのもの。引っ張りの
        // 進み具合へは、shrinkAmount の逆向きに換算し直す
        // (形は引っ張り距離の前半で決まるため、幅から素直に
        // 戻すと進み具合を取り違える)。
        let shrinkFraction = min(max(
            (expandedWidth - presentationWidth) / max(expandedWidth - miniWidth, 1), 0), 1)
        dragStartProgress = shrinkPortion * (1 - sqrt(1 - shrinkFraction))
        if shrinkFraction > 0 {
            navigationController?.view.isUserInteractionEnabled = false
        }
        if shrinkFraction <= 0.001 {
            // 広げた状態で落ち着いているところからの引っ張り
            // 始め。minimize と同じく、切り取りの基準をいまの
            // 配置で測り直す。
            layoutExpanded()
            measureVideoRect()
        }
        dragBarStateApplied = false
        // 収まり先が小さい窓で、見た目も半分以上小さい窓に
        // 寄っているなら、引っ張りは「窓の移動」にする。
        // 進み具合では引き継がず、先に小さい窓の配置へ
        // ぴたりと収めてから、窓を中身ごと固まりとして
        // 指に付ける。進み具合で引き継ぐと、上へ引っ張った
        // ときに窓の中で映像だけが滑って動き、離すと
        // 広がってしまった (実機 0.9 で確認)。
        // まだ広げた姿に近い途中 (形の半分未満) は、従来
        // どおり進み具合で引き継ぐ (縮める操作の続きとして
        // 扱う)。
        miniMoveDrag = allowsMiniMove && isMini && shrinkFraction >= 0.5
        if miniMoveDrag {
            applyProgress(1)
            // 縮小の途中で掴んだ場合に備え、収まったときの
            // 出し分け (情報欄を隠す等) もここで済ませる。
            currentPlayer?.miniPlayerSetMiniAppearance(true)
            miniPlayPauseButton.isEnabled = true
            miniCloseButton.isEnabled = true
            miniDragStartOrigin = wrapperView.frame.origin
        } else {
            applyProgress(dragStartProgress)
        }
    }

    /// 左端から右へのスワイプ。下へ引く動き (handlePan) の
    /// 縦横を読み替えたもので、進み具合・収まり先の決め方・
    /// バネへの引き継ぎは下へ引く動きと同じ。収まった先は
    /// 「⌄」と同じ小さい窓で、再生は止めない。
    @objc private func handleEdgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard isActive, let host else { return }
        switch gesture.state {
        case .began:
            beginProgressDrag(allowsMiniMove: false)
        case .changed:
            let translation = gesture.translation(in: host.view)
            let progress = min(max(dragStartProgress + translation.x / dragDistance, 0), 1)
            applyProgress(progress)
            // 縮小の形が決まった後の距離は、下へ引く動きと
            // 同じく、窓が指に付いて動く時間にする (横が
            // 過ぎた距離そのまま、縦は過ぎた割合に応じて)。
            if progress > shrinkPortion {
                let followX = (progress - shrinkPortion) * dragDistance
                let followRatio = (progress - shrinkPortion) / (1 - shrinkPortion)
                setWrapperFrame(wrapperView.frame.offsetBy(
                    dx: followX, dy: translation.y * followRatio))
            }
            // 半分を過ぎたら下部バーの出し分けも先に切り替える。
            if progress >= 0.5, !dragBarStateApplied {
                dragBarStateApplied = true
                host.setPlayerOverlayExpanded(false)
            } else if progress < 0.5, dragBarStateApplied {
                dragBarStateApplied = false
                host.setPlayerOverlayExpanded(true)
            }
        case .ended, .cancelled:
            let translation = gesture.translation(in: host.view)
            let progress = min(max(dragStartProgress + translation.x / dragDistance, 0), 1)
            let velocity = gesture.velocity(in: host.view)
            // 収まり先: 進み具合が半分を過ぎたか、右向きの勢いが
            // 強ければ小さい窓、逆なら広げた状態 (下へ引く動きと
            // 同じ決め方を横向きに読み替えたもの)。
            let toMini: Bool
            if abs(velocity.x) > 550 {
                toMini = velocity.x > 0
            } else {
                toMini = progress >= 0.5
            }
            isMini = toMini
            host.setPlayerOverlayExpanded(!toMini)
            let remaining = abs((toMini ? 1 : 0) - progress) * dragDistance
            let springVelocity = remaining > 1
                ? min(abs(velocity.x) / remaining, 3) : 0
            animateProgress(to: toMini ? 1 : 0, initialVelocity: springVelocity)
        default:
            break
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard isActive, let host else { return }
        switch gesture.state {
        case .began:
            beginProgressDrag(allowsMiniMove: true)
        case .changed:
            if miniMoveDrag {
                moveMiniWindow(by: gesture.translation(in: host.view))
                remapMiniContentKeepingPosition()
                return
            }
            let translation = gesture.translation(in: host.view)
            // 引っ張る距離の目安は、広げる方向も縮める方向も同じ
            // くらいにする (dragDistance で端から端まで)。
            let progress = min(max(dragStartProgress + translation.y / dragDistance, 0), 1)
            applyProgress(progress)
            // 縮小の形が決まった後 (進み具合が shrinkPortion を
            // 過ぎた分) の距離は、小さい窓が指に付いて動く時間に
            // する。縦は過ぎた距離そのまま、横は過ぎた割合に
            // 応じて指の横移動へ付いてくる (YouTube の引き下げ
            // では、形が決まった後の窓は指の動きに付いてくる)。
            if progress > shrinkPortion {
                let followY = (progress - shrinkPortion) * dragDistance
                let followRatio = (progress - shrinkPortion) / (1 - shrinkPortion)
                setWrapperFrame(wrapperView.frame.offsetBy(
                    dx: translation.x * followRatio, dy: followY))
            }
            // 半分を過ぎたら下部バーの出し分けも先に切り替える
            // (収まり先に合わせておくと、指を離したときの段差が減る)。
            if progress >= 0.5, !dragBarStateApplied {
                dragBarStateApplied = true
                host.setPlayerOverlayExpanded(false)
            } else if progress < 0.5, dragBarStateApplied {
                dragBarStateApplied = false
                host.setPlayerOverlayExpanded(true)
            }
        case .ended, .cancelled:
            if miniMoveDrag {
                miniMoveDrag = false
                finishMiniDrag(gesture)
                return
            }
            let translation = gesture.translation(in: host.view)
            let progress = min(max(dragStartProgress + translation.y / dragDistance, 0), 1)
            let velocity = gesture.velocity(in: host.view)
            // 収まり先: 進み具合が半分を過ぎたか、下向きの勢いが
            // 強ければ小さい窓、逆なら広げた状態。
            let toMini: Bool
            if abs(velocity.y) > 550 {
                toMini = velocity.y > 0
            } else {
                toMini = progress >= 0.5
            }
            isMini = toMini
            host.setPlayerOverlayExpanded(!toMini)
            // 指の勢いをバネへ引き継ぐ (残りの距離に対する割合)。
            // 勢いがそのままアニメーションの初速になると、離した
            // 瞬間に速度が段になって跳ねない。
            let remaining = abs((toMini ? 1 : 0) - progress) * dragDistance
            let springVelocity = remaining > 1
                ? min(abs(velocity.y) / remaining, 3) : 0
            animateProgress(to: toMini ? 1 : 0, initialVelocity: springVelocity)
        default:
            break
        }
    }

    /// 小さい窓の移動: 窓の枠を、指の移動量だけずらす。映像の
    /// 切り取りは枠の中の話なので、枠ごと動かせば映像も付いて
    /// くる。画面の外へは、半分までなら出してよいことにする。
    private func moveMiniWindow(by translation: CGPoint) {
        guard let host else { return }
        let size = wrapperView.frame.size
        let bounds = host.view.bounds
        var origin = CGPoint(
            x: miniDragStartOrigin.x + translation.x,
            y: miniDragStartOrigin.y + translation.y)
        origin.x = min(max(origin.x, -size.width * 0.5), bounds.width - size.width * 0.5)
        origin.y = min(max(origin.y, 0), bounds.height - size.height * 0.5)
        setWrapperFrame(CGRect(origin: origin, size: size))
    }

    /// 小さい窓の移動の最中に、枠の位置はそのままに、中身の
    /// 写し方だけをいまの位置で測り直して当て直す。
    /// 窓を画面の中で動かすと、再生画面側の組み立て (映像の
    /// 高さや位置を決める計算) が、入れ物の画面内での位置に
    /// 付いてくるセーフエリア加算で少しずつ動き、映像の範囲が
    /// 中身の中でずれる。上へ動かしたときは映像が下へ寄り、
    /// 窓の上に黒い線が出た (実機の指摘)。写し方を固定した
    /// ままだと、そのずれがそのまま窓の中の寄りになるため、
    /// 動かすたびに「いまの位置で測った範囲を窓へ写す」ことを
    /// 繰り返し、方向によらず映像が窓いっぱいのまま付いて
    /// くるようにする (収まったときの refreshMiniLayout と
    /// 同じ考え方で、位置だけは指の先を保つ)。
    private func remapMiniContentKeepingPosition() {
        guard let navigation = navigationController else { return }
        let origin = wrapperView.frame.origin
        measureVideoRect()
        let value = values(forProgress: 1)
        setWrapperFrame(CGRect(origin: origin, size: value.frame.size))
        navigation.view.transform = CGAffineTransform(scaleX: value.scale, y: value.scale)
        navigation.view.center = value.center
    }

    /// 小さい窓の移動を離したときの収まり先。ほぼ動いていない
    /// 押しはタップと同じく広げる。それ以外は小さい窓のまま、
    /// 隅へ吸着させる。行き先の隅は、離した瞬間の勢いで決める:
    /// 速くはじいたときは、勢いの先 (少し先の見込み位置) に
    /// 一番近い隅へ向かい、勢いのまま減速しながら滑って収まる。
    /// 止まっている・ゆっくりのときは、窓の中心に一番近い隅へ。
    /// 収まりのバネは行き過ぎない強さ (damping 1.0) にし、
    /// 収まり先へ向かう向きの勢いは初速として引き継ぐ (以前は
    /// damping 0.85・勢いなしで、急に吸い付く感じだった)。
    /// (上へ引っ張る・はじく操作で広げることはしない。広げるのは
    /// タップだけ。実機 0.9 の指摘で決めた形。)
    private func finishMiniDrag(_ gesture: UIPanGestureRecognizer) {
        guard let host else {
            isTransitioning = false
            return
        }
        let translation = gesture.translation(in: host.view)
        let movement = hypot(translation.x, translation.y)
        if movement < 10 {
            // 広げる側のアニメーションが、切り替え中フラグの
            // 管理を引き継ぐ。
            isTransitioning = false
            expand()
            return
        }
        let velocity = gesture.velocity(in: host.view)
        let speed = hypot(velocity.x, velocity.y)
        let center = CGPoint(x: wrapperView.frame.midX, y: wrapperView.frame.midY)
        // 下へのスワイプで消す判定 (終わり方は×と同じ)。
        // 初版 (0.67) は弾き 1100pt/秒・下引き +48pt で、実機で
        // 「なかなか消えない」と重かったため、判定を軽くした。
        // - 速く下へ弾いた: 下向きの勢いが 650pt/秒以上あり、
        //   横の勢いよりはっきり大きいとき。斜め下の隅へ
        //   弾く操作は縦横の勢いが近くなるため、消す側には
        //   入らない。
        // - 下へ引いた: 窓の中心が下の隅の収まり位置より
        //   十分下 (+40pt) まで来たとき。または、少し下
        //   (+16pt) を過ぎた状態で、下向きに 300pt/秒以上の
        //   勢いを残して離したとき。隅へ寄せるだけの移動は、
        //   中心が収まり位置付近で止まり、離す瞬間の勢いも
        //   落ちるため、通常の移動とは取り違えない。
        let bottomCenterY = miniFrame(for: .bottomLeft).midY
        let flickedDown = velocity.y >= 650 && velocity.y > abs(velocity.x) * 1.3
        let pulledDown = translation.y > 30
            && (center.y > bottomCenterY + 40
                || (center.y > bottomCenterY + 16 && velocity.y >= 300))
        if flickedDown || pulledDown {
            dismissMiniBySwipe(velocity: velocity)
            return
        }
        // 端へたたむ判定 (消す判定の次、隅への吸着より先に見る)。
        // - 端へ向けて速くはじいた: 横の勢いが 800pt/秒以上あり、
        //   縦の勢いよりはっきり大きいとき。その向きの端へ。
        // - 端で離した: 窓の中心が、端から窓の幅の 30% 未満まで
        //   寄っているとき (窓の半分以上が端の外へ出ている状態)。
        // たたんでも再生は続ける (collapseMiniToEdge)。
        if abs(velocity.x) >= 800 && abs(velocity.x) > abs(velocity.y) * 1.5 {
            collapseMiniToEdge(toLeft: velocity.x < 0, velocity: velocity)
            return
        }
        if center.x < wrapperView.frame.width * 0.30 {
            collapseMiniToEdge(toLeft: true, velocity: velocity)
            return
        }
        if center.x > host.view.bounds.width - wrapperView.frame.width * 0.30 {
            collapseMiniToEdge(toLeft: false, velocity: velocity)
            return
        }
        // 行き先を測る基準点。はじいたときは勢いの少し先、
        // それ以外は今の中心。
        let aim = speed > 700
            ? CGPoint(x: center.x + velocity.x * 0.22,
                      y: center.y + velocity.y * 0.22)
            : center
        var best = miniAnchor
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for anchor in [MiniAnchor.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let frame = miniFrame(for: anchor)
            let distance = hypot(frame.midX - aim.x, frame.midY - aim.y)
            if distance < bestDistance {
                bestDistance = distance
                best = anchor
            }
        }
        miniAnchor = best
        let target = miniFrame
        // 収まり先へ向かう向きの勢いを、バネの初速として引き継ぐ
        // (全体の距離に対する割合)。勢いが無いときは 0 のまま、
        // 緩やかに寄って収まる。
        let toTarget = CGPoint(x: target.midX - center.x, y: target.midY - center.y)
        let distance = hypot(toTarget.x, toTarget.y)
        var springVelocity: CGFloat = 0
        if distance > 1 {
            let toward = (velocity.x * toTarget.x + velocity.y * toTarget.y) / distance
            if toward > 0 {
                springVelocity = min(toward / distance, 3)
            }
        }
        // 収まりの時間は、出し入れの収まりと合わせて当初の
        // 3 割ほど長くする (バネの柔らかさと勢いの引き継ぎは
        // そのまま)。
        let duration: TimeInterval = (speed > 700
            ? min(max(distance / max(speed, 400), 0.28), 0.6)
            : 0.42) * 1.3
        isTransitioning = true
        UIView.animate(
            withDuration: duration, delay: 0,
            usingSpringWithDamping: 1.0, initialSpringVelocity: springVelocity,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.setWrapperFrame(target)
        } completion: { finished in
            // 途中で掴み直された場合は、そちらの引っ張りが
            // 切り替え中フラグを持ち続ける。
            if finished {
                self.isTransitioning = false
                // 吸着の動きの間にも、再生画面側の組み立ては
                // 窓の位置に付いて動きうる。収まった位置で
                // 測り直して当て直し、映像が窓いっぱいに
                // 戻った状態で終える (ボタン受け付け直しも
                // refreshMiniLayout の中で行う)。
                self.refreshMiniLayout()
                // 移動が収まったので、ボタンを出し直して
                // 薄れる予約を張り直す。
                self.revealMiniChrome()
            }
        }
    }

    /// 下へのスワイプで小さい窓を消す。窓を画面の下端の外へ
    /// 滑らせてから、×と同じ片付け (removeSession) を行う。
    /// 滑る速さは、離したときの下向きの勢いを引き継ぐ。
    /// 滑っている間は、窓が下部バーの後ろを通るようにする
    /// (YouTube の実物の見え方)。前面へ戻す処理は片付けまで
    /// 止める (isSwipeDismissing)。
    private func dismissMiniBySwipe(velocity: CGPoint) {
        guard let host, let closing = navigationController else {
            isTransitioning = false
            return
        }
        isSwipeDismissing = true
        sendBehindBar()
        cancelMiniChromeFade()
        let frame = wrapperView.frame
        let distance = host.view.bounds.height - frame.minY + 24
        let speed = max(abs(velocity.y), 500)
        let duration = min(max(Double(distance / speed), 0.16), 0.32)
        UIView.animate(withDuration: duration, delay: 0,
                       options: [.curveEaseIn, .allowUserInteraction]) {
            self.setWrapperFrame(frame.offsetBy(dx: 0, dy: distance))
        } completion: { _ in
            // 閉じ終わる前に別の再生が始まっていたら、そちらは
            // 片付けない (×の閉じ方と同じ取り違え防止)。
            if self.navigationController === closing {
                self.removeSession()
            }
        }
    }

    private func lerp(_ from: CGFloat, _ to: CGFloat, _ t: CGFloat) -> CGFloat {
        from + (to - from) * t
    }
}

// MARK: - ジェスチャの受け付け判定

extension MiniPlayerOverlayController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard isActive, let player = currentPlayer else { return false }
        if gestureRecognizer === tapGesture {
            // 小さい窓のときだけ、タップで広げる。
            return isMini
        }
        if gestureRecognizer === doubleTapGesture {
            // 大きさの切り替えも、収まった小さい窓のときだけ受ける。
            return isMini && !isEdgeCollapsed && !isTransitioning
        }
        if gestureRecognizer === pinchGesture {
            // 拡縮は、収まった小さい窓のときだけ受ける (切り替えの
            // 途中や引っ張りの最中とは取り合わない)。
            return isMini && !isTransitioning && !isEdgeCollapsed
        }
        if gestureRecognizer === edgePanGesture {
            // 左端スワイプは、広げた状態のときだけ受ける (小さい
            // 窓の間と、端にたたまれている間は対象外)。全画面の
            // 間と、前面が再生画面でない間も対象外 (下へ引く
            // 動きの広げた状態の条件と同じ)。
            guard !isMini, !isEdgeCollapsed,
                  !player.miniPlayerIsFullscreen,
                  let navigation = navigationController,
                  navigation.topViewController is MiniPlayerPlayable
            else { return false }
            // 映像の下の帯 (シークバーと操作の列がある高さ) で
            // 始まった指は、シーク側の操作に任せる。
            let location = gestureRecognizer.location(in: navigation.view)
            if videoRectInNavView.contains(location),
               location.y > videoRectInNavView.maxY - 64 {
                return false
            }
            // 右向きがはっきり勝っているときだけ受ける (縦の
            // 引き下げとは判定を分ける)。
            let velocity = edgePanGesture.velocity(in: navigation.view)
            return velocity.x > 40 && velocity.x > abs(velocity.y) * 1.1
        }
        guard gestureRecognizer === panGesture else { return false }
        if isMini {
            // 小さい窓からは、どこを掴んでも引っ張れる。
            // たたまれている間は窓が画面の外なので、対象にしない。
            return !isEdgeCollapsed
        }
        // 広げた状態では、映像の上から始まる下向きの引っ張りだけを
        // 受ける (情報欄のスクロールやシークの操作と取り合わない)。
        // 全画面の間と、前面が再生画面でない間 (シリーズ詳細などを
        // 開いている間) は対象外。
        guard !player.miniPlayerIsFullscreen,
              let navigation = navigationController,
              navigation.topViewController is MiniPlayerPlayable else { return false }
        let location = gestureRecognizer.location(in: navigation.view)
        guard videoRectInNavView.contains(location) else { return false }
        let velocity = panGesture.velocity(in: navigation.view)
        return velocity.y > 40 && velocity.y > abs(velocity.x) * 1.1
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        // 小さい窓のボタンへの触りは、広げるタップには渡さない
        // (タップで広げるのは映像の部分だけにし、ボタンはボタン
        // のまま効かせる)。
        // 引っ張りの方はボタンから始まっても受ける。ボタンの
        // 44pt 四方は窓の隅にあり、窓を掴む指がかかりやすい。
        // 以前は引っ張りも渡さなかったため、隅を掴むと窓が
        // 動き出さず、一覧のスクロールに負けたように感じた。
        // 動かさずに離せばボタンとして効き、動かせば引っ張りが
        // 始まってボタンの触りは取り消される (cancelsTouchesInView)。
        if gestureRecognizer === tapGesture || gestureRecognizer === doubleTapGesture {
            var view = touch.view
            while let current = view {
                if current === miniPlayPauseButton || current === miniCloseButton {
                    return false
                }
                view = current.superview
            }
        }
        return true
    }
}

// MARK: - 再生画面の積み重なりへの追随

extension MiniPlayerOverlayController: UINavigationControllerDelegate {
    /// 前の話・次の話で再生画面が積まれたり戻ったりしたら、
    /// 前面の再生画面への知らせ先を付け替える。
    func navigationController(
        _ navigationController: UINavigationController,
        didShow viewController: UIViewController,
        animated: Bool
    ) {
        bindPlayer(viewController as? MiniPlayerPlayable ?? navigationController.viewControllers.last as? MiniPlayerPlayable)
        // 積まれた先が再生画面でない画面 (シリーズ詳細など) の間は、
        // 引っ張りの測り先がずれるため、広げた状態で測り直しておく。
        if !isMini {
            measureVideoRect()
        }
    }
}

// MARK: - 一覧側からの入口

extension MainTabBarController {
    /// 録画の再生画面を、常駐の入れ物で開く。
    func presentRecordedPlayer(_ player: PlayerViewController) {
        miniPlayerOverlay.present(player: player, host: self)
    }

    /// 生放送の再生画面を、常駐の入れ物で開く。録画と同じ入れ物で、
    /// 開くときに残っていた再生は入れ物側で片付ける (再生は常に1つ)。
    func presentLivePlayer(_ player: MiniPlayerPlayable) {
        miniPlayerOverlay.present(player: player, host: self)
    }

    /// 小さい窓で残っている再生を止めて片付ける。
    /// 別の再生を開くときに呼ぶ (再生は常に1つだけ)。
    func closeMiniPlayerSession() {
        miniPlayerOverlay.closeSession()
    }
}

extension UIViewController {
    /// 録画の再生を開く。一覧などタブの中の画面からは常駐の入れ物で
    /// 開き、入れ物の持ち主にたどり着けない場所 (初期設定の流れなど)
    /// では、今までどおり自分のナビゲーションへ押し込む。
    func openRecordedPlayer(_ player: PlayerViewController) {
        if let main = mainTabBarController {
            main.presentRecordedPlayer(player)
        } else {
            navigationController?.pushViewController(player, animated: true)
        }
    }

    /// 生放送の再生を開く。録画と同じく、タブの中の画面からは常駐の
    /// 入れ物で開き (小さい窓にできる)、入れ物の持ち主にたどり
    /// 着けない場所では今までどおり自分のナビゲーションへ押し込む。
    func openLivePlayer(_ player: UIViewController) {
        if let main = mainTabBarController,
           let playable = player as? MiniPlayerPlayable {
            main.presentLivePlayer(playable)
        } else {
            navigationController?.pushViewController(player, animated: true)
        }
    }
}
