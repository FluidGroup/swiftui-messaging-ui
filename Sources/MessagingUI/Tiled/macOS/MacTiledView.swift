#if os(macOS)
import DequeModule
import SwiftUI

extension TiledView {

  struct MacRepresentable: NSViewRepresentable {
    let configuration: TiledView

    func makeNSView(context: Context) -> MacScrollView {
      MacScrollView(configuration: configuration)
    }

    func updateNSView(_ view: MacScrollView, context: Context) {
      view.update(configuration, direction: context.environment.layoutDirection)
    }

    static func dismantleNSView(_ view: MacScrollView, coordinator: ()) {
      view.cancelTasks()
    }
  }

  final class MacScrollView: NSScrollView, NSCollectionViewDataSource {
    typealias Section = TiledCollectionViewLayout.DisplaySection

    private let collection = MacCollectionView()
    private let tiledLayout = TiledCollectionViewLayout()
    private var configuration: TiledView
    private var items: Deque<Item> = []
    private var storage: [Item.ID: CellStateStorage<StateValue>] = [:]
    private var version: UInt = 0
    private var pendingScroll: (edge: TiledScrollPosition.Edge, animated: Bool)?
    private var previousSize: CGSize = .zero
    private var previousGeometry: TiledScrollGeometry?
    private var isPublishingGeometry = false
    private var pendingMeasurements: [IndexPath: CGFloat] = [:]
    private lazy var animator = SpringAnimator(view: self)
    private let prepend = MacEdgeLoader<PrependLoadingView>()
    private let append = MacEdgeLoader<AppendLoadingView>()
    private var typingPhase: TypingIndicatorPhase?
    private var typingTransition: Task<Void, Never>?

    init(configuration: TiledView) {
      self.configuration = configuration
      super.init(frame: .zero)
      automaticallyAdjustsContentInsets = false
      hasVerticalScroller = true
      drawsBackground = false
      collection.backgroundColors = [.clear]
      collection.collectionViewLayout = tiledLayout
      collection.register(MacTiledCell.self, forItemWithIdentifier: MacTiledCell.identifier)
      collection.dataSource = self
      documentView = collection
      NotificationCenter.default.addObserver(
        self, selector: #selector(didLiveScroll),
        name: NSScrollView.didLiveScrollNotification, object: self
      )
    }

