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
final class PlayerPanelContainerView: UIView {
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private var contentView: UIView?

    /// ×が押されたときの知らせ。閉じる処理 (番組情報へ戻す・入れ物を
    /// 隠す) はホスト側が行う。
    var onClose: (() -> Void)?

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

        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 32),
            closeButton.heightAnchor.constraint(equalToConstant: 32),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -12),
            titleLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 題名と中身を差し替える。中身のビューはここへ移る。
    func showContent(title: String, contentView: UIView) {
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
}
