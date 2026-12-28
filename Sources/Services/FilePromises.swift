import AppKit
import UniformTypeIdentifiers

/// One immutable descriptor per file. No original file URL, bitmap or
/// private bookmark goes onto the dragging pasteboard.
final class FilePromise: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
  private static let writes: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "local.stickerbridge.file-promises"
    queue.maxConcurrentOperationCount = 1
    queue.qualityOfService = .userInitiated
    return queue
  }()
  let asset: Asset
  let name: String
  private let leases: [FolderLease]
  private let completed: @Sendable (String?) -> Void

  init(
    asset: Asset, name: String, leases: [FolderLease],
    completed: @escaping @Sendable (String?) -> Void
  ) {
    self.asset = asset
    self.name = name
    self.leases = leases
    self.completed = completed
  }
  static func names(for items: [Asset]) -> [String] {
    var used = Set<String>()
    var next = [String: Int]()
    return items.map { asset in
      let key = asset.exportName.lowercased()
      var index = next[key] ?? 1
      while true {
        let name = asset.title.cleanName + (index == 1 ? "" : " \(index)") + "." + asset.format.ext
        index += 1
        if used.insert(name.lowercased()).inserted {
          next[key] = index
          return name
        }
      }
    }
  }
  @MainActor func provider() -> NSFilePromiseProvider {
    let type = UTType(filenameExtension: asset.format.ext) ?? .data
    let p = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
    p.userInfo = self  // AppKit's delegate property is weak
    return p
  }
  @MainActor func filePromiseProvider(
    _ filePromiseProvider: NSFilePromiseProvider,
    fileNameForType fileType: String
  ) -> String { name }
  @MainActor func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
    Self.writes
  }
  func write(to url: URL) throws {
    guard url.isFileURL, !url.hasDirectoryPath else { throw BridgeError(L("请拖到可写入的文件夹。")) }
    let data = try asset.sourceData()
    try Exporter.writeVerified(data, to: url)
  }
  nonisolated func filePromiseProvider(
    _ filePromiseProvider: NSFilePromiseProvider,
    writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void
  ) {
    do {
      try autoreleasepool { try write(to: url) }
      completionHandler(nil)
      completed(nil)
    } catch {
      completionHandler(error)
      completed("\(name) · \(error.localizedDescription)")
    }
  }
  static var writing: Bool { writes.operationCount > 0 }
}

/// Keeps all delegates alive across view changes, even after a drop on
/// another app. A cancelled drag creates no files.
@MainActor final class FileDrag: NSObject, NSDraggingSource {
  private static var active = [UUID: FileDrag]()
  private let id = UUID()
  private var providers = [NSFilePromiseProvider]()
  private var errors = [String]()
  private var count = 0
  private var ended = false
  private weak var library: Library?
  static var pending: Bool { !active.isEmpty || FilePromise.writing }
  static var isLocalDrag: Bool { active.values.contains { !$0.ended } }

  func begin(in view: NSView, event: NSEvent, assets: [Asset], preview: NSImage, library: Library) {
    guard !assets.isEmpty, !library.busy else { return }
    self.library = library
    var leases = [FolderLease]()
    if let origin = library.origin {
      if origin == .temporary {
        leases = library.localLeases
      } else if let lease = library.access.held(.origin(origin)) {
        leases = [lease]
      }
    }
    let point = view.convert(event.locationInWindow, from: nil)
    let frame = NSRect(x: point.x - 39, y: point.y - 39, width: 78, height: 78)
    let icon = NSWorkspace.shared.icon(for: .image)
    let names = FilePromise.names(for: assets)
    let dragging = assets.enumerated().map { i, asset in
      let descriptor = FilePromise(asset: asset, name: names[i], leases: leases) {
        [weak self] error in
        Task { @MainActor in self?.completed(error) }
      }
      let provider = descriptor.provider()
      providers.append(provider)
      let item = NSDraggingItem(pasteboardWriter: provider)
      item.setDraggingFrame(frame, contents: i == 0 ? preview : icon)
      return item
    }
    Self.active[id] = self
    let session = view.beginDraggingSession(with: dragging, event: event, source: self)
    session.draggingFormation = .pile
    session.animatesToStartingPositionsOnCancelOrFail = true
  }
  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  )
    -> NSDragOperation
  {
    #if BRIDGE_TESTING
      // The release app can only offer copies to a different application.
      // The QA window also hosts an isolated receiving view to test delivery.
      if CommandLine.arguments.contains("--drag-lab") { return .copy }
    #endif
    return context == .outsideApplication ? .copy : []
  }
  func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint,
    operation: NSDragOperation
  ) {
    ended = true
    if operation.isEmpty || count == providers.count {
      release()
    } else {
      // Receivers may accept a subset of the promised files or cancel at
      // their own conflict prompt. Only expire after a full idle interval.
      // A large drop may keep the serial queue busy for much longer.
      Task { [weak self] in
        while let self, Self.active[self.id] != nil {
          let delivered = self.count
          try? await Task.sleep(for: .seconds(15))
          if self.count == delivered && !FilePromise.writing {
            self.release()
            return
          }
        }
      }
    }
  }
  private func completed(_ error: String?) {
    count += 1
    if let error { errors.append(error) }
    if ended && count == providers.count { release() }
  }
  private func release() {
    guard Self.active.removeValue(forKey: id) != nil else { return }
    if !errors.isEmpty {
      library?.finish(
        Notice(
          title: L("\(errors.count) 个文件未能拖出"),
          body: errors.prefix(3).joined(separator: "\n"), warning: true))
    }
    providers.removeAll()
  }
}