    required init?(coder: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    func cancelTasks() {
      animator.stop()
      prepend.cancel()
      append.cancel()
      typingTransition?.cancel()
    }

    func update(_ configuration: TiledView, direction: LayoutDirection) {
      let insets = configuration.additionalContentInset
      let left = direction == .leftToRight ? insets.leading : insets.trailing
      let right = direction == .leftToRight ? insets.trailing : insets.leading
      if tiledLayout.leading != left || tiledLayout.trailing != right {
        tiledLayout.leading = left
        tiledLayout.trailing = right
        tiledLayout.invalidateLayout()
      }
      if configuration.additionalContentInset.bottom != self.configuration.additionalContentInset.bottom && isAtBottom {
        pendingScroll = (.bottom, false)
      }
      self.configuration = configuration
      collection.onTapBackground = configuration.onTapBackground
      prepend.update(configuration.prependLoader)
      append.update(configuration.appendLoader)
      updateTypingPhase()
      applySnapshot()

      let position = configuration.scrollPosition
      if position.version != version, let edge = position.edge {
        version = position.version
        pendingScroll = (edge, position.animated)
      }
      needsLayout = true
    }

    // MARK: - Snapshot updates

    private func applySnapshot() {
      // Measurements refer to the old index paths until the batch is committed.
      if !pendingMeasurements.isEmpty { applyMeasurements() }
      // Finish pending layout before AppKit validates new loader paths against old counts.
      collection.layoutSubtreeIfNeeded()
      // AppKit can defer querying the data source until the first layout.
      // Cache the old counts before changing the metrics that back the data source.
      for section in 0..<collection.numberOfSections {
        _ = collection.numberOfItems(inSection: section)
      }
      let newItems = configuration.items
      var inserted: Set<IndexPath> = []
      var removed: Set<IndexPath> = []
      var updated: Set<Item.ID> = []
      let wasAtBottom = isAtBottom
      let position = configuration.scrollPosition

      if !items.elementsEqual(newItems) {
        let changes = TiledItemChange.make(from: items, to: newItems)
        var prependedCount = 0
        for change in changes {
          switch change {
          case .replace(let values):
            insertMessages(values.count, at: 0, prepend: false, inserted: &inserted)
            pendingScroll = (position.scrollsToBottomOnReplace ? .bottom : .top, false)
          case .prepend(let values):
            prependedCount = values.count
            insertMessages(values.count, at: 0, prepend: true, inserted: &inserted)
          case .append(let values):
            insertMessages(values.count, at: newItems.count - values.count, prepend: false, inserted: &inserted)
            if position.autoScrollsToBottomOnAppend {
              pendingScroll = (.bottom, true)
            }
          case .insert(let index, let values):
            let destination = index + prependedCount
            let path = Section.messages.indexPath(item: destination)
            let y = tiledLayout.metrics.item(at: path)?.yPosition ?? .infinity
            insertMessages(values.count, at: destination, prepend: y <= contentView.bounds.minY, inserted: &inserted)
          case .remove(let ids):
            let deleted = Set(ids)
            for index in items.indices.reversed() where deleted.contains(items[index].id) {
              let path = Section.messages.indexPath(item: index)
              removeMetric(at: path)
              removed.insert(path)
            }
          case .update(let values):
            updated.formUnion(values.map(\.id))
          }
        }
        items = Deque(newItems)
      }

      let accessories: [(Section, Bool)] = [
        (.prependLoader, prepend.isLoading),
        (.headerContent, configuration.headerContent != nil),
        (.typingIndicator, typingPhase != nil),
        (.appendLoader, append.isLoading),
      ]
      for (section, visible) in accessories {
        let path = section.indexPath()
        guard visible != tiledLayout.metrics.contains(path) else { continue }
        if visible {
          tiledLayout.metrics.insert(
            heights: [32], at: path,
            preserving: section.shouldPreserveTrailingPositionsWhenSelfSizing ? .itemsAfterMutation : .itemsBeforeMutation
          )
          inserted.insert(path)
        } else {
          removeMetric(at: path)
          removed.insert(path)
        }
      }

      if !inserted.isEmpty || !removed.isEmpty {
        let changedMessages = inserted.contains { $0.section == Section.messages.rawValue }
          || removed.contains { $0.section == Section.messages.rawValue }
        if wasAtBottom && pendingScroll == nil && !changedMessages {
          pendingScroll = (.bottom, false)
        }
        collection.performBatchUpdates {
          if !removed.isEmpty { collection.deleteItems(at: removed) }
          if !inserted.isEmpty { collection.insertItems(at: inserted) }
        }
        tiledLayout.invalidateLayout()
      }
      for case let cell as MacTiledCell in collection.visibleItems() {
        guard let path = collection.indexPath(for: cell) else { continue }
        if path.section != Section.messages.rawValue || updated.contains(items[path.item].id) {
          configure(cell, at: path)
        }
      }
      needsLayout = true
    }

    private func insertMessages(_ count: Int, at index: Int, prepend: Bool, inserted: inout Set<IndexPath>) {
      let path = Section.messages.indexPath(item: index)
      tiledLayout.metrics.insert(
        heights: Array(repeating: 64, count: count), at: path,
        preserving: prepend ? .itemsAfterMutation : .itemsBeforeMutation
      )
      for item in index..<(index + count) {
        inserted.insert(Section.messages.indexPath(item: item))
      }
    }

    private func removeMetric(at path: IndexPath) {
      guard let metric = tiledLayout.metrics.item(at: path) else { return }
      let above = metric.yPosition + metric.height <= contentView.bounds.minY || path.section < Section.messages.rawValue
      tiledLayout.metrics.remove(at: path, preserving: above ? .itemsAfterMutation : .itemsBeforeMutation)
    }

    // MARK: - Cell hosting

    func numberOfSections(in collectionView: NSCollectionView) -> Int {
      Section.count
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
      tiledLayout.metrics.sectionItemCounts.itemCount(in: section)
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
      let cell = collectionView.makeItem(withIdentifier: MacTiledCell.identifier, for: path) as! MacTiledCell
      configure(cell, at: path)
      return cell
    }

    private func configure(_ cell: MacTiledCell, at path: IndexPath) {
      let measure: @MainActor (CGSize) -> Void = { [weak self, weak cell] size in
        guard let self, let cell, let path = collection.indexPath(for: cell),
              size.width > 0, let metric = tiledLayout.metrics.item(at: path) else { return }
        let height = max(1, ceil(size.height))
        guard pendingMeasurements[path] != height else { return }
        if pendingMeasurements.isEmpty {
          guard metric.height != height else { return }
          DispatchQueue.main.async { [weak self] in self?.applyMeasurements() }
        }
        pendingMeasurements[path] = height
      }
      switch Section(rawValue: path.section) {
      case .messages:
        let item = items[path.item]
        let state = storage[item.id] ?? CellStateStorage(configuration.makeInitialState(item))
        storage[item.id] = state
        cell.configure(id: item.id, content: configuration.cellBuilder(item, nil, state), onSizeChange: measure)
      case .headerContent:
        cell.configure(id: path, content: configuration.headerContent?.content, onSizeChange: measure)
      case .prependLoader:
        cell.configure(id: path, content: configuration.prependLoader?.indicator, onSizeChange: measure)
      case .appendLoader:
        cell.configure(id: path, content: configuration.appendLoader?.indicator, onSizeChange: measure)
      case .typingIndicator:
        let content = configuration.typingIndicator?.content(typingPhase ?? .visible)
        cell.configure(id: path, content: content, onSizeChange: measure)
      case nil:
        preconditionFailure("Unknown display section")
      }
    }

    private func applyMeasurements() {
      let atBottom = isAtBottom
      let top = contentView.bounds.minY
      var changed = false
      for (path, height) in pendingMeasurements.sorted(by: { $0.key < $1.key }) {
        guard let metric = tiledLayout.metrics.item(at: path) else { continue }
        // Grow the transient loader upward. A visible header belongs to the
        // conversation and keeps its top edge just like a visible message.
        let preserveFollowing = path.section == Section.prependLoader.rawValue
          || metric.yPosition + metric.height <= top
        if tiledLayout.metrics.resize(
          at: path, to: height,
          preserving: preserveFollowing ? .itemsAfterMutation : .itemsBeforeMutation
        ) {
          changed = true
        }
      }
      pendingMeasurements.removeAll()
      guard changed else { return }
      if atBottom && pendingScroll == nil { pendingScroll = (.bottom, false) }
      tiledLayout.invalidateLayout()
      needsLayout = true
    }

    // MARK: - Scrolling

    private var insets: NSEdgeInsets {
      let additional = configuration.additionalContentInset
      return tiledLayout.insets(top: additional.top, bottom: additional.bottom)
    }

    private var bottom: CGFloat {
      max(-insets.top, TiledCollectionViewLayout.virtualContentHeight + insets.bottom - contentView.bounds.height)
    }

    private var isAtBottom: Bool {
      contentView.bounds.minY >= bottom - 0.5
    }

    override func layout() {
      let previousBottom = TiledCollectionViewLayout.virtualContentHeight + insets.bottom
      let followBottom = previousSize.height > 0 && contentView.bounds.minY + previousSize.height >= previousBottom - 0.5
      super.layout()
      let size = contentView.bounds.size
      guard size.width > 0, size.height > 0 else { return }
      if tiledLayout.width != size.width {
        tiledLayout.width = size.width
        tiledLayout.invalidateLayout()
      }

      // NSScrollView resets negative clip insets during tiling, including live resize.
      let insetsChanged = !NSEdgeInsetsEqual(contentView.contentInsets, insets)
      if insetsChanged {
        contentView.contentInsets = insets
      }
      let sizeChanged = previousSize != size
      if sizeChanged && followBottom && pendingScroll == nil {
        pendingScroll = (.bottom, false)
      }
      previousSize = size
      if let request = pendingScroll {
        pendingScroll = nil
        scroll(to: request.edge, animated: request.animated)
      } else if insetsChanged || sizeChanged {
        let origin = contentView.constrainBoundsRect(contentView.bounds).origin
        if origin != contentView.bounds.origin {
          contentView.scroll(to: origin)
        }
      }
      reflectScrolledClipView(contentView)
    }

    private func scroll(to edge: TiledScrollPosition.Edge, animated: Bool) {
      animator.stop()
      guard animated, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
        contentView.scroll(to: CGPoint(x: 0, y: edge == .top ? -insets.top : bottom))
        return
      }
      animator.animate(
        from: contentView.bounds.minY,
        targetProvider: { [weak self] in
          guard let self else { return .init(target: 0, shouldStop: true) }
          let y = edge == .top ? -insets.top : bottom
          return .init(target: y, shouldStop: abs(y - contentView.bounds.minY) < 0.5)
        },
        onUpdate: { [weak self] y in
          guard let self else { return }
          contentView.scroll(to: CGPoint(x: 0, y: min(bottom, max(-insets.top, y))))
          reflectScrolledClipView(contentView)
        }
      )
    }

