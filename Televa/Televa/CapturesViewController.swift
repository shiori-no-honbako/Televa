import Photos
import UIKit

/// 端末内に残したキャプチャの一覧 (キャプチャページ)。
/// 表示は KonomiTV 開発版のキャプチャ画面に倣い、日付で区切った
/// 16:9 タイルのグリッドにする。ここに出るのは、このアプリで
/// 撮って端末内に残した分だけ。サーバーへ送った分の閲覧は、
/// サーバー側に一覧の受け口が無いためできない (ファイルとしては
/// Web 版のキャプチャと同じ置き場に届いている)。
/// 番組別・タグ別のタブと検索は、今回は入れていない。
final class CapturesViewController: UIViewController {
    /// 日付 (その日の始まり) ごとの区切り。
    private var sections: [(day: Date, records: [CaptureRecord])] = []
    private var totalCount = 0

    private let countLabel = UILabel()
    private var collectionView: UICollectionView!
    private let emptyLabel = UILabel()
    private let thumbnailCache = NSCache<NSString, UIImage>()

    /// 見出し (他の下位画面と同じ形: 帯の地は敷かず、画面の地へ
    /// 戻る矢印と題名を左寄せで載せる)。この画面だけシステムの
    /// バー (丸い戻るボタンと中央の題名) だったため、形をそろえた。
    private let headingBar = UIView()
    private let backButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "キャプチャ"
        view.backgroundColor = AppPalette.background

        headingBar.backgroundColor = .clear
        headingBar.translatesAutoresizingMaskIntoConstraints = false
        backButton.setImage(
            UIImage(systemName: "chevron.left")?
                .withTintColor(AppPalette.text, renderingMode: .alwaysOriginal),
            for: .normal)
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)
        backButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        backButton.translatesAutoresizingMaskIntoConstraints = false
        let headingLabel = UILabel()
        headingLabel.text = "キャプチャ"
        headingLabel.font = .scaledSystemFont(ofSize: 22, weight: .semibold)
        headingLabel.textColor = AppPalette.text
        let headingStack = UIStackView(arrangedSubviews: [backButton, headingLabel])
        headingStack.axis = .horizontal
        headingStack.alignment = .center
        headingStack.spacing = 4
        headingStack.translatesAutoresizingMaskIntoConstraints = false
        headingBar.addSubview(headingStack)
        view.addSubview(headingBar)
        NSLayoutConstraint.activate([
            headingBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headingBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headingBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headingBar.heightAnchor.constraint(equalToConstant: 60),
            headingStack.leadingAnchor.constraint(equalTo: headingBar.leadingAnchor, constant: 8),
            headingStack.centerYAnchor.constraint(equalTo: headingBar.centerYAnchor),
            headingStack.trailingAnchor.constraint(
                lessThanOrEqualTo: headingBar.trailingAnchor, constant: -16),
        ])
        // 画面の左端からの横スワイプでも前の画面へ戻れるようにする。
        installEdgeSwipeBack(action: #selector(goBack))

        countLabel.font = .scaledSystemFont(ofSize: 15, weight: .semibold)
        countLabel.textColor = AppPalette.text
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(countLabel)

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = UIEdgeInsets(top: 4, left: 16, bottom: 16, right: 16)
        layout.headerReferenceSize = CGSize(width: 0, height: 36)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            CaptureTileCell.self, forCellWithReuseIdentifier: CaptureTileCell.reuseID)
        collectionView.register(
            CaptureSectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: CaptureSectionHeaderView.reuseID)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)

        emptyLabel.text = "まだキャプチャがありません。\n再生画面のカメラのボタンで撮影できます。"
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.font = .scaledSystemFont(ofSize: 14)
        emptyLabel.textColor = AppPalette.metaText
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            countLabel.topAnchor.constraint(
                equalTo: headingBar.bottomAnchor, constant: 2),
            countLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            countLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            collectionView.topAnchor.constraint(equalTo: countLabel.bottomAnchor, constant: 8),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 見出しを自前で出すため、ナビゲーションバーは隠す
        // (他の下位画面と同じ扱い)。
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        reload()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func goBack() {
        navigationController?.popViewController(animated: true)
    }

    private func reload() {
        let records = CaptureLibraryStore.shared.allRecords()
        totalCount = records.count
        let calendar = Calendar.current
        var grouped: [Date: [CaptureRecord]] = [:]
        for record in records {
            grouped[calendar.startOfDay(for: record.capturedAt), default: []].append(record)
        }
        sections = grouped.keys.sorted(by: >).map { day in
            (day: day, records: grouped[day] ?? [])
        }
        countLabel.text = "タイムライン \(totalCount)枚"
        emptyLabel.isHidden = totalCount > 0
        collectionView.isHidden = totalCount == 0
        collectionView.reloadData()
    }

    /// タイル用の縮小画像 (元の JPEG から ImageIO で作る)。
    fileprivate func thumbnail(for record: CaptureRecord) -> UIImage? {
        let key = record.fileName as NSString
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        guard let url = CaptureLibraryStore.shared.fileURL(for: record) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 480,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0, options as CFDictionary) else { return nil }
        let uiImage = UIImage(cgImage: image)
        thumbnailCache.setObject(uiImage, forKey: key)
        return uiImage
    }
}

