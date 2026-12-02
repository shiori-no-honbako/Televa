import UIKit

/// 「ライセンス」の画面。アプリが実際に使っている部品を、
/// 部品名とライセンス名の行で並べる。行を押すと全文の画面へ進む。
/// 全文はアプリに同梱した文書 (Licenses フォルダの各ファイル) から
/// 読み込む (部品の置き場所にある実物から取り込んだもの)。
///
/// 並べている部品と根拠:
/// - VLCKit: Podfile で入れている映像再生の部品 (LGPL 2.1)。
/// - libaribcaption: 字幕の描画に使っている同梱の部品 (MIT)。
///   全文は同梱先にある LICENSE の実物。
/// - Fluent UI System Icons: 画面のアイコン素材 (MIT)。
/// - Material Icons: マイリストのアイコン素材 (Apache License 2.0)。
/// - web-bml: データ放送を描く部品 (MIT)。検証用に同梱している。
/// - DPlayer: 再生画面の操作帯のアイコン素材 (MIT)。本家の再生部品が
///   内蔵している絵の揃いをそのまま同梱している。
/// - Font Awesome Free: 再生画面のパネルのタブのアイコン素材
///   (アイコンは CC BY 4.0)。
/// - Bootstrap Icons: 再生画面のパネルのタブと、録画カードの
///   メニューの情報のアイコン素材 (MIT)。
/// - Simple Icons: Twitter パネルの Bluesky のアイコン素材 (CC0 1.0)。
/// - Charm Icons: Twitter パネルのハッシュタグリストの見出しの
///   アイコン素材 (MIT)。
/// - Kosugi / Kosugi Maru: データ放送で同梱しているフォント
///   (Apache License 2.0)。著作権表示はフォント自体の記録から
///   取ったもの。
/// - KonomiTV: このアプリの土台になっているサーバー側の
///   ソフトウェア (MIT)。全文は上流の License.txt の実物。
final class LicenseViewController: SettingsDetailViewController {
    struct Component {
        let name: String
        let licenseName: String
        /// 全文の文書ファイル名 (拡張子なし)。
        let resourceName: String
    }

    static let components: [Component] = [
        Component(name: "VLCKit",
                  licenseName: "GNU Lesser General Public License 2.1",
                  resourceName: "VLCKit"),
        Component(name: "libaribcaption",
                  licenseName: "MIT License",
                  resourceName: "libaribcaption"),
        Component(name: "Fluent UI System Icons",
                  licenseName: "MIT License",
                  resourceName: "FluentUISystemIcons"),
        Component(name: "Material Icons",
                  licenseName: "Apache License 2.0",
                  resourceName: "MaterialIcons"),
        Component(name: "web-bml",
                  licenseName: "MIT License",
                  resourceName: "web-bml"),
        Component(name: "DPlayer",
                  licenseName: "MIT License",
                  resourceName: "DPlayer"),
        Component(name: "Font Awesome Free",
                  licenseName: "CC BY 4.0 License (Icons)",
                  resourceName: "FontAwesomeFree"),
        Component(name: "Bootstrap Icons",
                  licenseName: "MIT License",
                  resourceName: "BootstrapIcons"),
        Component(name: "Simple Icons",
                  licenseName: "CC0 1.0 Universal",
                  resourceName: "SimpleIcons"),
        Component(name: "Charm Icons",
                  licenseName: "MIT License",
                  resourceName: "CharmIcons"),
        Component(name: "Kosugi / Kosugi Maru",
                  licenseName: "Apache License 2.0",
                  resourceName: "Kosugi"),
        Component(name: "KonomiTV",
                  licenseName: "MIT License",
                  resourceName: "KonomiTV"),
    ]

    init() {
        super.init(headingTitle: "ライセンス")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        contentStack.spacing = 6
        for component in Self.components {
            contentStack.addArrangedSubview(makeRow(component))
        }
        contentStack.addArrangedSubview(makeSpacer(6))
        contentStack.addArrangedSubview(
            makeDescriptionLabel("行を押すと、その部品のライセンス全文が読めます。"))
    }

    /// 部品名 (16px) とライセンス名 (12.5px) を重ねた行。
    /// 見た目はマイページの入口ボタンと同じ面と角丸にそろえる。
    /// 文字と矢印はボタン標準の並べ方に頼らず、中に置いたラベルと
    /// 画像を両端に留めて並べる。標準の並べ方では、矢印を右端に
    /// 置く指定 (forceRightToLeft) と左寄せの指定が干渉して、
    /// 文字が右寄せになってしまったため。
    private func makeRow(_ component: Component) -> UIButton {
        let button = RippleButton()
        button.backgroundColor = AppPalette.panel
        button.layer.cornerRadius = 8
        button.heightAnchor.constraint(equalToConstant: 62).isActive = true

        let nameLabel = UILabel()
        nameLabel.text = component.name
        nameLabel.font = .scaledSystemFont(ofSize: 16)
        nameLabel.textColor = AppPalette.text
        let licenseLabel = UILabel()
        licenseLabel.text = component.licenseName
        licenseLabel.font = .scaledSystemFont(ofSize: 12.5)
        licenseLabel.textColor = AppPalette.secondaryText
        let textStack = UIStackView(arrangedSubviews: [nameLabel, licenseLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.isUserInteractionEnabled = false
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let chevronView = UIImageView(
            image: UIImage(systemName: "chevron.right")?
                .withTintColor(AppPalette.metaText, renderingMode: .alwaysOriginal))
        chevronView.contentMode = .scaleAspectFit
        chevronView.isUserInteractionEnabled = false
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        button.addSubview(textStack)
        button.addSubview(chevronView)
        NSLayoutConstraint.activate([
            textStack.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 16),
            textStack.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            textStack.trailingAnchor.constraint(
                lessThanOrEqualTo: chevronView.leadingAnchor, constant: -8),
            chevronView.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -12),
            chevronView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])
        button.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(
                LicenseDetailViewController(component: component), animated: true)
        }, for: .touchUpInside)
        return button
    }

    /// 全文の文書を読み込む。同梱の置き方に合わせて、フォルダ内と
    /// 直下の両方を探す。
    static func licenseText(resourceName: String) -> String? {
        let url = Bundle.main.url(forResource: resourceName, withExtension: "txt", subdirectory: "Licenses")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "txt")
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return text
    }
}

/// ライセンス全文の画面。部品名を見出し帯に出し、本文をそのまま出す。
final class LicenseDetailViewController: SettingsDetailViewController {
    private let component: LicenseViewController.Component

    init(component: LicenseViewController.Component) {
        self.component = component
        super.init(headingTitle: component.name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let label = UILabel()
        label.text = LicenseViewController.licenseText(resourceName: component.resourceName)
            ?? "ライセンス文書を読み込めませんでした。"
        label.font = .scaledSystemFont(ofSize: 12.5)
        label.textColor = AppPalette.metaText
        label.numberOfLines = 0
        contentStack.addArrangedSubview(label)
    }
}
