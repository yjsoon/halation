import SwiftUI
import UIKit

/// What one UIKit register row shows, worked out once from its transaction.
/// Equal values draw the same row, so the list reconfigures only rows whose
/// values changed.
struct RegisterRowValues: Hashable {
  let transaction: Transaction
  let showsAccount: Bool
  let currencyFormat: CurrencyFormat?
  let syncStatus: PendingRow.Status?
  let isSelected: Bool?
  let closesCard: Bool

  var id: String { transaction.id }

  func hash(into hasher: inout Hasher) {
    hasher.combine(transaction.id)
  }

  /// The row's text, worked out when a cell shows it: reading the memo for
  /// a claim is too slow to repeat for every loaded row on every update.
  func display() -> RegisterRowDisplay {
    RegisterRowDisplay(self)
  }
}

struct RegisterRowDisplay {
  let id: String
  let payee: String
  let detail: String
  let isUncategorised: Bool
  let memo: String
  let amount: String
  let amountIsInflow: Bool
  let syncStatus: PendingRow.Status?
  let claim: MemoClaim?
  let claimLabel: String?
  let isToConfirm: Bool
  let flag: String?
  let status: RegisterStatus
  let isSelected: Bool?
  let closesCard: Bool

  init(_ values: RegisterRowValues) {
    let transaction = values.transaction
    id = transaction.id
    if let payee = transaction.payeeName, !payee.isEmpty {
      self.payee = payee
    } else {
      payee = transaction.transferAccountID != nil ? "Transfer" : "(No payee)"
    }
    let category: String
    if transaction.isSplit {
      category = "Split (\(transaction.subtransactions.count))"
    } else if let name = transaction.categoryName {
      category = name
    } else if transaction.transferAccountID != nil {
      category = "Transfer"
    } else {
      category = "Uncategorised"
    }
    detail = values.showsAccount ? "\(category) · \(transaction.accountName)" : category
    isUncategorised = transaction.isUncategorised
    memo = MemoClaim.displayText(transaction.memo ?? "")
    amount = MoneyCodec.signedDisplayString(for: transaction.amount, currencyFormat: values.currencyFormat)
    amountIsInflow = transaction.amount > 0
    syncStatus = values.syncStatus
    let claim = transaction.claim
    self.claim = claim
    claimLabel = claim.map { $0 == .toClaim ? $0.title : MemoClaim.claimedLabel(transaction.claimDay) }
    isToConfirm = transaction.isToConfirm
    flag = transaction.flagColor
    status = transaction.registerStatus
    isSelected = values.isSelected
    closesCard = values.closesCard
  }

  /// What VoiceOver reads for the row, in the order the SwiftUI row reads it.
  var accessibilityLabel: String {
    var parts = [payee, detail]
    if !memo.isEmpty { parts.append(memo) }
    switch syncStatus {
    case .sending?, .waitingForConnection?: parts.append("Not sent yet")
    case .rejected?: parts.append("The server refused this change")
    case nil: break
    }
    if let claimLabel { parts.append(claimLabel) }
    if isToConfirm { parts.append("Estimate, to confirm") }
    parts.append(amount)
    return parts.joined(separator: ", ")
  }

  var statusAccessibilityLabel: String {
    switch status {
    case .new: "Approve \(payee)"
    case .uncleared: "Mark \(payee) cleared"
    case .cleared: "Mark \(payee) uncleared"
    case .reconciled: "Reconciled"
    }
  }
}

