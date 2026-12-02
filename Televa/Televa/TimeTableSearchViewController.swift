import UIKit

/// 番組表の検索。番組表が読み込んだ範囲 (表示中の種別・日付の
/// 全チャンネル。サブチャンネルの番組も含む) の中から、番組名の
/// 部分一致で探す。結果は開始時刻順に並べ、行には番組名と
/// チャンネル・日付・時刻を出す。行を選んだときの番組詳細の
/// 開き方は、格子から開くものと同じ (開く処理は番組表側が持つ)。
final class TimeTableSearchViewController: UIViewController,
    UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate
{
    /// 検索の材料1件分 (番組と、その番組の属する局)。
    struct Entry {
        let channel: ChannelInfo
        let program: TimeTableProgram
    }

    /// 行が選ばれたときの知らせ。番組詳細を開くのは番組表側。
    var onProgramSelected: ((TimeTableProgram, ChannelInfo) -> Void)?

    private let entries: [Entry]
    private var results: [Entry] = []

    private let searchBarView = UIView()
    private let searchIconView = UIImageView()
    private let searchField = UITextField()
    private let tableView = UITableView()
    private let statusLabel = UILabel()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月d日(E)"
        formatter.timeZone = BroadcastTime.timeZone
        return formatter
    }()
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = BroadcastTime.timeZone
        return formatter
    }()

    init(entries: [Entry]) {
        // 並びは開始時刻順 (日時が読めない番組は末尾)。
        self.entries = entries.sorted {
            ($0.program.startDate ?? .distantFuture) < ($1.program.startDate ?? .distantFuture)
        }
        super.init(nibName: nil, bundle: nil)
        title = "番組を検索"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppPalette.background

        // 検索欄。録画一覧の検索欄と同じ並び (左に虫眼鏡の印、
        // その右が入力欄) で、帯の下端に線を引く。
        searchBarView.backgroundColor = AppPalette.background
        searchBarView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(searchBarView)
        let bottomBorder = UIView()
        bottomBorder.backgroundColor = AppPalette.pressed
        bottomBorder.translatesAutoresizingMaskIntoConstraints = false
        searchBarView.addSubview(bottomBorder)

        searchIconView.image = UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 20))?
            .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal)
        searchIconView.contentMode = .scaleAspectFit
        searchIconView.translatesAutoresizingMaskIntoConstraints = false
        searchBarView.addSubview(searchIconView)

        searchField.attributedPlaceholder = NSAttributedString(
            string: "番組名を検索...",
            attributes: [.foregroundColor: AppPalette.secondaryText])
        searchField.font = .scaledSystemFont(ofSize: 15)
        searchField.textColor = AppPalette.text
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.delegate = self
        searchField.addTarget(self, action: #selector(searchTextChanged), for: .editingChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchBarView.addSubview(searchField)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = AppPalette.background
        tableView.keyboardDismissMode = .onDrag
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "program")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        statusLabel.textAlignment = .center
        statusLabel.textColor = AppPalette.secondaryText
        statusLabel.font = .scaledSystemFont(ofSize: 14)
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            searchBarView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            searchBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            searchBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            searchBarView.heightAnchor.constraint(equalToConstant: 52),
            bottomBorder.leadingAnchor.constraint(equalTo: searchBarView.leadingAnchor),
            bottomBorder.trailingAnchor.constraint(equalTo: searchBarView.trailingAnchor),
            bottomBorder.bottomAnchor.constraint(equalTo: searchBarView.bottomAnchor),
            bottomBorder.heightAnchor.constraint(equalToConstant: 1),
            searchIconView.leadingAnchor.constraint(equalTo: searchBarView.leadingAnchor, constant: 18),
            searchIconView.centerYAnchor.constraint(equalTo: searchBarView.centerYAnchor),
            searchIconView.widthAnchor.constraint(equalToConstant: 20),
            searchIconView.heightAnchor.constraint(equalToConstant: 20),
            searchField.leadingAnchor.constraint(equalTo: searchIconView.trailingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: searchBarView.trailingAnchor, constant: -16),
            searchField.centerYAnchor.constraint(equalTo: searchBarView.centerYAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 36),
            tableView.topAnchor.constraint(equalTo: searchBarView.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])
        applyFilter()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 開いたらすぐ入力できるようにする (録画一覧の検索と同じ)。
        searchField.becomeFirstResponder()
    }

    @objc private func searchTextChanged() {
        applyFilter()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    /// 入力された言葉で材料を絞り直す。空のときは案内だけを出す。
    private func applyFilter() {
        let query = (searchField.text ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            results = []
            statusLabel.text = "表示中の番組表の中から、番組名で探します。"
            statusLabel.isHidden = false
        } else {
            results = entries.filter {
                $0.program.title.range(of: query, options: .caseInsensitive) != nil
            }
            statusLabel.text = "見つかりませんでした。"
            statusLabel.isHidden = !results.isEmpty
        }
        tableView.reloadData()
    }

    // MARK: - 結果の一覧

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        results.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "program", for: indexPath)
        let entry = results[indexPath.row]
        var content = UIListContentConfiguration.subtitleCell()
        content.text = entry.program.title
        content.textProperties.font = .scaledSystemFont(ofSize: 15)
        content.textProperties.color = AppPalette.text
        content.textProperties.numberOfLines = 2
        content.secondaryText = Self.detailText(for: entry)
        content.secondaryTextProperties.font = .scaledSystemFont(ofSize: 12.5)
        content.secondaryTextProperties.color = AppPalette.metaText
        cell.contentConfiguration = content
        cell.backgroundColor = AppPalette.background
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let entry = results[indexPath.row]
        onProgramSelected?(entry.program, entry.channel)
    }

    /// 行の2行目 (チャンネル・日付・時刻)。
    private static func detailText(for entry: Entry) -> String {
        let channel = entry.channel
        let channelText: String
        if let number = channel.channel_number, !number.isEmpty {
            channelText = "Ch: \(number) \(channel.name)"
        } else {
            channelText = channel.name
        }
        guard let start = entry.program.startDate else { return channelText }
        var text = "\(channelText) ・ \(dayFormatter.string(from: start)) "
        text += timeFormatter.string(from: start)
        if let end = entry.program.endDate {
            text += "〜\(timeFormatter.string(from: end))"
        }
        return text
    }
}
