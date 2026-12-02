import UIKit
import UniformTypeIdentifiers
import WebKit

/// 取り込んだ Cookie を消す。画面 (WebView) 側の保存領域からも
/// 接続先の宛先の Cookie を消す (消さないと、次にログイン画面を
/// 開いたときにログイン済みのままになってしまうため)。
/// 「このアプリの設定」画面 (接続先 URL の変更時) と「認証」画面
/// (方式の変更時・ブラウザでログインのログアウト) の両方から使う。
func clearBrowserLoginCookies(forHost explicitHost: String? = nil) {
    SettingsStore.shared.clearBrowserLoginCookies()
    guard let host = explicitHost ?? SettingsStore.shared.baseURL?.host else { return }
    let cookieStore = WKWebsiteDataStore.default().httpCookieStore
    cookieStore.getAllCookies { cookies in
        for cookie in cookies
        where SettingsStore.cookieDomain(cookie.domain, matchesHost: host) {
            cookieStore.delete(cookie)
        }
    }
}

/// 「認証」の設定画面。認証方式 (なし / Cloudflare Access / Basic認証 /
/// Digest認証 / カスタムヘッダ / ブラウザでログイン / クライアント証明書 /
/// URLパラメータ (合言葉)) の選択と、方式ごとの入力欄をまとめたもの。
///
/// 以前は「このアプリの設定」画面 (SettingsViewController) に、接続先 URL と
/// 同じ階層で並んでいた。方式ごとの入力欄が同じ画面に広がるため常用の
/// 設定が下へ押し出され、隠れた方式の欄の跡に無駄な空きも残っていたので、
/// 専用の画面へ切り分けた。保存の仕方 (「保存」でまとめて保存する、
/// ブラウザでログインと証明書の取り込みはその場で効く) と、接続先や
/// 方式を変えたときの失効の扱いは、切り分け前と同じにしてある。
/// 接続先 URL の欄は親画面側にあるため、保存のときは親画面の欄の
/// 内容を urlTextProvider 経由で受け取って一緒に保存する。
final class ServerAuthSettingsViewController: UIViewController {
    /// 親画面 (「このアプリの設定」) の URL 欄の現在の内容を返す。
    /// 保存 (storeConnectionFields) のときに接続先も一緒に保存するため。
    var urlTextProvider: (() -> String?)?
    /// 接続先の変更でログインが失効したときに呼ばれる。親画面の
    /// パスワード欄を消すために使う。
    var onLoginCleared: (() -> Void)?

    private let cfIDField = UITextField()
    private let cfSecretField = UITextField()
    /// 認証方式を選ぶプルダウンと、方式ごとの入力欄。
    private let authMethodButton = RippleButton()
    private let basicUserField = UITextField()
    private let basicPasswordField = UITextField()
    private let digestUserField = UITextField()
    private let digestPasswordField = UITextField()
    /// カスタムヘッダの入力欄 (名前と値の組を2組)。
    private let customHeaderName1Field = UITextField()
    private let customHeaderValue1Field = UITextField()
    private let customHeaderName2Field = UITextField()
    private let customHeaderValue2Field = UITextField()
    /// この画面で選ばれている認証方式。保存するまでは端末の設定へは
    /// 反映しない (他の入力欄と同じ扱い)。
    private var selectedAuthMethod: ServerAuthMethod = SettingsStore.shared.authMethod
    /// 認証方式で出し分けるため、方式ごとの入力欄のグループを保持する。
    private var cfIDGroupView: UIStackView?
    private var cfSecretGroupView: UIStackView?
    private var basicUserGroupView: UIStackView?
    private var basicPasswordGroupView: UIStackView?
    private var digestUserGroupView: UIStackView?
    private var digestPasswordGroupView: UIStackView?
    private var customHeaderName1GroupView: UIStackView?
    private var customHeaderValue1GroupView: UIStackView?
    private var customHeaderName2GroupView: UIStackView?
    private var customHeaderValue2GroupView: UIStackView?
    /// サーバー側の認証とアプリのログインで Authorization が
    /// 重なる組み合わせのときに出す注意書き。
    private var authorizationConflictWarningLabel: UILabel?
    /// ブラウザでログインの区分 (説明・状態・ボタン)。
    private let browserLoginStatusLabel = UILabel()
    private let browserLoginButton = RippleButton()
    private let browserLogoutButton = RippleButton()
    private var browserLoginGroupView: UIStackView?
    /// クライアント証明書の区分 (説明・状態・ボタン)。
    private let clientCertStatusLabel = UILabel()
    private let clientCertImportButton = RippleButton()
    private let clientCertRemoveButton = RippleButton()
    private var clientCertGroupView: UIStackView?
    /// URLパラメータ (合言葉) の入力欄 (パラメータ名と値の1組)。
    private let urlParameterNameField = UITextField()
    private let urlParameterValueField = UITextField()
    private var urlParameterNameGroupView: UIStackView?
    private var urlParameterValueGroupView: UIStackView?
    private let statusLabel = UILabel()
    /// 見出し帯の戻るボタン。この画面は押し込まれた先として開くため
    /// 常に出す (土台は親画面と同じ自前の見出し帯)。
    private let backButton = RippleButton()
    /// 土台のスクロール。キーボードへの追随で使うため保持する。
    private weak var scrollView: UIScrollView?