/// UIKit forms of the row's colours and symbols, made once: converting a
/// SwiftUI colour or looking up a symbol on every configure showed up in a
/// fling.
private enum RegisterCellStyle {
  static let card = UIColor(Theme.card)
  static let surfaceMuted = UIColor(Theme.surfaceMuted)
  static let textPrimary = UIColor(Theme.textPrimary)
  static let uncategorised = UIColor(Theme.uncategorised)
  static let outflow = UIColor(Theme.outflow)
  static let inflow = UIColor(Theme.inflow)
  static let accent = UIColor(Theme.accent)
  static let newStatus = UIColor(Theme.newStatus)
  static let toConfirm = UIColor(Theme.toConfirm)
  static let toClaim = UIColor(Theme.toClaim)
  static let toConfirmWash = UIColor(Theme.toConfirmWash.opacity(0.45))
  static let toClaimWash = UIColor(Theme.toClaimWash)
  static let flags: [String: UIColor] = Dictionary(uniqueKeysWithValues:
    ["red", "orange", "yellow", "green", "blue", "purple"].compactMap { name in
      Theme.flagColour(named: name).map { (name, UIColor($0)) }
    })
  private static var symbols: [String: UIImage] = [:]
  static func symbol(_ name: String) -> UIImage {
    if let image = symbols[name] { return image }
    let image = UIImage(systemName: name)!
    symbols[name] = image
    return image
  }
}

private enum RegisterCellFont {
  static func font(_ style: UIFont.TextStyle, _ weight: UIFont.Weight = .regular, monospacedDigits: Bool = false, monospaced: Bool = false) -> UIFont {
    var descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style)
    if monospaced, let mono = descriptor.withDesign(.monospaced) {
      descriptor = mono
    }
    descriptor = descriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
    if monospacedDigits {
      descriptor = descriptor.addingAttributes([
        .featureSettings: [[
          UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
          UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
        ]],
      ])
    }
    return UIFont(descriptor: descriptor, size: 0)
  }
}

/// `TransactionRow` drawn by UIKit, for the register's collection view. Below
/// accessibility text sizes it lays out the same as the SwiftUI row; at those
/// sizes the register keeps its SwiftUI list.
final class RegisterTransactionCell: UICollectionViewListCell {
  static let reuseID = "RegisterTransactionCell"

  var onOpen: (() -> Void)?
  var onChangeStatus: (() -> Void)?

  private let card = UIView()
  private let wash = UIView()
  private let rail = UIView()
  private let checkbox = UIImageView()
  private let payeeLabel = UILabel()
  private let detailLabel = UILabel()
  private let memoLabel = UILabel()
  private let syncImage = UIImageView()
  private let claimImage = UIImageView()
  private let estimateLabel = UILabel()
  private let amountLabel = UILabel()
  private let statusImage = UIImageView()
  private let statusButton = UIControl()
  private let textStack = UIStackView()
  private let trailingStack = UIStackView()
  private var trailingInset: NSLayoutConstraint!
  private var values: RegisterRowDisplay?
  private let rowElement: UIAccessibilityElement

