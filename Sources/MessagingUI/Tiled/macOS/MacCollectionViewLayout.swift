#if os(macOS)
import AppKit

final class TiledCollectionViewLayout: NSCollectionViewLayout {

  var metrics = ItemMetrics()
  var width: CGFloat = 0
  var leading: CGFloat = 0
  var trailing: CGFloat = 0

  override var collectionViewContentSize: NSSize {
    NSSize(width: width, height: Self.virtualContentHeight)
  }

  override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
    metrics.items(intersecting: rect).map { attributes(at: $0.indexPath, metric: $0.metric) }
  }

  override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
    metrics.item(at: indexPath).map { attributes(at: indexPath, metric: $0) }
  }

  private func attributes(at indexPath: IndexPath, metric: ItemMetric) -> NSCollectionViewLayoutAttributes {
    let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
    attributes.frame = NSRect(
      x: leading,
      y: metric.yPosition,
      width: max(0, width - leading - trailing),
      height: metric.height
    )
    return attributes
  }

  func insets(top: CGFloat, bottom: CGFloat) -> NSEdgeInsets {
    let start = metrics.firstItem?.yPosition ?? Self.anchorY
    let end = metrics.lastItem.map { $0.yPosition + $0.height } ?? Self.anchorY
    return NSEdgeInsets(top: top - start, left: 0, bottom: bottom + end - Self.virtualContentHeight, right: 0)
  }
}
#endif
