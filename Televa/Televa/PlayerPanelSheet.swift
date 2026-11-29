import UIKit

/// 再生画面のパネル (チャンネル・コメント・シリーズ・Twitter・説明) の
/// 入れ物。
///
/// 以前は下からせり上がるシート (pageSheet) で開いていたが、iOS 26 では
/// シートが四方に余白のある浮いた半透明の窓になり、映像の両端が
/// はみ出して見えたため、シートとしての提示はやめた (2026-11-28 の
/// ユーザーの実機判断)。
///
/// 代わりの形: 映像は上に残したまま、映像の下の領域 (普段は番組情報が
/// 出る場所) の中身を、この入れ物に切り替える。ページ移動のように
/// 領域ごと切り替わり、浮く・透ける・余白のある窓にはならない。
/// 頭に題名と×を持ち、×で閉じると番組情報に戻る (戻す処理はホスト側が
/// onClose で持つ)。中身はホストが渡したビューをそのまま敷くだけで、
/// 出し分けや状態の管理はホスト側が持つ。
/// 頭の上部中央には、下へ引くと閉じられる合図の小さな横棒を置く
/// (YouTube のコメント欄と同じ)。棒は見た目だけの部品で、引く操作は
/// 見出しの部分の下スワイプとして下の仕組みが受ける。
/// 閉じ方は×のほかに、下スワイプでも閉じられる (YouTube のパネルと
/// 同じ)。中身のスクロールとの競合を避けるため、閉じるのは
/// 「見出しの部分の下スワイプ」と「中身の一覧が先頭にあるときの
/// 下スワイプ」だけ。一覧の途中からの下スワイプは、通常の
/// スクロールとして扱い、閉じない。
/// パネル同士は横スワイプでも行き来できる (YouTube のパネルと同じ)。
/// 頭には今のパネルの題名の両隣に、隣のパネルの名前を薄く出す
/// (タップでも切り替わる)。横スワイプは横向きの動きがはっきり
/// 大きいときだけ受け、下スワイプで閉じる動きや中身の縦スクロール
/// とは取り合わない。
final class PlayerPanelContainerView: UIView {
    private let titleLabel = UILabel()
    /// 頭の題名の両隣に出る、隣のパネルの名前 (薄い文字)。
    private let previousTitleLabel = UILabel()
    private let nextTitleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    /// 下へ引くと閉じられる合図の横棒 (上部中央)。見た目だけの部品。
    private let grabBar = UIView()
    private var contentView: UIView?

    /// ×が押されたときの知らせ。閉じる処理 (番組情報へ戻す・入れ物を
    /// 隠す) はホスト側が行う。下スワイプで閉じるときも同じ知らせ。
    var onClose: (() -> Void)?

    /// 横スワイプ (と頭の隣の名前のタップ) で、隣のパネルへの
    /// 切り替えを知らせる (方向: -1 = 前、+1 = 次)。実際の
    /// 切り替え (中身の差し替え) はホスト側が showContent で行う。
    var onSwipeToNeighbor: ((Int) -> Void)?
    /// パネルの並び (題名) と現在の位置。ホストがパネルを開く
    /// ときに setPanelNavigation で渡す。頭の隣の名前の表示と、
    /// 横スワイプの行き先判定に使う。
    private var panelTitles: [String] = []
    private var currentPanelIndex = 0
    /// 横スワイプで切り替える最中かどうか。
    private var isSwitchAnimating = false
    /// 切り替えの入場で、中身をどちらから滑り込ませるか。
    /// showContent が消費する (0 は切り替えでない通常の開き方)。
    private var pendingSwitchDirection = 0

    /// 見出しの部分の高さ (閉じるボタンの下端 + 中身との間)。
    /// ここから始まる下スワイプは、常時「閉じる」に使う。
    private let headerHeight: CGFloat = 56
    /// 下スワイプで閉じる操作。
    private let closePanGesture = UIPanGestureRecognizer()
    /// 引っ張りの最中に止めている、中身のスクロール。
    private weak var dragLockedScrollView: UIScrollView?
    /// 閉じる動きの最中かどうか (二重に閉じないため)。
    private var isCloseAnimating = false
    /// 横スワイプで隣のパネルへ切り替える操作。
    private let switchPanGesture = UIPanGestureRecognizer()
    /// 横スワイプの引っ張りの最中に止めている、中身のスクロール。
    private weak var switchLockedScrollView: UIScrollView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppPalette.background