  override init(frame: CGRect) {
    rowElement = UIAccessibilityElement(accessibilityContainer: NSObject())
    super.init(frame: frame)
    rowElement.accessibilityContainer = contentView
    backgroundConfiguration = .clear()
    build()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  private func build() {
    let content = contentView
    card.backgroundColor = RegisterCellStyle.card
    card.layer.cornerCurve = .continuous
    card.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    card.clipsToBounds = true
    card.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(card)
    wash.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(wash)
    rail.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(rail)

    payeeLabel.font = RegisterCellFont.font(.body, .semibold)
    payeeLabel.textColor = RegisterCellStyle.textPrimary
    detailLabel.font = RegisterCellFont.font(.footnote)
    memoLabel.font = RegisterCellFont.font(.footnote)
    memoLabel.textColor = .secondaryLabel
    memoLabel.numberOfLines = 2
    for label in [payeeLabel, detailLabel, memoLabel, estimateLabel, amountLabel] {
      label.adjustsFontForContentSizeCategory = true
    }
    textStack.axis = .vertical
    textStack.alignment = .leading
    textStack.spacing = 3
    for view in [payeeLabel, detailLabel, memoLabel] {
      textStack.addArrangedSubview(view)
    }

    syncImage.preferredSymbolConfiguration = .init(textStyle: .caption2)
    claimImage.preferredSymbolConfiguration = .init(font: RegisterCellFont.font(.footnote, .semibold))
    estimateLabel.text = "≈"
    estimateLabel.font = RegisterCellFont.font(.subheadline, .semibold, monospaced: true)
    estimateLabel.textColor = RegisterCellStyle.toConfirm
    amountLabel.font = RegisterCellFont.font(.subheadline, .medium, monospacedDigits: true)
    trailingStack.axis = .horizontal
    trailingStack.alignment = .center
    trailingStack.spacing = 4
    for view in [syncImage, claimImage, estimateLabel, amountLabel] {
      trailingStack.addArrangedSubview(view)
      view.setContentHuggingPriority(.required, for: .horizontal)
      view.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    payeeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    memoLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    checkbox.preferredSymbolConfiguration = .init(textStyle: .title3)
    checkbox.setContentHuggingPriority(.required, for: .horizontal)
    checkbox.setContentCompressionResistancePriority(.required, for: .horizontal)

    statusImage.contentMode = .center
    statusImage.translatesAutoresizingMaskIntoConstraints = false
    statusButton.addSubview(statusImage)
    statusButton.addTarget(self, action: #selector(statusTapped), for: .touchUpInside)

    let row = UIStackView(arrangedSubviews: [checkbox, textStack, trailingStack])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 10
    row.translatesAutoresizingMaskIntoConstraints = false
    statusButton.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(row)
    card.addSubview(statusButton)
    // The row reads as one element (`rowElement`); its labels are parts of it.
    row.accessibilityElementsHidden = true
    // Symbol images name themselves ("selected"); the row and status say it.
    for image in [checkbox, syncImage, claimImage, statusImage] {
      image.accessibilityLabel = ""
    }

    trailingInset = statusButton.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8)
    let rowBottom = row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10)
    rowBottom.priority = .init(999)
    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      card.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      card.topAnchor.constraint(equalTo: content.topAnchor),
      card.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      wash.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      wash.trailingAnchor.constraint(equalTo: card.trailingAnchor),
      wash.topAnchor.constraint(equalTo: card.topAnchor),
      wash.bottomAnchor.constraint(equalTo: card.bottomAnchor),
      rail.trailingAnchor.constraint(equalTo: card.trailingAnchor),
      rail.topAnchor.constraint(equalTo: card.topAnchor),
      rail.bottomAnchor.constraint(equalTo: card.bottomAnchor),
      rail.widthAnchor.constraint(equalToConstant: 3),
      row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
      row.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
      rowBottom,
      statusButton.leadingAnchor.constraint(equalTo: row.trailingAnchor, constant: 4),
      trailingInset,
      statusButton.centerYAnchor.constraint(equalTo: card.centerYAnchor),
      statusButton.widthAnchor.constraint(equalToConstant: 44),
      statusButton.heightAnchor.constraint(equalToConstant: 44),
      statusButton.topAnchor.constraint(greaterThanOrEqualTo: card.topAnchor, constant: 10),
      statusImage.centerXAnchor.constraint(equalTo: statusButton.centerXAnchor),
      statusImage.centerYAnchor.constraint(equalTo: statusButton.centerYAnchor),
    ])