    override func reflectScrolledClipView(_ clip: NSClipView) {
      super.reflectScrolledClipView(clip)
      guard !isPublishingGeometry, configuration.onTiledScrollGeometryChange != nil else { return }
      isPublishingGeometry = true
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        isPublishingGeometry = false
        let geometry = TiledScrollGeometry(
          contentOffset: contentView.bounds.origin,
          contentSize: tiledLayout.collectionViewContentSize,
          visibleSize: contentView.bounds.size,
          contentInset: insets
        )
        guard geometry != previousGeometry else { return }
        previousGeometry = geometry
        configuration.onTiledScrollGeometryChange?(geometry)
      }
    }

    @objc private func didLiveScroll() {
      animator.stop()
      let y = contentView.bounds.minY
      prepend.trigger(distance: y + insets.top) { [weak self] in self?.applySnapshot() }
      append.trigger(distance: bottom - y) { [weak self] in self?.applySnapshot() }
    }

    private func updateTypingPhase() {
      let visible = configuration.typingIndicator?.isVisible == true
      guard visible != (typingPhase == .appearing || typingPhase == .visible) else { return }
      typingTransition?.cancel()
      typingPhase = visible ? .appearing : .dismissing
      typingTransition = Task { [weak self] in
        if !visible { try? await Task.sleep(for: .milliseconds(250)) }
        guard !Task.isCancelled else { return }
        self?.typingPhase = visible ? .visible : nil
        self?.applySnapshot()
      }
    }
  }
}

