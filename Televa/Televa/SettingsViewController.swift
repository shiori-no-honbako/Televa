import UIKit

/// 接続先 URL と KonomiTV ログインを設定する画面。
/// 認証方式 (なし / Cloudflare Access / Basic認証 / Digest認証 / カスタムヘッダ / ブラウザでログイン / クライアント証明書 / URLパラメータ (合言葉)) は、
/// 専用の「認証」画面 (ServerAuthSettingsViewController) へ切り分けた。
/// この画面には認証の画面への入口 (現在の方式名を出す行) だけを置く。
/// 画質まわりは別画面 (「画質」) に分け、入口は設定の分類一覧
/// (SettingsCategoryViewController) 側に置く (この画面と重複させない)。
/// 初回起動時 (URL 未設定) の入力画面と、分類一覧の「このアプリの設定」の先で使う。
/// ログインと「設定をデバイス間で同期する」は、分類一覧から開いたときは
/// 「アカウント」の画面 (AccountSettingsViewController) へ移したため
/// ここでは出さない。初回入力のときだけ、この画面にも出す。
///
/// 見た目は Web 版の設定詳細画面 (views/Settings/Base.vue のスマホ縦) に
/// 合わせてある: 画面地はテーマの background、上部に高さ 60px・地が
/// background-lighten-1 の見出し帯、項目は「見出し (16.5px) → 14px 空けて
/// 入力欄」の並び、項目どうしの間隔は 24px、グループの区切りは
/// background-lighten-2 の 2px 線、ボタンは高さ 45px・地が
/// background-lighten-2。項目そのものはアプリ専用のまま変えていない。
final class SettingsViewController: UIViewController {
    enum Mode {
        case setup  // 初回入力用。保存できたら onComplete が呼ばれる。
        case tab    // 設定タブ用。
    }

    private let mode: Mode
    private let onComplete: (() -> Void)?

    private let urlField = UITextField()
    /// 「認証」画面への入口の行。現在の認証方式名を表示し、
    /// タップで認証の画面へ進む。
    private let authEntryButton = RippleButton()
    /// 「認証」画面。開いたことがある場合は同じものを使い回す
    /// (保存前の入力を、この画面の保存やログイン前の保存で
    /// 取り込めるようにするため)。
    private var authSettingsViewController: ServerAuthSettingsViewController?
    private let statusLabel = UILabel()
    private let usernameField = UITextField()
    private let passwordField = UITextField()
    private let loginButton = RippleButton()
    private let logoutButton = RippleButton()
    private let loginStatusLabel = UILabel()
    /// 「設定をデバイス間で同期する」のスイッチ (Web 版の sync_settings に相当)。
    private let syncSettingsSwitch = UISwitch()
    /// 「ページ切り替え時に先頭へ移動」のスイッチ (端末ごとの設定)。
    private let pageScrollSwitch = UISwitch()
    /// 「録画ホームを表示」のスイッチ (端末ごとの設定)。
    private let recordedHomeSwitch = UISwitch()
    /// 表示の大きさのプリセットを選ぶボタンと、数値を直接入れる欄。
    private let uiScaleButton = RippleButton()
    private let uiScaleField = UITextField()
    /// 「拡張オプション」の専用画面を開くボタン。区分自体は、
    /// マイページの App version の行を7回タップして解放するまで出さない。
    private let customizedFeaturesButton = RippleButton()
    /// 見出し帯の戻るボタン。マイページから押し込まれたときだけ出す
    /// (この画面はナビゲーションバーを隠すため、帯側で戻り口を用意する)。
    private let backButton = RippleButton()
    /// 土台のスクロール。キーボードへの追随で使うため保持する
    /// (表示の大きさの変更で組み直すたびに、新しいものへ差し替える)。
    private weak var scrollView: UIScrollView?

    /// リターンキーで移動する順番の入力欄。認証方式の欄は
    /// 「認証」画面側の担当になったため、ここには含めない。
    private var orderedFields: [UITextField] {
        [urlField, usernameField, passwordField]
    }