    rowElement.accessibilityTraits = .button
    statusButton.isAccessibilityElement = true
  }

  func configure(_ row: RegisterRowValues) {
    let values = row.display()
    let previous = self.values
    self.values = values
    payeeLabel.text = values.payee
    payeeLabel.numberOfLines = traitCollection.preferredContentSizeCategory >= .extraExtraLarge ? 2 : 1
    detailLabel.text = values.detail
    detailLabel.textColor = values.isUncategorised ? RegisterCellStyle.uncategorised : .secondaryLabel
    memoLabel.text = values.memo
    memoLabel.isHidden = values.memo.isEmpty

    switch values.syncStatus {
    case nil:
      syncImage.isHidden = true
    case .sending?, .waitingForConnection?:
      syncImage.isHidden = false
      syncImage.image = RegisterCellStyle.symbol("icloud.and.arrow.up")
      syncImage.tintColor = .tertiaryLabel
    case .rejected?:
      syncImage.isHidden = false
      syncImage.image = RegisterCellStyle.symbol("exclamationmark.icloud")
      syncImage.tintColor = RegisterCellStyle.outflow
    }
    if let claim = values.claim {
      claimImage.isHidden = false
      claimImage.image = RegisterCellStyle.symbol(claim == .toClaim ? "doc.text" : "checkmark.rectangle.portrait")
      claimImage.tintColor = claim == .toClaim ? RegisterCellStyle.toClaim : .tertiaryLabel
    } else {
      claimImage.isHidden = true
    }
    estimateLabel.isHidden = !values.isToConfirm
    amountLabel.text = values.amount
    amountLabel.textColor = values.amountIsInflow ? RegisterCellStyle.inflow : RegisterCellStyle.textPrimary

    if values.isToConfirm {
      wash.backgroundColor = RegisterCellStyle.toConfirmWash
    } else {
      wash.backgroundColor = values.claim == .toClaim ? RegisterCellStyle.toClaimWash : .clear
    }
    let flag = values.flag.flatMap { RegisterCellStyle.flags[$0] }
    rail.isHidden = flag == nil
    rail.backgroundColor = flag
    card.layer.cornerRadius = values.closesCard ? Theme.Radius.card : 0

    if let isSelected = values.isSelected {
      checkbox.isHidden = false
      let name = isSelected ? "checkmark.circle.fill" : "circle"
      if previous?.id == values.id, previous?.isSelected != nil, previous?.isSelected != isSelected {
        checkbox.setSymbolImage(RegisterCellStyle.symbol(name), contentTransition: .replace)
      } else {
        checkbox.image = RegisterCellStyle.symbol(name)
      }
      checkbox.tintColor = isSelected ? RegisterCellStyle.accent : .tertiaryLabel
      statusButton.isHidden = true
      trailingInset.constant = 44 + 4 - 16
    } else {
      checkbox.isHidden = true
      statusButton.isHidden = false
      trailingInset.constant = -8
      configureStatus(values.status, animated: previous?.id == values.id && previous?.status != values.status)
    }
    rowElement.accessibilityLabel = values.accessibilityLabel
    rowElement.accessibilityHint = values.isSelected == nil ? "Opens this transaction." : "Adds or removes this transaction from the total."
    rowElement.accessibilityTraits = values.isSelected == true ? [.button, .selected] : .button
    statusButton.accessibilityLabel = values.statusAccessibilityLabel
    if values.status.tap == nil {
      statusButton.accessibilityTraits = .none
      statusButton.accessibilityHint = nil
    } else {
      statusButton.accessibilityTraits = .button
      statusButton.accessibilityHint = "Double tap to change this transaction’s status."
    }
  }

  private func configureStatus(_ status: RegisterStatus, animated: Bool) {
    let glyph: (name: String, style: UIFont.TextStyle, colour: UIColor) = switch status {
    case .new: ("circle.fill", .title3, RegisterCellStyle.newStatus)
    case .uncleared: ("checkmark.circle", .title3, .tertiaryLabel)
    case .cleared: ("checkmark.circle.fill", .title3, RegisterCellStyle.inflow)
    case .reconciled: ("lock.fill", .caption1, RegisterCellStyle.inflow)
    }
    statusImage.preferredSymbolConfiguration = .init(textStyle: glyph.style)
    let image = RegisterCellStyle.symbol(glyph.name)
    if animated {
      statusImage.setSymbolImage(image, contentTransition: .replace)
    } else {
      statusImage.image = image
    }
    statusImage.tintColor = glyph.colour
  }

  @objc private func statusTapped() {
    guard values?.status.tap != nil else { return }
    onChangeStatus?()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    rowElement.accessibilityFrameInContainerSpace = statusButton.isHidden
      ? contentView.bounds
      : CGRect(x: 0, y: 0, width: statusButton.frame.minX, height: contentView.bounds.height)
  }

  override var accessibilityElements: [Any]? {
    get { statusButton.isHidden ? [rowElement] : [rowElement, statusButton] }
    set {}
  }

  override var accessibilityLabel: String? {
    get { nil }
    set {}
  }

  override func accessibilityActivate() -> Bool {
    onOpen?()
    return true
  }
}

