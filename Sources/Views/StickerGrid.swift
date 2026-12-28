import AppKit
import SwiftUI

/// A single layout defines both the recycled cells and the region used by a drag.
/// Rectangles in the gutter don't select the adjacent cells.
struct GridGeometry: Equatable {
  let count: Int
  let columns: Int
  let width: CGFloat
  let edge: CGFloat
  let leading: CGFloat
  let margin: CGFloat = 18
  let gap: CGFloat = 14
  let caption: CGFloat = 24
  let rowGap: CGFloat = 14
  var stride: CGFloat { edge + gap }
  var rowHeight: CGFloat { edge + caption + rowGap }
  var height: CGFloat { 2 * margin + CGFloat((count + columns - 1) / columns) * rowHeight - rowGap }
  init(width: CGFloat, preferred: CGFloat, count: Int) {
    self.width = max(1, width)
    self.count = count
    let usable = max(1, width - 2 * margin)
    let cols = max(1, Int((usable + gap) / (max(72, preferred) + gap)))
    columns = cols
    let tile = max(1, min(preferred + 54, floor((usable + gap) / CGFloat(cols) - gap)))
    edge = tile
    leading = max(0, floor((width - CGFloat(cols) * (tile + gap) + gap) / 2))
  }
  func frame(_ index: Int) -> CGRect {
    CGRect(
      x: leading + CGFloat(index % columns) * stride,
      y: margin + CGFloat(index / columns) * rowHeight, width: edge, height: edge + caption)
  }
  func item(at p: CGPoint) -> Int? {
    guard p.x >= leading, p.y >= margin else { return nil }
    let column = Int((p.x - leading) / stride)
    let index = Int((p.y - margin) / rowHeight) * columns + column
    return column < columns && index < count && frame(index).contains(p) ? index : nil
  }
  func hits(_ area: CGRect) -> IndexSet {
    guard count > 0 else { return [] }
    let rect = area.standardized.intersection(CGRect(x: 0, y: 0, width: width, height: height))
    guard !rect.isNull, rect.width > 0, rect.height > 0 else { return [] }
    let startRow = max(0, Int(floor((rect.minY - margin - edge - caption) / rowHeight)) + 1)
    let lastRow = min((count - 1) / columns, Int(ceil((rect.maxY - margin) / rowHeight)) - 1)
    let start = max(0, Int(floor((rect.minX - leading - edge) / stride)) + 1)
    let end = min(columns, Int(ceil((rect.maxX - leading) / stride)))
    guard lastRow >= startRow, start < end else { return [] }
    if start == 0 && end == columns {
      return IndexSet(integersIn: startRow * columns..<min(count, (lastRow + 1) * columns))
    }
    var set = IndexSet()
    for row in startRow...lastRow {
      let first = row * columns + start
      if first < count { set.insert(integersIn: first..<min(count, row * columns + end)) }
    }
    return set
  }

  static func result(hits: IndexSet, previous: IndexSet, flags: NSEvent.ModifierFlags) -> IndexSet {
    if flags.contains(.command) { return previous.symmetricDifference(hits) }
    if flags.contains(.shift) { return previous.union(hits) }
    return hits
  }
}

@MainActor private final class GridLayout: NSCollectionViewLayout {
  var geometry = GridGeometry(width: 1, preferred: 128, count: 0)
  var minimumHeight: CGFloat = 0
  override var collectionViewContentSize: NSSize {
    NSSize(width: geometry.width, height: max(geometry.height, minimumHeight))
  }
  override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
    geometry.hits(rect).compactMap { layoutAttributesForItem(at: IndexPath(item: $0, section: 0)) }
  }
  override func layoutAttributesForItem(at indexPath: IndexPath)
    -> NSCollectionViewLayoutAttributes?
  {
    guard indexPath.section == 0, indexPath.item < geometry.count else { return nil }
    let a = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
    a.frame = geometry.frame(indexPath.item)
    return a
  }
}

struct TileStyle: Equatable {
  var contrast = false
  var markSelection = false
}