extension CapturesViewController: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }

    func collectionView(
        _ collectionView: UICollectionView, numberOfItemsInSection section: Int
    ) -> Int {
        sections[section].records.count
    }

    func collectionView(
        _ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CaptureTileCell.reuseID, for: indexPath)
            as! CaptureTileCell
        let record = sections[indexPath.section].records[indexPath.item]
        cell.configure(record: record, thumbnail: thumbnail(for: record))
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind, withReuseIdentifier: CaptureSectionHeaderView.reuseID,
            for: indexPath) as! CaptureSectionHeaderView
        let section = sections[indexPath.section]
        header.configure(day: section.day, count: section.records.count)
        return header
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        // タイルの最小幅は開発版と同じ考え方で 150pt 前後にし、
        // 幅いっぱいに並べる。縦横比は 16:9 で固定。
        let available = collectionView.bounds.width - 32
        let columns = max(2, Int((available + 8) / 158))
        let width = floor((available - CGFloat(columns - 1) * 8) / CGFloat(columns))
        return CGSize(width: width, height: width * 9 / 16)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        CGSize(width: collectionView.bounds.width, height: 36)
    }

    func collectionView(
        _ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath
    ) {
        collectionView.deselectItem(at: indexPath, animated: false)
        // 拡大表示は、区切りをまたいで全件を新しい順に並べた列で行き来する。
        let flat = sections.flatMap { $0.records }
        let record = sections[indexPath.section].records[indexPath.item]
        guard let start = flat.firstIndex(where: { $0.id == record.id }) else { return }
        let detail = CaptureDetailViewController(records: flat, initialIndex: start)
        navigationController?.pushViewController(detail, animated: true)
    }
}

/// グリッドのタイル1枚。16:9 の画像に、字幕入りのバッジと
/// お気に入りのハートだけを重ねる (開発版のタイルと同じ考え方)。
private final class CaptureTileCell: UICollectionViewCell {
    static let reuseID = "CaptureTileCell"
    private let imageView = UIImageView()
    private let captionBadge = UILabel()
    private let favoriteIcon = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = AppPalette.panel
        contentView.layer.cornerRadius = 4
        contentView.clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)

        captionBadge.text = "字幕入り"
        captionBadge.font = .scaledSystemFont(ofSize: 10, weight: .semibold)
        captionBadge.textColor = .white
        captionBadge.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        captionBadge.layer.cornerRadius = 4
        captionBadge.clipsToBounds = true
        captionBadge.textAlignment = .center
        captionBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(captionBadge)

        favoriteIcon.image = UIImage(systemName: "heart.fill")?
            .withRenderingMode(.alwaysTemplate)
        favoriteIcon.tintColor = AppPalette.accent
        favoriteIcon.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(favoriteIcon)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            captionBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            captionBadge.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            captionBadge.widthAnchor.constraint(equalToConstant: 52),
            captionBadge.heightAnchor.constraint(equalToConstant: 16),
            favoriteIcon.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            favoriteIcon.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
            favoriteIcon.widthAnchor.constraint(equalToConstant: 18),
            favoriteIcon.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(record: CaptureRecord, thumbnail: UIImage?) {
        imageView.image = thumbnail
        captionBadge.isHidden = !record.isCaptionComposited
        favoriteIcon.isHidden = !record.isFavorite
    }
}

