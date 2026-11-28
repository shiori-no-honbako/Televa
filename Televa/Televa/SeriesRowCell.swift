import UIKit

/// シリーズの画面で使う区切り見出し (放送期間の見出しと、検索結果の
/// 「シリーズ」の区切り)。録画一覧のセクション見出し
/// (VideoListViewController の viewForHeaderInSection) と同じ組み立て
/// (画面の地の上に、12.5pt の薄い色の文字) で、見出しとして左寄せに
/// したもの。
enum SeriesSectionHeader {
    static let height: CGFloat = 34

    static func makeView(text: String) -> UIView {
        let container = UIView()
        container.backgroundColor = AppPalette.background
        let label = UILabel()
        label.text = text
        label.font = .scaledSystemFont(ofSize: 12.5)
        label.textColor = AppPalette.metaText
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -16),
        ])
        return container
    }
}

/// シリーズ1件分の行。シリーズ一覧・録画ホームの「シリーズ」の
/// 区切り・検索結果で共用する。
/// 録画カードではないため VideoCell は使わず、面の寸法だけを
/// 録画カードと揃える (地は background-lighten-1、角丸 8px、
/// 区切り線は左右 9px 内寄せの 1px、行の余白は左右 9px・上下 8px、
/// 面の先頭と単独のときだけ上に 10px 空ける)。サムネイルは付けない
/// (シリーズのデータに画像が無いため)。
final class SeriesRowCell: UITableViewCell {
    static let reuseID = "SeriesRowCell"

    private let cardView = UIView()
    private let dividerView = UIView()
    /// 面の上端の制約。面の中での位置により付け替える (録画カードと同じ)。
    private var cardTopConstraint: NSLayoutConstraint?
    private let titleLabel = UILabel()
    private let descriptionLabel = UILabel()
    private let metaLabel = UILabel()
    /// 詳細への入口の行 (再生画面のシリーズタブ) でだけ出す進む印。
    private let chevronView = UIImageView()
    /// 本文の右端の制約。進む印を出すときは、その分だけ内側へ寄せる。
    private var textStackTrailingConstraint: NSLayoutConstraint?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none

        cardView.backgroundColor = AppPalette.panel
        cardView.layer.cornerRadius = 8
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        dividerView.backgroundColor = AppPalette.pressed
        dividerView.isHidden = true
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(dividerView)

        // 題名は録画カードと同じ (13px の太字、行の高さ 1.4、最大2行)。
        titleLabel.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        // 説明は録画カードと同じ (10px、最大2行、行の高さは設定時に付ける)。
        descriptionLabel.font = .scaledSystemFont(ofSize: 10)
        descriptionLabel.textColor = AppPalette.metaText
        descriptionLabel.numberOfLines = 2
        descriptionLabel.lineBreakMode = .byTruncatingTail
        // 付け足しの情報は、録画カードの局名行と同じ大きさ。
        metaLabel.font = .scaledSystemFont(ofSize: 11.5)
        metaLabel.textColor = AppPalette.metaText
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail

        let textStack = UIStackView(arrangedSubviews: [titleLabel, descriptionLabel, metaLabel])
        textStack.axis = .vertical
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setCustomSpacing(4, after: titleLabel)
        textStack.setCustomSpacing(4, after: descriptionLabel)
        cardView.addSubview(textStack)

        chevronView.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12))?
            .withTintColor(AppPalette.text.withAlphaComponent(0.85), renderingMode: .alwaysOriginal)
        chevronView.contentMode = .center
        chevronView.isHidden = true
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(chevronView)

        cardTopConstraint = cardView.topAnchor.constraint(
            equalTo: contentView.topAnchor, constant: 10)
        cardTopConstraint?.isActive = true
        textStackTrailingConstraint = textStack.trailingAnchor.constraint(
            equalTo: cardView.trailingAnchor, constant: -9)
        textStackTrailingConstraint?.isActive = true
        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            textStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 9),
            textStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 8),
            textStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -8),
            chevronView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -9),
            chevronView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 14),
            chevronView.heightAnchor.constraint(equalToConstant: 14),
            dividerView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 9),
            dividerView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -9),
            dividerView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            dividerView.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        chevronView.isHidden = true
        descriptionLabel.isHidden = false
        metaLabel.isHidden = false
        textStackTrailingConstraint?.constant = -9
        accessibilityLabel = nil
    }

    /// 面の中での行の位置を設定する (録画カードと同じ組み方)。
    func configureGroupPosition(_ position: VideoCell.GroupPosition) {
        switch position {
        case .single:
            cardView.layer.cornerRadius = 8
            cardView.layer.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner,
                .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
            ]
            cardTopConstraint?.constant = 10
            dividerView.isHidden = true
        case .first:
            cardView.layer.cornerRadius = 8
            cardView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            cardTopConstraint?.constant = 10
            dividerView.isHidden = false
        case .middle:
            cardView.layer.cornerRadius = 0
            cardTopConstraint?.constant = 0
            dividerView.isHidden = false
        case .last:
            cardView.layer.cornerRadius = 8
            cardView.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            cardTopConstraint?.constant = 0
            dividerView.isHidden = true
        }
    }

    /// シリーズ1件分を設定する。件数と期間数は、応答に含まれている
    /// 放送期間から数える (追加の取得はしない)。
    func configure(with series: SeriesInfo) {
        titleLabel.attributedText = decoratedProgramTitle(
            series.title, font: titleLabel.font, textColor: AppPalette.text,
            lineHeightMultiple: 1.4)
        let description = series.description ?? ""
        if description.isEmpty {
            descriptionLabel.text = nil
        } else {
            // 録画カードの説明と同じく、行の高さ 1.45 を段落の指定で付ける。
            let paragraph = NSMutableParagraphStyle()
            let lineHeight = descriptionLabel.font.pointSize * 1.45
            paragraph.minimumLineHeight = lineHeight
            paragraph.maximumLineHeight = lineHeight
            paragraph.lineBreakMode = .byTruncatingTail
            descriptionLabel.attributedText = NSAttributedString(
                string: description, attributes: [
                    .font: descriptionLabel.font,
                    .foregroundColor: AppPalette.metaText,
                    .paragraphStyle: paragraph,
                ])
        }
        descriptionLabel.isHidden = description.isEmpty
        var parts: [String] = []
        if let genresText = Self.genresText(of: series), !genresText.isEmpty {
            parts.append(genresText)
        }
        let recordingCount = series.broadcast_periods.reduce(0) {
            $0 + $1.recorded_programs.count
        }
        parts.append("録画\(recordingCount)件")
        parts.append("\(series.broadcast_periods.count)期間")
        metaLabel.text = parts.joined(separator: " ・ ")
    }

    /// 詳細への入口の行として設定する (題名と進む印だけ)。
    func configureAsDetailLink(title: String) {
        titleLabel.attributedText = decoratedProgramTitle(
            title, font: titleLabel.font, textColor: AppPalette.text,
            lineHeightMultiple: 1.4)
        descriptionLabel.isHidden = true
        metaLabel.isHidden = true
        chevronView.isHidden = false
        textStackTrailingConstraint?.constant = -32
        accessibilityLabel = "シリーズの詳細"
    }

    /// ジャンルの表示文字列。大分類と中分類を「・」でつなぎ、
    /// 複数あるときも同じ記号でつなぐ。
    static func genresText(of series: SeriesInfo) -> String? {
        guard let genres = series.genres, !genres.isEmpty else { return nil }
        return genres.map { genre in
            genre.middle.isEmpty ? genre.major : "\(genre.major)・\(genre.middle)"
        }.joined(separator: "・")
    }
}

