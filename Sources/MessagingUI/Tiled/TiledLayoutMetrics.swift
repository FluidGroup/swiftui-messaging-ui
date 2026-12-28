#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension TiledCollectionViewLayout {

  nonisolated static let virtualContentHeight: CGFloat = 100_000_000
  nonisolated static let anchorY: CGFloat = virtualContentHeight / 2

  enum PositionPreservation {
    case itemsBeforeMutation
    case itemsAfterMutation
  }

  enum DisplaySection: Int, CaseIterable {
    case prependLoader
    case headerContent
    case messages
    case typingIndicator
    case appendLoader

    static let allCases: [DisplaySection] = [
      .prependLoader,
      .headerContent,
      .messages,
      .typingIndicator,
      .appendLoader,
    ]

    static let reversedCases = Array(allCases.reversed())

    static var count: Int {
      allCases.count
    }

    func indexPath(item: Int = 0) -> IndexPath {
      IndexPath(item: item, section: rawValue)
    }

    var shouldPreserveTrailingPositionsWhenSelfSizing: Bool {
      switch self {
      case .prependLoader, .headerContent:
        true
      case .messages, .typingIndicator, .appendLoader:
        false
      }
    }
  }

  struct ItemMetric {
    var yPosition: CGFloat
    var height: CGFloat
  }

  struct ItemMetricSections {
    private var prependLoader: ItemMetric?
    private var headerContent: ItemMetric?
    private var messages: [ItemMetric] = []
    private var typingIndicator: ItemMetric?
    private var appendLoader: ItemMetric?

    var count: Int {
      itemCount(in: .prependLoader)
        + itemCount(in: .headerContent)
        + messages.count
        + itemCount(in: .typingIndicator)
        + itemCount(in: .appendLoader)
    }

    var sectionItemCounts: SectionItemCounts {
      SectionItemCounts(
        prependLoader: itemCount(in: .prependLoader),
        headerContent: itemCount(in: .headerContent),
        messages: messages.count,
        typingIndicator: itemCount(in: .typingIndicator),
        appendLoader: itemCount(in: .appendLoader)
      )
    }

    func itemCount(in section: DisplaySection) -> Int {
      switch section {
      case .prependLoader:
        optionalItemCount(prependLoader)
      case .headerContent:
        optionalItemCount(headerContent)
      case .messages:
        messages.count
      case .typingIndicator:
        optionalItemCount(typingIndicator)
      case .appendLoader:
        optionalItemCount(appendLoader)
      }
    }

    func firstItem(in section: DisplaySection) -> ItemMetric? {
      item(at: 0, in: section)
    }

    func lastItem(in section: DisplaySection) -> ItemMetric? {
      switch section {
      case .prependLoader:
        prependLoader
      case .headerContent:
        headerContent
      case .messages:
        messages.last
      case .typingIndicator:
        typingIndicator
      case .appendLoader:
        appendLoader
      }
    }

    func item(at index: Int, in section: DisplaySection) -> ItemMetric? {
      switch section {
      case .prependLoader:
        return index == 0 ? prependLoader : nil
      case .headerContent:
        return index == 0 ? headerContent : nil
      case .messages:
        guard index >= 0, index < messages.count else { return nil }
        return messages[index]
      case .typingIndicator:
        return index == 0 ? typingIndicator : nil
      case .appendLoader:
        return index == 0 ? appendLoader : nil
      }
    }

    func firstPotentiallyVisibleItemIndex(in section: DisplaySection, rect: CGRect) -> Int {
      switch section {
      case .messages:
        firstPotentiallyVisibleMessageIndex(rect: rect)
      case .prependLoader, .headerContent, .typingIndicator, .appendLoader:
        0
      }
    }

    mutating func setItems(_ items: [ItemMetric], in section: DisplaySection) {
      switch section {
      case .prependLoader:
        prependLoader = accessoryItem(from: items)
      case .headerContent:
        headerContent = accessoryItem(from: items)
      case .messages:
        messages = items
      case .typingIndicator:
        typingIndicator = accessoryItem(from: items)
      case .appendLoader:
        appendLoader = accessoryItem(from: items)
      }
    }

    mutating func insert(_ items: [ItemMetric], at indexPath: IndexPath) {
      guard let section = DisplaySection(rawValue: indexPath.section) else { return }
      switch section {
      case .messages:
        let insertionIndex = min(max(indexPath.item, 0), messages.count)
        messages.insert(contentsOf: items, at: insertionIndex)
      case .prependLoader, .headerContent, .typingIndicator, .appendLoader:
        assert(items.count <= 1, "Accessory sections can contain at most one item.")
        assert(itemCount(in: section) == 0, "Accessory sections can contain at most one item.")
        guard indexPath.item == 0,
              let item = items.first else { return }
        setAccessoryItem(item, in: section)
      }
    }

    mutating func removeItem(at indexPath: IndexPath) -> ItemMetric? {
      guard let section = DisplaySection(rawValue: indexPath.section) else { return nil }

      switch section {
      case .messages:
        guard indexPath.item >= 0,
              indexPath.item < messages.count else {
          return nil
        }
        return messages.remove(at: indexPath.item)
      case .prependLoader, .headerContent, .typingIndicator, .appendLoader:
        guard indexPath.item == 0 else { return nil }
        return takeAccessoryItem(in: section)
      }
    }

    mutating func updateItem(
      at indexPath: IndexPath,
      _ body: (inout ItemMetric) -> Void
    ) {
      guard let section = DisplaySection(rawValue: indexPath.section) else { return }

      switch section {
      case .messages:
        guard indexPath.item >= 0,
              indexPath.item < messages.count else {
          return
        }
        body(&messages[indexPath.item])
      case .prependLoader, .headerContent, .typingIndicator, .appendLoader:
        guard indexPath.item == 0 else { return }
        updateAccessoryItem(in: section, body)
      }
    }

    mutating func shiftItems(in section: DisplaySection, by delta: CGFloat) {
      shiftItems(in: section, range: 0..<itemCount(in: section), by: delta)
    }

    mutating func shiftItems(
      in section: DisplaySection,
      range: Range<Int>,
      by delta: CGFloat
    ) {
      guard delta != 0 else { return }

      switch section {
      case .messages:
        for itemIndex in range {
          messages[itemIndex].yPosition += delta
        }
      case .prependLoader, .headerContent, .typingIndicator, .appendLoader:
        guard range.contains(0) else { return }
        updateAccessoryItem(in: section) { item in
          item.yPosition += delta
        }
      }
    }

    mutating func removeAll() {
      prependLoader = nil
      headerContent = nil
      messages.removeAll(keepingCapacity: true)
      typingIndicator = nil
      appendLoader = nil
    }

    private func optionalItemCount(_ item: ItemMetric?) -> Int {
      item == nil ? 0 : 1
    }

    private func accessoryItem(from items: [ItemMetric]) -> ItemMetric? {
      assert(items.count <= 1, "Accessory sections can contain at most one item.")
      return items.first
    }

    private mutating func setAccessoryItem(_ item: ItemMetric, in section: DisplaySection) {
      switch section {
      case .prependLoader:
        prependLoader = item
      case .headerContent:
        headerContent = item
      case .messages:
        assertionFailure("Message items are tracked by the message section.")
      case .typingIndicator:
        typingIndicator = item
      case .appendLoader:
        appendLoader = item
      }
    }

    private mutating func takeAccessoryItem(in section: DisplaySection) -> ItemMetric? {
      switch section {
      case .prependLoader:
        defer { prependLoader = nil }
        return prependLoader
      case .headerContent:
        defer { headerContent = nil }
        return headerContent
      case .messages:
        assertionFailure("Message items are tracked by the message section.")
        return nil
      case .typingIndicator:
        defer { typingIndicator = nil }
        return typingIndicator
      case .appendLoader:
        defer { appendLoader = nil }
        return appendLoader
      }
    }

    private mutating func updateAccessoryItem(
      in section: DisplaySection,
      _ body: (inout ItemMetric) -> Void
    ) {
      switch section {
      case .prependLoader:
        Self.updateAccessoryItem(&prependLoader, body)
      case .headerContent:
        Self.updateAccessoryItem(&headerContent, body)
      case .messages:
        assertionFailure("Message items are tracked by the message section.")
      case .typingIndicator:
        Self.updateAccessoryItem(&typingIndicator, body)
      case .appendLoader:
        Self.updateAccessoryItem(&appendLoader, body)
      }
    }

    private static func updateAccessoryItem(
      _ item: inout ItemMetric?,
      _ body: (inout ItemMetric) -> Void
    ) {
      guard var value = item else { return }
      body(&value)
      item = value
    }

    private func firstPotentiallyVisibleMessageIndex(rect: CGRect) -> Int {
      var low = 0
      var high = messages.count

      while low < high {
        let mid = (low + high) / 2
        let itemBottom = messages[mid].yPosition + messages[mid].height

        if itemBottom < rect.minY {
          low = mid + 1
        } else {
          high = mid
        }
      }

      return low
    }
  }

  struct ItemMetrics {
    private var sections = ItemMetricSections()

    var count: Int {
      sections.count
    }

    var isEmpty: Bool {
      count == 0
    }

    var sectionItemCounts: SectionItemCounts {
      sections.sectionItemCounts
    }

    var firstItem: ItemMetric? {
      for section in DisplaySection.allCases {
        if let item = sections.firstItem(in: section) {
          return item
        }
      }
      return nil
    }

    var lastItem: ItemMetric? {
      for section in DisplaySection.reversedCases {
        if let item = sections.lastItem(in: section) {
          return item
        }
      }
      return nil
    }

    func contains(_ indexPath: IndexPath) -> Bool {
      item(at: indexPath) != nil
    }

    func item(at indexPath: IndexPath) -> ItemMetric? {
      guard let section = DisplaySection(rawValue: indexPath.section) else {
        return nil
      }
      return sections.item(at: indexPath.item, in: section)
    }

    func items(intersecting rect: CGRect) -> [(indexPath: IndexPath, metric: ItemMetric)] {
      var result: [(indexPath: IndexPath, metric: ItemMetric)] = []

      for section in DisplaySection.allCases {
        let itemCount = sections.itemCount(in: section)
        guard itemCount > 0 else { continue }

        if let lastItem = sections.lastItem(in: section),
           lastItem.yPosition + lastItem.height < rect.minY {
          continue
        }

        if let firstItem = sections.firstItem(in: section),
           firstItem.yPosition > rect.maxY {
          break
        }

        let firstItemIndex = sections.firstPotentiallyVisibleItemIndex(in: section, rect: rect)
        for itemIndex in firstItemIndex..<itemCount {
          guard let metric = sections.item(at: itemIndex, in: section) else { continue }
          if metric.yPosition > rect.maxY {
            break
          }
          result.append((
            indexPath: section.indexPath(item: itemIndex),
            metric: metric
          ))
        }
      }

      return result
    }

    func itemBefore(_ indexPath: IndexPath) -> ItemMetric? {
      guard !isEmpty else { return nil }
      guard let section = DisplaySection(rawValue: indexPath.section) else {
        if indexPath.section >= DisplaySection.count {
          return lastItem
        } else {
          return nil
        }
      }

      let itemEndIndex = min(max(indexPath.item, 0), sections.itemCount(in: section))
      if itemEndIndex > 0 {
        return sections.item(at: itemEndIndex - 1, in: section)
      }

      guard section.rawValue > 0 else { return nil }
      for rawValue in stride(from: section.rawValue - 1, through: 0, by: -1) {
        guard let previousSection = DisplaySection(rawValue: rawValue) else { continue }
        if let item = sections.lastItem(in: previousSection) {
          return item
        }
      }

      return nil
    }

    func firstItem(atOrAfter indexPath: IndexPath) -> ItemMetric? {
      guard let section = DisplaySection(rawValue: indexPath.section) else { return nil }

      let itemStartIndex = min(max(indexPath.item, 0), sections.itemCount(in: section))
      if itemStartIndex < sections.itemCount(in: section) {
        return sections.item(at: itemStartIndex, in: section)
      }

      let nextSectionRawValue = section.rawValue + 1
      guard nextSectionRawValue < DisplaySection.count else { return nil }
      for rawValue in nextSectionRawValue..<DisplaySection.count {
        guard let nextSection = DisplaySection(rawValue: rawValue) else { continue }
        if let item = sections.firstItem(in: nextSection) {
          return item
        }
      }

      return nil
    }

    func assertItemCounts(match sectionItemCounts: SectionItemCounts) {
      assert(
        self.sectionItemCounts == sectionItemCounts,
        "Item metrics are inconsistent with collection view section item counts."
      )
    }

    mutating func insert(heights: [CGFloat], at indexPath: IndexPath, preserving position: PositionPreservation) {
      let total = heights.reduce(0, +)
      var y: CGFloat
      switch position {
      case .itemsAfterMutation:
        let end = firstItem(atOrAfter: indexPath)?.yPosition
          ?? lastItem.map { $0.yPosition + $0.height }
          ?? TiledCollectionViewLayout.anchorY
        y = end - total
        shiftItems(before: indexPath, by: -total)
      case .itemsBeforeMutation:
        y = item(at: indexPath)?.yPosition
          ?? itemBefore(indexPath).map { $0.yPosition + $0.height }
          ?? TiledCollectionViewLayout.anchorY
        shiftItems(atOrAfter: indexPath, by: total)
      }
      let items = heights.map { height in
        defer { y += height }
        return ItemMetric(yPosition: y, height: height)
      }
      sections.insert(items, at: indexPath)
    }

    mutating func remove(at indexPath: IndexPath, preserving position: PositionPreservation) {
      guard let metric = sections.removeItem(at: indexPath) else { return }
      switch position {
      case .itemsAfterMutation:
        shiftItems(before: indexPath, by: metric.height)
      case .itemsBeforeMutation:
        shiftItems(atOrAfter: indexPath, by: -metric.height)
      }
    }

    @discardableResult
    mutating func resize(at indexPath: IndexPath, to height: CGFloat, preserving position: PositionPreservation) -> Bool {
      guard let item = item(at: indexPath), item.height != height else { return false }
      let delta = height - item.height
      sections.updateItem(at: indexPath) { metric in
        metric.height = height
        if position == .itemsAfterMutation {
          metric.yPosition -= delta
        }
      }
      switch position {
      case .itemsBeforeMutation:
        shiftItems(after: indexPath, by: delta)
      case .itemsAfterMutation:
        shiftItems(before: indexPath, by: -delta)
      }
      return true
    }

    private mutating func shiftItems(before indexPath: IndexPath, by delta: CGFloat) {
      guard delta != 0 else { return }

      for section in DisplaySection.allCases {
        if section.rawValue < indexPath.section {
          shiftItems(in: section, by: delta)
        } else if section.rawValue == indexPath.section {
          let endIndex = min(max(indexPath.item, 0), sections.itemCount(in: section))
          shiftItems(in: section, range: 0..<endIndex, by: delta)
          return
        } else {
          return
        }
      }
    }

    private mutating func shiftItems(after indexPath: IndexPath, by delta: CGFloat) {
      guard delta != 0 else { return }

      for section in DisplaySection.allCases {
        if section.rawValue < indexPath.section {
          continue
        } else if section.rawValue == indexPath.section {
          let itemCount = sections.itemCount(in: section)
          let startIndex = min(max(indexPath.item + 1, 0), itemCount)
          shiftItems(in: section, range: startIndex..<itemCount, by: delta)
        } else {
          shiftItems(in: section, by: delta)
        }
      }
    }

    private mutating func shiftItems(atOrAfter indexPath: IndexPath, by delta: CGFloat) {
      guard delta != 0 else { return }

      for section in DisplaySection.allCases {
        if section.rawValue < indexPath.section {
          continue
        } else if section.rawValue == indexPath.section {
          let itemCount = sections.itemCount(in: section)
          let startIndex = min(max(indexPath.item, 0), itemCount)
          shiftItems(in: section, range: startIndex..<itemCount, by: delta)
        } else {
          shiftItems(in: section, by: delta)
        }
      }
    }

    mutating func replaceSections(_ sections: ItemMetricSections) {
      self.sections = sections
    }

    mutating func removeAll() {
      sections.removeAll()
    }

    private mutating func shiftItems(in section: DisplaySection, by delta: CGFloat) {
      sections.shiftItems(in: section, by: delta)
    }

    private mutating func shiftItems(
      in section: DisplaySection,
      range: Range<Int>,
      by delta: CGFloat
    ) {
      sections.shiftItems(in: section, range: range, by: delta)
    }
  }

  struct SectionItemCounts: Equatable {
    private let prependLoader: Int
    private let headerContent: Int
    private let messages: Int
    private let typingIndicator: Int
    private let appendLoader: Int

    init() {
      self.init(
        prependLoader: 0,
        headerContent: 0,
        messages: 0,
        typingIndicator: 0,
        appendLoader: 0
      )
    }

    init(messageItemCount: Int) {
      self.init(
        prependLoader: 0,
        headerContent: 0,
        messages: messageItemCount,
        typingIndicator: 0,
        appendLoader: 0
      )
    }

    init(
      prependLoader: Int,
      headerContent: Int,
      messages: Int,
      typingIndicator: Int,
      appendLoader: Int
    ) {
      self.prependLoader = max(prependLoader, 0)
      self.headerContent = max(headerContent, 0)
      self.messages = max(messages, 0)
      self.typingIndicator = max(typingIndicator, 0)
      self.appendLoader = max(appendLoader, 0)
    }

    init(_ itemCounts: [Int]) {
      self.init(
        prependLoader: Self.itemCount(for: .prependLoader, in: itemCounts),
        headerContent: Self.itemCount(for: .headerContent, in: itemCounts),
        messages: Self.itemCount(for: .messages, in: itemCounts),
        typingIndicator: Self.itemCount(for: .typingIndicator, in: itemCounts),
        appendLoader: Self.itemCount(for: .appendLoader, in: itemCounts)
      )
    }

    init(validating itemCounts: [Int], expectedTotalItemCount: Int) {
      self.init(itemCounts)
      if totalItemCount != expectedTotalItemCount {
        assertionFailure("Section item counts must match the expected total item count.")
      }
    }

    var count: Int {
      DisplaySection.count
    }

    var totalItemCount: Int {
      prependLoader
        + headerContent
        + messages
        + typingIndicator
        + appendLoader
    }

    func itemCount(in section: DisplaySection) -> Int {
      switch section {
      case .prependLoader:
        prependLoader
      case .headerContent:
        headerContent
      case .messages:
        messages
      case .typingIndicator:
        typingIndicator
      case .appendLoader:
        appendLoader
      }
    }

    func itemCount(in section: Int) -> Int {
      guard let section = DisplaySection(rawValue: section) else { return 0 }
      return itemCount(in: section)
    }

    private static func itemCount(
      for section: DisplaySection,
      in itemCounts: [Int]
    ) -> Int {
      guard itemCounts.indices.contains(section.rawValue) else { return 0 }
      return max(itemCounts[section.rawValue], 0)
    }
  }
}