@MainActor private final class GridCell: NSCollectionViewItem {
  static let reuse = NSUserInterfaceItemIdentifier("StickerBridgeGridItem")
  private var host: NSHostingView<AssetTile>?
  private var last: Asset?
  private var marked = false
  private var multiple = false
  private var style = TileStyle()
  override func loadView() { view = NSView() }
  override func prepareForReuse() {
    super.prepareForReuse()
    last = nil
  }
  func configure(
    _ asset: Asset, chosen: Bool, multi: Bool, style: TileStyle, select: @escaping () -> Void
  ) {
    guard last != asset || chosen != marked || multiple != multi || self.style != style else {
      return
    }
    self.style = style
    last = asset
    marked = chosen
    multiple = multi
    let tile = AssetTile(item: asset, chosen: chosen, multi: multi, style: style, select: select)
    if let host {
      host.rootView = tile
    } else {
      let host = NSHostingView(rootView: tile)
      host.sizingOptions = []
      host.frame = view.bounds
      host.autoresizingMask = [.width, .height]
      view.addSubview(host)
      self.host = host
    }
    view.toolTip =
      "\(asset.title) · \(asset.groupName) · \(asset.quality.title) · \(asset.format.dimensions) · \(asset.format.ext.uppercased())"
  }
}

private final class SelectionBox: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func draw(_ dirtyRect: NSRect) {
    let accent = NSColor.controlAccentColor
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    let thick = reduced || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    if !reduced {
      accent.withAlphaComponent(0.14).setFill()
      bounds.fill()
    }
    accent.setStroke()
    let inset: CGFloat = thick ? 1.5 : 0.75
    let path = NSBezierPath(rect: bounds.insetBy(dx: inset, dy: inset))
    path.lineWidth = inset * 2
    path.stroke()
  }
}