    /// リターンキーで移動する順番の入力欄。認証方式の欄は、
    /// 選ばれている方式のものだけが入る。
    private var orderedFields: [UITextField] {
        switch selectedAuthMethod {
        case .cloudflareAccess:
            return [cfIDField, cfSecretField]
        case .basic:
            return [basicUserField, basicPasswordField]
        case .digest:
            return [digestUserField, digestPasswordField]
        case .customHeader:
            return [customHeaderName1Field, customHeaderValue1Field,
                    customHeaderName2Field, customHeaderValue2Field]
        case .urlParameter:
            return [urlParameterNameField, urlParameterValueField]
        case .none, .browserLogin, .clientCertificate:
            // 入力欄の無い方式 (ブラウザでログインとクライアント証明書は
            // ボタン操作のため、欄は持たない)。
            return []
        }
    }

    /// 入力欄が実際に表示されているか (欄そのものと、欄を含むグループの両方を見る)。
    private func isShown(_ field: UITextField) -> Bool {
        !field.isHidden && !(field.superview?.isHidden ?? false)
    }

    /// 表示中の入力欄の並びに合わせて、リターンキーの表示 (次へ／完了) を付け直す。
    private func refreshReturnKeyTypes() {
        let visible = orderedFields.filter { isShown($0) }
        for (index, field) in visible.enumerated() {
            field.returnKeyType = index + 1 < visible.count ? .next : .done
        }
    }

