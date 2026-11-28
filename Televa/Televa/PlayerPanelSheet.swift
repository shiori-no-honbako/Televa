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
final class PlayerPanelContainerView: UIView {
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    /// 下へ引くと閉じられる合図の横棒 (上部中央)。見た目だけの部品。
    private let grabBar = UIView()
    private var contentView: UIView?

    /// ×が押されたときの知らせ。閉じる処理 (番組情報へ戻す・入れ物を
    /// 隠す) はホスト側が行う。下スワイプで閉じるときも同じ知らせ。
    var onClose: (() -> Void)?

    /// 見出しの部分の高さ (閉じるボタンの下端 + 中身との間)。
    /// ここから始まる下スワイプは、常時「閉じる」に使う。
    private let headerHeight: CGFloat = 56
    /// 下スワイプで閉じる操作。
    private let closePanGesture = UIPanGestureRecognizer()
    /// 引っ張りの最中に止めている、中身のスクロール。
    private weak var dragLockedScrollView: UIScrollView?
    /// 閉じる動きの最中かどうか (二重に閉じないため)。
    private var isCloseAnimating = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppPalette.background

        titleLabel.font = .scaledSystemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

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
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -12),
            titleLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
        ])

        closePanGesture.addTarget(self, action: #selector(handleClosePan(_:)))
        closePanGesture.delegate = self
        addGestureRecognizer(closePanGesture)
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
        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 10),
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
        ])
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

    /// 中身のスクロールとは同時に受ける (先頭での下スワイプを
    /// こちらが拾えるようにするため)。引き受けたら、スクロール側は
    /// handleClosePan の側で止める。
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === closePanGesture
            && otherGestureRecognizer.view is UIScrollView
    }
}