/// The date above a day's rows, drawn by UIKit.
final class RegisterDateHeaderView: UICollectionReusableView {
  static let kind = "RegisterDateHeader"
  static let reuseID = "RegisterDateHeaderView"

  private let label = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = RegisterCellStyle.surfaceMuted
    layer.cornerCurve = .continuous
    layer.cornerRadius = Theme.Radius.card
    label.font = RegisterCellFont.font(.subheadline, .semibold)
    label.adjustsFontForContentSizeCategory = true
    label.textColor = RegisterCellStyle.textPrimary
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    let bottom = label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
    bottom.priority = .init(999)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      bottom,
    ])
    accessibilityTraits = .header
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  func configure(isoDate: String, isFirst: Bool) {
    label.text = LedgerDate.friendlyString(fromISO: isoDate)
    layer.maskedCorners = isFirst ? [.layerMinXMinYCorner, .layerMaxXMinYCorner] : []
  }
}

/// The register's rows for the UIKit list, in order: blocks of SwiftUI
/// content (balance, filters, footer) and days of rows under a date header.
struct RegisterListModel {
  enum Row {
    case transaction(RegisterRowValues, Transaction)
    /// SwiftUI content in a cell, with the trailing swipe it offers, if any.
    case hosted(AnyView, trailingSwipe: (() -> UISwipeActionsConfiguration?)? = nil)
  }

  struct Block {
    let id: String
    /// The ISO date heading the block; nil for a block with no header.
    var date: String?
    var roundsHeaderTop = false
    var rows: [(id: String, row: Row)]
  }

  var blocks: [Block] = []
}

/// What the UIKit list asks the register to do.
struct RegisterListActions {
  var open: (Transaction) -> Void = { _ in }
  var changeStatus: (Transaction) -> Void = { _ in }
  var leadingSwipe: (Transaction) -> UISwipeActionsConfiguration? = { _ in nil }
  var trailingSwipe: (Transaction) -> UISwipeActionsConfiguration? = { _ in nil }
  var menu: (Transaction) -> UIMenu? = { _ in nil }
  /// The row whose appearance starts loading the next older page.
  var prefetchRowID: String?
  var loadOlderAhead: (String) -> Void = { _ in }
  /// The top inset and the scroll offset below it, for the masthead sky.
  var scrolled: (CGPoint) -> Void = { _ in }
}

/// The register as one `UICollectionView`: UIKit transaction rows and date
/// headers, every other part hosted SwiftUI.
struct RegisterCollectionList: UIViewControllerRepresentable {
  let model: RegisterListModel
  let actions: RegisterListActions
  /// The bar to show, or nil to leave it to SwiftUI.
  var bar: RegisterBarItems?
  @Environment(\.refresh) private var refresh

  func makeUIViewController(context: Context) -> RegisterCollectionController {
    RegisterCollectionController()
  }

  func updateUIViewController(_ controller: RegisterCollectionController, context: Context) {
    controller.actions = actions
    controller.refresh = refresh
    controller.applyBar(bar)
    controller.update(model, animated: context.transaction.animation != nil && !context.transaction.disablesAnimations)
  }
}

final class RegisterCollectionController: UIViewController, UICollectionViewDelegate {
  var actions = RegisterListActions()
  var refresh: RefreshAction? {
    didSet { installRefreshControl() }
  }

