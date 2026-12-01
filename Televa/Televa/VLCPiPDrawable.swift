import AVKit
import UIKit

#if canImport(VLCKit)
import VLCKit

/// VLCKit の再生で小窓再生 (PiP) を使うための描き先と受け口。
///
/// VLCKit 4 には小窓再生のための公開の取り決め
/// (VLCPictureInPictureDrawable) があり、プレイヤーの描き先に
/// その取り決めに沿ったオブジェクトを渡すと、再生部品が描画用の
/// ビューを addSubview で渡してきて、小窓再生の用意ができたら
/// pictureInPictureReady 経由で、窓を操作する口
/// (VLCPictureInPictureWindowControlling) を返してくる。開始と
/// 終了はその口で行う。窓側からの再生・一時停止・移動・時刻の
/// 問い合わせには、VLCPictureInPictureMediaControlling の実装で
/// 答え、元の画面のプレイヤーへ橋渡しする (橋渡しは元の画面が
/// クロージャで用意する)。
/// 小窓の中身は映像だけ (字幕やコメントは出ない) が仕様。
/// ysnst さんのフォーク (ysnst/konomitv-viewer) での実現例を
/// 参考に、うちの作りに合わせて書き直したもの。
final class VLCPiPDrawable: NSObject, VLCDrawable, VLCPictureInPictureDrawable, VLCPictureInPictureMediaControlling {
    /// 描画用のビューを受け取る先 (元の画面の映像の枠)。
    private weak var hostView: UIView?
    /// 受け取った描画用のビュー。小窓再生から戻ったときに、
    /// 大きさを映像の枠へ合わせ直すために控えておく。
    private weak var renderingView: UIView?

    // MARK: - 橋渡し (元の画面が用意する。時刻と長さの単位は秒)

    /// 現在の再生位置を返す。
    var timeProvider: () -> Double = { 0 }
    /// 全体の長さを返す。生放送など長さが定まらないときは 0。
    var durationProvider: () -> Double = { 0 }
    /// 再生中かどうかを返す。
    var playingProvider: () -> Bool = { false }
    /// 位置を動かせるかどうかを返す。
    var seekableProvider: () -> Bool = { false }
    /// 窓側から再生を頼まれたときに呼ぶ。
    var playAction: () -> Void = {}
    /// 窓側から一時停止を頼まれたときに呼ぶ。
    var pauseAction: () -> Void = {}
    /// 窓側から移動を頼まれたときに呼ぶ (飛び先は絶対位置の秒)。
    /// 移動が終わったら completion を呼ぶ。
    var seekAction: (Double, @escaping () -> Void) -> Void = { _, completion in completion() }

    // MARK: - 元の画面への知らせ

    /// 用意ができた・開始した・終わったなど、状態が変わったとき。
    var onStateChanged: (() -> Void)?
    /// 小窓再生が終わったときに、元の画面へ戻すよう頼む。
    /// 終わった理由 (戻す操作か、閉じる操作か) は窓側の口からは
    /// 区別できないため、終わったらまずこちらを呼び、戻せな
    /// かった場合の後片付けは元の画面が状態の知らせを受けて
    /// 判断する。
    var onRestoreInterface: (() -> Void)?
    /// 終わる直前まで動いていた小窓再生が終わったとき。
    /// onRestoreInterface の後に呼ばれる。
    var onStoppedAfterActive: (() -> Void)?
    /// 開始の見張りが切れて、開始できなかったとき。
    var onStartFailed: (() -> Void)?