    init() {
        super.init(nibName: nil, bundle: nil)
        // この画面ではナビゲーションバーを隠すため見出しには出ない (後述)。
        title = "認証"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        buildLayout()
        // 入力欄の外側をタップしたらキーボードを閉じる (ボタン等の操作は妨げない)。
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        // 左端からの横スワイプでも前の画面へ戻れるようにする。
        installEdgeSwipeBack(action: #selector(goBack))
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    /// 見出し帯の戻るボタン。
    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 親画面と同じく、この画面ではナビゲーションバーを隠し、
        // 代わりに自前の見出し帯を出す。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // 設定アプリ側で変更された場合も含め、現在の保存値を表示する。
        loadValues()
        installKeyboardAvoidance()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        removeKeyboardAvoidance()
        // 隠すのはこの画面の間だけ。遷移先ではナビゲーションバーを元に戻す。
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    // MARK: - キーボードへの追随

    /// キーボードの開閉への追随。編集中の欄がキーボードに隠れない
    /// ようにする (親画面と同じ動き)。
    private func installKeyboardAvoidance() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    private func removeKeyboardAvoidance() {
        NotificationCenter.default.removeObserver(
            self, name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.removeObserver(
            self, name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let scrollView,
              let userInfo = notification.userInfo,
              let frameValue = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue
        else { return }
        // キーボードの枠 (画面全体の座標) をこの画面の座標に直し、
        // スクロール範囲と重なる分だけ下に余白を足す。
        let keyboardFrame = view.convert(frameValue.cgRectValue, from: nil)
        let overlap = max(scrollView.frame.maxY - keyboardFrame.minY, 0)
        let duration = (userInfo[UIResponder.keyboardAnimationDurationUserInfoKey]
            as? Double) ?? 0.25
        UIView.animate(withDuration: duration) {
            scrollView.contentInset.bottom = overlap
            scrollView.verticalScrollIndicatorInsets.bottom = overlap
        }
        // 編集中の欄が見える位置まで寄せる。欄の位置は中身の座標
        // (スクロール量を含む) に直してから渡す。
        if let field = scrollView.firstResponderDescendant() {
            var rect = field.convert(field.bounds, to: scrollView)
            rect.origin.x += scrollView.contentOffset.x
            rect.origin.y += scrollView.contentOffset.y
            scrollView.scrollRectToVisible(rect.insetBy(dx: 0, dy: -16), animated: true)
        }
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        guard let scrollView else { return }
        let duration = (notification.userInfo?[
            UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        UIView.animate(withDuration: duration) {
            scrollView.contentInset.bottom = 0
            scrollView.verticalScrollIndicatorInsets.bottom = 0
        }
    }

    // MARK: - 見た目の部品 (親画面と同じ値)

    /// 項目の見出し (16.5px、テーマの text 色)。
    private func makeItemHeading(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .scaledSystemFont(ofSize: 16.5)
        label.textColor = AppPalette.text
        label.numberOfLines = 0
        return label
    }

    /// 説明文 (13.5px、text-darken-1、行の高さ 1.6 倍)。
    private func makeDescriptionLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.font = .scaledSystemFont(ofSize: 13.5)
        label.textColor = AppPalette.metaText
        label.numberOfLines = 0
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 13.5 * 1.6
        style.maximumLineHeight = 13.5 * 1.6
        label.attributedText = NSAttributedString(
            string: text, attributes: [.paragraphStyle: style])
        return label
    }

    /// 固定の高さの余白 (項目内の見出しと入力欄の間隔などに使う)。
    private func makeSpacer(_ height: CGFloat) -> UIView {
        let spacer = UIView()
        spacer.heightAnchor.constraint(equalToConstant: height).isActive = true
        return spacer
    }

    /// ボタンに高さの制約を付け直す (組み直しのたびに積み重ならないよう、
    /// 既存の自分の高さの制約を外してから付ける)。
    private func resetHeightConstraint(of view: UIView, to height: CGFloat) {
        for constraint in view.constraints
        where constraint.firstAttribute == .height && constraint.secondItem == nil {
            constraint.isActive = false
        }
        view.heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    /// 実行ボタンの形 (高さ 44px、地は background-lighten-2、
    /// 文字 15.5px、角丸 8px)。
    private func styleActionButton(_ button: UIButton) {
        button.backgroundColor = AppPalette.pressed
        button.setTitleColor(AppPalette.text, for: .normal)
        button.titleLabel?.font = .scaledSystemFont(ofSize: 15.5)
        button.layer.cornerRadius = 8
        resetHeightConstraint(of: button, to: 44)
    }

    /// 設定項目1つ分のまとまり (見出し → 8px 空けて入力欄)。
    private func itemGroup(title: String, field: UIView) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: [
            makeItemHeading(title),
            makeSpacer(8),
            field,
        ])
        stack.axis = .vertical
        return stack
    }

    /// 認証方式の選択ボタンに、入力欄と同じ箱の見た目を付ける
    /// (親画面の表示の大きさの選択ボタンと同じ形)。
    private func styleScaleSelectButton(_ button: UIButton) {
        button.contentHorizontalAlignment = .leading
        button.showsMenuAsPrimaryAction = true
        button.backgroundColor = AppPalette.background
        button.layer.borderWidth = 1
        button.layer.borderColor = AppPalette.fieldBorder.cgColor
        button.layer.cornerRadius = 8
        button.setTitleColor(AppPalette.text, for: .normal)
        button.titleLabel?.font = .scaledSystemFont(ofSize: 16)
        // 右の余白は、右端に留める矢印の分 (12 + 12 + 8) を空ける。
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 32)
        resetHeightConstraint(of: button, to: 50)
        addSelectChevron(to: button)
    }

    /// 選択ボタンの右端に、下向きの矢印を留める (親画面と同じ組み方)。
    private func addSelectChevron(to button: UIButton) {
        let tag = 0x5E1EC7
        if button.viewWithTag(tag) != nil { return }
        let chevron = UIImageView(
            image: UIImage(systemName: "chevron.down")?
                .withTintColor(AppPalette.metaText, renderingMode: .alwaysOriginal))
        chevron.tag = tag
        chevron.contentMode = .scaleAspectFit
        chevron.isUserInteractionEnabled = false
        chevron.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(chevron)
        NSLayoutConstraint.activate([
            chevron.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -12),
            chevron.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 12),
            chevron.heightAnchor.constraint(equalToConstant: 12),
        ])
    }

    private func configure(_ field: UITextField, placeholder: String, keyboard: UIKeyboardType) {
        // Web 版の入力欄 (Vuetify の outlined) に合わせ、地はページ地と
        // 同じ、枠線は background-lighten-3、角丸 8px の箱にする
        // (親画面の入力欄と同じ)。
        field.borderStyle = .none
        field.backgroundColor = AppPalette.background
        field.layer.borderWidth = 1
        field.layer.borderColor = AppPalette.fieldBorder.cgColor
        field.layer.cornerRadius = 8
        field.textColor = AppPalette.text
        field.font = .scaledSystemFont(ofSize: 16)
        field.tintColor = AppPalette.accent
        field.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: AppPalette.secondaryText])
        // 枠の内側に左 12px の余白を作る。
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.leftViewMode = .always
        resetHeightConstraint(of: field, to: 50)
        field.keyboardType = keyboard
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.clearButtonMode = .whileEditing
        field.delegate = self
    }

    private func buildLayout() {
        // 上部の見出し帯 (親画面と同じ: 高さ 60px、地は敷かず画面の地へ
        // そのまま載せ、左に戻るボタン + ページ名 22px)。
        let headingBar = UIView()
        headingBar.backgroundColor = .clear
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        let headingLabel = UILabel()
        headingLabel.text = "認証"
        headingLabel.font = .scaledSystemFont(ofSize: 22, weight: .semibold)
        headingLabel.textColor = AppPalette.text
        // 戻るボタンは本家に合わせて矢印だけ (文字は付けない)。
        backButton.setImage(
            UIImage(systemName: "chevron.left")?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        backButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)
        let headingStack = UIStackView(arrangedSubviews: [backButton, headingLabel])
        headingStack.axis = .horizontal
        headingStack.alignment = .center
        headingStack.spacing = 4
        headingStack.translatesAutoresizingMaskIntoConstraints = false
        headingBar.addSubview(headingStack)
        view.addSubview(headingBar)

        configure(cfIDField, placeholder: "Client ID", keyboard: .asciiCapable)
        configure(cfSecretField, placeholder: "Client Secret", keyboard: .asciiCapable)
        cfSecretField.isSecureTextEntry = true

        // 認証方式のプルダウン。選んだ方式の入力欄だけを出す
        // (出し分けは refreshAuthFieldVisibility)。
        styleScaleSelectButton(authMethodButton)
        updateAuthMethodControls()
        configure(basicUserField, placeholder: "ユーザー名", keyboard: .asciiCapable)
        basicUserField.textContentType = .username
        configure(basicPasswordField, placeholder: "パスワード", keyboard: .asciiCapable)
        basicPasswordField.isSecureTextEntry = true
        basicPasswordField.textContentType = .password
        configure(digestUserField, placeholder: "ユーザー名", keyboard: .asciiCapable)
        digestUserField.textContentType = .username
        configure(digestPasswordField, placeholder: "パスワード", keyboard: .asciiCapable)
        digestPasswordField.isSecureTextEntry = true
        digestPasswordField.textContentType = .password
        // カスタムヘッダは名前と値の組を2組まで。2組目は空でもよい。
        // 値は合言葉なので、パスワードと同じく伏せて入力する。
        configure(customHeaderName1Field, placeholder: "X-Auth-Token", keyboard: .asciiCapable)
        customHeaderName1Field.addTarget(
            self, action: #selector(authHeaderNameChanged), for: .editingChanged)
        configure(customHeaderValue1Field, placeholder: "値", keyboard: .asciiCapable)
        customHeaderValue1Field.isSecureTextEntry = true
        configure(customHeaderName2Field, placeholder: "X-Auth-Token", keyboard: .asciiCapable)
        customHeaderName2Field.addTarget(
            self, action: #selector(authHeaderNameChanged), for: .editingChanged)
        configure(customHeaderValue2Field, placeholder: "値", keyboard: .asciiCapable)
        customHeaderValue2Field.isSecureTextEntry = true

        // ブラウザでログイン: サーバーのログイン画面をアプリ内で開き、
        // 取り込んだ Cookie を通信に付ける方式。
        browserLoginStatusLabel.font = .scaledSystemFont(ofSize: 13.5)
        browserLoginStatusLabel.textColor = AppPalette.metaText
        browserLoginStatusLabel.numberOfLines = 0
        browserLoginButton.setTitle("ログインする", for: .normal)
        browserLoginButton.addTarget(self, action: #selector(openBrowserLogin), for: .touchUpInside)
        styleActionButton(browserLoginButton)
        browserLogoutButton.setTitle("ログアウト", for: .normal)
        browserLogoutButton.addTarget(self, action: #selector(browserLogout), for: .touchUpInside)
        styleActionButton(browserLogoutButton)

        // クライアント証明書: ファイル (.p12) を取り込み、サーバーから
        // 証明書を求められたときにその証明書を出す方式。
        clientCertStatusLabel.font = .scaledSystemFont(ofSize: 13.5)
        clientCertStatusLabel.textColor = AppPalette.metaText
        clientCertStatusLabel.numberOfLines = 0
        clientCertImportButton.setTitle("証明書を取り込む", for: .normal)
        clientCertImportButton.addTarget(self, action: #selector(importClientCertificate), for: .touchUpInside)
        styleActionButton(clientCertImportButton)
        clientCertRemoveButton.setTitle("証明書を削除", for: .normal)
        clientCertRemoveButton.addTarget(self, action: #selector(removeClientCertificate), for: .touchUpInside)
        styleActionButton(clientCertRemoveButton)

        // URLパラメータ (合言葉): パラメータ名と値の1組を、接続先への
        // URL に付けて送る方式。値は合言葉なので伏せて入力する。
        configure(urlParameterNameField, placeholder: "token", keyboard: .asciiCapable)
        configure(urlParameterValueField, placeholder: "値", keyboard: .asciiCapable)
        urlParameterValueField.isSecureTextEntry = true

        // リターンキーの表示は、表示中の欄に合わせて refreshReturnKeyTypes() で付ける。

        let saveButton = RippleButton()
        saveButton.setTitle("保存", for: .normal)
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)
        styleActionButton(saveButton)

        statusLabel.font = .scaledSystemFont(ofSize: 13.5)
        statusLabel.textColor = AppPalette.metaText
        statusLabel.numberOfLines = 0

        let cfIDGroup = itemGroup(title: "Access Client ID", field: cfIDField)
        let cfSecretGroup = itemGroup(title: "Access Client Secret", field: cfSecretField)
        let basicUserGroup = itemGroup(title: "Basic認証 ユーザー名", field: basicUserField)
        let basicPasswordGroup = itemGroup(title: "Basic認証 パスワード", field: basicPasswordField)
        let digestUserGroup = itemGroup(title: "Digest認証 ユーザー名", field: digestUserField)
        let digestPasswordGroup = itemGroup(title: "Digest認証 パスワード", field: digestPasswordField)
        let customHeaderName1Group = itemGroup(title: "ヘッダ名 1", field: customHeaderName1Field)
        let customHeaderValue1Group = itemGroup(title: "値 1", field: customHeaderValue1Field)
        let customHeaderName2Group = itemGroup(title: "ヘッダ名 2 (任意)", field: customHeaderName2Field)
        let customHeaderValue2Group = itemGroup(title: "値 2 (任意)", field: customHeaderValue2Field)
        cfIDGroupView = cfIDGroup
        cfSecretGroupView = cfSecretGroup
        basicUserGroupView = basicUserGroup
        basicPasswordGroupView = basicPasswordGroup
        digestUserGroupView = digestUserGroup
        digestPasswordGroupView = digestPasswordGroup
        customHeaderName1GroupView = customHeaderName1Group
        customHeaderValue1GroupView = customHeaderValue1Group
        customHeaderName2GroupView = customHeaderName2Group
        customHeaderValue2GroupView = customHeaderValue2Group

        let browserLoginField = UIStackView(arrangedSubviews: [
            makeDescriptionLabel("サーバーのログイン画面をアプリ内で開きます。Cloudflare Access の対話ログインや、ログイン画面で守られた環境 (Authelia など) 向けです。ログインできたら、画面の「完了」を押してください。取り込んだ Cookie は端末に保存され、アプリの通信に付けて使います。ログイン画面がそのまま使えるかは環境によります (パスキーなどが使えない場合があります)。"),
            browserLoginStatusLabel,
            browserLoginButton,
            browserLogoutButton,
        ])
        browserLoginField.axis = .vertical
        browserLoginField.spacing = 14
        let browserLoginGroup = itemGroup(title: "ブラウザでログイン", field: browserLoginField)
        browserLoginGroupView = browserLoginGroup

        let clientCertField = UIStackView(arrangedSubviews: [
            makeDescriptionLabel("証明書ファイル (.p12) をファイルアプリから取り込んで使います。サーバーから証明書を求められたときに、この証明書を出します。この方式では、データ放送の画面が通らない場合があります (データ放送の画面は、アプリが取り込んだ証明書を使えないため)。"),
            clientCertStatusLabel,
            clientCertImportButton,
            clientCertRemoveButton,
        ])
        clientCertField.axis = .vertical
        clientCertField.spacing = 14
        let clientCertGroup = itemGroup(title: "クライアント証明書", field: clientCertField)
        clientCertGroupView = clientCertGroup

        let urlParameterNameGroup = itemGroup(title: "パラメータ名", field: urlParameterNameField)
        // 値の欄の下に、URL に合言葉が残る形であることの注意書きを置く。
        let urlParameterValueStack = UIStackView(arrangedSubviews: [
            urlParameterValueField,
            makeDescriptionLabel("合言葉は、接続先への URL に付けて送ります。URL はサーバー側の記録 (ログ) に残ることがあるため、合言葉も一緒に残る場合があります。"),
        ])
        urlParameterValueStack.axis = .vertical
        urlParameterValueStack.spacing = 14
        let urlParameterValueGroup = itemGroup(title: "値", field: urlParameterValueStack)
        urlParameterNameGroupView = urlParameterNameGroup
        urlParameterValueGroupView = urlParameterValueGroup

        // 項目どうしの間隔は、親画面で項目が並ぶ間隔 (一覧の形への
        // 組み直し後) と同じ 14px。隠れた方式の欄は積み重ねの対象から
        // 外れるため、跡に空きは残らない。
        // Authorization が重なる組み合わせのときにだけ出す注意書き
        // (出し分けは refreshAuthFieldVisibility)。
        let conflictWarning = makeDescriptionLabel("この設定では、サーバーへの認証に使う Authorization と、アプリのログインに使う Authorization が重なるため、ログインが要る機能 (録画の保護・ゴミ箱・削除、設定の同期など) は使えません。")
        authorizationConflictWarningLabel = conflictWarning

        let stack = UIStackView(arrangedSubviews: [
            itemGroup(title: "認証方式", field: authMethodButton),
            conflictWarning,
            cfIDGroup,
            cfSecretGroup,
            basicUserGroup,
            basicPasswordGroup,
            digestUserGroup,
            digestPasswordGroup,
            customHeaderName1Group,
            customHeaderValue1Group,
            customHeaderName2Group,
            customHeaderValue2Group,
            browserLoginGroup,
            clientCertGroup,
            urlParameterNameGroup,
            urlParameterValueGroup,
            saveButton,
            statusLabel,
        ])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)
        scrollView = scroll
        NSLayoutConstraint.activate([
            headingBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headingBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headingBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headingBar.heightAnchor.constraint(equalToConstant: 60),
            headingStack.leadingAnchor.constraint(equalTo: headingBar.leadingAnchor, constant: 16),
            headingStack.centerYAnchor.constraint(equalTo: headingBar.centerYAnchor),
            headingStack.trailingAnchor.constraint(lessThanOrEqualTo: headingBar.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: headingBar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // 下端は画面の最下端ではなくセーフエリアの下端に留める
            // (親画面と同じ)。
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])
        refreshAuthFieldVisibility()
        refreshReturnKeyTypes()
    }

    // MARK: - 認証方式

    /// 認証方式のプルダウンの表示と選択肢を、現在の選択に合わせて付け直す。
    private func updateAuthMethodControls() {
        authMethodButton.setTitle(selectedAuthMethod.displayName, for: .normal)
        let methods: [ServerAuthMethod] = [.none, .cloudflareAccess, .basic, .digest, .customHeader, .browserLogin, .clientCertificate, .urlParameter]
        authMethodButton.menu = UIMenu(children: methods.map { method in
            UIAction(title: method.displayName,
                     state: method == selectedAuthMethod ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.selectedAuthMethod = method
                self.updateAuthMethodControls()
                self.refreshAuthFieldVisibility()
            }
        })
    }

    /// 選ばれている認証方式の入力欄だけを出す。
    private func refreshAuthFieldVisibility() {
        cfIDGroupView?.isHidden = selectedAuthMethod != .cloudflareAccess
        cfSecretGroupView?.isHidden = selectedAuthMethod != .cloudflareAccess
        basicUserGroupView?.isHidden = selectedAuthMethod != .basic
        basicPasswordGroupView?.isHidden = selectedAuthMethod != .basic
        digestUserGroupView?.isHidden = selectedAuthMethod != .digest
        digestPasswordGroupView?.isHidden = selectedAuthMethod != .digest
        customHeaderName1GroupView?.isHidden = selectedAuthMethod != .customHeader
        customHeaderValue1GroupView?.isHidden = selectedAuthMethod != .customHeader
        customHeaderName2GroupView?.isHidden = selectedAuthMethod != .customHeader
        customHeaderValue2GroupView?.isHidden = selectedAuthMethod != .customHeader
        browserLoginGroupView?.isHidden = selectedAuthMethod != .browserLogin
        clientCertGroupView?.isHidden = selectedAuthMethod != .clientCertificate
        urlParameterNameGroupView?.isHidden = selectedAuthMethod != .urlParameter
        urlParameterValueGroupView?.isHidden = selectedAuthMethod != .urlParameter
        authorizationConflictWarningLabel?.isHidden = !hasAuthorizationConflict
        // 隠れた欄はリターンキーの移動先からも外れるため、表示を付け直す。
        refreshReturnKeyTypes()
    }

    /// サーバー側の認証とアプリのログインで、Authorization が
    /// 重なる組み合わせかどうか。Basic 認証は Authorization を
    /// 使うため常に対象。カスタムヘッダーは、ヘッダ名に
    /// Authorization が含まれる場合だけ対象。
    private var hasAuthorizationConflict: Bool {
        switch selectedAuthMethod {
        case .basic:
            return true
        case .customHeader:
            return [customHeaderName1Field, customHeaderName2Field].contains { field in
                (field.text ?? "")
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased() == "authorization"
            }
        default:
            return false
        }
    }

    /// カスタムヘッダのヘッダ名が変わったら、注意書きの出し分けを
    /// 付け直す。
    @objc private func authHeaderNameChanged() {
        authorizationConflictWarningLabel?.isHidden = !hasAuthorizationConflict
    }

    /// Digest認証の入力欄を保存する (保存とログイン前の保存で共用)。
    private func storeDigestFields(to store: SettingsStore) {
        store.digestUsername = digestUserField.text ?? ""
        store.digestPassword = digestPasswordField.text ?? ""
    }

    /// カスタムヘッダの入力欄を保存する (保存とログイン前の保存で共用)。
    private func storeCustomHeaderFields(to store: SettingsStore) {
        store.customHeaderName1 = customHeaderName1Field.text ?? ""
        store.customHeaderValue1 = customHeaderValue1Field.text ?? ""
        store.customHeaderName2 = customHeaderName2Field.text ?? ""
        store.customHeaderValue2 = customHeaderValue2Field.text ?? ""
    }

    /// 接続先と認証方式の入力欄を、端末の設定へ保存する
    /// (この画面の保存・親画面の保存と KonomiTV ログインの前・
    /// ブラウザでログインの前で共用)。接続先 URL は親画面の欄の
    /// 内容 (urlTextProvider) を使う。
    /// ブラウザでログインから別の方式へ変えたときは、取り込んだ
    /// Cookie を消す (方式を変えたら消す決まりのため)。
    func storeConnectionFields() {
        let store = SettingsStore.shared
        let previousMethod = store.authMethod
        // 方式変更時の Cookie 消去は、URL を上書きする前の (古い)
        // 接続先を対象にする。同時に URL を変えても古い接続先の
        // Cookie が画面側に残らないようにするため。
        let previousHost = store.baseURL?.host
        let previousBaseURL = store.baseURL
        store.rawURLString = urlTextProvider?() ?? store.rawURLString
        store.authMethod = selectedAuthMethod
        store.cfClientID = cfIDField.text ?? ""
        store.cfClientSecret = cfSecretField.text ?? ""
        store.basicUsername = basicUserField.text ?? ""
        store.basicPassword = basicPasswordField.text ?? ""
        storeDigestFields(to: store)
        storeCustomHeaderFields(to: store)
        store.urlParameterName = urlParameterNameField.text ?? ""
        store.urlParameterValue = urlParameterValueField.text ?? ""
        if previousMethod == .browserLogin, selectedAuthMethod != .browserLogin {
            clearBrowserLoginCookies(forHost: previousHost)
        }
        // 接続先が変わったら、前の接続先のログインは失効させる。
        // 失効させないと、新しい接続先への通信に、前のサーバーの
        // ログイン情報 (Bearer) がそのまま付いて送られてしまう。
        // あわせて、前の接続先のブラウザでログインの Cookie も消す
        // (こちらも前の接続先のセッションのため)。
        if store.baseURL != previousBaseURL {
            if store.isLoggedIn {
                store.clearLogin()
                // 親画面の入力欄に残っているパスワードも消す (保存時の
                // キーチェーン照合で、消えたはずの値と食い違わないため)。
                onLoginCleared?()
            }
            if previousHost != nil {
                clearBrowserLoginCookies(forHost: previousHost)
                refreshBrowserLoginStatus()
            }
        }
    }

    /// 入力した秘密の値 (キーチェーンへ書く値) が、保存済みの値と
    /// 食い違っているかどうか。親画面の保存でも同じ照合をするため、
    /// 保存 (storeConnectionFields) の後に呼び出し側で確かめる。
    var keychainMismatchExists: Bool {
        let store = SettingsStore.shared
        let keychainValues: [(entered: String, stored: String)] = [
            (cfSecretField.text ?? "", store.cfClientSecret),
            (basicPasswordField.text ?? "", store.basicPassword),
            (digestPasswordField.text ?? "", store.digestPassword),
            (urlParameterValueField.text ?? "", store.urlParameterValue),
        ]
        return keychainValues.contains(where: { !$0.entered.isEmpty && $0.entered != $0.stored })
    }

    private func loadValues() {
        let store = SettingsStore.shared
        selectedAuthMethod = store.authMethod
        updateAuthMethodControls()
        cfIDField.text = store.cfClientID
        cfSecretField.text = store.cfClientSecret
        basicUserField.text = store.basicUsername
        basicPasswordField.text = store.basicPassword
        digestUserField.text = store.digestUsername
        digestPasswordField.text = store.digestPassword
        customHeaderName1Field.text = store.customHeaderName1
        customHeaderValue1Field.text = store.customHeaderValue1
        customHeaderName2Field.text = store.customHeaderName2
        customHeaderValue2Field.text = store.customHeaderValue2
        urlParameterNameField.text = store.urlParameterName
        urlParameterValueField.text = store.urlParameterValue
        refreshBrowserLoginStatus()
        refreshClientCertificateStatus()
        refreshAuthFieldVisibility()
    }

    @objc private func save() {
        storeConnectionFields()
        let store = SettingsStore.shared
        view.endEditing(true)

        guard store.isConfigured else {
            statusLabel.text = "URL が正しくありません。入力を見直してください。"
            return
        }
        // キーチェーンへ書く値 (パスワード類) は、読み戻して一致するか
        // 確かめる。失敗していたら「保存しました」とは出さない。
        if keychainMismatchExists {
            statusLabel.text = "一部の値を保存できませんでした。もう一度保存してください。"
            return
        }
        statusLabel.text = "保存しました。"
    }

    // MARK: - ブラウザでログイン

    /// 取り込んだ Cookie の状態表示を付け直す。
    private func refreshBrowserLoginStatus() {
        let has = SettingsStore.shared.hasBrowserLoginCookies
        browserLoginStatusLabel.text = has
            ? "ログイン済みです。取り込んだ Cookie を通信に付けています。"
            : "まだログインしていません。"
        browserLogoutButton.isHidden = !has
    }

    /// サーバーのログイン画面を開く。開く前に接続先と方式を保存する
    /// (ログイン画面は保存済みの URL を開くため)。
    @objc private func openBrowserLogin() {
        storeConnectionFields()
        guard let base = SettingsStore.shared.baseURL else {
            statusLabel.text = "先に KonomiTV の URL を入力してください。"
            return
        }
        view.endEditing(true)
        let loginViewController = BrowserLoginViewController(url: base) { [weak self] cookies in
            SettingsStore.shared.browserLoginCookies = cookies
            self?.refreshBrowserLoginStatus()
        }
        present(UINavigationController(rootViewController: loginViewController), animated: true)
    }

    @objc private func browserLogout() {
        clearBrowserLoginCookies()
        refreshBrowserLoginStatus()
    }

    // MARK: - クライアント証明書

    /// 取り込んだ証明書の状態表示を付け直す。
    private func refreshClientCertificateStatus() {
        let store = SettingsStore.shared
        if store.hasClientCertificate {
            let label = store.clientCertificateLabel
            clientCertStatusLabel.text = label.isEmpty
                ? "証明書を取り込み済みです。"
                : "証明書を取り込み済みです (\(label))。"
            clientCertImportButton.setTitle("証明書を取り込み直す", for: .normal)
        } else {
            clientCertStatusLabel.text = "まだ証明書を取り込んでいません。"
            clientCertImportButton.setTitle("証明書を取り込む", for: .normal)
        }
        clientCertRemoveButton.isHidden = !store.hasClientCertificate
    }

    /// ファイルアプリから証明書ファイル (.p12) を選ぶ。
    @objc private func importClientCertificate() {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [UTType(filenameExtension: "p12") ?? .data], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    @objc private func removeClientCertificate() {
        SettingsStore.shared.removeClientCertificate()
        refreshClientCertificateStatus()
    }

    /// 選んだ証明書ファイルのパスフレーズを聞いて、取り込む。
    private func promptCertificatePassphrase(for url: URL) {
        let alert = UIAlertController(
            title: "証明書のパスフレーズ",
            message: "証明書ファイル (.p12) のパスフレーズを入力してください。",
            preferredStyle: .alert)
        alert.addTextField { field in
            field.isSecureTextEntry = true
            field.placeholder = "パスフレーズ"
        }
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "取り込む", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let passphrase = alert?.textFields?.first?.text ?? ""
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url),
                  SettingsStore.shared.importClientCertificate(p12Data: data, passphrase: passphrase) else {
                let failure = UIAlertController(
                    title: "取り込めませんでした",
                    message: "ファイルとパスフレーズを確認してください。",
                    preferredStyle: .alert)
                failure.addAction(UIAlertAction(title: "OK", style: .default))
                present(failure, animated: true)
                return
            }
            refreshClientCertificateStatus()
        })
        present(alert, animated: true)
    }
}

extension ServerAuthSettingsViewController: UITextFieldDelegate {
    /// リターンキーで次の入力欄へ進み、最後の欄ではキーボードを閉じる。
    /// 隠れている欄は移動先に含めない。
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let visible = orderedFields.filter { isShown($0) }
        if let index = visible.firstIndex(of: textField), index + 1 < visible.count {
            visible[index + 1].becomeFirstResponder()
        } else {
            textField.resignFirstResponder()
        }
        return false
    }
}

extension ServerAuthSettingsViewController: UIDocumentPickerDelegate {
    /// 証明書ファイルが選ばれたら、パスフレーズを聞いて取り込む。
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        promptCertificatePassphrase(for: url)
    }
}