        titleLabel.font = .scaledSystemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        // 題名の両隣に出る、隣のパネルの名前。タップでも切り替わる。
        // 名前が無い側は出さない (setPanelNavigation で切り替える)。
        for (label, action) in [
            (previousTitleLabel, #selector(previousTitleTapped)),
            (nextTitleLabel, #selector(nextTitleTapped)),
        ] {
            label.font = .scaledSystemFont(ofSize: 14, weight: .regular)
            label.textColor = AppPalette.secondaryText
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.isUserInteractionEnabled = true
            label.addGestureRecognizer(UITapGestureRecognizer(target: self, action: action))
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
        }

        // 閉じるボタンは、薄い地の円に× (従来のシートの頭と同じ形)。
        closeButton.setImage(
            UIImage(systemName: "xmark",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)),
            for: .normal)
        closeButton.tintColor = AppPalette.text
        closeButton.backgroundColor = AppPalette.pressed
        closeButton.layer.cornerRadius = 16
        closeButton.accessibilityLabel = "閉じる"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)

        // 下へ引くと閉じられる合図の横棒。上部中央に短く置く。
        // 触っても操作は親 (この入れ物) の下スワイプが受けるため、
        // 棒自体は触らせない (見た目だけ)。
        grabBar.backgroundColor = AppPalette.secondaryText
        grabBar.layer.cornerRadius = 2.5
        grabBar.isUserInteractionEnabled = false
        grabBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grabBar)

        NSLayoutConstraint.activate([
            grabBar.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            grabBar.centerXAnchor.constraint(equalTo: centerXAnchor),
            grabBar.widthAnchor.constraint(equalToConstant: 36),
            grabBar.heightAnchor.constraint(equalToConstant: 5),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 32),
            closeButton.heightAnchor.constraint(equalToConstant: 32),
            // 題名は頭の中央に置き、両隣に隣のパネルの名前を出す。
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            previousTitleLabel.trailingAnchor.constraint(equalTo: titleLabel.leadingAnchor, constant: -12),
            previousTitleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            previousTitleLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            nextTitleLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 12),
            nextTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -12),
            nextTitleLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        ])

        closePanGesture.addTarget(self, action: #selector(handleClosePan(_:)))
        closePanGesture.delegate = self
        addGestureRecognizer(closePanGesture)
        switchPanGesture.addTarget(self, action: #selector(handleSwitchPan(_:)))
        switchPanGesture.delegate = self
        addGestureRecognizer(switchPanGesture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 題名と中身を差し替える。中身のビューはここへ移る。
    func showContent(title: String, contentView: UIView) {
        // 前のパネルの閉じる動きや引っ張りのずらしが残っていたら戻す。
        isCloseAnimating = false
        transform = .identity
        titleLabel.text = title
        clearContent()
        self.contentView = contentView
        // 前の切り替えで付けた中身のずらしや透けが残っていたら戻す。
        contentView.transform = .identity
        contentView.alpha = 1
        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 10),
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
        ])
        // 横スワイプの切り替えで開かれた場合は、切り替え方向の先から
        // 滑り込ませる (今の中身が滑り出た続きの動きに見えるように)。
        if pendingSwitchDirection != 0 {
            let direction = pendingSwitchDirection
            pendingSwitchDirection = 0
            layoutIfNeeded()
            contentView.transform = CGAffineTransform(
                translationX: CGFloat(direction) * 90, y: 0)
            contentView.alpha = 0
            UIView.animate(withDuration: 0.22, delay: 0,
                           options: [.curveEaseOut, .allowUserInteraction]) {
                contentView.transform = .identity
                contentView.alpha = 1
            }
        }
    }

    /// パネルの並びと現在の位置を渡す。頭の題名の両隣に、隣の
    /// パネルの名前を出す (端では片側だけ、並びが無い・1つだけの
    /// ときは両側とも出さない)。
    func setPanelNavigation(titles: [String], currentIndex: Int) {
        panelTitles = titles
        currentPanelIndex = currentIndex
        if titles.indices.contains(currentIndex - 1) {
            previousTitleLabel.text = titles[currentIndex - 1]
            previousTitleLabel.isHidden = false
        } else {
            previousTitleLabel.text = nil
            previousTitleLabel.isHidden = true
        }
        if titles.indices.contains(currentIndex + 1) {
            nextTitleLabel.text = titles[currentIndex + 1]
            nextTitleLabel.isHidden = false
        } else {
            nextTitleLabel.text = nil
            nextTitleLabel.isHidden = true
        }
    }

    @objc private func previousTitleTapped() {
        switchToNeighbor(direction: -1)
    }

    @objc private func nextTitleTapped() {
        switchToNeighbor(direction: 1)
    }

    private func hasNeighbor(direction: Int) -> Bool {
        panelTitles.indices.contains(currentPanelIndex + direction)
    }

    /// 隣のパネルへ切り替える (横スワイプの確定と、頭の隣の名前の
    /// タップで共通)。今の中身を横へ滑らせて消し、ホストへ知らせる。
    /// 新しい中身は showContent の側で、切り替え方向から滑り込む。
    private func switchToNeighbor(direction: Int) {
        guard hasNeighbor(direction: direction), !isSwitchAnimating,
              !isCloseAnimating, let outgoing = contentView else { return }
        isSwitchAnimating = true
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.curveEaseIn, .allowUserInteraction]) {
            outgoing.transform = CGAffineTransform(
                translationX: CGFloat(-direction) * 90, y: 0)
            outgoing.alpha = 0
        } completion: { [weak self] _ in
            guard let self else { return }
            self.pendingSwitchDirection = direction
            self.isSwitchAnimating = false
            self.onSwipeToNeighbor?(direction)
            // ホストが切り替えなかった場合 (中身が差し替わらなかった
            // 場合) は、滑らせた中身を元の表示へ戻す。
            if self.pendingSwitchDirection != 0, self.contentView === outgoing {
                self.pendingSwitchDirection = 0
                UIView.animate(withDuration: 0.2, delay: 0,
                               options: [.allowUserInteraction]) {
                    outgoing.transform = .identity
                    outgoing.alpha = 1
                }
            }
        }
    }

    /// 題名を後から差し替える (コメント数の確定など)。
    func updateTitle(_ title: String) {
        titleLabel.text = title
    }

    /// 中身を外す (ビュー自体はホストが持ち続ける)。
    func clearContent() {
        contentView?.removeFromSuperview()
        contentView = nil
    }

    @objc private func closeTapped() {
        onClose?()
    }

    // MARK: - 下スワイプで閉じる

    @objc private func handleClosePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            // 中身のスクロールと同時に始まっているため、こちらが
            // 引き受けた時点でスクロールを止める (一覧が一緒に
            // びよんと伸びないように)。
            if let scrollView = dragLockedScrollView ?? scrollViewUnderTouch(of: gesture) {
                scrollView.isScrollEnabled = false
                dragLockedScrollView = scrollView
            }
        case .changed:
            let translation = gesture.translation(in: self)
            // 下へだけ付いてくる (上へは動かさない)。
            transform = CGAffineTransform(translationX: 0, y: max(0, translation.y))
        case .ended, .cancelled:
            let translation = gesture.translation(in: self)
            let velocity = gesture.velocity(in: self)
            releaseDragLockedScrollView()
            if translation.y > 90 || velocity.y > 500 {
                closeBySwipe()
            } else {
                // 閉じるほどではないので、元の位置へ滑らかに戻す。
                UIView.animate(
                    withDuration: 0.3, delay: 0,
                    usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.transform = .identity
                }
            }
        default:
            break
        }
    }

    // MARK: - 横スワイプで隣のパネルへ

    @objc private func handleSwitchPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            // 中身のスクロールと同時に始まっているため、こちらが
            // 引き受けた時点でスクロールを止める (一覧が一緒に
            // 動かないように)。
            if let scrollView = scrollViewUnderTouch(of: gesture) {
                scrollView.isScrollEnabled = false
                switchLockedScrollView = scrollView
            }
        case .changed:
            guard let contentView else { return }
            let translationX = gesture.translation(in: self).x
            contentView.transform = CGAffineTransform(
                translationX: rubberizedSwitchOffset(translationX), y: 0)
        case .ended, .cancelled:
            releaseSwitchLockedScrollView()
            guard let contentView else { return }
            let translationX = gesture.translation(in: self).x
            let velocityX = gesture.velocity(in: self).x
            // 離した方向: 移動量がはっきりしていればそちら、
            // 小さいときは勢いの向きで決める。
            let direction: Int
            if abs(translationX) >= 24 {
                direction = translationX < 0 ? 1 : -1
            } else if abs(velocityX) >= 200 {
                direction = velocityX < 0 ? 1 : -1
            } else {
                direction = 0
            }
            // 十分に引いた (70pt 超) か、速く弾いた (500pt/秒 超)
            // ときだけ切り替える。それ以外は元の位置へ戻す。
            if direction != 0, hasNeighbor(direction: direction),
               abs(translationX) > 70 || abs(velocityX) > 500 {
                switchToNeighbor(direction: direction)
            } else {
                UIView.animate(
                    withDuration: 0.3, delay: 0,
                    usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    contentView.transform = .identity
                }
            }
        default:
            break
        }
    }

    /// 横の引っ張りの追従量。90pt までは指のとおり、それより先は
    /// 重くする (端の手応え)。
    private func rubberizedSwitchOffset(_ translationX: CGFloat) -> CGFloat {
        let limit: CGFloat = 90
        guard abs(translationX) > limit else { return translationX }
        return (translationX > 0 ? 1 : -1)
            * (limit + (abs(translationX) - limit) * 0.3)
    }

    private func releaseSwitchLockedScrollView() {
        switchLockedScrollView?.isScrollEnabled = true
        switchLockedScrollView = nil
    }

    /// 下スワイプで閉じる。下へ滑らせてから、×と同じ知らせを出す。
    private func closeBySwipe() {
        guard !isCloseAnimating else { return }
        isCloseAnimating = true
        UIView.animate(withDuration: 0.25, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = CGAffineTransform(
                translationX: 0, y: max(self.bounds.height, 1))
        } completion: { [weak self] _ in
            guard let self else { return }
            self.transform = .identity
            self.isCloseAnimating = false
            self.onClose?()
        }
    }

    private func releaseDragLockedScrollView() {
        dragLockedScrollView?.isScrollEnabled = true
        dragLockedScrollView = nil
    }

    /// いまの触り始めの場所の下にある、中身のスクロール
    /// (一番深いもの)。一覧の先頭判定と、引っ張りの最中の
    /// スクロール止めに使う。
    private func scrollViewUnderTouch(of gesture: UIPanGestureRecognizer) -> UIScrollView? {
        guard let contentView else { return nil }
        let point = gesture.location(in: self)
        var best: UIScrollView?
        var bestDepth = -1
        func visit(_ view: UIView, depth: Int) {
            if let scrollView = view as? UIScrollView {
                let frame = scrollView.convert(scrollView.bounds, to: self)
                if frame.contains(point), depth > bestDepth {
                    best = scrollView
                    bestDepth = depth
                }
            }
            for subview in view.subviews {
                visit(subview, depth: depth + 1)
            }
        }
        visit(contentView, depth: 0)
        return best
    }
}