  private(set) var collection: UICollectionView!
  var ownsBar = false
  var barItems: RegisterBarItems?
  lazy var barViews = makeBarItems()
  var titleButton: UIButton { barViews.0 }
  var menuItem: UIBarButtonItem { barViews.1 }
  var searchItem: UIBarButtonItem { barViews.2 }
  var selectItem: UIBarButtonItem { barViews.3 }
  private var dataSource: UICollectionViewDiffableDataSource<String, String>!
  private var blocks: [RegisterListModel.Block] = []
  private var rows: [String: RegisterListModel.Row] = [:]
  private var order: [String: [String]] = [:]
  private var blockOrder: [String] = []

  override func viewDidLoad() {
    super.viewDidLoad()
    let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
      let block = index < blocks.count ? blocks[index] : nil
      var config = UICollectionLayoutListConfiguration(appearance: .plain)
      config.showsSeparators = false
      config.backgroundColor = .clear
      config.headerMode = block?.date == nil ? .none : .supplementary
      config.headerTopPadding = 0
      config.leadingSwipeActionsConfigurationProvider = { [unowned self] path in swipe(at: path, leading: true) }
      config.trailingSwipeActionsConfigurationProvider = { [unowned self] path in swipe(at: path, leading: false) }
      let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
      section.contentInsets = .zero
      return section
    }
    collection = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
    collection.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    collection.backgroundColor = .clear
    collection.delegate = self
    view.addSubview(collection)