    /// 窓を操作する口。用意ができたときに pictureInPictureReady
    /// 経由で届く。持ち主は再生部品側のため、こちらは弱く持つ。
    private weak var pipWindow: VLCPictureInPictureWindowControlling?
    /// 開始の見張り。窓側の口には開始の失敗を知らせる仕組みが
    /// 無いため、一定時間たっても始まらなければ失敗として扱う。
    private var startWatchdog: Timer?
    /// 片付け済みかどうか。以後の知らせや橋渡しは受け付けない。
    private var disposed = false
    /// 小窓再生の最中かどうか。
    private(set) var isActive = false
    /// 開始の手続きの最中かどうか。
    private(set) var isPending = false
    /// 小窓再生を始めた時点で、再生中だったかどうか。
    /// 終わったときに再生を続けるべきかの判定に使う。
    private(set) var wasPlayingWhenStarted = false
    /// 小窓の最中に、利用者が窓の中のボタンで一時停止したかどうか。
    /// 終了の処理に紛れて届く一時停止では立てない (そちらは
    /// 利用者の操作ではないため)。
    private(set) var userPausedDuringPiP = false
    /// 終了の処理に入っているかどうか。終わりの知らせを受けた
    /// あとは、窓側から届く一時停止は終了の処理の一部として
    /// 扱い、元の画面へは渡さない。
    private var isEnding = false

    /// 小窓再生が終わったときに、再生を続けるべきかどうか。
    /// 始めた時点で再生中で、窓の中のボタンで利用者が止めて
    /// いなければ、続ける側に倒す。
    var shouldResumeAfterStop: Bool {
        wasPlayingWhenStarted && !userPausedDuringPiP
    }

    /// 小窓再生を始められる状態かどうか (用意が届いていて、
    /// 端末が対応している)。
    var isReady: Bool {
        !disposed && pipWindow != nil
            && AVPictureInPictureController.isPictureInPictureSupported()
    }

    init(hostView: UIView) {
        self.hostView = hostView
        super.init()
    }

    // MARK: - 開始と終了 (元の画面から呼ぶ)