// MARK: - 下スワイプの受け付け判定

extension PlayerPanelContainerView: UIGestureRecognizerDelegate {
    /// 閉じる引っ張りを始めてよいかどうか。下向きの動きであること
    /// が前提で、始まる場所で決める:
    /// - 見出しの部分: 常時よい。
    /// - 中身の上: その場所の一覧が先頭にあるときだけ (一覧の途中
    ///   からの下スワイプはスクロールに譲る)。スクロールする物が
    ///   無い場所 (投稿欄など) は、常時よい。
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === switchPanGesture {
            // 横スワイプは、横向きの動きが縦よりはっきり大きい
            // ときだけ受ける (下スワイプで閉じる動きと、中身の
            // 縦スクロールには譲る)。その方向に隣のパネルが
            // 無ければ受けない。
            guard !isCloseAnimating, !isSwitchAnimating,
                  contentView != nil else { return false }
            let velocity = switchPanGesture.velocity(in: self)
            guard abs(velocity.x) > 80,
                  abs(velocity.x) > abs(velocity.y) * 1.6 else { return false }
            return hasNeighbor(direction: velocity.x < 0 ? 1 : -1)
        }
        guard gestureRecognizer === closePanGesture, !isCloseAnimating,
              contentView != nil else { return false }
        let velocity = closePanGesture.velocity(in: self)
        guard velocity.y > 30, velocity.y > abs(velocity.x) * 1.2 else { return false }
        let point = closePanGesture.location(in: self)
        if point.y < headerHeight { return true }
        guard let scrollView = scrollViewUnderTouch(of: closePanGesture) else { return true }
        let topOffset = -scrollView.adjustedContentInset.top
        return scrollView.contentOffset.y <= topOffset + 1
    }

    /// 中身のスクロールとは同時に受ける (先頭での下スワイプと、
    /// 横スワイプをこちらが拾えるようにするため)。引き受けたら、
    /// スクロール側は handleClosePan / handleSwitchPan の側で止める。
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        (gestureRecognizer === closePanGesture || gestureRecognizer === switchPanGesture)
            && otherGestureRecognizer.view is UIScrollView
    }
}