private final class MacCollectionView: NSCollectionView {
  var onTapBackground: (() -> Void)?

  override func mouseDown(with event: NSEvent) {
    if indexPathForItem(at: convert(event.locationInWindow, from: nil)) == nil {
      onTapBackground?()
    }
    super.mouseDown(with: event)
  }
}

@MainActor
private final class MacEdgeLoader<Indicator: View> {
  private var loader: Loader<Indicator>?
  private var triggered = false
  private var task: Task<Void, Never>?

  var isLoading: Bool {
    loader?.isProcessing ?? (task != nil)
  }

  func update(_ loader: Loader<Indicator>?) {
    if loader == nil { cancel() }
    self.loader = loader
  }

  func cancel() {
    task?.cancel()
    task = nil
    triggered = false
  }

  func trigger(distance: CGFloat, onChange: @escaping @MainActor () -> Void) {
    guard distance <= 100 else {
      triggered = false
      return
    }
    guard let loader, !triggered, !isLoading else { return }
    triggered = true
    switch loader.perform {
    case .sync(let perform):
      perform()
    case .async(let perform):
      task = Task { [weak self] in
        guard !Task.isCancelled else { return }
        await perform()
        guard !Task.isCancelled else { return }
        self?.task = nil
        onChange()
      }
      onChange()
    }
  }
}
#endif
