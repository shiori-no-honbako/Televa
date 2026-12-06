import UIKit

/// 横滑り削除の帯の形を決めるために、セルが知らせる情報。
/// 標準の横滑り (UIContextualAction) は、背の高い行では帯が
/// 行の真ん中に浮いた細いカプセル形になってしまう (iOS の描き方)。
/// 手本 (YouTube) は帯が行の高さいっぱいに広がる四角い形のため、
/// 横滑りはこの部品で自前に作り、帯はセルの見えている範囲
/// (カードならカードの範囲) の高さいっぱいに広げる。
protocol SwipeDeleteBandCell: UIView {
    /// 左へずらす中身 (カード等の見えている本体)。
    var swipeMovingView: UIView { get }
    /// 帯を差し込む親 (中身の後ろに入れる)。
    var swipeBandSuperview: UIView { get }
    /// 帯の範囲 (親の座標系)。高さはこの範囲いっぱいに使う。
    /// これは掴む前に一度だけ読む値。中身をずらした後の frame は
    /// 「ずれた後の外接矩形」になるため、滑らせている途中で
    /// 読み直すと帯の位置がずれていく (実機で確認した崩れの原因)。
    var swipeBandFrame: CGRect { get }
    /// 帯の右側の角の丸み (カードに合わせる。行全体なら 0)。
    var swipeBandCornerRadius: CGFloat { get }
    /// 帯が開くにつれて消す、行側の部分。行の右端に削除ボタン
    /// (ゴミ箱の印) がある行では、帯の印と2つ並んで見えるため、
    /// 帯の印が出てくる速さに合わせて透明にする (閉じれば戻る)。
    /// 既定では何も消さない。
    var swipeBandFadeOutViews: [UIView] { get }
}

extension SwipeDeleteBandCell {
    var swipeBandFadeOutViews: [UIView] { [] }

    /// セルの使い回し時に、残っている帯と中身のずれを片付ける。
    /// 各セルの prepareForReuse から呼ぶ。
    func cleanupSwipeDeleteBand() {
        swipeMovingView.transform = .identity
        // 消していた行側の部分も戻す。対象の透明度は、この仕組み
        // 以外では変えていない前提で 1 に戻す (掴んだ時点の値への
        // 復帰は、閉じる動きの側で行っている)。
        swipeBandFadeOutViews.forEach { $0.alpha = 1 }
        swipeBandSuperview.subviews
            .filter { $0.accessibilityIdentifier == "swipeDeleteBand" }
            .forEach { $0.removeFromSuperview() }
    }
}

/// 横滑り削除の共用部品。UITableView と UICollectionView の
/// どちらにも付けられるよう、指の位置から対象を引く部分は
/// 呼び出し側の受け口 (targetProvider) に任せる。
///
/// 動き (YouTube 式):
/// - 行を左へ滑らせると、右端から赤い帯 (ゴミ箱の印) が指について広がる。
/// - 行の幅の半分以上滑らせるか、開いた帯を押すと、削除が確定する。
///   confirmBeforeDelete が設定されている場合は、実行前にその確認を
///   挟み、了承された場合だけ削除する (やめた場合は帯を閉じて
///   元に戻す)。未設定の場合は、その場で削除する。
/// - 少しだけ滑らせて離すと、帯は少し開いたまま残る。帯以外を
///   押すと閉じる。
/// - 縦スクロールとは、指の動きが横向きのときだけ横滑りが勝つ形で
///   取り合う (一覧側のパンが、この部品のパンが失敗するまで待つ)。
///   ドラッグ選択は選択モード中だけの操作で、選択モード中は
///   呼び出し側が isEnabled で横滑り自体を止めるため、取り合わない。
/// - 横滑りとして始まったタッチはセル側で取り消す (install の
///   cancelsTouchesInView)。削除に至らなかった横滑りでも、離した
///   ときに選択 (タップ) として効くことはない。
final class SwipeDeleteController: NSObject, UIGestureRecognizerDelegate {