/// 日付の区切り見出し (日付 + 枚数)。
private final class CaptureSectionHeaderView: UICollectionReusableView {
    static let reuseID = "CaptureSectionHeaderView"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .scaledSystemFont(ofSize: 14, weight: .semibold)
        label.textColor = AppPalette.text
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(day: Date, count: Int) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy年M月d日（E）"
        label.text = "\(formatter.string(from: day)) ・ \(count)枚"
    }
}

/// キャプチャ1件の拡大表示。左右スワイプで前後へ移動でき、
/// 下に情報と操作 (お気に入り・写真へ保存・共有・削除・
/// この場面から再生) を出す。
final class CaptureDetailViewController: UIViewController {
    private var records: [CaptureRecord]
    private var currentIndex: Int

    private var pagerView: UICollectionView!
    private let infoStack = UIStackView()
    private let favoriteButton = UIButton(type: .system)
    private let playButton = UIButton(type: .system)
    private var isScrollingToInitialPage = true

    init(records: [CaptureRecord], initialIndex: Int) {
        self.records = records
        self.currentIndex = min(max(0, initialIndex), max(0, records.count - 1))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "キャプチャ"
        view.backgroundColor = AppPalette.background

        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        pagerView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        pagerView.isPagingEnabled = true
        pagerView.showsHorizontalScrollIndicator = false
        pagerView.backgroundColor = .black
        pagerView.dataSource = self
        pagerView.delegate = self
        pagerView.register(
            CapturePageCell.self, forCellWithReuseIdentifier: CapturePageCell.reuseID)
        pagerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pagerView)

        infoStack.axis = .vertical
        infoStack.spacing = 6
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        let infoScroll = UIScrollView()
        infoScroll.translatesAutoresizingMaskIntoConstraints = false
        infoScroll.addSubview(infoStack)
        view.addSubview(infoScroll)

