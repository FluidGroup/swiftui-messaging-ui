//
//  TiledCollectionViewLayout.swift
//  TiledView
//
//  Created by Hiroshi Kimura on 2025/12/10.
//

#if canImport(UIKit)
import UIKit

// MARK: - TiledCollectionViewLayout

public final class TiledCollectionViewLayout: UICollectionViewLayout {

  // MARK: - Configuration

  /// Closure to query item size using the section-aware collection view identity.
  var itemSizeProviderForIndexPath: ((_ indexPath: IndexPath, _ width: CGFloat) -> CGSize?)?

  /// Closure to query item counts for each visual section in layout order.
  var sectionItemCountsProvider: (() -> [Int])?

  /// Additional content inset to apply on top of the calculated inset.
  /// Use this to add extra space for keyboard, headers, footers, etc.
  public var additionalContentInset: UIEdgeInsets = .zero

  // MARK: - Constants

  private let estimatedHeight: CGFloat = 100

  // MARK: - Private State

  /// On-demand cache for layout attributes (IGListKit-style).
  /// Attributes are created when requested and cached for reuse.
  private var attributesCache: [IndexPath: UICollectionViewLayoutAttributes] = [:]
  private var itemMetrics = ItemMetrics()
  private var lastPreparedBoundsWidth: CGFloat = 0
  /// Metrics from before a batch mutation. UICollectionView can ask for
  /// old-count attributes while our data source already exposes the new items.
  private var batchUpdateMetrics: ItemMetrics?

  /// Tracks whether item heights need recalculation due to width being 0 at initial add time.
  private var needsHeightRecalculation: Bool = false

  /// Structural update to apply from `prepare(forCollectionViewUpdates:)`.
  enum PendingUpdate {
    case insertItems(count: Int, at: IndexPath, preserving: PositionPreservation)
    case removeItems(at: [IndexPath], preserving: PositionPreservation)
  }

  private var pendingUpdate: PendingUpdate?

  /// Edge content that should keep its cell height but not expand the scrollable content bounds.
  var hiddenEdgeContentInset: UIEdgeInsets = .zero {
    didSet {
      guard hiddenEdgeContentInset != oldValue else { return }
      invalidateLayout()
    }
  }

  // MARK: - UICollectionViewLayout Overrides

  public override var collectionViewContentSize: CGSize {
    CGSize(
      width: collectionView?.bounds.width ?? 0,
      height: Self.virtualContentHeight
    )
  }

