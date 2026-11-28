import UIKit

/// 再生画面のパネル (説明・コメント・シリーズ・Twitter) を、下から
/// せり上がるシートで開くための入れ物 (YouTube の再生画面のシートと
/// 同じ形: 上端のつまみ、頭に題名と×、中はスクロール)。
///
/// 形は標準のシート (pageSheet) そのもの: 画面の下端からせり上がる
/// 幅いっぱいのシートで、角は上側だけ丸く、下と左右は画面の端に
/// 付く。浮いた箱 (四方に余白のある窓) にはしない。
/// 閉じ方は×ボタンと下へのスワイプの両方 (標準のシートの作法)。
/// シートの高さは中ほどと全体の2段階で、つまみを引いて広げられる。
/// 開くときは必ず中ほどの高さから始める (selectedDetentIdentifier
/// で明示する)。シートは開くたびに作り直す決まりで、この入れ物の
/// 設定はここ1か所だけに置く (開くたびに同じ形・同じ高さになる)。
/// 中身はホストが渡したビューをそのまま敷くだけで、出し分けや
/// 状態の管理はホスト側が持つ。
final class PlayerPanelSheetViewController: UIViewController {
    private let contentView: UIView
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private var didNotifyDismiss = false

    /// シートが閉じられた (×・スワイプのどちらでも) ときの知らせ。
    /// プログラムから閉じたときは届かない (閉じた側が状態を持つ)。
    var onDidDismiss: (() -> Void)?
    /// シートが表示し終わったときの知らせ (コメントの追随など、
    /// 配置が確定してから行いたい処理用)。
    var onDidAppear: (() -> Void)?

    init(title: String, contentView: UIView) {
        self.contentView = contentView
        super.init(nibName: nil, bundle: nil)
        titleLabel.text = title
        modalPresentationStyle = .pageSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            // 開くときは必ず中ほどの高さから (上に映像が見える)。
            // 明示しないと、前回の開き方や表示の都合で全体の高さ
            // から始まってしまうことがあった。
            sheet.selectedDetentIdentifier = .medium
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 20
            sheet.delegate = self
            // 後ろは暗くしない (YouTube のシートと同じ: 覆いは
            // 無く、映像はそのままの明るさで、シートは不透明な
            // 面として下から出てくる)。覆いを出さない指定のため、
            // シートに覆われていない部分は操作もそのままできる。
            sheet.largestUndimmedDetentIdentifier = .large
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 題名を後から差し替える (コメント数の確定など)。
    func updateTitle(_ title: String) {
        titleLabel.text = title
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background

        titleLabel.font = .scaledSystemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(titleLabel)

        // 閉じるボタンは、薄い地の円に× (YouTube のシートと同じ形)。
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
        view.addSubview(closeButton)

        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentView)
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 32),
            closeButton.heightAnchor.constraint(equalToConstant: 32),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -12),
            titleLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            contentView.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 10),
            contentView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        didNotifyDismiss = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onDidAppear?()
    }

    @objc private func closeTapped() {
        notifyDismissIfNeeded()
        dismiss(animated: true)
    }

    private func notifyDismissIfNeeded() {
        guard !didNotifyDismiss else { return }
        didNotifyDismiss = true
        onDidDismiss?()
    }
}

extension PlayerPanelSheetViewController: UISheetPresentationControllerDelegate {
    /// 下へのスワイプで閉じられたとき (プログラムからの閉じでは来ない)。
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        notifyDismissIfNeeded()
    }
}