        favoriteButton.addTarget(
            self, action: #selector(toggleFavorite), for: .touchUpInside)
        let actions = UIStackView(arrangedSubviews: [
            favoriteButton,
            makeActionButton(systemName: "square.and.arrow.down", title: "写真へ保存",
                             action: #selector(saveToPhotos)),
            makeActionButton(systemName: "square.and.arrow.up", title: "共有",
                             action: #selector(shareCapture)),
            makeActionButton(systemName: "trash", title: "削除",
                             action: #selector(deleteCapture)),
        ])
        actions.axis = .horizontal
        actions.distribution = .fillEqually
        actions.spacing = 8
        actions.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(actions)

        playButton.setTitle("この場面から再生", for: .normal)
        playButton.setImage(
            UIImage(systemName: "play.circle")?.withRenderingMode(.alwaysTemplate),
            for: .normal)
        playButton.titleLabel?.font = .scaledSystemFont(ofSize: 15, weight: .semibold)
        playButton.tintColor = AppPalette.accent
        playButton.addTarget(self, action: #selector(playFromHere), for: .touchUpInside)
        playButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(playButton)

        NSLayoutConstraint.activate([
            pagerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            pagerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pagerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pagerView.heightAnchor.constraint(
                equalTo: view.heightAnchor, multiplier: 0.42),
            infoScroll.topAnchor.constraint(equalTo: pagerView.bottomAnchor, constant: 12),
            infoScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            infoScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            infoStack.topAnchor.constraint(equalTo: infoScroll.contentLayoutGuide.topAnchor),
            infoStack.leadingAnchor.constraint(
                equalTo: infoScroll.contentLayoutGuide.leadingAnchor, constant: 16),
            infoStack.trailingAnchor.constraint(
                equalTo: infoScroll.contentLayoutGuide.trailingAnchor, constant: -16),
            infoStack.bottomAnchor.constraint(
                equalTo: infoScroll.contentLayoutGuide.bottomAnchor),
            infoStack.widthAnchor.constraint(
                equalTo: infoScroll.frameLayoutGuide.widthAnchor, constant: -32),
            playButton.topAnchor.constraint(equalTo: infoScroll.bottomAnchor, constant: 8),
            playButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            actions.topAnchor.constraint(equalTo: playButton.bottomAnchor, constant: 8),
            actions.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            actions.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            actions.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            actions.heightAnchor.constraint(equalToConstant: 52),
        ])
        refreshInfo()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if isScrollingToInitialPage, !records.isEmpty {
            isScrollingToInitialPage = false
            pagerView.scrollToItem(
                at: IndexPath(item: currentIndex, section: 0),
                at: .centeredHorizontally, animated: false)
        }
    }

    private func makeActionButton(
        systemName: String, title: String, action: Selector
    ) -> UIButton {
        let button = UIButton(type: .system)
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: systemName)
        config.imagePlacement = .top
        config.imagePadding = 4
        config.title = title
        config.titleTextAttributesTransformer =
            UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .scaledSystemFont(ofSize: 11)
                return attributes
            }
        button.configuration = config
        button.tintColor = AppPalette.text
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    private var currentRecord: CaptureRecord? {
        records.indices.contains(currentIndex) ? records[currentIndex] : nil
    }

    /// 情報表示とお気に入り・再生ボタンの状態を、今の1件に合わせる。
    private func refreshInfo() {
        infoStack.arrangedSubviews.forEach {
            infoStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        guard let record = currentRecord else { return }
        title = "キャプチャ \(currentIndex + 1)/\(records.count)"
        addInfoRow(name: "番組名", value: record.title)
        if !record.channelName.isEmpty {
            addInfoRow(name: "局名", value: record.channelName)
        }
        let start = DateParser.parse(record.startTime)
        let end = DateParser.parse(record.endTime)
        if let start, let end {
            addInfoRow(name: "放送時間",
                       value: "\(TimeFormat.dateTime(start)) 〜 \(TimeFormat.dateTime(end))")
        }
        if !record.programDescription.isEmpty {
            addInfoRow(name: "概要", value: record.programDescription)
        }
        if record.duration > 0 {
            addInfoRow(name: "再生位置",
                       value: "\(TimeFormat.hms(record.playbackPosition)) / \(TimeFormat.hms(record.duration))")
        }
        let capturedFormatter = DateFormatter()
        capturedFormatter.locale = Locale(identifier: "ja_JP")
        capturedFormatter.dateFormat = "yyyy年M月d日（E） HH:mm:ss"
        addInfoRow(name: "撮影日時", value: capturedFormatter.string(from: record.capturedAt))
        if record.pixelWidth > 0, record.pixelHeight > 0 {
            addInfoRow(name: "画像の大きさ",
                       value: "\(record.pixelWidth)×\(record.pixelHeight) ・ \(Self.fileSizeText(record.fileSize))")
        }
        if record.isCaptionComposited {
            addInfoRow(name: "字幕", value: "字幕入り")
        }
        addInfoRow(name: "保存先",
                   value: record.uploadedToServer ? "端末内とサーバー" : "端末内のみ")
        updateFavoriteButton()
        playButton.isHidden = record.videoID == nil
    }

    private func addInfoRow(name: String, value: String) {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = 12
        let nameLabel = UILabel()
        nameLabel.text = name
        nameLabel.font = .scaledSystemFont(ofSize: 13)
        nameLabel.textColor = AppPalette.metaText
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)
        nameLabel.widthAnchor.constraint(equalToConstant: 64).isActive = true
        let valueLabel = UILabel()
        valueLabel.text = value
        valueLabel.font = .scaledSystemFont(ofSize: 13)
        valueLabel.textColor = AppPalette.text
        valueLabel.numberOfLines = 0
        row.addArrangedSubview(nameLabel)
        row.addArrangedSubview(valueLabel)
        infoStack.addArrangedSubview(row)
    }

    private static func fileSizeText(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func updateFavoriteButton() {
        guard let record = currentRecord else { return }
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: record.isFavorite ? "heart.fill" : "heart")
        config.imagePlacement = .top
        config.imagePadding = 4
        config.title = "お気に入り"
        config.titleTextAttributesTransformer =
            UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .scaledSystemFont(ofSize: 11)
                return attributes
            }
        favoriteButton.configuration = config
        favoriteButton.tintColor = record.isFavorite ? AppPalette.accent : AppPalette.text
    }

    // MARK: - 操作

    @objc private func toggleFavorite() {
        guard let record = currentRecord else { return }
        let next = !record.isFavorite
        if CaptureLibraryStore.shared.setFavorite(id: record.id, isFavorite: next) {
            records[currentIndex].isFavorite = next
        }
        updateFavoriteButton()
    }

    @objc private func saveToPhotos() {
        guard let record = currentRecord,
              let url = CaptureLibraryStore.shared.fileURL(for: record),
              let data = try? Data(contentsOf: url) else { return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard let self else { return }
            Task { @MainActor in
                guard status == .authorized || status == .limited else {
                    self.showNotice("写真への保存が許可されていません。設定アプリで許可してください。")
                    return
                }
                do {
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        request.addResource(with: .photo, data: data, options: nil)
                    }
                    self.showNotice("写真に保存しました")
                } catch {
                    self.showNotice("写真への保存に失敗しました")
                }
            }
        }
    }

    @objc private func shareCapture() {
        guard let record = currentRecord,
              let url = CaptureLibraryStore.shared.fileURL(for: record) else { return }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = view
        present(activity, animated: true)
    }

    @objc private func deleteCapture() {
        guard let record = currentRecord else { return }
        let message = record.uploadedToServer
            ? "端末内の写しを削除します。サーバーへ送った分は、このアプリからは削除できません。"
            : "端末内の写しを削除します。"
        let alert = UIAlertController(
            title: "キャプチャを削除しますか？", message: message,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel))
        alert.addAction(UIAlertAction(title: "削除", style: .destructive) { [weak self] _ in
            guard let self else { return }
            CaptureLibraryStore.shared.remove(id: record.id)
            self.records.remove(at: self.currentIndex)
            if self.records.isEmpty {
                self.navigationController?.popViewController(animated: true)
                return
            }
            if self.currentIndex >= self.records.count {
                self.currentIndex = self.records.count - 1
            }
            self.pagerView.reloadData()
            self.pagerView.scrollToItem(
                at: IndexPath(item: self.currentIndex, section: 0),
                at: .centeredHorizontally, animated: false)
            self.refreshInfo()
        })
        present(alert, animated: true)
    }