// MARK: - パネルの入り口のカード (1枚を横スワイプで切り替える)

/// 再生画面の番組情報の下に置く、パネルの入り口のカード。
///
/// 以前はパネルごとにカードを縦に並べていたが、YouTube の再生画面
/// の形に合わせ、カードは1枚だけにして横スワイプで隣のパネルの
/// カードへ切り替える形に変えた (2026-11-29 のユーザーの指示)。
/// カードの右上には位置を示す点を出す (パネルが2つ以上のとき
/// だけ)。カードを押すと、そのパネルが今までどおり映像の下の
/// 領域で開く (開く処理はホスト側が onSelect で行う)。
///
/// 中身 (名前・件数などの控え・短い補助文) はホストが手元にある
/// 情報から渡す。ここでは新しい取得はしない。並び順と、設定で
/// 隠れているパネルを飛ばす扱いは、パネルを開いた後の横スワイプ
/// 切替 (PlayerPanelContainerView) と同じになるよう、ホストが
/// 並びを決めて渡す。
///
/// 滑らせ方 (2026-11-29 の作り直し2回目): YouTube の実物に
/// 合わせ、題名と位置の印はカードに固定し、滑るのは下の
/// 補助文の行だけにする。題名と印は、滑りの途中で境目
/// (ページ幅の半分) を越えた瞬間に次のページのものへ
/// 切り替わり、境目を越える前に指を離して戻れば、元の
/// ページのものへ戻る (止まった後に切り替わるのではない)。
/// ページ (補助文の行) はカードの枠の中で横並びにし、指に
/// 付いて滑らせ、枠の内側で切り取って1ページずつ止める。
/// 各ページの幅は、スクロールの見える幅と同じになるよう
/// 決まり (制約) で結ぶ。ページ同士の間隔はちょうど見える
/// 幅ぶんになるため、止まる位置は必ずページの境目になる。
/// 以前はページの置き場所をレイアウトのたびに手で計算して
/// おり、計算に使った幅と実際の幅がずれた状態で止まると、
/// ページが境目からずれたまま止まることがあった (実機の
/// 録画で確認)。念のため、指を離した先の位置と、滑り
/// 終わった位置でも、境目へそろえる確認を入れている。
final class PanelCardCarouselView: UIView {
    /// カード1枚分の中身。key はホスト側のパネルの識別子で、
    /// 中身を差し替えても同じパネルのカードを出し続けるために使う。
    struct Item {
        var key: String
        var title: String
        /// 題名の隣に出る控え (コメントの件数など)。無ければ出さない。
        var accessory: String?
        /// 下の行に出る短い文。無ければ行ごと出さない。
        var preview: String?
    }