/// ブラウザでログインの画面。サーバーのログイン画面をそのまま開き、
/// 「完了」で、その画面の Cookie を読み取って呼び出し側へ渡す。
/// 保存領域はデータ放送の画面と同じ、保持されるもの
/// (WKWebsiteDataStore.default()) を使う。
final class BrowserLoginViewController: UIViewController {
    private let targetURL: URL
    private let onFinish: ([HTTPCookie]) -> Void
    private let webView: WKWebView

    init(url: URL, onFinish: @escaping ([HTTPCookie]) -> Void) {
        targetURL = url
        self.onFinish = onFinish
        // 既定の作りが、保持される保存領域 (WKWebsiteDataStore.default()) になる。
        webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        super.init(nibName: nil, bundle: nil)
        title = "ログイン"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "キャンセル", style: .plain, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完了", style: .done, target: self, action: #selector(finish))
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        webView.load(URLRequest(url: targetURL))
    }

    @objc private func cancel() {
        dismiss(animated: true)
    }

    /// ログイン画面の Cookie のうち、接続先の宛先に合うものを渡して閉じる。
    @objc private func finish() {
        let host = targetURL.host ?? ""
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self else { return }
            let matched = cookies.filter {
                SettingsStore.cookieDomain($0.domain, matchesHost: host)
            }
            onFinish(matched)
            dismiss(animated: true)
        }
    }
}
