#if os(macOS)
import SwiftUI

final class MacTiledCell: NSCollectionViewItem {

  static let identifier = NSUserInterfaceItemIdentifier("MessagingUI.TiledCell")

  override func loadView() {
    view = NSView()
  }

  func configure<Content: View, ID: Hashable>(
    id: ID,
    content: Content,
    onSizeChange: @escaping @MainActor (CGSize) -> Void
  ) {
    let root = content
      .frame(maxWidth: .infinity)
      .fixedSize(horizontal: false, vertical: true)
      .onGeometryChange(for: CGSize.self, of: { $0.size }, action: onSizeChange)
      .id(id)
      .frame(maxHeight: .infinity, alignment: .top)
    host(root)
  }

  private func host<Content: View>(_ content: Content) {
    if let hostingView = view.subviews.first as? NSHostingView<Content> {
      hostingView.rootView = content
      return
    }
    let hostingView = NSHostingView(rootView: content)
    hostingView.sizingOptions = []
    hostingView.frame = view.bounds
    hostingView.autoresizingMask = [.width, .height]
    view.subviews = [hostingView]
  }
}
#endif