    /// 横滑りを有効にするかどうか (選択モード中などは false)。
    var isEnabled: () -> Bool = { true }
    /// 指の位置 (スクロールビュー座標) から対象を引く。
    /// 対象が無い場所では nil を返す。
    var targetProvider: (CGPoint) -> (index: Int, cell: SwipeDeleteBandCell)? = { _ in nil }
    /// その行を削除できるかどうか (録画中・保護中などの出し分け)。
    var canDelete: (Int) -> Bool = { _ in true }
    /// 削除の実行 (呼び出し側が中身の削除と知らせを行う)。
    var onDelete: (Int) -> Void = { _ in }
    /// 削除の実行前に確認を挟む場合の受け口。対象の番号と、続けるか
    /// どうかの返事の口を渡す。返事が true のときだけ削除を実行し、
    /// false のときは帯を閉じてカードを元の位置に戻す。
    /// nil の場合は、確認なしでその場で削除する。
    var confirmBeforeDelete: ((Int, @escaping (Bool) -> Void) -> Void)?

    private weak var scrollView: UIScrollView?
    private var panGesture: UIPanGestureRecognizer?
    private var tapGesture: UITapGestureRecognizer?

    /// いま掴んでいる／開いている対象。
    private struct Active {
        let index: Int
        weak var cell: SwipeDeleteBandCell?
        let band: UIView
        let icon: UIImageView
        /// 掴む前に読み取った帯の範囲 (帯の親の座標系)。
        /// 滑らせている間はこの控えだけを使い、ずらした後の
        /// セルの frame は読み直さない。
        let bandFrame: CGRect
        /// 帯に合わせて消す行側の部分と、掴んだ時点の透明度。
        /// 閉じる・削除のときに、この値へ戻す。
        let fadeOut: [(view: UIView, baseAlpha: CGFloat)]
        var reveal: CGFloat
        var baseReveal: CGFloat
    }
    private var active: Active?

    /// 確認の返事待ちかどうか。返事が来るまでは、次の削除の確定や
    /// 新しい横滑りを受け付けない (確認が二重に出ないように)。
    private var isAwaitingConfirmation = false

    /// 開いたままの帯の幅。
    private let openReveal: CGFloat = 76

    func install(on scrollView: UIScrollView) {
        self.scrollView = scrollView
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        // 横滑りとして始まったタッチは、セル側では取り消す。
        // 一覧のスクロールはこのパンが失敗するまで待つ作りのため、
        // 横滑りが始まるとスクロール側はタッチを取り消す役目を
        // 果たせない。ここでも取り消さないと、セルの側では
        // 「押されたままのタッチ」として残り、帯を出したり戻したり
        // して指を離したときに、通常のタップと同じく選択
        // (didSelect) が効いて再生画面が開いてしまう (実機報告)。
        // タップ (パンは始まらない) と縦スクロール (パンは判定で
        // 失敗し、取り消しは起きない) には影響しない。
        pan.cancelsTouchesInView = true
        scrollView.addGestureRecognizer(pan)
        // 縦スクロールは、このパンが「横向きでない」と失敗するまで待つ。
        // 横向きと分かった時点でスクロールは始まらない。
        scrollView.panGestureRecognizer.require(toFail: pan)
        panGesture = pan

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        tap.cancelsTouchesInView = true
        tap.isEnabled = false
        scrollView.addGestureRecognizer(tap)
        tapGesture = tap
    }

    /// 開いている帯を閉じて、セルの位置を戻す。一覧の読み直し前などに呼ぶ。
    func reset(animated: Bool = false) {
        guard let active else { return }
        self.active = nil
        tapGesture?.isEnabled = false
        finishReset(active, animated: animated)
    }

    private func finishReset(_ active: Active, animated: Bool) {
        guard let cell = active.cell else {
            restoreFadeOut(active)
            active.band.removeFromSuperview()
            return
        }
        let moving = cell.swipeMovingView
        let band = active.band
        let bandFrame = active.bandFrame
        if animated {
            UIView.animate(withDuration: 0.2, animations: {
                moving.transform = .identity
                self.restoreFadeOut(active)
                band.frame = CGRect(
                    x: bandFrame.maxX, y: bandFrame.minY,
                    width: 0, height: bandFrame.height)
                band.alpha = 0
            }, completion: { _ in band.removeFromSuperview() })
        } else {
            moving.transform = .identity
            restoreFadeOut(active)
            band.removeFromSuperview()
        }
    }

    /// 消していた行側の部分を、掴んだ時点の透明度へ戻す。
    private func restoreFadeOut(_ active: Active) {
        for item in active.fadeOut {
            item.view.alpha = item.baseAlpha
        }
    }