  public override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
    collectionView?.bounds.size != newBounds.size
  }

  public override func prepare() {
    guard let collectionView else { return }

    let boundsWidth = collectionView.bounds.width

    // Recalculate heights if they were added when width was 0
    if needsHeightRecalculation && boundsWidth > 0 {
      recalculateAllHeights(width: boundsWidth)
      needsHeightRecalculation = false
    }

    // Invalidate cache if width changed
    if lastPreparedBoundsWidth != boundsWidth {
      attributesCache.removeAll(keepingCapacity: true)
      lastPreparedBoundsWidth = boundsWidth
    }

    // Automatically update contentInset
    collectionView.contentInset = calculateContentInset()
  }

  public override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
    var result: [UICollectionViewLayoutAttributes] = []

    let boundsWidth = collectionView?.bounds.width ?? 0

    let metrics = activeItemMetrics()
    for item in metrics.items(intersecting: rect) {
      let height = item.metric.height
      let frame = CGRect(
        x: 0,
        y: item.metric.yPosition,
        width: boundsWidth,
        height: height
      )

      if frame.intersects(rect) {
        let attributes = getOrCreateAttributes(for: item.indexPath, frame: frame)
        result.append(attributes)
      }
    }

    return result
  }

  public override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
    let metrics = activeItemMetrics()

    guard let item = metrics.item(at: indexPath) else { return nil }

    let boundsWidth = collectionView?.bounds.width ?? 0
    let frame = CGRect(
      x: 0,
      y: item.yPosition,
      width: boundsWidth,
      height: item.height
    )

    return getOrCreateAttributes(for: indexPath, frame: frame)
  }

  /// Gets cached attributes or creates new ones (IGListKit-style on-demand caching).
  private func getOrCreateAttributes(for indexPath: IndexPath, frame: CGRect) -> UICollectionViewLayoutAttributes {
    if batchUpdateMetrics != nil {
      let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
      attributes.frame = frame
      return attributes
    }

    if let cached = attributesCache[indexPath] {
      // Update frame in case position changed
      cached.frame = frame
      return cached
    }

    let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
    attributes.frame = frame
    attributesCache[indexPath] = attributes
    return attributes
  }

  // MARK: - Self-Sizing Support

  public override func shouldInvalidateLayout(
    forPreferredLayoutAttributes preferredAttributes: UICollectionViewLayoutAttributes,
    withOriginalAttributes originalAttributes: UICollectionViewLayoutAttributes
  ) -> Bool {
    guard !shouldSuppressSelfSizingInvalidationDuringBatchUpdates else { return false }
    return preferredAttributes.frame.size.height != originalAttributes.frame.size.height
  }

  /// Returns whether preferred-size invalidation should be blocked while UIKit
  /// is resolving a collection-view batch update.
  private var shouldSuppressSelfSizingInvalidationDuringBatchUpdates: Bool {
    guard batchUpdateMetrics != nil else { return false }

    // UIKit can ask visible cells from both pre-update and post-update
    // snapshots for preferred sizes while a batch update is resolving on
    // affected OS versions. Starting another self-sizing invalidation in that
    // window can recurse through visible-cell updates before either snapshot
    // settles. iOS 26 and newer keep the default self-sizing behavior.
    if #available(iOS 26.0, *) {
      return false
    } else {
      return true
    }
  }

  public override func invalidationContext(
    forPreferredLayoutAttributes preferredAttributes: UICollectionViewLayoutAttributes,
    withOriginalAttributes originalAttributes: UICollectionViewLayoutAttributes
  ) -> UICollectionViewLayoutInvalidationContext {
    let context = super.invalidationContext(
      forPreferredLayoutAttributes: preferredAttributes,
      withOriginalAttributes: originalAttributes
    )

    let newHeight = preferredAttributes.frame.size.height

    if preferredAttributes.representedElementCategory == .cell {
      updateItemHeightForSelfSizing(at: preferredAttributes.indexPath, newHeight: newHeight)
    }

    return context
  }

  // MARK: - Batch Update Hooks

  func enqueuePendingUpdate(_ update: PendingUpdate) {
    assert(pendingUpdate == nil, "TiledCollectionViewLayout only supports one pending structural update per batch.")
    pendingUpdate = update
  }

  public override func prepare(forCollectionViewUpdates updateItems: [UICollectionViewUpdateItem]) {
    super.prepare(forCollectionViewUpdates: updateItems)

    guard let update = pendingUpdate else { return }
    pendingUpdate = nil

    applyPendingUpdate(update)

    if let collectionView {
      collectionView.contentInset = calculateContentInset(using: currentItemMetrics())
    }
  }

  public override func finalizeCollectionViewUpdates() {
    super.finalizeCollectionViewUpdates()
    pendingUpdate = nil
  }

  // MARK: - Item Management

  func resetItemMetrics(expectedItemCount: Int) {
    let width = collectionView?.bounds.width ?? 0

    if width == 0 {
      needsHeightRecalculation = true
    }

    let sectionItemCounts = currentSectionItemCounts(expectedItemCount: expectedItemCount)
    var sections = ItemMetricSections()
    var currentY = Self.anchorY

    for section in DisplaySection.allCases {
      var sectionItems: [ItemMetric] = []
      for item in 0..<sectionItemCounts.itemCount(in: section) {
        let indexPath = section.indexPath(item: item)
        let height = itemSize(at: indexPath, width: width)?.height ?? estimatedHeight
        sectionItems.append(ItemMetric(yPosition: currentY, height: height))
        currentY += height
      }
      sections.setItems(sectionItems, in: section)
    }

    replaceItemMetrics(sections)
    logCapacity(operation: "resetItemMetrics")
  }

  public func clear() {
    itemMetrics.removeAll()
    invalidateAttributesCache()
  }

  func beginBatchUpdates() {
    assert(batchUpdateMetrics == nil, "TiledCollectionViewLayout is already in a batch update.")
    batchUpdateMetrics = currentItemMetrics()
  }

  func endBatchUpdates() {
    assert(batchUpdateMetrics != nil, "TiledCollectionViewLayout is not in a batch update.")
    batchUpdateMetrics = nil
    invalidateLayout()
  }

  /// Invalidates the attributes cache. Call when IndexPaths change.
  private func invalidateAttributesCache() {
    attributesCache.removeAll(keepingCapacity: true)
  }

  private func replaceItemMetrics(_ sections: ItemMetricSections) {
    itemMetrics.replaceSections(sections)
    invalidateAttributesCache()
  }

  func updateItemHeight(at indexPath: IndexPath, newHeight: CGFloat) {
    if itemMetrics.resize(at: indexPath, to: newHeight, preserving: .itemsBeforeMutation) {
      invalidateAttributesCache()
    }
  }

  func updateItemHeightKeepingTrailingPositions(at indexPath: IndexPath, newHeight: CGFloat) {
    if itemMetrics.resize(at: indexPath, to: newHeight, preserving: .itemsAfterMutation) {
      invalidateAttributesCache()
    }
  }

  private func updateItemHeightForSelfSizing(at indexPath: IndexPath, newHeight: CGFloat) {
    guard currentItemMetrics().contains(indexPath) else { return }
    guard let section = DisplaySection(rawValue: indexPath.section) else { return }

    if section.shouldPreserveTrailingPositionsWhenSelfSizing {
      updateItemHeightKeepingTrailingPositions(at: indexPath, newHeight: newHeight)
    } else {
      updateItemHeight(at: indexPath, newHeight: newHeight)
    }
  }

  // MARK: - Private Helpers

  /// Recalculates all item heights and Y positions when width becomes available.
  private func recalculateAllHeights(width: CGFloat) {
    guard !itemMetrics.isEmpty else { return }

    var currentY = Self.anchorY
    var sections = ItemMetricSections()

    for section in DisplaySection.allCases {
      var sectionItems: [ItemMetric] = []
      for item in 0..<itemMetrics.sectionItemCounts.itemCount(in: section) {
        let indexPath = section.indexPath(item: item)
        let height = itemSize(at: indexPath, width: width)?.height ?? estimatedHeight
        sectionItems.append(ItemMetric(yPosition: currentY, height: height))
        currentY += height
      }
      sections.setItems(sectionItems, in: section)
    }

    replaceItemMetrics(sections)
  }

  private func insertedItemHeights(
    count: Int,
    startingAt indexPath: IndexPath,
    width: CGFloat
  ) -> [CGFloat] {
    (0..<count).map { offset in
      let insertedIndexPath = IndexPath(
        item: indexPath.item + offset,
        section: indexPath.section
      )
      return itemSize(at: insertedIndexPath, width: width)?.height ?? estimatedHeight
    }
  }

  private func itemSize(at indexPath: IndexPath, width: CGFloat) -> CGSize? {
    itemSizeProviderForIndexPath?(indexPath, width)
  }

  private func currentItemMetrics() -> ItemMetrics {
    itemMetrics
  }

  private func activeItemMetrics() -> ItemMetrics {
    let currentMetrics = currentItemMetrics()

    guard let batchUpdateMetrics,
          let collectionView,
          collectionView.numberOfSections > 0 else {
      return currentMetrics
    }

    if observedSectionItemCounts(in: collectionView) == batchUpdateMetrics.sectionItemCounts {
      return batchUpdateMetrics
    } else {
      return currentMetrics
    }
  }

  private func currentSectionItemCounts(expectedItemCount: Int? = nil) -> SectionItemCounts {
    let expectedItemCount = expectedItemCount ?? itemMetrics.count
    guard let counts = sectionItemCountsProvider?() else {
      return SectionItemCounts(messageItemCount: expectedItemCount)
    }
    return SectionItemCounts(validating: counts, expectedTotalItemCount: expectedItemCount)
  }

  private func observedSectionItemCounts(in collectionView: UICollectionView) -> SectionItemCounts {
    guard collectionView.numberOfSections > 0 else {
      return SectionItemCounts()
    }
    let itemCounts = (0..<collectionView.numberOfSections).map { section in
      collectionView.numberOfItems(inSection: section)
    }
    return SectionItemCounts(itemCounts)
  }

  private func applyPendingUpdate(_ update: PendingUpdate) {
    let counts: SectionItemCounts
    switch update {
    case .insertItems(let count, let indexPath, let preservation):
      guard count > 0 else { return }
      counts = targetSectionItemCountsAfterMutation(expectedItemCount: itemMetrics.count + count)
      let width = collectionView?.bounds.width ?? 0
      if width == 0 {
        needsHeightRecalculation = true
      }
      let heights = insertedItemHeights(count: count, startingAt: indexPath, width: width)
      itemMetrics.insert(heights: heights, at: indexPath, preserving: preservation)
      if preservation == .itemsAfterMutation {
        logCapacity(operation: "insertItemsBeforeKeepingTrailingPositions")
      }

    case .removeItems(let indexPaths, let preservation):
      guard !indexPaths.isEmpty else { return }
      counts = targetSectionItemCountsAfterMutation(expectedItemCount: itemMetrics.count - indexPaths.count)
      for indexPath in indexPaths.sortedInDescendingDisplayOrder() {
        itemMetrics.remove(at: indexPath, preserving: preservation)
      }
    }
    itemMetrics.assertItemCounts(match: counts)
    invalidateAttributesCache()
  }

  private func targetSectionItemCountsAfterMutation(expectedItemCount: Int) -> SectionItemCounts {
    if let collectionView, collectionView.numberOfSections > 0 {
      let observedSectionItemCounts = observedSectionItemCounts(in: collectionView)
      if observedSectionItemCounts.totalItemCount == expectedItemCount {
        return observedSectionItemCounts
      }
    }

    return currentSectionItemCounts(expectedItemCount: expectedItemCount)
  }

  private func contentBounds(in metrics: ItemMetrics) -> (top: CGFloat, bottom: CGFloat)? {
    guard let firstItem = metrics.firstItem,
          let lastItem = metrics.lastItem else { return nil }
    return (firstItem.yPosition, lastItem.yPosition + lastItem.height)
  }

  private func logCapacity(operation: String) {
    guard let bounds = contentBounds(in: currentItemMetrics()) else { return }

    let topPercent = (bounds.top / Self.anchorY) * 100
    let bottomPercent = ((Self.virtualContentHeight - bounds.bottom) / (Self.virtualContentHeight - Self.anchorY)) * 100

    Log.layout.debug("\(operation): top=\(topPercent, format: .fixed(precision: 1))%, bottom=\(bottomPercent, format: .fixed(precision: 1))%")
  }

  // MARK: - Debug Info

  /// Debug information about remaining scroll capacity.
  public struct DebugCapacityInfo {
    /// Remaining scroll space above the first item (in points).
    public let topCapacity: CGFloat
    /// Remaining scroll space below the last item (in points).
    public let bottomCapacity: CGFloat
    /// Total virtual content height.
    public let virtualHeight: CGFloat
    /// Anchor Y position (center point).
    public let anchorY: CGFloat
  }

  /// Returns debug information about remaining scroll capacity.
  /// Useful for monitoring how much virtual space remains for prepend/append operations.
  public var debugCapacityInfo: DebugCapacityInfo? {
    guard let bounds = contentBounds(in: currentItemMetrics()) else { return nil }
    return DebugCapacityInfo(
      topCapacity: bounds.top,
      bottomCapacity: Self.virtualContentHeight - bounds.bottom,
      virtualHeight: Self.virtualContentHeight,
      anchorY: Self.anchorY
    )
  }

  private func calculateContentInset(using metrics: ItemMetrics? = nil) -> UIEdgeInsets {
    let metrics = metrics ?? activeItemMetrics()

    guard let bounds = contentBounds(in: metrics) else {
      // Empty list: treat Self.anchorY as bottom position to appear "at bottom"
      let topInset = Self.anchorY + hiddenEdgeContentInset.top
      let bottomInset = Self.virtualContentHeight - (Self.anchorY - hiddenEdgeContentInset.bottom)
      return UIEdgeInsets(
        top: -topInset + additionalContentInset.top,
        left: additionalContentInset.left,
        bottom: -bottomInset + additionalContentInset.bottom,
        right: additionalContentInset.right
      )
    }

    let topInset = bounds.top + hiddenEdgeContentInset.top
    let bottomInset = Self.virtualContentHeight - (bounds.bottom - hiddenEdgeContentInset.bottom)

    return UIEdgeInsets(
      top: -topInset + additionalContentInset.top,
      left: additionalContentInset.left,
      bottom: -bottomInset + additionalContentInset.bottom,
      right: additionalContentInset.right
    )
  }
}

private extension Array where Element == IndexPath {
  func sortedInDescendingDisplayOrder() -> [IndexPath] {
    sorted { lhs, rhs in
      if lhs.section == rhs.section {
        return lhs.item > rhs.item
      } else {
        return lhs.section > rhs.section
      }
    }
  }
}
#endif