    let transactionCell = UICollectionView.CellRegistration<RegisterTransactionCell, String> { [unowned self] cell, _, id in
      guard case .transaction(let values, let transaction)? = rows[id] else { return }
      cell.configure(values)
      cell.onChangeStatus = { [unowned self] in actions.changeStatus(transaction) }
      cell.onOpen = { [unowned self] in actions.open(transaction) }
    }
    let hostedCell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [unowned self] cell, _, id in
      guard case .hosted(let content, _)? = rows[id] else { return }
      cell.backgroundConfiguration = .clear()
      cell.contentConfiguration = UIHostingConfiguration { content }
        .margins(.all, 0)
        .minSize(height: 0)
    }
    let header = UICollectionView.SupplementaryRegistration<RegisterDateHeaderView>(
      elementKind: UICollectionView.elementKindSectionHeader
    ) { [unowned self] view, _, path in
      guard path.section < blocks.count, let date = blocks[path.section].date else { return }
      view.configure(isoDate: date, isFirst: blocks[path.section].roundsHeaderTop)
    }
    dataSource = UICollectionViewDiffableDataSource(collectionView: collection) { [unowned self] view, path, id in
      if case .transaction? = rows[id] {
        return view.dequeueConfiguredReusableCell(using: transactionCell, for: path, item: id)
      }
      return view.dequeueConfiguredReusableCell(using: hostedCell, for: path, item: id)
    }
    dataSource.supplementaryViewProvider = { view, _, path in
      view.dequeueConfiguredReusableSupplementary(using: header, for: path)
    }
    installRefreshControl()
  }


  override func viewIsAppearing(_ animated: Bool) {
    super.viewIsAppearing(animated)
    if let barItems { applyBar(barItems) }
  }

  func update(_ model: RegisterListModel, animated: Bool) {
    loadViewIfNeeded()
    var newRows: [String: RegisterListModel.Row] = [:]
    var newOrder: [String: [String]] = [:]
    var changed: [String] = []
    for block in model.blocks {
      newOrder[block.id] = block.rows.map(\.id)
      for (id, row) in block.rows {
        newRows[id] = row
        switch (row, rows[id]) {
        case (.transaction(let new, _), .transaction(let old, _)?) where new == old:
          break
        default:
          changed.append(id)
        }
      }
    }
    let newBlockOrder = model.blocks.map(\.id)
    let headersChanged = blocks.map { [$0.date ?? "", "\($0.roundsHeaderTop)"] } != model.blocks.map { [$0.date ?? "", "\($0.roundsHeaderTop)"] }
    let structureChanged = newBlockOrder != blockOrder || newOrder != order
    blocks = model.blocks
    rows = newRows
    if structureChanged {
      var snapshot = NSDiffableDataSourceSnapshot<String, String>()
      snapshot.appendSections(newBlockOrder)
      for block in model.blocks where !block.rows.isEmpty {
        snapshot.appendItems(newOrder[block.id] ?? [], toSection: block.id)
      }
      // Reconfigure only rows in both the shown and the new snapshot.
      let kept = Set(dataSource.snapshot().itemIdentifiers).intersection(newRows.keys)
      let reconfigured = changed.filter(kept.contains)
      // UIKit asserts on an empty identifier list.
      if !reconfigured.isEmpty {
        snapshot.reconfigureItems(reconfigured)
      }
      order = newOrder
      blockOrder = newBlockOrder
      dataSource.apply(snapshot, animatingDifferences: animated && view.window != nil)
    } else if !changed.isEmpty {
      var snapshot = dataSource.snapshot()
      // Reconfiguring does not re-measure a cell that is off screen, so a
      // hosted row that shrank to nothing (an empty footer during a refresh)
      // stayed at zero height once its content came back. Reload those.
      let visible = Set(collection.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) })
      let reload = changed.filter { id in
        if case .hosted? = rows[id] { return !visible.contains(id) }
        return false
      }
      let reconfigure = changed.filter { !reload.contains($0) }
      if !reload.isEmpty { snapshot.reloadItems(reload) }
      if !reconfigure.isEmpty { snapshot.reconfigureItems(reconfigure) }
      dataSource.apply(snapshot, animatingDifferences: false)
    }
    if headersChanged {
      for path in collection.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
        guard path.section < blocks.count, let date = blocks[path.section].date,
              let view = collection.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: path) as? RegisterDateHeaderView
        else { continue }
        view.configure(isoDate: date, isFirst: blocks[path.section].roundsHeaderTop)
      }
    }
  }

  private func row(at path: IndexPath) -> RegisterListModel.Row? {
    dataSource.itemIdentifier(for: path).flatMap { rows[$0] }
  }

  private func swipe(at path: IndexPath, leading: Bool) -> UISwipeActionsConfiguration? {
    switch row(at: path) {
    case .transaction(_, let transaction)?:
      return leading ? actions.leadingSwipe(transaction) : actions.trailingSwipe(transaction)
    case .hosted(_, let trailing)?:
      return leading ? nil : trailing?()
    case nil:
      return nil
    }
  }

  private func installRefreshControl() {
    guard isViewLoaded else { return }
    if refresh == nil {
      collection.refreshControl = nil
    } else if collection.refreshControl == nil {
      let control = UIRefreshControl()
      control.addTarget(self, action: #selector(pulled(_:)), for: .valueChanged)
      collection.refreshControl = control
    }
  }

  @objc private func pulled(_ control: UIRefreshControl) {
    guard let refresh else {
      control.endRefreshing()
      return
    }
    Task { @MainActor in
      await refresh()
      control.endRefreshing()
    }
  }

  func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
    if case .transaction? = row(at: indexPath) { return true }
    return false
  }

  func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    collectionView.deselectItem(at: indexPath, animated: true)
    if case .transaction(_, let transaction)? = row(at: indexPath) {
      actions.open(transaction)
    }
  }

  func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
    guard let prefetch = actions.prefetchRowID, case .transaction(let values, _)? = row(at: indexPath), values.id == prefetch else { return }
    actions.loadOlderAhead(prefetch)
  }

  func collectionView(
    _ collectionView: UICollectionView,
    contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
    point: CGPoint
  ) -> UIContextMenuConfiguration? {
    guard indexPaths.count == 1, case .transaction(_, let transaction)? = row(at: indexPaths[0]),
          let menu = actions.menu(transaction) else { return nil }
    return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    let top = scrollView.adjustedContentInset.top
    actions.scrolled(CGPoint(x: top, y: scrollView.contentOffset.y + top))
  }
}

