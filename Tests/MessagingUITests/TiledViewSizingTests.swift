import SwiftUI
import Testing
import UIKit
@testable import MessagingUI

@MainActor
struct TiledViewSizingTests {

  private struct Item: Identifiable, Equatable {
    let id: Int
  }

  private struct Content: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
      Color.clear.frame(height: dynamicTypeSize.isAccessibilitySize ? 80 : 40)
    }
  }

  @Test
  func sizingUsesLocalDynamicTypeForMessagesAndAccessories() throws {
    let view = TiledUIView<Item, Content, Content, Content, Content, Content, Void>(
      makeInitialState: { _ in () },
      cellBuilder: { _, _, _ in Content() }
    )
    let window = UIWindow()
    view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
    window.addSubview(view)
    view.layoutIfNeeded()
    view.setLoaders(
      prepend: .loader(perform: {}, isProcessing: false) { Content() },
      append: .loader(perform: {}, isProcessing: false) { Content() }
    )
    view.setHeaderContent(.header { Content() })
    view.setTypingIndicator(.indicator(isVisible: true) { Content() })
    view.applyItems([Item(id: 0)])

    let collectionView = try #require(view.subviews.compactMap { $0 as? UICollectionView }.first)
    let layout = try #require(collectionView.collectionViewLayout as? TiledCollectionViewLayout)
    let measure = try #require(layout.itemSizeProviderForIndexPath)
    for category in [UIContentSizeCategory.accessibilityLarge, .large] {
      view.traitOverrides.preferredContentSizeCategory = category
      window.layoutIfNeeded()
      for section in TiledCollectionViewLayout.DisplaySection.allCases {
        let size = try #require(measure(section.indexPath(), view.bounds.width))
        #expect(size.height == (category.isAccessibilityCategory ? 80 : 40), "\(section)")
      }
    }
  }
}