    /// カードが押されたときの知らせ (いま出ているパネルの key)。
    /// パネルを開く処理はホスト側が行う。
    var onSelect: ((String) -> Void)?

    /// ページを横並びにするスクロール。枠 (このビュー) の内側で
    /// 切り取り、1ページずつ止める。
    private let scrollView = UIScrollView()
    private var pageViews: [UIView] = []
    /// 右上に固定する位置の印 (ページ送りの対象外)。
    private let dotsStack = UIStackView()
    private var dotViews: [UIView] = []
    /// 左上に固定する題名 (滑らせない。今のページのものを出す)。
    private let titleLabel = UILabel()
    /// 題名の横の控え (コメントの件数など)。
    private let accessoryLabel = UILabel()

    private var items: [Item] = []
    private var currentIndex = 0

    /// 高さと点の位置を決めるための、題名と補助文のフォント。
    private let titleFont = UIFont.scaledSystemFont(ofSize: 15, weight: .semibold)
    private let previewFont = UIFont.scaledSystemFont(ofSize: 13)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppPalette.panel
        layer.cornerRadius = 12
        clipsToBounds = true

        scrollView.isPagingEnabled = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.clipsToBounds = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        dotsStack.axis = .horizontal
        dotsStack.spacing = 4
        dotsStack.alignment = .center
        dotsStack.isUserInteractionEnabled = false
        addSubview(dotsStack)

