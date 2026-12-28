#if os(macOS)
import SwiftUI
import Testing
@testable import MessagingUI

@MainActor
struct MacTiledViewTests {

  struct Message: Identifiable, Equatable {
    let id: Int
    var extraHeight: CGFloat = 0
  }

  struct Bubble: TiledCellContent {
    let item: Message

    func body(context: CellContext<Void>) -> some View {
      Text(String(repeating: "A line of text. ", count: 7))
        .padding(.bottom, item.extraHeight + CGFloat(abs(item.id % 4) * 10))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  @Test
  func preservesVisibleMessageAndBottomAcrossChanges() async throws {
    _ = NSApplication.shared
    let window = NSWindow(
      contentRect: CGRect(x: -5000, y: 0, width: 480, height: 360),
      styleMask: .borderless, backing: .buffered, defer: false
    )
    defer { window.orderOut(nil) }

    var messages = (0..<50).map { Message(id: $0) }
    var position = TiledScrollPosition(scrollsToBottomOnReplace: true)
    var initializations = 0
    func view() -> some View {
      TiledView(items: messages, scrollPosition: .constant(position), makeInitialState: { item in
        if item.id == 49 { initializations += 1 }
      }) { Bubble(item: $0) }
    }
    let host = NSHostingView(rootView: view())
    window.contentView = host
    window.orderFront(nil)

    func settle() async throws {
      for _ in 0..<6 {
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(25))
      }
    }
    try await settle()
    func findScrollView(_ view: NSView) -> NSScrollView? {
      if let scroll = view as? NSScrollView { return scroll }
      return view.subviews.lazy.compactMap(findScrollView).first
    }
    let scroll = try #require(findScrollView(host))
    let collection = try #require(scroll.documentView as? NSCollectionView)
    let clip = scroll.contentView
    let layout = try #require(collection.collectionViewLayout as? TiledCollectionViewLayout)
    func frame(_ id: Int) throws -> CGRect {
      let index = try #require(messages.firstIndex { $0.id == id })
      let path = TiledCollectionViewLayout.DisplaySection.messages.indexPath(item: index)
      return try #require(layout.layoutAttributesForItem(at: path)?.frame)
    }
    #expect(try frame(49).maxY == clip.bounds.maxY)
    #expect(try frame(49).height != frame(48).height)

    clip.scroll(to: CGPoint(x: 0, y: try frame(20).minY + 5))
    try await settle()
    #expect(try frame(20).minY == clip.bounds.minY - 5)
    messages.insert(contentsOf: (-10..<0).map { Message(id: $0) }, at: 0)
    host.rootView = view()
    try await settle()
    #expect(try frame(20).minY == clip.bounds.minY - 5)
    messages.remove(at: 4)
    messages.insert(Message(id: 101), at: 12)
    messages.insert(Message(id: -11), at: 0)
    messages.append(Message(id: 50))
    host.rootView = view()
    try await settle()
    #expect(try frame(20).minY == clip.bounds.minY - 5)
    let originalHeight = try frame(21).height
    window.setContentSize(CGSize(width: 240, height: 400))
    try await settle()
    #expect(try frame(20).minY == clip.bounds.minY - 5)
    #expect(try frame(21).height > originalHeight)
    #expect(clip.contentInsets.top < 0)
    #expect(try frame(21).maxY == frame(22).minY)

    messages.removeLast()
    position.scrollTo(edge: .bottom, animated: false)
    host.rootView = view()
    try await settle()
    #expect(try frame(49).maxY == clip.bounds.maxY)
    let oldHeight = try frame(49).height
    messages[messages.count - 1].extraHeight = 120
    host.rootView = view()
    try await settle()
    #expect(try frame(49).height == oldHeight + 120)
    #expect(try frame(49).maxY == clip.bounds.maxY)
    window.setContentSize(CGSize(width: 460, height: 510))
    try await settle()
    #expect(try frame(49).maxY == clip.bounds.maxY)

    position.scrollTo(edge: .top, animated: false)
    host.rootView = view()
    try await settle()
    #expect(try frame(-11).minY == clip.bounds.minY)
    messages.removeAll()
    host.rootView = view()
    try await settle()
    #expect(collection.visibleItems().isEmpty)
    messages = [Message(id: 49)]
    host.rootView = view()
    try await settle()
    #expect(try frame(49).minY == clip.bounds.minY)
    #expect(initializations == 1)
  }

