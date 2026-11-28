import UIKit

/// Web 版クライアントのスマホ縦画面で各ページの上部に出るヘッダー
/// (client/src/components/SPHeaderBar.vue) を写したもの。
/// Web 版の実測値は高さ 48px (上に 14px の余白を含む)、左右の余白 16px、
/// 地の色はテーマの background (AppPalette.background)。
/// 高さは、実機で「ロゴの段と下の段との間が狭い」との指摘を受けて、
/// Televa では 56px に広げてある (2026-11-28)。ロゴは帯の中央に置く。
/// 中身は左端の小さいロゴ (アイコンの絵 + Televa のワードマーク) だけ。
/// ページ名の文字は出ない。検索の入り口は、検索がある画面だけが
/// この帯の右端に重ねて足す (録画一覧・録画ホーム・番組表)。
///
/// 「本家みたいに隠す」の意味は、ロゴを消し去ることではなく、
/// 一覧を下へスクロールしたときにこの帯が上へ流れて隠れ、
/// 上へ戻すと出てくる、という本家の動きのこと (2026-11-28 に
/// 本家の実物の動画で確認して訂正)。帯の隠れ方は各画面側の置き方で
/// 決まる (生放送一覧は重ね物の位置をずらす、録画まわりは一覧と
/// 一緒に流れる、など)。この部品自体は帯とロゴの見た目だけを持つ。
final class SPHeaderView: UIView {
    /// 帯の高さ。表示の大きさに合わせて拡縮する
    /// (ロゴ自体の大きさは px のまま)。
    static var height: CGFloat { UIScale.value(56) }

    /// ロゴの中央の縦位置 (帯の上端から)。帯の中央そのもので、
    /// 検索の入り口などロゴに縦位置を合わせる部品は、この値を
    /// 全画面で共通に使う。
    static var logoCenterY: CGFloat { height / 2 }

    /// ロゴがタップされたときの動作。呼び出し側 (各一覧画面) が
    /// 生放送タブへの切り替えなどを入れる。Web 版のロゴは
    /// テレビ画面 (/tv/) へのリンクにあたる。
    var onLogoTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppPalette.background

        // アイコンの絵 (アプリアイコンと同じ絵柄)。原画は全面の
        // 四角い絵なので、アプリのアイコンらしく角を落として見せる。
        let iconView = UIImageView(image: UIImage(named: "televa_icon"))
        iconView.contentMode = .scaleAspectFit
        iconView.layer.cornerRadius = 6
        iconView.clipsToBounds = true
        iconView.translatesAutoresizingMaskIntoConstraints = false

        // ワードマーク (Televa の文字の絵)。設定画面の「アプリに
        // 関する情報」に出している画像セットと同じもの。明暗の
        // 出し分けは画像セット側で切り替わる。
        let wordmarkView = UIImageView(image: UIImage(named: "televa_wordmark"))
        wordmarkView.contentMode = .scaleAspectFit
        wordmarkView.translatesAutoresizingMaskIntoConstraints = false

        // ロゴの並び。アイコン 27px + 間隔 8px + ワードマーク。
        // ワードマークの原画の縦横比は 454:109 なので、
        // 高さ 20px では幅は約 83px。
        let logoRow = UIView()
        logoRow.translatesAutoresizingMaskIntoConstraints = false
        logoRow.addSubview(iconView)
        logoRow.addSubview(wordmarkView)
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: logoRow.leadingAnchor),
            iconView.centerYAnchor.constraint(equalTo: logoRow.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 27),
            iconView.heightAnchor.constraint(equalToConstant: 27),
            wordmarkView.leadingAnchor.constraint(
                equalTo: iconView.trailingAnchor, constant: 8),
            wordmarkView.centerYAnchor.constraint(equalTo: logoRow.centerYAnchor),
            wordmarkView.trailingAnchor.constraint(equalTo: logoRow.trailingAnchor),
            wordmarkView.heightAnchor.constraint(equalToConstant: 20),
            wordmarkView.widthAnchor.constraint(equalToConstant: 83),
            logoRow.heightAnchor.constraint(equalToConstant: 27),
        ])

        // タップの受け口。Web 版のリンクの余白 (上下 12px、左右 8px)
        // ぶんだけロゴより広く取る。押したときの反応は付けない
        // (波紋のような Web 寄りの反応は使わない。行き先の処理は
        // 付けられたタップのしぐさ側で行う)。
        let logoTapArea = UIView()
        logoTapArea.translatesAutoresizingMaskIntoConstraints = false
        logoTapArea.isUserInteractionEnabled = true
        logoTapArea.isAccessibilityElement = true
        logoTapArea.accessibilityLabel = "Televa"
        logoTapArea.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(logoTapped)))
        logoTapArea.addSubview(logoRow)
        addSubview(logoTapArea)

        // 左端の位置は、ヘッダーの余白 16px − リンクのはみ出し 6px
        // + リンクの余白 8px = 18px (ロゴの並びの左端)。
        // 縦位置は帯の中央 (logoCenterY) にロゴの中央が来る。
        NSLayoutConstraint.activate([
            logoTapArea.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            logoTapArea.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.logoCenterY),
            logoTapArea.widthAnchor.constraint(equalToConstant: 27 + 8 + 83 + 16),
            logoTapArea.heightAnchor.constraint(equalToConstant: 45),
            logoRow.leadingAnchor.constraint(
                equalTo: logoTapArea.leadingAnchor, constant: 8),
            logoRow.centerYAnchor.constraint(equalTo: logoTapArea.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func logoTapped() {
        onLogoTap?()
    }
}