        // 題名と控えはスクロールの上に重ねて固定する (触る判定は
        // 下のスクロールとカード全体のタップに任せる)。
        titleLabel.font = titleFont
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        accessoryLabel.font = .scaledSystemFont(ofSize: 15)
        accessoryLabel.textColor = AppPalette.metaText
        accessoryLabel.numberOfLines = 1
        // 幅が足りないときは、題名より先に控えの方が縮む。
        accessoryLabel.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)
        accessoryLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(accessoryLabel)
        dotsStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(
                equalTo: leadingAnchor, constant: 12),
            titleLabel.topAnchor.constraint(
                equalTo: topAnchor, constant: 12),
            // 題名は右上の印の下には入り込まない。
            titleLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: dotsStack.leadingAnchor, constant: -6),
            accessoryLabel.leadingAnchor.constraint(
                equalTo: titleLabel.trailingAnchor, constant: 6),
            accessoryLabel.centerYAnchor.constraint(
                equalTo: titleLabel.centerYAnchor),
            accessoryLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: dotsStack.leadingAnchor, constant: -6),
            dotsStack.trailingAnchor.constraint(
                equalTo: trailingAnchor, constant: -12),
            dotsStack.centerYAnchor.constraint(
                equalTo: titleLabel.centerYAnchor),
        ])

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tapGesture)

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// カードの高さは中身から決める (ページを横並びにするため、
    /// 中身の量り方が要る)。補助文のあるページが1つでもあれば、
    /// その分の高さも含める (切り替えの途中で高さが変わらない
    /// よう、ページごとの有無ではなく全体で決める)。
    override var intrinsicContentSize: CGSize {
        var height = 12 + ceil(titleFont.lineHeight) + 12
        if items.contains(where: { $0.preview != nil }) {
            height += 6 + ceil(previewFont.lineHeight)
        }
        return CGSize(width: UIView.noIntrinsicMetric, height: height)
    }

    /// いま出ているパネルの key (無ければ nil)。
    var currentKey: String? {
        items.indices.contains(currentIndex) ? items[currentIndex].key : nil
    }

    /// 中身を差し替える。いま出ているパネルが新しい並びにもあれば、
    /// そのカードを出し続ける。無ければ先頭のカードに倒す。
    func setItems(_ newItems: [Item]) {
        let previousKey = currentKey
        items = newItems
        if let previousKey,
           let index = newItems.firstIndex(where: { $0.key == previousKey }) {
            currentIndex = index
        } else {
            currentIndex = 0
        }
        rebuildPages()
        updateHeader()
        updateAccessibility()
        // 幅がまだ決まっていないときは、layoutSubviews が位置を合わせる。
        if bounds.width > 0 {
            scrollView.contentOffset.x = bounds.width * CGFloat(currentIndex)
        }
    }

    /// 固定の題名と控えを、いまのページのものに合わせる。滑りの
    /// 途中で境目を越えたときにもここが呼ばれ、その場で次の
    /// ページの題名に切り替わる。
    private func updateHeader() {
        guard items.indices.contains(currentIndex) else {
            titleLabel.text = nil
            accessoryLabel.text = nil
            accessoryLabel.isHidden = true
            return
        }
        let item = items[currentIndex]
        titleLabel.text = item.title
        accessoryLabel.text = item.accessory
        accessoryLabel.isHidden = item.accessory == nil
    }

    private func updateAccessibility() {
        accessibilityLabel = items.indices.contains(currentIndex)
            ? items[currentIndex].title : nil
    }

    // MARK: - ページの組み立て

    private func rebuildPages() {
        for page in pageViews {
            page.removeFromSuperview()
        }
        pageViews = []
        // ページは決まり (制約) で横に数珠つなぎにする。1ページの
        // 幅はスクロールの見える幅とまったく同じに結ぶため、
        // ページ同士の間隔は常に「カードの内側の幅」ちょうどに
        // なり、中身の量 (スクロールできる範囲) もページ数×
        // カード幅に自動でそろう。
        let contentGuide = scrollView.contentLayoutGuide
        let frameGuide = scrollView.frameLayoutGuide
        var previous: UIView?
        for item in items {
            let page = makePageView(item)
            page.translatesAutoresizingMaskIntoConstraints = false
            pageViews.append(page)
            scrollView.addSubview(page)
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: contentGuide.topAnchor),
                page.heightAnchor.constraint(
                    equalTo: frameGuide.heightAnchor),
                page.widthAnchor.constraint(
                    equalTo: frameGuide.widthAnchor),
                previous.map {
                    page.leadingAnchor.constraint(equalTo: $0.trailingAnchor)
                } ?? page.leadingAnchor.constraint(
                    equalTo: contentGuide.leadingAnchor),
            ])
            previous = page
        }
        if let last = previous {
            NSLayoutConstraint.activate([
                last.trailingAnchor.constraint(
                    equalTo: contentGuide.trailingAnchor),
            ])
        }
        scrollView.isScrollEnabled = items.count >= 2
        rebuildDots()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// ページ1枚分 (滑るのは補助文の行だけ)。題名の行は固定の
    /// 側が持つため、ここでは補助文を、固定の題名の下の行の
    /// 位置に置く。補助文の無いページは空のまま滑る。
    private func makePageView(_ item: Item) -> UIView {
        let page = UIView()
        guard let preview = item.preview else { return page }
        let previewLabel = UILabel()
        previewLabel.font = previewFont
        previewLabel.textColor = AppPalette.metaText
        previewLabel.numberOfLines = 1
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.text = preview
        previewLabel.isUserInteractionEnabled = false
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(previewLabel)
        // 補助文の行の縦位置は、固定の題名の行 (上 12 + 題名の
        // 高さ) の 6 下。横は題名と同じ左 12 から。
        let previewTop = 12 + ceil(titleFont.lineHeight) + 6
        NSLayoutConstraint.activate([
            previewLabel.topAnchor.constraint(
                equalTo: page.topAnchor, constant: previewTop),
            previewLabel.leadingAnchor.constraint(
                equalTo: page.leadingAnchor, constant: 12),
            previewLabel.trailingAnchor.constraint(
                equalTo: page.trailingAnchor, constant: -12),
        ])
        return page
    }

    /// 位置を示す点を並べ直す。パネルが2つ以上のときだけ出す。
    /// 点そのものはカードの右上に固定で、ここでは色と幅 (どの位置
    /// が選ばれているか) だけを変える。
    private func rebuildDots() {
        for dot in dotViews {
            dotsStack.removeArrangedSubview(dot)
            dot.removeFromSuperview()
        }
        dotViews = []
        guard items.count >= 2 else {
            dotsStack.isHidden = true
            return
        }
        dotsStack.isHidden = false
        for index in items.indices {
            let dot = UIView()
            dot.layer.cornerRadius = 3
            dot.backgroundColor = index == currentIndex
                ? AppPalette.text
                : AppPalette.secondaryText.withAlphaComponent(0.45)
            dot.translatesAutoresizingMaskIntoConstraints = false
            let width: CGFloat = index == currentIndex ? 18 : 6
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: width),
                dot.heightAnchor.constraint(equalToConstant: 6),
            ])
            dotsStack.addArrangedSubview(dot)
            dotViews.append(dot)
        }
    }

    // MARK: - 配置

    /// 直近に配置したときのカード幅。幅が変わったら (回転など)、
    /// 止まっているページの位置を新しい幅で合わせ直すために使う。
    private var lastLaidOutWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        // ページの置き場所と中身の量は、ページ側の決まり (制約) が
        // 面倒を見る。ここでは、幅が変わったときに止まっている
        // ページの位置を合わせ直すだけにする。指で滑らせている
        // 最中は触らない。
        let pageWidth = bounds.width
        if pageWidth > 0, pageWidth != lastLaidOutWidth {
            lastLaidOutWidth = pageWidth
            if !scrollView.isDragging && !scrollView.isDecelerating
                && !scrollView.isTracking {
                let targetX = pageWidth * CGFloat(currentIndex)
                if scrollView.contentOffset.x != targetX {
                    scrollView.contentOffset.x = targetX
                }
            }
        }
    }

    @objc private func handleTap() {
        guard let key = currentKey else { return }
        onSelect?(key)
    }
}

