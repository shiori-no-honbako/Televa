import UIKit

/// Web 版クライアントのスマホ縦画面で各ページの上部に出るヘッダー
/// (client/src/components/SPHeaderBar.vue) を写したもの。
/// 実測値 (スマホ縦): 高さ 48px (上に 14px の余白を含む)、左右の余白 16px、
/// 地の色はテーマの background (AppPalette.background)。
/// 中身は本来 左端のロゴだが、Televa ではアプリ名の表示を出さない
/// (本家 Web 版の画面にアプリ名の表示が無いのに合わせた、2026-11-28 の決定)。
/// 帯そのもの (高さ・地の色) は各画面のレイアウトが依存するため残し、
/// 中は空にしている。設定のバージョン情報など、名前があって当然の
/// 場所には影響しない。
final class SPHeaderView: UIView {
    /// Web 版の .header の高さ (48px)。表示の大きさに合わせて拡縮する。
    static var height: CGFloat { UIScale.value(48) }

    /// 互換のために残している受け口。ワードマークを出さなくなったため、
    /// 現在は呼ばれることはない。
    var onLogoTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppPalette.background
        // ワードマーク (旧: 左端の「Televa」の文字) は出さない。帯は空。
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