@MainActor final class StickerCollection: NSCollectionView, NSCollectionViewDataSource {
  weak var library: Library?
  private let layoutGrid = GridLayout()
  private var revision: UInt64?
  private(set) var tileStyle = TileStyle()
  private var lastSelection = IndexSet()
  private var lastID: String?
  private var lastDestination: Destination?
  private struct Scope: Equatable {
    let byName: Bool
    let pack, query: String
    let media: MediaFilter
    let hidePreviews: Bool
  }
  private var lastScope: Scope?
  private var assets = [Asset]()
  private var keyboardIndex: Int?
  private var preferred: CGFloat = 128
  var geometry: GridGeometry { layoutGrid.geometry }
  private struct Gesture {
    let point: NSPoint
    let item: Int?
    let modifiers: NSEvent.ModifierFlags
    let previous: IndexSet
    let anchor: Int?
    var dragged = false
  }
  private var gesture: Gesture?
  private var pointOnScreen: NSPoint = .zero
  private var autoscrollTimer: Timer?
  private let box = SelectionBox()
  override var acceptsFirstResponder: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard super.hitTest(point) != nil else { return nil }
    return self
  }
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    collectionViewLayout = layoutGrid
    backgroundColors = [.clear]
    isSelectable = true
    allowsMultipleSelection = true
    allowsEmptySelection = true
    register(GridCell.self, forItemWithIdentifier: GridCell.reuse)
    dataSource = self
    setAccessibilityLabel(L("表情网格"))
    unregisterDraggedTypes()
  }
  required init?(coder: NSCoder) { fatalError("StickerCollection requires a layout") }
  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil { stop() }
    super.viewWillMove(toWindow: newWindow)
  }
  func sync(_ model: Library, style: TileStyle) {
    let styleChanged = tileStyle != style
    tileStyle = style
    library = model
    let changed = revision != model.gridRevision
    let zoom = preferred != model.tileWidth
    if changed || zoom || model.busy {
      stop()
      preferred = model.tileWidth
    }
    if changed {
      let first = model.visible.first?.id
      let reset = lastID != first || lastDestination != model.current
      let scope = Scope(
        byName: model.byName, pack: model.pack, query: model.query, media: model.media,
        hidePreviews: model.hidePreviews)
      let refocus = scope != lastScope || lastDestination != model.current
      lastScope = scope
      lastDestination = model.current
      lastID = first
      revision = model.gridRevision
      assets = model.visible
      keyboardIndex = model.anchor
      resize()
      reloadData()
      if reset { scroll(.zero) }
      // A sort or filter can move the item being inspected far from its old row.
      // Don't steal the scroll position when a better copy arrives in the background.
      if refocus, model.selectionIndexes.count == 1, let index = model.selectionIndexes.first,
        assets.indices.contains(index)
      {
        scrollToVisible(geometry.frame(index).insetBy(dx: 0, dy: -6))
      }
    } else if zoom {
      resize(keepingTop: true)
    }
    if changed || styleChanged || lastSelection != model.selectionIndexes {
      lastSelection = model.selectionIndexes
      if lastSelection.isEmpty {
        keyboardIndex = nil
      } else if lastSelection.count == 1 {
        keyboardIndex = lastSelection.first
      }
      for case let cell as GridCell in visibleItems() {
        if let index = indexPath(for: cell)?.item { configure(cell, index: index) }
      }
    }
  }
  func resize(keepingTop: Bool = false) {
    guard let clip = enclosingScrollView?.contentView, clip.bounds.width > 1 else { return }
    let updated = GridGeometry(width: clip.bounds.width, preferred: preferred, count: assets.count)
    guard geometry != updated || clip.bounds.height != layoutGrid.minimumHeight else { return }
    let top = max(0, Int(clip.bounds.minY / geometry.rowHeight)) * geometry.columns
    let keep = keepingTop && top > 0 && top < assets.count
    // If a single selection was visible, keep it in sight as columns
    // reflow. An offscreen selection must not interrupt deliberate scrolling.
    let focus = lastSelection.count == 1 ? lastSelection.first : nil
    let oldViewport = CGRect(
      origin: clip.bounds.origin,
      size: CGSize(width: geometry.width, height: layoutGrid.minimumHeight))
    let keepFocus =
      keepingTop && gesture == nil
      && focus.map {
        $0 < min(geometry.count, assets.count) && oldViewport.intersects(geometry.frame($0))
      } == true
    layoutGrid.geometry = updated
    layoutGrid.minimumHeight = clip.bounds.height
    layoutGrid.invalidateLayout()
    if frame.size != layoutGrid.collectionViewContentSize {
      setFrameSize(layoutGrid.collectionViewContentSize)
    }
    if keepFocus, let focus {
      scrollToVisible(updated.frame(focus).insetBy(dx: 0, dy: -6))
    } else if keep {
      scroll(NSPoint(x: 0, y: max(0, updated.frame(top).minY - updated.margin)))
    }
  }
  private func configure(_ cell: GridCell, index: Int) {
    guard assets.indices.contains(index), let library else { return }
    let asset = assets[index]
    cell.configure(
      asset, chosen: library.selectionIndexes.contains(index), multi: library.chosen.count > 1,
      style: tileStyle
    ) { [weak library] in
      guard let library, !library.busy else { return }
      library.select(asset, modifiers: NSEvent.modifierFlags)
    }
  }
  func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int)
    -> Int
  {
    assets.count
  }
  func collectionView(
    _ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath
  )
    -> NSCollectionViewItem
  {
    let item = makeItem(withIdentifier: GridCell.reuse, for: path)
    if let cell = item as? GridCell { configure(cell, index: path.item) }
    return item
  }

  override func mouseDown(with event: NSEvent) {
    stop()
    guard let library, !library.busy, revision == library.gridRevision else { return }
    window?.makeFirstResponder(self)
    let point = convert(event.locationInWindow, from: nil)
    gesture = Gesture(
      point: point, item: geometry.item(at: point), modifiers: event.modifierFlags,
      previous: library.selectionIndexes, anchor: library.anchor)
  }
  override func mouseDragged(with event: NSEvent) {
    guard let library, !library.busy, revision == library.gridRevision, var drag = gesture
    else {
      stop()
      return
    }
    let point = convert(event.locationInWindow, from: nil)
    if !drag.dragged {
      guard hypot(point.x - drag.point.x, point.y - drag.point.y) >= 3 else { return }
      if let index = drag.item {
        stop()
        let files = dragAssets(at: index)
        guard !files.isEmpty else { return }
        if !library.selectionIndexes.contains(index) { library.select(index) }
        FileDrag().begin(
          in: self, event: event, assets: files, preview: dragImage(index), library: library)
        return
      }
      drag.dragged = true
      gesture = drag
      addSubview(box, positioned: .above, relativeTo: nil)
    }
    pointOnScreen = window?.convertPoint(toScreen: event.locationInWindow) ?? .zero
    updateBox(point)
    scheduleScroll()
  }
  func dragAssets(at index: Int) -> [Asset] {
    guard assets.indices.contains(index), let library, revision == library.gridRevision else {
      return []
    }
    return library.selectionIndexes.contains(index) ? library.chosen : [assets[index]]
  }
  private func dragImage(_ index: Int) -> NSImage {
    if let view = item(at: IndexPath(item: index, section: 0))?.view {
      let region = NSRect(
        x: 0, y: view.isFlipped ? 0 : geometry.caption,
        width: view.bounds.width, height: view.bounds.width)
      if let rep = view.bitmapImageRepForCachingDisplay(in: region) {
        view.cacheDisplay(in: region, to: rep)
        let result = NSImage(size: region.size)
        result.addRepresentation(rep)
        return result
      }
    }
    return NSWorkspace.shared.icon(for: .image)
  }
  private func updateBox(_ point: NSPoint) {
    guard let drag = gesture, let library else { return }
    let area = CGRect(
      x: drag.point.x, y: drag.point.y, width: point.x - drag.point.x,
      height: point.y - drag.point.y
    ).standardized
    let selected = GridGeometry.result(
      hits: geometry.hits(area), previous: drag.previous,
      flags: drag.modifiers)
    let clipped = area.intersection(visibleRect)
    box.frame = clipped.isNull ? .zero : clipped
    box.needsDisplay = true
    if selected != library.selectionIndexes {
      library.setSelection(selected)
      keyboardIndex = selected.last
    }
  }
  private func scheduleScroll() {
    guard let window else { return }
    let p = convert(window.convertPoint(fromScreen: pointOnScreen), from: nil)
    let dy = scrollDelta(p)
    if dy == 0 {
      autoscrollTimer?.invalidate()
      autoscrollTimer = nil
      return
    }
    guard autoscrollTimer == nil else { return }
    let timer = Timer(timeInterval: 1.0 / 45, repeats: true) { [weak self] timer in
      MainActor.assumeIsolated {
        guard let self, let window = self.window, let library = self.library,
          self.gesture?.dragged == true, !library.busy, library.gridRevision == self.revision
        else {
          timer.invalidate()
          self?.stop()
          return
        }
        let p = self.convert(window.convertPoint(fromScreen: self.pointOnScreen), from: nil)
        let dy = self.scrollDelta(p)
        guard dy != 0 else {
          timer.invalidate()
          self.autoscrollTimer = nil
          return
        }
        self.scroll(NSPoint(x: 0, y: self.visibleRect.minY + dy))
        self.updateBox(self.convert(window.convertPoint(fromScreen: self.pointOnScreen), from: nil))
      }
    }
    autoscrollTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  private func scrollDelta(_ p: NSPoint) -> CGFloat {
    if p.y < visibleRect.minY + 28 && visibleRect.minY > 0 {
      return -min(26, max(2, (visibleRect.minY + 28 - p.y) * 0.7))
    }
    if p.y > visibleRect.maxY - 28 && visibleRect.maxY < bounds.maxY - 0.5 {
      return min(26, max(2, (p.y - visibleRect.maxY + 28) * 0.7))
    }
    return 0
  }
  override func mouseUp(with event: NSEvent) {
    defer { stop() }
    guard let library, let drag = gesture, !library.busy, revision == library.gridRevision else {
      return
    }
    if drag.dragged {
      updateBox(convert(event.locationInWindow, from: nil))
    } else if let index = drag.item {
      library.select(index, modifiers: drag.modifiers)
      keyboardIndex = index
    } else if drag.modifiers.intersection([.shift, .command]).isEmpty {
      library.deselect()
      keyboardIndex = nil
    }
  }
  private func stop() {
    autoscrollTimer?.invalidate()
    autoscrollTimer = nil
    if box.superview != nil { box.removeFromSuperview() }
    gesture = nil
  }
  override func cancelOperation(_ sender: Any?) {
    if let drag = gesture, let library, !library.busy, revision == library.gridRevision {
      library.setSelection(drag.previous, anchor: drag.anchor)
      keyboardIndex = drag.anchor
      stop()
    } else {
      super.cancelOperation(sender)
    }
  }
  override func keyDown(with event: NSEvent) {
    guard let library, !library.busy else { return }
    switch event.keyCode {
    case 53:
      cancelOperation(nil)
      return
    case 0 where event.modifierFlags.contains(.command):
      library.selectAll()
      return
    case 123, 124, 125, 126:
      let offset =
        [123: -1, 124: 1, 125: geometry.columns, 126: -geometry.columns][Int(event.keyCode)] ?? 0
      let current = library.chosen.isEmpty ? nil : keyboardIndex ?? library.anchor
      let index = min(max(0, current.map { $0 + offset } ?? 0), assets.count - 1)
      guard index >= 0 else { return }
      keyboardIndex = index
      library.select(index, modifiers: event.modifierFlags)
      scrollToVisible(geometry.frame(index))
    default: super.keyDown(with: event)
    }
  }
  override func selectAll(_ sender: Any?) {
    guard let library, !library.busy else { return }
    library.selectAll()
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    guard let library, !library.busy,
      let index = geometry.item(at: convert(event.locationInWindow, from: nil))
    else { return nil }
    if !library.selectionIndexes.contains(index) { library.select(index) }
    keyboardIndex = index
    let menu = NSMenu()
    func add(_ title: String, _ selector: Selector) {
      menu.addItem(withTitle: title, action: selector, keyEquivalent: "").target = self
    }
    add(library.exportLabel, #selector(doExport))
    if library.limits == nil {
      add(library.addLabel, #selector(doAdd))
      if library.animationCount > 0 { add(library.staticLabel, #selector(doStatic)) }
    }
    if !library.downloadable.isEmpty { add(L("获取商城大图…"), #selector(doDownload)) }
    menu.addItem(.separator())
    add(L("在访达中显示源文件"), #selector(reveal))
    return menu
  }
  @objc private func doExport() { library?.show(.export) }
  @objc private func doAdd() { library?.show(.add) }
  @objc private func doStatic() { library?.requestAdd(animate: false) }
  @objc private func doDownload() { library?.show(.download) }
  @objc private func reveal() { library?.revealSelection() }
}

private final class GridScrollView: NSScrollView {
  override func layout() {
    super.layout()
    (documentView as? StickerCollection)?.resize(keepingTop: true)
  }
}

struct StickerGrid: NSViewRepresentable {
  @ObservedObject var library: Library
  let style: TileStyle
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = GridScrollView()
    scroll.borderType = .noBorder
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    scroll.automaticallyAdjustsContentInsets = true
    scroll.documentView = StickerCollection(frame: .zero)
    return scroll
  }
  func updateNSView(_ view: NSScrollView, context: Context) {
    (view.documentView as? StickerCollection)?.sync(library, style: style)
  }
}

struct AssetTile: View {
  @Environment(\.appearsActive) private var active
  let item: Asset
  let chosen: Bool
  let multi: Bool
  let style: TileStyle
  var select: () -> Void

  private var selectionColor: Color { active ? .accentColor : Color(nsColor: .secondaryLabelColor) }
  private var description: String {
    "\(item.title)，\(item.quality.title)，\(item.format.dimensions)，\(item.format.ext.uppercased())"
      + (item.format.animated ? L("，动图") : "")
  }
  var body: some View {
    Button(action: select) {
      VStack(spacing: 5) {
        let tile = RoundedRectangle(cornerRadius: 11, style: .continuous)
        tile
          .fill(chosen ? selectionColor.opacity(0.10) : .primary.opacity(0.028))
          .aspectRatio(1, contentMode: .fit)
          .overlay {
            Thumbnail(asset: item).id(item.id).padding(7).clipShape(tile)
          }
          .overlay {
            if chosen {
              tile.strokeBorder(selectionColor, lineWidth: style.contrast ? 4 : 2.5)
            } else if style.contrast {
              tile.strokeBorder(.secondary, lineWidth: 1)
            }
          }
          .overlay(alignment: .topTrailing) {
            if chosen && (multi || style.markSelection) {
              Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.white, selectionColor)
                .font(.title3).background(.white, in: Circle()).padding(5)
            }
          }
        HStack(spacing: 4) {
          if item.format.animated {
            Image(systemName: "play.rectangle").foregroundStyle(.secondary)
          } else if item.quality == .publicImage {
            Image(systemName: "checkmark.seal").foregroundStyle(.secondary)
          }
          Text(item.title).lineLimit(1).truncationMode(.middle)
            .fontWeight(chosen ? .semibold : .regular)
        }.font(.callout).frame(maxWidth: .infinity).frame(height: 19)
      }.contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(description)
    .accessibilityAddTraits(chosen ? [.isSelected] : [])
    .help(description)
  }
}