/// グリッド表示でのシリーズ1件分のセル (幅いっぱいのカード)。
/// 行 (SeriesRowCell) と同じ中身を、コレクションのセルにしたもの。
final class SeriesGridCell: UICollectionViewCell {
    static let reuseID = "SeriesGridCell"
    /// セルの高さ (題名2行 + 説明2行 + 付け足し1行 + 余白)。
    static let height: CGFloat = 104

    private let cardView = UIView()
    private let titleLabel = UILabel()
    private let descriptionLabel = UILabel()
    private let metaLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        cardView.backgroundColor = AppPalette.panel
        cardView.layer.cornerRadius = 12
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        // 行のセルと同じ文字の組み立て。
        titleLabel.font = .scaledSystemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = AppPalette.text
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        descriptionLabel.font = .scaledSystemFont(ofSize: 10)
        descriptionLabel.textColor = AppPalette.metaText
        descriptionLabel.numberOfLines = 2
        descriptionLabel.lineBreakMode = .byTruncatingTail
        metaLabel.font = .scaledSystemFont(ofSize: 11.5)
        metaLabel.textColor = AppPalette.metaText
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail

        let textStack = UIStackView(arrangedSubviews: [titleLabel, descriptionLabel, metaLabel])
        textStack.axis = .vertical
        textStack.setCustomSpacing(4, after: titleLabel)
        textStack.setCustomSpacing(4, after: descriptionLabel)
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(textStack)
        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            textStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -10),
            textStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        descriptionLabel.isHidden = false
    }

    override var isHighlighted: Bool {
        didSet {
            cardView.backgroundColor = isHighlighted ? AppPalette.pressed : AppPalette.panel
        }
    }

    /// シリーズ1件分を設定する (行のセルと同じ組み立て)。
    func configure(with series: SeriesInfo) {
        titleLabel.attributedText = decoratedProgramTitle(
            series.title, font: titleLabel.font, textColor: AppPalette.text,
            lineHeightMultiple: 1.4)
        let description = series.description ?? ""
        if description.isEmpty {
            descriptionLabel.text = nil
        } else {
            let paragraph = NSMutableParagraphStyle()
            let lineHeight = descriptionLabel.font.pointSize * 1.45
            paragraph.minimumLineHeight = lineHeight
            paragraph.maximumLineHeight = lineHeight
            paragraph.lineBreakMode = .byTruncatingTail
            descriptionLabel.attributedText = NSAttributedString(
                string: description, attributes: [
                    .font: descriptionLabel.font,
                    .foregroundColor: AppPalette.metaText,
                    .paragraphStyle: paragraph,
                ])
        }
        descriptionLabel.isHidden = description.isEmpty
        var parts: [String] = []
        if let genresText = SeriesRowCell.genresText(of: series), !genresText.isEmpty {
            parts.append(genresText)
        }
        let recordingCount = series.broadcast_periods.reduce(0) {
            $0 + $1.recorded_programs.count
        }
        parts.append("録画\(recordingCount)件")
        parts.append("\(series.broadcast_periods.count)期間")
        metaLabel.text = parts.joined(separator: " ・ ")
    }
}

/// グリッド表示での区切りの見出しのセル (「シリーズ」など)。
/// テーブルの区切り見出し (SeriesSectionHeader.makeView) と同じ見た目。
final class SectionLabelCell: UICollectionViewCell {
    static let reuseID = "SectionLabelCell"

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .scaledSystemFont(ofSize: 12.5)
        label.textColor = AppPalette.metaText
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            label.trailingAnchor.constraint(
                lessThanOrEqualTo: contentView.trailingAnchor, constant: -16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String) {
        label.text = text
    }
}