    /// 「認証」画面を用意する (初回だけ作り、以降は使い回す)。
    /// 保存のときに接続先 URL も一緒に保存できるよう、この画面の
    /// URL 欄の内容を渡す口と、接続先の変更でログインが失効した
    /// ときにパスワード欄を消す口をつないでおく。
    private func makeAuthSettingsViewController() -> ServerAuthSettingsViewController {
        if let existing = authSettingsViewController {
            return existing
        }
        let viewController = ServerAuthSettingsViewController()
        viewController.urlTextProvider = { [weak self] in self?.urlField.text }
        viewController.onLoginCleared = { [weak self] in self?.passwordField.text = "" }
        authSettingsViewController = viewController
        return viewController
    }

    /// 「認証」画面を開く。
    @objc private func openAuthSettings() {
        view.endEditing(true)
        navigationController?.pushViewController(
            makeAuthSettingsViewController(), animated: true)
    }

    /// 接続先と認証方式の保存。認証の画面を開いたことがある場合は、
    /// 認証側の入力も含めて認証の画面側の保存 (接続先 URL はこの
    /// 画面の欄の内容を使う) に任せる。開いたことが無い場合は、
    /// 認証の入力は保存済みのまま変わらないため、接続先だけを保存し、
    /// 接続先が変わったときの失効の扱いだけを行う。
    private func storeConnectionFields() {
        if let authSettingsViewController {
            authSettingsViewController.storeConnectionFields()
            return
        }
        let store = SettingsStore.shared
        let previousHost = store.baseURL?.host
        let previousBaseURL = store.baseURL
        store.rawURLString = urlField.text ?? ""
        // 接続先が変わったら、前の接続先のログインは失効させる
        // (認証の画面側の保存と同じ扱い)。
        if store.baseURL != previousBaseURL {
            if store.isLoggedIn {
                store.clearLogin()
                // 入力欄に残っているパスワードも消す (保存時の
                // キーチェーン照合で、消えたはずの値と食い違わないため)。
                passwordField.text = ""
            }
            if previousHost != nil {
                clearBrowserLoginCookies(forHost: previousHost)
            }
        }
    }

    /// 「拡張オプション」の区分。専用画面で無効化された場合に
    /// 戻ってきた時点で隠し直すため、組み立てたものを保持する。
    private var customizedGroupView: UIStackView?

    // ログイン状態で出し分けるため、ユーザー名とパスワードの欄のグループを保持する。
    private var usernameFieldGroup: UIStackView?
    private var passwordFieldGroup: UIStackView?
    /// ログインと同期まわりの表示物のまとまり。分類一覧から開いたときは
    /// 「アカウント」の画面へ移したため、まとめて隠すのに使う。
    private var accountRelatedViews: [UIView] = []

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