  @Test
  func resizingPartiallyVisibleLoaderPreservesMessages() async throws {
    _ = NSApplication.shared
    let configuration = { (height: CGFloat) in
      TiledView(
        items: (0..<50).map { Message(id: $0) },
        scrollPosition: .constant(TiledScrollPosition())
      ) { Bubble(item: $0) }
      .prependLoader(.loader(perform: {}, isProcessing: true) {
        Color.clear.frame(height: height)
      })
    }
    let initial = configuration(32)
    let scroll = TiledView.MacScrollView(configuration: initial)
    let window = NSWindow(
      contentRect: CGRect(x: -5000, y: 0, width: 480, height: 340),
      styleMask: .borderless, backing: .buffered, defer: false
    )
    defer { window.orderOut(nil) }
    window.contentView = scroll
    scroll.update(initial, direction: .leftToRight)
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(100))
    let collection = try #require(scroll.documentView as? NSCollectionView)
    let layout = try #require(collection.collectionViewLayout)
    func frame(_ section: TiledCollectionViewLayout.DisplaySection) throws -> CGRect {
      try #require(layout.layoutAttributesForItem(at: section.indexPath())?.frame)
    }
    let clip = scroll.contentView
    clip.scroll(to: CGPoint(x: 0, y: try frame(.prependLoader).midY))
    let originalY = try frame(.messages).minY
    #expect(originalY - clip.bounds.minY == 16)
    scroll.update(configuration(80), direction: .leftToRight)
    try await Task.sleep(for: .milliseconds(100))
    #expect(try frame(.prependLoader).height == 80)
    #expect(try frame(.messages).minY == originalY)
    #expect(try frame(.messages).minY - clip.bounds.minY == 16)
  }

  @Test(arguments: [0, 50])
  func loadsOnlyInResponseToUserScrolling(initialCount: Int) async throws {
    _ = NSApplication.shared
    var prependCount = 0
    var appendCount = 0
    let configuration = { (count: Int) in
      TiledView(
        items: (0..<count).map { Message(id: $0) },
        scrollPosition: .constant(TiledScrollPosition())
      ) { Bubble(item: $0) }
      .headerContent(.header { Text("Start").frame(height: 80) })
      .prependLoader(.loader(perform: {
        prependCount += 1
      }) { ProgressView() })
      .appendLoader(.loader(perform: {
        appendCount += 1
      }, isProcessing: false) { ProgressView() })
    }

    let initial = configuration(initialCount)
    let scroll = TiledView.MacScrollView(configuration: initial)
    let window = NSWindow(
      contentRect: CGRect(x: -5000, y: 0, width: 480, height: 340),
      styleMask: .borderless, backing: .buffered, defer: false
    )
    defer { window.orderOut(nil) }
    window.contentView = scroll
    scroll.update(initial, direction: .leftToRight)
    scroll.update(configuration(50), direction: .leftToRight)
    window.orderFront(nil)
    scroll.layoutSubtreeIfNeeded()
    let clip = scroll.contentView
    let collection = try #require(scroll.documentView as? NSCollectionView)
    let messageSection = TiledCollectionViewLayout.DisplaySection.messages.rawValue
    #expect(collection.numberOfItems(inSection: messageSection) == 50)
    let layout = try #require(collection.collectionViewLayout)
    let header = TiledCollectionViewLayout.DisplaySection.headerContent.indexPath()
    for _ in 0..<50 {
      if layout.layoutAttributesForItem(at: header)?.frame.height == 80 { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    let headerFrame = try #require(layout.layoutAttributesForItem(at: header)?.frame)
    #expect(headerFrame.height == 80)
    #expect(headerFrame.minY == clip.bounds.minY)
    #expect(prependCount == 0)
    #expect(appendCount == 0)
    func postScroll() {
      NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
    }
    postScroll()
    postScroll()
    for _ in 0..<20 where prependCount == 0 {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(prependCount == 1)
    #expect(appendCount == 0)
    scroll.layoutSubtreeIfNeeded()
    let end = collection.frame.height + clip.contentInsets.bottom - clip.bounds.height
    clip.scroll(to: CGPoint(x: 0, y: end))
    #expect(appendCount == 0)
    postScroll()
    postScroll()
    #expect(appendCount == 1)
    scroll.cancelTasks()
  }
}
#endif