    /// 「この場面から再生」。対象の録画が残っているか確かめてから、
    /// 撮影した位置を指定して再生画面を開く。
    @objc private func playFromHere() {
        guard let record = currentRecord, let videoID = record.videoID else { return }
        let position = record.filePosition
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let program = await APIClient.shared.fetchVideo(videoID: videoID) else {
                self.showNotice("この録画はもう残っていません")
                return
            }
            let player = PlayerViewController(program: program, startAtPosition: position)
            self.openRecordedPlayer(player)
        }
    }

    private func showNotice(_ text: String) {
        let alert = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

extension CaptureDetailViewController: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(
        _ collectionView: UICollectionView, numberOfItemsInSection section: Int
    ) -> Int {
        records.count
    }

    func collectionView(
        _ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CapturePageCell.reuseID, for: indexPath)
            as! CapturePageCell
        let record = records[indexPath.item]
        if let url = CaptureLibraryStore.shared.fileURL(for: record) {
            cell.configure(image: UIImage(contentsOfFile: url.path))
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        collectionView.bounds.size
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        updateCurrentPage()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        updateCurrentPage()
    }

    private func updateCurrentPage() {
        let width = pagerView.bounds.width
        guard width > 0 else { return }
        let page = Int((pagerView.contentOffset.x + width / 2) / width)
        let clamped = min(max(0, page), records.count - 1)
        if clamped != currentIndex {
            currentIndex = clamped
            refreshInfo()
        }
    }
}

/// 拡大表示の1ページ。画像をピンチで拡大できるよう、
/// スクロールビューの中に入れる。
private final class CapturePageCell: UICollectionViewCell {
    static let reuseID = "CapturePageCell"
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(scrollView)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(imageView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: contentView.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            imageView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        scrollView.setZoomScale(1, animated: false)
        imageView.image = nil
    }

    func configure(image: UIImage?) {
        imageView.image = image
    }
}

extension CapturePageCell: UIScrollViewDelegate {
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
}

// MARK: - タブの再タップで一番上へ

extension CapturesViewController: TabRootScrollingToTop {
    func scrollTabContentToTop() {
        collectionView?.scrollToTopForTabRetap()
    }
}
