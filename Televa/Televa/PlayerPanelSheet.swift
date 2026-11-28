import UIKit

/// 再生画面のパネル (説明・コメント・シリーズ・Twitter) を、下から
/// せり上がるシートで開くための入れ物 (YouTube の再生画面のシートと
/// 同じ形: 上端のつまみ、頭に題名と×、中はスクロール)。
///
/// 形は標準のシート (pageSheet) そのもの: 画面の下端からせり上がる
/// 幅いっぱいのシートで、角は上側だけ丸く、下と左右は画面の端に
/// 付く。浮いた箱 (四方に余白のある窓) にはしない。
/// 閉じ方は×ボタンと下へのスワイプの両方 (標準のシートの作法)。
/// シートの高さは「映像のすぐ下」と全体の2段階で、つまみを引いて
/// 広げられる。開くときは必ず「映像のすぐ下」から始める
/// (selectedDetentIdentifier で明示する)。シートは開くたびに
/// 作り直す決まりで、この入れ物の設定はここ1か所だけに置く
/// (開くたびに同じ形・同じ高さになる)。
/// 中身はホストが渡したビューをそのまま敷くだけで、出し分けや
/// 状態の管理はホスト側が持つ。
///
/// iOS 26 の注意: 画面全体に広がっていない段のシートには、
/// システムが自動でガラス (Liquid Glass) の地をかぶせてしまい、
/// view に指定した地の色が効かなくなる (四方に余白のある浮いた
/// 半透明の窓に見え、後ろも透けて見える)。全体の段では起きない
/// ため、「開いたときは不透明なのに広げると直る」ように見えた。
/// 対策として、シートの地の効果に空の UIColorEffect を指定し、
/// 「べたの色の地」に固定する (nil を入れてもガラスは戻らない)。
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
            sheet.detents = [.belowVideo(), .large()]
            // 開くときは必ず「映像のすぐ下」から (上に映像が全部
            // 見え、下の情報エリアはシートが覆う)。明示しないと、
            // 前回の開き方や表示の都合で全体の高さから始まって
            // しまうことがあった。
            sheet.selectedDetentIdentifier = .belowVideo
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 20
            sheet.delegate = self
            // 後ろは暗くしない (YouTube のシートと同じ: 覆いは
            // 無く、映像はそのままの明るさで、シートは不透明な
            // 面として下から出てくる)。覆いを出さない指定のため、
            // シートに覆われていない部分は操作もそのままできる。
            sheet.largestUndimmedDetentIdentifier = .large
            if #available(iOS 26.1, *) {
                // iOS 26 では、全体に広がっていない段のシートに
                // システムが自動でガラスの地をかぶせ、view の地の
                // 色が効かなくなる (浮いた半透明の窓になる)。空の
                // UIColorEffect で「べたの色の地」に固定し、どの段
                // でも不透明な端付きシートにする。nil では戻らない
                // ため、効果そのものを入れる。
                sheet.backgroundEffect = UIColorEffect()
            }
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

extension UISheetPresentationController.Detent.Identifier {
    /// パネルシートの最初の段: 上端が映像のすぐ下に来る高さ。
    fileprivate static let belowVideo = UISheetPresentationController.Detent.Identifier("panelBelowVideo")
}

extension UISheetPresentationController.Detent {
    /// 最初の段の高さ。再生画面の映像は、画面幅いっぱいの 16:9 で
    /// 上端 (セーフエリアの下) に付いているため、映像の下端は
    /// 「上端の余白 + 幅 × 9/16」で決まる。その位置までシートが
    /// せり上がる高さを、窓の大きさから逆算する (段の計算の
    /// 受け口からは入れ物の大きさが見えないため、表示中の窓を
    /// 見る)。横向きなど計算が合わない場合は、全体の段を超えず・
    /// 極端に低くもならない範囲に収める。
    fileprivate static func belowVideo() -> UISheetPresentationController.Detent {
        .custom(identifier: .belowVideo) { context in
            let window = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first { $0.isKeyWindow }
            let bounds = window?.bounds ?? UIScreen.main.bounds
            let videoBottom = (window?.safeAreaInsets.top ?? 0)
                + bounds.width * 9.0 / 16.0
            let height = bounds.height - videoBottom
            return min(max(height, 240), context.maximumDetentValue)
        }
    }
}