    // MARK: - 判定

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let scrollView else { return false }
        if gestureRecognizer === tapGesture {
            return active != nil
        }
        guard gestureRecognizer === panGesture,
              let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        guard isEnabled() else { return false }
        // 確認の返事待ちの間は、新しい横滑りを始めない。
        guard !isAwaitingConfirmation else { return false }
        let velocity = pan.velocity(in: scrollView)
        // 横向き (左方向) の動きだけを横滑りとする。縦向きは即座に
        // 失敗して、スクロールに譲る。
        guard velocity.x < 0, abs(velocity.x) > abs(velocity.y) else { return false }
        let location = pan.location(in: scrollView)
        guard let target = targetProvider(location) else { return false }
        if let active {
            // 開いている行と別の行では、まず閉じるだけにして始めない。
            if active.index != target.index || active.cell !== target.cell {
                reset(animated: true)
                return false
            }
            return true
        }
        return canDelete(target.index)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        false
    }

    // MARK: - パンの処理

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard let scrollView else { return }
        switch pan.state {
        case .began:
            beginDrag(with: pan, in: scrollView)
        case .changed:
            guard let active else { return }
            let translation = pan.translation(in: scrollView)
            let reveal = min(
                max(active.baseReveal - translation.x, 0),
                active.bandFrame.width)
            applyReveal(reveal, to: active)
        case .ended:
            guard let active else { return }
            let translation = pan.translation(in: scrollView)
            let velocity = pan.velocity(in: scrollView)
            let reveal = active.baseReveal - translation.x
            let bandWidth = active.bandFrame.width
            scrollView.isScrollEnabled = true
            if reveal >= bandWidth * 0.5 || (reveal >= openReveal && velocity.x < -500) {
                commitDelete(active)
            } else if reveal >= openReveal * 0.7 {
                openBand(active)
            } else {
                reset(animated: true)
            }
        case .cancelled, .failed:
            scrollView.isScrollEnabled = true
            reset(animated: true)
        default:
            break
        }
    }

    private func beginDrag(with pan: UIPanGestureRecognizer, in scrollView: UIScrollView) {
        let location = pan.location(in: scrollView)
        guard let target = targetProvider(location) else { return }
        if let active, active.index == target.index, active.cell === target.cell {
            // 開いている帯の続きを掴んだ形。今の開き具合を起点にする。
            var updated = active
            updated.baseReveal = active.reveal
            self.active = updated
            scrollView.isScrollEnabled = false
            return
        }
        reset(animated: false)
        guard canDelete(target.index) else { return }
        let cell = target.cell
        // 帯の範囲を読む前に、セルのレイアウトを確定させる。
        // スクロールで画面に入った直後のセルはレイアウトがまだ
        // 終わっておらず、中身 (カード) の frame が未確定の値
        // (上の余白が付く前の位置や、セル全体の高さ) になっている
        // ことがある。その値で帯を作ると、帯がカードの上下に
        // はみ出して出る (予約一覧の実機で確認)。カードの上に
        // 常時余白があるセルほど差が目立つため、読む前に確定させる。
        cell.layoutIfNeeded()
        // 帯の範囲は、中身をずらす前にここで一度だけ読み取る。
        // 以後は Active の控えを使う (ずらした後の frame は
        // 外接矩形になり、位置の計算がずれていくため)。
        let bandFrame = cell.swipeBandFrame
        let band = UIView()
        band.backgroundColor = .systemRed
        band.frame = CGRect(x: bandFrame.maxX, y: bandFrame.minY, width: 0, height: bandFrame.height)
        band.clipsToBounds = true
        let radius = cell.swipeBandCornerRadius
        if radius > 0 {
            band.layer.cornerRadius = radius
            band.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        }
        let icon = UIImageView(image: UIImage(
            systemName: "trash",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)))
        icon.tintColor = .white
        icon.contentMode = .center
        band.accessibilityIdentifier = "swipeDeleteBand"
        band.addSubview(icon)
        cell.swipeBandSuperview.insertSubview(band, belowSubview: cell.swipeMovingView)
        // 帯に合わせて消す行側の部分 (削除ボタン等) と、その時点の
        // 透明度を控える。閉じる・削除のときはこの値へ戻す。
        let fadeOut = cell.swipeBandFadeOutViews.map { (view: $0, baseAlpha: $0.alpha) }
        active = Active(index: target.index, cell: cell, band: band, icon: icon,
                        bandFrame: bandFrame, fadeOut: fadeOut, reveal: 0, baseReveal: 0)
        scrollView.isScrollEnabled = false
        applyReveal(0, to: active!)
    }

    private func applyReveal(_ reveal: CGFloat, to active: Active) {
        guard let cell = active.cell else { return }
        var updated = active
        updated.reveal = reveal
        self.active = updated
        let bandFrame = active.bandFrame
        cell.swipeMovingView.transform = CGAffineTransform(translationX: -reveal, y: 0)
        active.band.frame = CGRect(
            x: bandFrame.maxX - reveal, y: bandFrame.minY,
            width: reveal, height: bandFrame.height)
        // 印は、帯が狭いうちは帯の真ん中、広がったら右端から
        // 一定の位置に置く (手本の出方に合わせる)。
        let iconCenterX = reveal >= openReveal
            ? active.band.bounds.width - openReveal / 2
            : active.band.bounds.width / 2
        active.icon.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        active.icon.center = CGPoint(x: iconCenterX, y: active.band.bounds.height / 2)
        active.icon.alpha = reveal > 20 ? 1 : reveal / 20
        // 行側の削除ボタンは、帯の印が出てくる速さ (最初の 20pt)
        // に合わせて消す。印が2つ並ばず、帯の印へ受け渡す形に
        // なる。閉じるときは finishReset が元の透明度へ戻す。
        let fade = min(max(reveal / 20, 0), 1)
        for item in active.fadeOut {
            item.view.alpha = item.baseAlpha * (1 - fade)
        }
    }

    private func openBand(_ active: Active) {
        UIView.animate(withDuration: 0.2) {
            self.applyReveal(self.openReveal, to: active)
        }
        tapGesture?.isEnabled = true
    }

    /// 削除の確定。確認の受け口が設定されている場合は、まず確認を
    /// 挟む。帯は開いたままにして返事を待ち、了承された場合だけ
    /// 削除を実行する。やめた場合は帯を閉じて元に戻す。
    private func commitDelete(_ active: Active) {
        guard let confirmBeforeDelete else {
            executeDelete(active)
            return
        }
        // 確認の返事待ちの間に、別の削除が確定しても重ねない。
        guard !isAwaitingConfirmation else { return }
        isAwaitingConfirmation = true
        let index = active.index
        confirmBeforeDelete(index) { [weak self] confirmed in
            guard let self else { return }
            self.isAwaitingConfirmation = false
            if confirmed {
                // 確認の間に帯が片付けられていた (スクロールで
                // 閉じられた等) 場合は、削除だけを実行する。
                if let current = self.active,
                   current.index == index, current.cell === active.cell {
                    self.executeDelete(current)
                } else {
                    self.onDelete(index)
                }
            } else {
                self.reset(animated: true)
            }
        }
    }

    /// 削除の実行本体。帯を最後まで広げてから、呼び出し側の削除を呼ぶ。
    private func executeDelete(_ active: Active) {
        let index = active.index
        guard let cell = active.cell else {
            self.active = nil
            tapGesture?.isEnabled = false
            onDelete(index)
            return
        }
        let bandFrame = active.bandFrame
        self.active = nil
        tapGesture?.isEnabled = false
        // 最後まで滑らせた形に合わせて、中身を左へ抜いてから実行する。
        // 実行側が一覧を読み直すため、帯と位置はその後始末で戻る。
        UIView.animate(withDuration: 0.16, animations: {
            cell.swipeMovingView.transform = CGAffineTransform(
                translationX: -bandFrame.width, y: 0)
            active.band.frame = CGRect(
                x: bandFrame.minX, y: bandFrame.minY,
                width: bandFrame.width, height: bandFrame.height)
            active.icon.center = CGPoint(
                x: active.band.bounds.width - self.openReveal / 2,
                y: active.band.bounds.height / 2)
            active.icon.alpha = 1
        }, completion: { [weak self] _ in
            active.band.removeFromSuperview()
            cell.swipeMovingView.transform = .identity
            self?.restoreFadeOut(active)
            self?.onDelete(index)
        })
    }

    @objc private func handleTap(_ tap: UITapGestureRecognizer) {
        guard let active, let scrollView, let cell = active.cell else { return }
        let location = tap.location(in: scrollView)
        let bandFrameInScroll = cell.swipeBandSuperview.convert(active.bandFrame, to: scrollView)
        let openBandFrame = CGRect(
            x: bandFrameInScroll.maxX - active.reveal, y: bandFrameInScroll.minY,
            width: active.reveal, height: bandFrameInScroll.height)
        if openBandFrame.contains(location) {
            commitDelete(active)
        } else {
            reset(animated: true)
        }
    }
}