    init(mode: Mode, onComplete: (() -> Void)? = nil) {
        self.mode = mode
        self.onComplete = onComplete
        super.init(nibName: nil, bundle: nil)
        // この画面ではナビゲーションバーを隠すため見出しには出ない (後述)。
        title = "設定"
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
        // 左端からの横スワイプでも前の画面へ戻れるようにする
        // (先頭の画面として出ているときは戻り先が無く、押しても何も起きない)。
        installEdgeSwipeBack(action: #selector(goBack))
        // 表示の大きさが変わったら、この画面自体も新しい大きさで
        // 組み直す (変えた結果をその場で見られるようにするため)。
        NotificationCenter.default.addObserver(
            self, selector: #selector(rebuildForUIScale),
            name: .uiScaleDidChange, object: nil)
    }

    /// 組み直しが予定済みかどうか (変更の通知が続いたときに重ねないため)。
    private var isRebuildScheduled = false

    /// 表示の大きさの変更を受けて、画面の組み立てをやり直す。
    /// 入力欄などの部品は同じものを使い回し、並べ直しだけを行う
    /// (値は loadValues で保存値から入れ直す)。
    /// 通知はプリセットのメニューを閉じる途中にも届くため、組み直しは
    /// 少し遅らせて、メニューが閉じてから行う。
    @objc private func rebuildForUIScale() {
        guard !isRebuildScheduled else { return }
        isRebuildScheduled = true
        // 組み直しの前に、保存前の入力 (接続先 URL・ログインの
        // 入力欄) を控える。組み直しのあとで保存済みの値を読み戻すと、
        // 編集中の内容が黙って元に戻ってしまうため、控えた編集中の
        // 内容を組み直しのあとで戻す。認証の入力は「認証」画面側の
        // 持ち物のため、ここの組み直しでは触らない。
        let editingValues: [(UITextField, String?)] = [
            urlField, usernameField, passwordField,
        ].map { ($0, $0.text) }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isRebuildScheduled = false
            self.view.subviews.forEach { $0.removeFromSuperview() }
            self.buildLayout()
            self.loadValues()
            for (field, text) in editingValues {
                field.text = text
            }
            self.updateUIScaleControls()
        }
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    /// 見出し帯の戻るボタン (マイページから押し込まれたときだけ表示される)。
    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Web 版のスマホ縦では、設定系のページは上部のヘッダー自体が出ない
        // (SPHeaderBar の hide-on-smartphone-vertical)。それに合わせ、
        // この画面ではナビゲーションバーを隠し、代わりのヘッダーも置かない。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // 戻るボタンは、タブの先頭画面ではなく押し込まれた先として
        // 開かれたときだけ出す。
        backButton.isHidden = navigationController?.viewControllers.first === self
        // 「拡張オプション」の区分は、専用画面で無効化されると
        // 入口自体が消えるため、戻ってきた時点の解放状態で付け直す。
        customizedGroupView?.isHidden = !SettingsStore.shared.customizedServerFeaturesUnlocked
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
    /// ようにする (設定の分類ごとの画面の土台と同じ動き)。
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

    // MARK: - 見た目の部品 (Web 版の設定画面の値)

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

    /// グループの区切り線 (2px、background-lighten-2)。
    /// 一覧の形へ組み直すときは、この印の場所がグループの分かれ目になる。
    private func makeDivider() -> UIView {
        let divider = UIView()
        divider.tag = settingsGroupDividerTag
        divider.backgroundColor = AppPalette.pressed
        divider.heightAnchor.constraint(equalToConstant: 2).isActive = true
        return divider
    }

    /// 固定の高さの余白 (項目内の見出しと入力欄の間隔などに使う)。
    private func makeSpacer(_ height: CGFloat) -> UIView {
        let spacer = UIView()
        spacer.heightAnchor.constraint(equalToConstant: height).isActive = true
        return spacer
    }

    /// Web 版の保存ボタンと同じ形 (高さ 45px、地は background-lighten-2、
    /// 文字 15.5px、角丸 4px) をボタンに付ける。
    /// 組み直しのたびに高さの制約が積み重ならないよう、既存の
    /// 自分の高さの制約を外してから付け直す。
    private func resetHeightConstraint(of view: UIView, to height: CGFloat) {
        for constraint in view.constraints
        where constraint.firstAttribute == .height && constraint.secondItem == nil {
            constraint.isActive = false
        }
        view.heightAnchor.constraint(equalToConstant: height).isActive = true
    }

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

    private func buildLayout() {
        // 上部の見出し帯。Web 版の設定詳細画面 (スマホ縦) では、画面上部に
        // 高さ 60px・地が background-lighten-1 の帯が固定され、ページ名が
        // 22px で出る (帯には下向きの薄い影も付く)。それに合わせた自前の
        // 帯を置く。Web 版の帯には戻るボタンもあり、マイページから
        // 押し込まれたときはそれに合わせて帯の左に戻るボタンを出す
        // (先頭画面として開かれたときは戻り先が無いため出さない)。
        let headingBar = UIView()
        // 見出しは帯の地を敷かず、画面の地 (黒) へそのまま載せる。
        headingBar.backgroundColor = .clear
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        let headingLabel = UILabel()
        // 初回の入力画面では「設定」、分類一覧から開いたときは分類名を出す。
        headingLabel.text = mode == .setup ? "設定" : "このアプリの設定"
        headingLabel.font = .scaledSystemFont(ofSize: 22, weight: .semibold)
        headingLabel.textColor = AppPalette.text
        // 戻るボタンは本家に合わせて矢印だけ (文字は付けない)。
        backButton.setImage(
            UIImage(systemName: "chevron.left")?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        backButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)
        backButton.isHidden = true
        let headingStack = UIStackView(arrangedSubviews: [backButton, headingLabel])
        headingStack.axis = .horizontal
        headingStack.alignment = .center
        headingStack.spacing = 4
        headingStack.translatesAutoresizingMaskIntoConstraints = false
        headingBar.addSubview(headingStack)
        view.addSubview(headingBar)

        let note = makeDescriptionLabel(
            "KonomiTV サーバーの URL を入力してください。サーバーに認証が掛かっている場合は、「認証」で方式を選んでください (任意)。")

        configure(urlField, placeholder: "https://example.com:7000", keyboard: .URL)

        // 「認証」画面への入口。現在の認証方式名を行に出し、
        // 方式の選択と入力欄は認証の画面側にまとめてある。
        // 方式名は loadValues で保存値に合わせて付け直す。
        styleAuthEntryButton()
        authEntryButton.addTarget(self, action: #selector(openAuthSettings), for: .touchUpInside)

        // リターンキーの表示は、表示中の欄に合わせて refreshReturnKeyTypes() で付ける。

        // KonomiTV ログイン (保護の切り替えに必要)。パスワードはキーチェーンに保存される。
        configure(usernameField, placeholder: "ユーザー名", keyboard: .asciiCapable)
        configure(passwordField, placeholder: "パスワード", keyboard: .asciiCapable)
        passwordField.isSecureTextEntry = true
        passwordField.textContentType = .password

        loginButton.setTitle("ログイン", for: .normal)
        loginButton.addTarget(self, action: #selector(login), for: .touchUpInside)
        styleActionButton(loginButton)
        logoutButton.setTitle("ログアウト", for: .normal)
        logoutButton.addTarget(self, action: #selector(logout), for: .touchUpInside)
        styleActionButton(logoutButton)

        loginStatusLabel.font = .scaledSystemFont(ofSize: 13.5)
        loginStatusLabel.textColor = AppPalette.metaText
        loginStatusLabel.numberOfLines = 0

        let saveButton = RippleButton()
        saveButton.setTitle(mode == .setup ? "保存して開始" : "保存", for: .normal)
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)
        styleActionButton(saveButton)

        statusLabel.font = .scaledSystemFont(ofSize: 13.5)
        statusLabel.textColor = AppPalette.metaText
        statusLabel.numberOfLines = 0

        // 録画の保護がオフでは保護の機能が無いので、
        // ログインの目的は設定の同期だけになる。
        let usernameGroup = itemGroup(
            title: AppEdition.protectionEnabled ? "KonomiTV ユーザー名 (保護の切り替え用)" : "KonomiTV ユーザー名",
            field: usernameField)
        let passwordGroup = itemGroup(title: "KonomiTV パスワード", field: passwordField)
        usernameFieldGroup = usernameGroup
        passwordFieldGroup = passwordGroup

        // 設定をデバイス間で同期する (Web 版の sync_settings に相当)。
        // オンで視聴履歴などの利用者設定がサーバー経由で Web 版と共通になり、
        // 録画の再開位置も Web 版と共通の視聴履歴から取るようになる。
        // 切り替えはその場で保存する (画質画面の作りと同じ)。
        // ログインが前提なので、未ログインの間は操作できないようにする
        // (出し分けは updateLoginUI で行う)。
        syncSettingsSwitch.addTarget(
            self, action: #selector(syncSettingsChanged), for: .valueChanged)
        // 説明文とスイッチの行は、画質画面のスイッチ行と同じ直しを
        // 入れる: 文の横方向の圧縮への強さを下げ、スイッチ側を固定にして、
        // 文が残りの幅で折り返し、スイッチが右端の外へ押し出されないようにする。
        let syncDescription = makeDescriptionLabel("オンにすると、視聴履歴などの設定をサーバーに保存して Web 版など他の端末と共通にします。録画の続きから再開する位置も、Web 版と共通になります。")
        syncDescription.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        syncDescription.setContentHuggingPriority(.defaultLow, for: .horizontal)
        syncSettingsSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        syncSettingsSwitch.setContentHuggingPriority(.required, for: .horizontal)
        let syncRow = UIStackView(arrangedSubviews: [
            syncDescription,
            syncSettingsSwitch,
        ])
        syncRow.axis = .horizontal
        syncRow.alignment = .center
        syncRow.spacing = 12
        let syncGroup = itemGroup(title: "設定をデバイス間で同期する", field: syncRow)

        // 表示の大きさ (Web 版うち改造の ui_scale に相当する、アプリの
        // 端末ごとの設定)。プリセットの選択ボタンと数値の入力欄を
        // Web 版と同じく上下に並べる。切り替えはその場で保存する。
        styleScaleSelectButton(uiScaleButton)
        updateUIScaleControls()
        configure(uiScaleField, placeholder: "100", keyboard: .numberPad)
        // 他の入力欄と同じく左寄せにする (右寄せだと値が欄の右端に
        // 出て、他の欄と見た目がそろわない)。
        uiScaleField.textAlignment = .left
        uiScaleField.addTarget(
            self, action: #selector(uiScaleFieldDidEnd), for: .editingDidEnd)
        let percentLabel = UILabel()
        percentLabel.text = "%"
        percentLabel.font = .scaledSystemFont(ofSize: 16)
        percentLabel.textColor = AppPalette.metaText
        let uiScaleFieldRow = UIStackView(arrangedSubviews: [uiScaleField, percentLabel])
        uiScaleFieldRow.axis = .horizontal
        uiScaleFieldRow.alignment = .center
        uiScaleFieldRow.spacing = 8
        let uiScaleControls = UIStackView(arrangedSubviews: [
            uiScaleButton,
            makeSpacer(12),
            uiScaleFieldRow,
        ])
        uiScaleControls.axis = .vertical
        let uiScaleGroup = UIStackView(arrangedSubviews: [
            makeItemHeading("表示の大きさ"),
            makeSpacer(14),
            makeDescriptionLabel("ボタンや文字など、画面全体の表示の大きさをこの端末でのみ変更できます。デフォルトは 100% (標準) です。大きく感じる場合は小さい数値を、小さくて見づらい場合は大きい数値を選んでください。プリセットから選ぶか、下の欄に 50% 〜 150% の数値を直接入力できます。変更すると、この画面と下部バーにはすぐ反映され、他の画面は開き直したときに反映されます。"),
            makeSpacer(14),
            uiScaleControls,
        ])
        uiScaleGroup.axis = .vertical

        // ページ切り替え時に先頭へ移動 (端末ごとの設定)。ページ操作の
        // 好みは認証やサーバー同期と分け、この端末へその場で保存する。
        // 行の作りは同期のスイッチ行と同じ (文が残りの幅で折り返し、
        // スイッチが右端の外へ押し出されないようにする)。
        pageScrollSwitch.isOn = SettingsStore.shared.scrollToTopOnPageChange
        pageScrollSwitch.addTarget(
            self, action: #selector(pageScrollChanged), for: .valueChanged)
        let pageScrollDescription = makeDescriptionLabel("オンではページを切り替えた後に一覧の先頭へ移動します。オフではスクロール位置を可能な範囲で保ちます。画面復帰や自動更新には適用しません。")
        pageScrollDescription.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pageScrollDescription.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pageScrollSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        pageScrollSwitch.setContentHuggingPriority(.required, for: .horizontal)
        let pageScrollRow = UIStackView(arrangedSubviews: [
            pageScrollDescription,
            pageScrollSwitch,
        ])
        pageScrollRow.axis = .horizontal
        pageScrollRow.alignment = .center
        pageScrollRow.spacing = 12
        let pageScrollGroup = itemGroup(title: "ページ切り替え時に先頭へ移動", field: pageScrollRow)

        // 録画ホームを表示 (端末ごとの設定)。録画タブの入口の出し分けで、
        // ページ操作の好みと同じく、この端末へその場で保存する。
        // 行の作りはページ切り替えのスイッチ行と同じ。
        recordedHomeSwitch.isOn = SettingsStore.shared.showRecordedHome
        recordedHomeSwitch.addTarget(
            self, action: #selector(recordedHomeChanged), for: .valueChanged)
        let recordedHomeDescription = makeDescriptionLabel("オンでは、録画タブを開いたときに新着の録画・マイリスト・視聴履歴を並べた録画ホームが開きます。オフでは、今までどおり録画番組一覧が開きます。")
        recordedHomeDescription.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        recordedHomeDescription.setContentHuggingPriority(.defaultLow, for: .horizontal)
        recordedHomeSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        recordedHomeSwitch.setContentHuggingPriority(.required, for: .horizontal)
        let recordedHomeRow = UIStackView(arrangedSubviews: [
            recordedHomeDescription,
            recordedHomeSwitch,
        ])
        recordedHomeRow.axis = .horizontal
        recordedHomeRow.alignment = .center
        recordedHomeRow.spacing = 12
        let recordedHomeGroup = itemGroup(title: "録画ホームを表示", field: recordedHomeRow)

        // 拡張オプションの区分。録画の保護・ゴミ箱など、
        // konomitv-customizations を適用したサーバーが持つ受け口を使う
        // 機能の出し入れは、1つ下の階層の専用画面
        // (CustomizedFeaturesSettingsViewController) で機能ごとに
        // 行うため、ここには専用画面への入口だけを置く。区分自体は、
        // マイページの App version の行を7回タップして解放するまで
        // 出さない (解放の状態は端末ごとに保存される)。
        customizedFeaturesButton.setTitle("拡張オプションを開く", for: .normal)
        customizedFeaturesButton.addTarget(
            self, action: #selector(openCustomizedFeatures), for: .touchUpInside)
        styleActionButton(customizedFeaturesButton)
        let customizedField = UIStackView(arrangedSubviews: [
            makeDescriptionLabel("録画の保護やゴミ箱など、konomitv-customizations を適用した改造版サーバー向けの機能を、機能ごとに切り替えます。素の KonomiTV サーバーでは使えません。この設定はこの端末だけに保存されます。"),
            customizedFeaturesButton,
        ])
        customizedField.axis = .vertical
        customizedField.spacing = 14
        let customizedGroup = itemGroup(title: "拡張オプション", field: customizedField)
        customizedGroup.isHidden = !SettingsStore.shared.customizedServerFeaturesUnlocked
        customizedGroupView = customizedGroup

        // 項目どうしの間隔は Web 版の項目の margin-top と同じ 24px。
        // 接続先のグループとログインのグループの間には区切り線を引く。
        let connectionDivider = makeDivider()
        let stack = UIStackView(arrangedSubviews: [
            note,
            itemGroup(title: "KonomiTV の URL", field: urlField),
            itemGroup(title: "認証", field: authEntryButton),
            uiScaleGroup,
            connectionDivider,
            usernameGroup,
            passwordGroup,
            loginButton,
            logoutButton,
            loginStatusLabel,
            syncGroup,
            makeDivider(),
            pageScrollGroup,
            recordedHomeGroup,
            customizedGroup,
            saveButton,
            statusLabel,
        ])
        accountRelatedViews = [
            connectionDivider, usernameGroup, passwordGroup,
            loginButton, logoutButton, loginStatusLabel, syncGroup,
        ]
        if mode == .tab {
            // ログインと同期は「アカウント」の画面へ移したため、
            // 分類一覧から開いたときはここでは出さない。
            accountRelatedViews.forEach { $0.isHidden = true }
        }
        stack.axis = .vertical
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        // 項目の並びを、平らな行の並びの形へ
        // 組み直す (他の設定画面と同じ扱い)。
        SettingsGroupedListForm.apply(to: stack)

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
            // (最下端まで伸ばすと末尾が下部バーの裏に入り込み、
            // 最後の項目に届かなくなるため)。
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            // 中身の余白は Web 版のスマホ縦と同じ左右 16px、上は説明文の
            // margin-top に合わせて 24px。
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])
        refreshReturnKeyTypes()
    }

    private func configure(_ field: UITextField, placeholder: String, keyboard: UIKeyboardType) {
        // Web 版の入力欄 (Vuetify の outlined) に合わせ、地はページ地と
        // 同じ、枠線は background-lighten-3、角丸 4px の箱にする。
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

    private func loadValues() {
        let store = SettingsStore.shared
        urlField.text = store.rawURLString
        // 「認証」の行には、保存済みの現在の方式名を出す
        // (認証の入力欄の読み込みは「認証」画面側の担当)。
        authEntryButton.setTitle(store.authMethod.displayName, for: .normal)
        usernameField.text = store.username
        // パスワードは保存しないため、入力欄は空で開く。
        syncSettingsSwitch.isOn = store.syncSettings
        pageScrollSwitch.isOn = store.scrollToTopOnPageChange
        recordedHomeSwitch.isOn = store.showRecordedHome
        updateLoginUI()
    }

    private func updateLoginUI() {
        let store = SettingsStore.shared
        let loggedIn = store.isLoggedIn
        // トークンがサーバーから断られた状態 (401) では、ログイン
        // し直しが必要なことを出し、入力欄も出し直す。
        let expired = loggedIn && store.isSessionExpired
        if expired {
            loginStatusLabel.text = "ログインの有効期限が切れています。ログインし直してください。"
        } else if loggedIn {
            loginStatusLabel.text = "ログイン中: \(store.username)"
        } else {
            loginStatusLabel.text = AppEdition.protectionEnabled
                ? "未ログインです。保護の切り替えにはログインが必要です。"
                : "未ログインです。設定の同期にはログインが必要です。"
        }
        // ログイン中は入力欄と「ログイン」を隠し、「ログアウト」だけを出す。
        // 未ログインではその逆にする。期限切れのときは、ログイン
        // し直せるよう入力欄と「ログイン」も出す。
        usernameFieldGroup?.isHidden = loggedIn && !expired
        passwordFieldGroup?.isHidden = loggedIn && !expired
        loginButton.isHidden = loggedIn && !expired
        logoutButton.isHidden = !loggedIn
        // 同期はログインが前提なので、未ログインの間はスイッチを操作できないようにする。
        syncSettingsSwitch.isEnabled = loggedIn && !expired
        if mode == .tab {
            // 分類一覧から開いたときは、ログインと同期は「アカウント」の
            // 画面側の担当なので、上の出し分けに関わらず隠したままにする。
            accountRelatedViews.forEach { $0.isHidden = true }
        }
        // 隠れた欄はリターンキーの移動先からも外れるため、表示を付け直す。
        refreshReturnKeyTypes()
    }

    @objc private func login() {
        let username = (usernameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let password = passwordField.text ?? ""
        guard !username.isEmpty, !password.isEmpty else {
            loginStatusLabel.text = "ユーザー名とパスワードを入力してください。"
            return
        }
        // ログインの前に接続先 URL と認証方式を保存しておく (未保存のまま押された場合の取りこぼし防止)。
        storeConnectionFields()
        let store = SettingsStore.shared
        guard store.isConfigured else {
            loginStatusLabel.text = "先に KonomiTV の URL を入力してください。"
            return
        }
        view.endEditing(true)
        loginButton.isEnabled = false
        Task { [weak self] in
            guard let self else { return }
            do {
                try await APIClient.shared.login(username: username, password: password)
                self.loginStatusLabel.text = "ログインしました。"
            } catch {
                self.loginStatusLabel.text = "ログインできませんでした。ユーザー名とパスワード、接続先を確認してください。"
            }
            self.loginButton.isEnabled = true
            self.updateLoginUI()
        }
    }

    @objc private func logout() {
        SettingsStore.shared.clearLogin()
        passwordField.text = ""
        updateLoginUI()
        loginStatusLabel.text = "ログアウトしました。"
    }

    /// 同期の切り替えはその場で保存する (「保存」ボタンは待たない)。
    @objc private func syncSettingsChanged() {
        SettingsStore.shared.syncSettings = syncSettingsSwitch.isOn
    }

    @objc private func pageScrollChanged() {
        SettingsStore.shared.scrollToTopOnPageChange = pageScrollSwitch.isOn
    }

    /// 録画ホームの切り替えはその場で保存する (「保存」ボタンは待たない)。
    /// 録画タブの先頭画面は、タブへ移ったとき・一番上まで戻ったときに
    /// この設定で作り直される (MainTabBarController の作り直しの仕組み)。
    @objc private func recordedHomeChanged() {
        SettingsStore.shared.showRecordedHome = recordedHomeSwitch.isOn
    }

    /// 「拡張オプション」の専用画面を開く (機能ごとのトグルは
    /// 専用画面側で、その場で保存する)。
    @objc private func openCustomizedFeatures() {
        navigationController?.pushViewController(
            CustomizedFeaturesSettingsViewController(), animated: true)
    }

    // MARK: - 表示の大きさ

    /// プリセットの表示名 (Web 版と同じく、100 だけ「(標準)」を付ける)。
    private static func uiScaleTitle(_ percent: Int) -> String {
        percent == 100 ? "100% (標準)" : "\(percent)%"
    }

    /// 「認証」画面への入口の行の形。入力欄と同じ箱の見た目に、
    /// 右端へ進む矢印を留めたもの。表示する方式名は loadValues で
    /// 保存値に合わせて付け直す。
    private func styleAuthEntryButton() {
        authEntryButton.contentHorizontalAlignment = .leading
        authEntryButton.backgroundColor = AppPalette.background
        authEntryButton.layer.borderWidth = 1
        authEntryButton.layer.borderColor = AppPalette.fieldBorder.cgColor
        authEntryButton.layer.cornerRadius = 8
        authEntryButton.setTitleColor(AppPalette.text, for: .normal)
        authEntryButton.titleLabel?.font = .scaledSystemFont(ofSize: 16)
        // 右の余白は、右端に留める矢印の分を空ける。
        authEntryButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 32)
        resetHeightConstraint(of: authEntryButton, to: 50)
        let tag = 0x5E1EC8
        if authEntryButton.viewWithTag(tag) == nil {
            let chevron = UIImageView(
                image: UIImage(systemName: "chevron.right")?
                    .withTintColor(AppPalette.metaText, renderingMode: .alwaysOriginal))
            chevron.tag = tag
            chevron.contentMode = .scaleAspectFit
            chevron.isUserInteractionEnabled = false
            chevron.translatesAutoresizingMaskIntoConstraints = false
            authEntryButton.addSubview(chevron)
            NSLayoutConstraint.activate([
                chevron.trailingAnchor.constraint(equalTo: authEntryButton.trailingAnchor, constant: -12),
                chevron.centerYAnchor.constraint(equalTo: authEntryButton.centerYAnchor),
                chevron.widthAnchor.constraint(equalToConstant: 10),
                chevron.heightAnchor.constraint(equalToConstant: 16),
            ])
        }
    }

    /// 表示の大きさの選択ボタンに、設定画面の入力欄と同じ箱の見た目を
    /// 付ける (画質の画面の選択ボタンと同じ形)。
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

    /// 選択ボタンの右端に、下向きの矢印を留める (他の設定画面と同じ組み方)。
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

    /// 表示の大きさのボタンと入力欄を、保存値に合わせて付け直す。
    private func updateUIScaleControls() {
        let percent = SettingsStore.shared.uiScalePercent
        uiScaleButton.setTitle(Self.uiScaleTitle(percent), for: .normal)
        uiScaleButton.menu = UIMenu(children: SettingsStore.uiScalePresets.map { preset in
            UIAction(title: Self.uiScaleTitle(preset),
                     state: preset == percent ? .on : .off) { [weak self] _ in
                SettingsStore.shared.uiScalePercent = preset
                self?.updateUIScaleControls()
            }
        })
        if !uiScaleField.isFirstResponder {
            uiScaleField.text = "\(percent)"
        }
    }

    /// 数値の入力が確定したら、範囲内 (50 〜 150) に丸めて保存する。
    /// 数値として読めない場合は、保存値の表示に戻す。
    @objc private func uiScaleFieldDidEnd() {
        let text = (uiScaleField.text ?? "").trimmingCharacters(in: .whitespaces)
        if let value = Int(text) {
            // 範囲への丸めは保存側 (uiScalePercent) で行う。
            SettingsStore.shared.uiScalePercent = value
        }
        updateUIScaleControls()
        // 範囲外を入れた場合は、丸められた後の値を欄にも見せる。
        uiScaleField.text = "\(SettingsStore.shared.uiScalePercent)"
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
        // KonomiTV のパスワードは、この画面の保存では書き込まない
        // (書き込むのはログインのときだけ) ため、確かめる対象に
        // 含めない。含めると、欄を書き換えただけで保存値と食い違い、
        // 何度保存しても失敗の表示になってしまう。
        // 認証側の値の照合は「認証」画面側で行う (認証の画面を
        // 開いたことが無い場合は、認証の値は保存済みのままのため
        // 照合の対象は無い)。
        if authSettingsViewController?.keychainMismatchExists ?? false {
            statusLabel.text = "一部の値を保存できませんでした。もう一度保存してください。"
            return
        }
        if mode == .setup {
            onComplete?()
        } else {
            statusLabel.text = "保存しました。"
        }
    }
}

extension SettingsViewController: UITextFieldDelegate {
    /// リターンキーで次の入力欄へ進み、最後の欄ではキーボードを閉じる。
    /// ログイン中で隠れている欄は移動先に含めない。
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