    /// 小窓再生を始める。用意ができていないときは何もしない。
    func start() {
        guard isReady, !isActive, !isPending else { return }
        // 終わったときに再生を続けるべきかの判定のため、始める
        // 時点の再生状態を控え、窓側の操作の控えも戻しておく。
        wasPlayingWhenStarted = playingProvider()
        userPausedDuringPiP = false
        isEnding = false
        isPending = true
        onStateChanged?()
        startWatchdog?.invalidate()
        startWatchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            guard let self, self.isPending, !self.isActive else { return }
            self.stop()
            self.onStartFailed?()
        }
        pipWindow?.startPictureInPicture()
    }

    /// 小窓再生を終える。
    func stop() {
        startWatchdog?.invalidate()
        startWatchdog = nil
        let wasPending = isPending
        isPending = false
        pipWindow?.stopPictureInPicture()
        // 開始が成立していない場合は、終わりの知らせが来ない
        // ことがあるため、ここで状態の知らせを出しておく。
        if wasPending, !isActive {
            onStateChanged?()
        }
    }

    /// 後片付け。窓とのつながりを切り、小窓再生の最中なら終える。
    /// プレイヤーを作り直すときや、画面の後片付けで呼ぶ。
    func dispose() {
        guard !disposed else { return }
        disposed = true
        startWatchdog?.invalidate()
        startWatchdog = nil
        pipWindow?.stateChangeEventHandler = nil
        if isActive || isPending {
            pipWindow?.stopPictureInPicture()
        }
        pipWindow = nil
        isPending = false
        isActive = false
        onStateChanged?()
    }

    /// 再生の状態や長さが変わったときに、窓側へ知らせ直す。
    func invalidatePlaybackState() {
        pipWindow?.invalidatePlaybackState()
    }

    /// 窓側からの開始・終了の知らせを受けたときの処理。
    private func handleWindowStateChanged(_ started: Bool) {
        guard !disposed else { return }
        // 開始を取り消した後に遅れて届いた開始の知らせでは、
        // 小窓を復活させない。
        if started, !isPending, !isActive {
            pipWindow?.stopPictureInPicture()
            return
        }
        let wasActive = isActive
        startWatchdog?.invalidate()
        startWatchdog = nil
        isPending = false
        isActive = started
        if !started, wasActive {
            // 終わりの知らせを受けたら、以後は終了の処理の最中
            // として扱う。このあと窓側から届く一時停止は、終了
            // の処理に紛れたものとして元の画面へ渡さない。
            isEnding = true
            onRestoreInterface?()
            onStoppedAfterActive?()
            // 画面へ戻す処理が済んだところで、描画用のビューの
            // 大きさを映像の枠へ合わせ直す (少し置いてからもう
            // 一度合わせ直し、端末側の戻す動きが落ち着いた後の
            // 大きさでもずれないようにする)。
            restoreRenderingLayout()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.disposed,
                      !self.isActive, !self.isPending else { return }
                self.restoreRenderingLayout()
            }
        }
        onStateChanged?()
    }

    // MARK: - VLCDrawable

    /// 再生部品が描画用のビューを渡してくる。元の画面の映像の
    /// 枠の中へ、その大きさいっぱいで入れる。
    /// 再生部品側のスレッドから呼ばれることがあるため、実際の
    /// 追加はメイン側で行う。ただし、既にメイン上で呼ばれて
    /// いるときは、その場で追加する。再生部品 (libVLC) は、
    /// 描画用のビュー (外側) の中に表示用のビュー (内側) を
    /// 足した直後に、その内側のフレームを決める。その計算は、
    /// 外側のビューが画面 (ウィンドウ) に入っている前提の
    /// 倍率 (contentScaleFactor) を使う。メイン上なのに非同期で
    /// 追加を後回しにすると、外側が画面に入る前の状態で内側の
    /// フレームが決まってしまい、数倍の大きさで固定されて
    /// 拡大表示のまま残ることがある (libVLC の公開ソースで
    /// 経路を確認済み。倍率がずれる点は実機の記録で切り分け中)。
    /// そのため、メイン上で呼ばれたときは同期的に追加する。
    func addSubview(_ view: UIView) {
        let attach = { [weak self] in
            guard let self, !self.disposed, let hostView = self.hostView else { return }
            // 描画用のビューは、タッチの受け付けを止めて入れる。
            // このビューは再生部品 (libVLC) が用意するもので、
            // 映像へのタップをマウスのクリックとして再生部品へ
            // 伝える仕組みを持っている。再生部品は、メニューなど
            // で使われなかったクリックを受けると、受け皿として
            // 再生/一時停止を切り替える。そのため、タップを受け
            // させたままだと、映像を触るだけで再生が止まったり
            // 始まったりしてしまう。このアプリでは映像への
            // タップは元の画面の操作帯の出し入れだけに使うため、
            // 描画側では受け付けない (タッチは下の元の画面の
            // 枠へそのまま届く)。
            view.isUserInteractionEnabled = false
            view.frame = hostView.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            hostView.addSubview(view)
            self.renderingView = view
        }
        if Thread.isMainThread {
            attach()
        } else {
            DispatchQueue.main.async(execute: attach)
        }
    }

    /// 描画先の大きさ。再生部品側のスレッドから呼ばれることが
    /// あるため、メイン側で読む。
    func bounds() -> CGRect {
        readOnMain { self.hostView?.bounds ?? .zero }
    }

    /// 描画用のビューの大きさを映像の枠へ合わせ直し、レイアウト
    /// をその場で済ませる。
    /// 小窓再生から戻るとき、描画用のビューやその中の表示の層
    /// の大きさは、端末側の戻す動きの都合で映像の枠とずれた
    /// ままになることがある。VLC 経路では、表示の大きさを決め
    /// 直すのは再生部品の中のレイアウトが走ったときだけで、
    /// 戻った直後は誰も合わせ直さないため、ずれた大きさのまま
    /// (拡大して上下が切れた表示) が、次にレイアウトがたまたま
    /// 走るまで残ってしまう。戻った時点でこちらから合わせ直し、
    /// レイアウトまで済ませることで、正しい大きさで画面へ
    /// 収まるようにする (標準の再生部品の経路では、レイアウト
    /// のたびに映像の層の大きさを合わせ直しているため、この
    /// ずれは起きない)。
    func restoreRenderingLayout() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.disposed,
                  let hostView = self.hostView,
                  let renderingView = self.renderingView,
                  renderingView.superview === hostView else { return }
            if renderingView.frame != hostView.bounds {
                renderingView.frame = hostView.bounds
            }
            hostView.setNeedsLayout()
            renderingView.setNeedsLayout()
            hostView.layoutIfNeeded()
        }
    }

    /// シークが完了して再生位置が動き出したときに、描画用の
    /// ビューの大きさを映像の枠へ合わせ直す (元の画面から呼ぶ)。
    ///
    /// シークの完了後にも、描画用のビューやその中の表示の層の
    /// 大きさが、映像の枠とずれたまま (拡大して端が切れた表示)
    /// 残ることがある。当初は restoreRenderingLayout と同じ
    /// 合わせ直しをここでも行ったが、実機では直らなかった。
    /// コードで確認できた範囲では、合わせ直しの時点で描画用の
    /// ビューのフレームは既に映像の枠と一致していて、
    /// restoreRenderingLayout はフレームの代入自体を行わず、
    /// 大きさは最初から最後まで変わっていなかった。全画面への
    /// 切り替えで直るのは、映像の枠の大きさ自体が変わり、描画用
    /// のビューの大きさも実際に変わるためと考えられる (再生
    /// 部品の内側で表示領域がどう計算し直されるかは、こちら
    /// からは読み取れないため、この部分は見立て)。
    ///
    /// そのためここでは、大きさの変化そのものを意図的に起こす。
    /// 描画用のビューの高さを 1pt だけ小さくしてレイアウトを
    /// 済ませ、間を置かずに正しい大きさへ戻してもう一度
    /// レイアウトを済ませる。縮める処理と戻す処理は同じメイン
    /// 側の処理の中で続けて行い、その間に画面への反映は入ら
    /// ないため、縮んだ状態が利用者の目に触れることはない想定
    /// (実機での確認はまだ取れていない)。シークの直後は映像が
    /// 出ていないか出始めのことが多い点でも、目に触れにくい。
    /// 合わせ直しは即時に1回、少し置いて (0.5秒後) もう1回の
    /// 二段構えで行う。置いた後の再実行は、その間に小窓再生が
    /// 始まっていたら (描き先が小窓側へ移っているため)、また
    /// 後片付けが済んでいたら行わない。大きさを変える繰り返し
    /// 自体も、小窓再生の開始手続き中と最中は行わない。
    /// 実行したときは、実行前・途中・実行後の大きさを診断の
    /// 記録へ残す。
    func resyncRenderingLayoutAfterSeek() {
        performSeekLayoutCycle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.disposed,
                  !self.isActive, !self.isPending else { return }
            self.performSeekLayoutCycle()
        }
    }

    /// 大きさの変化を意図的に起こして、描画用のビューの表示
    /// 領域を計算し直させる (シーク後の合わせ直し専用)。
    /// 小窓再生から戻るときの restoreRenderingLayout は従来
    /// どおりで、こちらは使わない。
    private func performSeekLayoutCycle() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.disposed,
                  !self.isActive, !self.isPending,
                  let hostView = self.hostView,
                  let renderingView = self.renderingView,
                  renderingView.superview === hostView else { return }
            let target = hostView.bounds
            let before = renderingView.frame.size
            var via = before
            // 映像の枠の高さに余裕があるときだけ、1pt 縮める。
            // 縮めた状態でレイアウトを済ませることで、大きさの
            // 変化を描画側へ実際に伝える。
            if target.height > 1 {
                var shrunk = target
                shrunk.size.height -= 1
                renderingView.frame = shrunk
                via = shrunk.size
                renderingView.setNeedsLayout()
                hostView.layoutIfNeeded()
            }
            renderingView.frame = target
            hostView.setNeedsLayout()
            renderingView.setNeedsLayout()
            hostView.layoutIfNeeded()
            let after = renderingView.frame.size
            PlaybackDiagnostics.shared.log(
                "layoutResync",
                "reason=seek from=\(Self.sizeText(before)) via=\(Self.sizeText(via)) to=\(Self.sizeText(after))")
        }
    }

    /// 大きさを記録用の短い文字列にする (幅x高さ)。
    private static func sizeText(_ size: CGSize) -> String {
        String(format: "%.0fx%.0f", size.width, size.height)
    }

    // MARK: - VLCPictureInPictureDrawable

    func mediaController() -> any VLCPictureInPictureMediaControlling {
        self
    }

    func pictureInPictureReady() -> (((any VLCPictureInPictureWindowControlling)?) -> Void)? {
        { [weak self] window in
            guard let window else { return }
            DispatchQueue.main.async {
                guard let self, !self.disposed else { return }
                self.pipWindow?.stateChangeEventHandler = nil
                self.pipWindow = window
                window.stateChangeEventHandler = { [weak self, weak window] started in
                    DispatchQueue.main.async {
                        guard let self, let window, self.pipWindow === window else { return }
                        self.handleWindowStateChanged(started)
                    }
                }
                self.onStateChanged?()
            }
        }
    }

    /// 小窓の自動開始はしない (ボタンからの開始だけにする)。
    /// この受け口を用意しないと、再生部品側が自動開始ありと
    /// 解釈してしまうため、明示的に用意して切っておく。
    @objc func canStartPictureInPictureAutomaticallyFromInline() -> Bool {
        false
    }

    // MARK: - VLCPictureInPictureMediaControlling

    func play() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.disposed else { return }
            // 窓の中のボタンで再生し直した場合は、利用者が止めた
            // 扱いを取り消す (終わったときに止めたままにしない)。
            if self.isActive || self.isPending {
                self.userPausedDuringPiP = false
            }
            self.playAction()
        }
    }

    func pause() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.disposed else { return }
            // 終了の処理に入ったあとや、小窓が既に終わったあとに
            // 届く一時停止は、終了の処理の一部として届いたもの
            // で、利用者が窓のボタンで止めた操作ではない。
            // 元の画面へ渡すと、画面へ戻ったときに止まったままに
            // なってしまうため、ここで受け止めて渡さない。
            guard !self.isEnding, self.isActive || self.isPending else { return }
            // 窓の中のボタンで利用者が止めた操作として控える
            // (終わったときに、止めたままにするため)。
            self.userPausedDuringPiP = true
            self.pauseAction()
        }
    }

    func isMediaPlaying() -> Bool {
        readOnMain { self.playingProvider() }
    }

    func isMediaSeekable() -> Bool {
        readOnMain { self.seekableProvider() }
    }

    func mediaTime() -> Int64 {
        readOnMain { Self.milliseconds(self.timeProvider()) }
    }

    func mediaLength() -> Int64 {
        readOnMain { Self.milliseconds(self.durationProvider()) }
    }

    /// 窓側からの移動は、現在位置からのずれ (ミリ秒) で届く。
    /// 飛び先を絶対位置に直して、元の画面の移動へ橋渡しする。
    func seek(by offset: Int64, completion: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.disposed else { completion(); return }
            let duration = self.durationProvider()
            let time = self.timeProvider()
            guard self.seekableProvider(),
                  duration.isFinite, duration > 0, time.isFinite else {
                completion()
                return
            }
            let target = min(duration, max(0, time + Double(offset) / 1000))
            self.seekAction(target, completion)
        }
    }

    // MARK: - 補助

    /// メイン側で値を読む。再入 (メイン側から呼ばれた場合) では
    /// そのまま読む。
    private func readOnMain<T>(_ action: () -> T) -> T {
        if Thread.isMainThread {
            return action()
        }
        return DispatchQueue.main.sync { action() }
    }

    /// 秒をミリ秒へ直す。有限でない値と負の値は 0 にする
    /// (窓側へ返す時刻に、定まらない値を渡さないため)。
    private static func milliseconds(_ seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int64(seconds * 1000)
    }
}

#endif