extension RegisterCollectionList {
  /// The defaults key of the switch that turns the UIKit register on.
  static let switchKey = "howmuch.register.uikitList"
  /// Whether the UIKit register is on before anyone changes the switch.
  static let isOnByDefault = true
}

/// The register's bar while the UIKit list is on and nothing is selected:
/// the account title, Select (wide bars), Search and the actions menu. As
/// SwiftUI toolbar items they were rebuilt on every scroll step.
struct RegisterBarItems {
  var accountTitle: String?
  var openAccount: () -> Void = {}
  var showsSelect = false
  var select: () -> Void = {}
  var showsSearch = true
  var search: () -> Void = {}
  var menuLabel = ""
  var menuHint = ""
  /// Built when the menu opens, so its counts are current.
  var menu: () -> [UIMenuElement] = { [] }
}

extension RegisterCollectionController {
  /// The hosting controller whose navigation item the bar shows.
  private var barHost: UIViewController? {
    var current: UIViewController? = self
    while let controller = current, let parent = controller.parent {
      if parent is UINavigationController { return controller }
      current = parent
    }
    return nil
  }

  func applyBar(_ bar: RegisterBarItems?) {
    guard let item = barHost?.navigationItem else { return }
    guard let bar else {
      if ownsBar {
        item.titleView = nil
        item.rightBarButtonItems = nil
        ownsBar = false
      }
      return
    }
    ownsBar = true
    barItems = bar
    if let title = bar.accountTitle {
      let button = titleButton
      var config = button.configuration ?? .plain()
      config.attributedTitle = AttributedString(title, attributes: AttributeContainer([
        .font: UIFont.preferredFont(forTextStyle: .headline),
        .foregroundColor: UIColor(Theme.textPrimary),
      ]))
      if button.accessibilityLabel != title {
        button.configuration = config
        button.accessibilityLabel = title
        button.sizeToFit()
      }
      if item.titleView !== button { item.titleView = button }
    } else if item.titleView === titleButton {
      item.titleView = nil
    }
    var right: [UIBarButtonItem] = [menuItem]
    menuItem.accessibilityLabel = bar.menuLabel
    menuItem.accessibilityHint = bar.menuHint
    if bar.showsSearch { right.append(searchItem) }
    if bar.showsSelect { right.append(selectItem) }
    if item.rightBarButtonItems != right { item.rightBarButtonItems = right }
  }

  func makeBarItems() -> (UIButton, UIBarButtonItem, UIBarButtonItem, UIBarButtonItem) {
    var config = UIButton.Configuration.plain()
    config.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(font: UIFont.preferredFont(forTextStyle: .caption1)).applying(UIImage.SymbolConfiguration(weight: .semibold)))
    config.imagePlacement = .trailing
    config.imagePadding = 6
    config.imageColorTransformer = UIConfigurationColorTransformer { _ in .secondaryLabel }
    config.titleLineBreakMode = .byTruncatingTail
    config.contentInsets = .zero
    let title = UIButton(configuration: config, primaryAction: UIAction { [unowned self] _ in barItems?.openAccount() })
    title.accessibilityHint = "Opens the account editor"
    let menu = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: [
      UIDeferredMenuElement.uncached { [unowned self] completion in completion(barItems?.menu() ?? []) },
    ]))
    let search = UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [unowned self] _ in barItems?.search() })
    search.accessibilityLabel = "Search"
    search.accessibilityHint = "Search transactions or amounts."
    let select = UIBarButtonItem(title: "Select", primaryAction: UIAction { [unowned self] _ in barItems?.select() })
    select.accessibilityHint = "Pick transactions to add up."
    return (title, menu, search, select)
  }
}