// MARK: - ページ送りの追随

extension PanelCardCarouselView: UIScrollViewDelegate {
    /// 滑っている間、半分を過ぎたページを「いまの位置」とする。
    /// 境目を越えた瞬間に、固定の題名と位置の印が次のページの
    /// ものへ切り替わる (YouTube の実物と同じ)。境目を越える
    /// 前に戻れば、題名と印も元のページのものへ戻る。
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let pageWidth = bounds.width
        guard pageWidth > 0, !items.isEmpty else { return }
        let index = min(
            max(Int((scrollView.contentOffset.x + pageWidth / 2) / pageWidth), 0),
            items.count - 1)
        if index != currentIndex {
            currentIndex = index
            updateHeader()
            rebuildDots()
            updateAccessibility()
        }
    }

    /// 指を離した先の位置は、必ずページの境目にする (ページ送り
    /// の標準動作への念押し。中身の量と見える幅の関係で標準動作
    /// の狙いが境目からずれた場合でも、ここで境目へ寄せる)。
    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        let pageWidth = bounds.width
        guard pageWidth > 0, !items.isEmpty else { return }
        let page = (targetContentOffset.pointee.x / pageWidth).rounded()
        let clamped = min(max(page, 0), CGFloat(items.count - 1))
        targetContentOffset.pointee.x = clamped * pageWidth
    }

    /// 滑り終わった時点で境目からずれていたら、そろえ直す
    /// (実機で、止まったページの題名の左位置がページごとに
    /// 違って見えたことへの対策。ずれが残る経路があっても、
    /// 止まった状態では必ず境目にいることを保証する)。
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        alignOffsetToCurrentPage()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        alignOffsetToCurrentPage()
    }

    private func alignOffsetToCurrentPage() {
        let pageWidth = bounds.width
        guard pageWidth > 0, !items.isEmpty else { return }
        let targetX = pageWidth * CGFloat(currentIndex)
        if abs(scrollView.contentOffset.x - targetX) > 0.5 {
            scrollView.contentOffset.x = targetX
        }
    }
}
