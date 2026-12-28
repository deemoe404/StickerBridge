import AppKit
import SwiftUI

extension Library {
  func presentPanel(_ panel: NSOpenPanel, selection: @escaping ([URL]) -> Void) {
    guard !activeMenu else { return }
    #if BRIDGE_TESTING
      if let response = trialPanelResponse {
        if let urls = response(panel) { selection(urls) }
        return
      }
    #endif
    activeMenu = true
    let complete: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      self?.activeMenu = false
      if response == .OK { selection(panel.urls) }
    }
    if let window = NSApp.mainWindow?.attachedSheet ?? NSApp.keyWindow ?? NSApp.mainWindow {
      panel.beginSheetModal(for: window, completionHandler: complete)
    } else {
      panel.begin(completionHandler: complete)
    }
  }
  func directoryPanel(title: String, prompt: String, message: String) -> NSOpenPanel {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = false
    panel.allowsMultipleSelection = false
    panel.title = title
    panel.prompt = prompt
    panel.message = message
    return panel
  }
  func openPrivacySettings() {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"),
      NSWorkspace.shared.open(url)
    {
      return
    }
    notice = Notice(title: L("请打开系统设置"), body: L("进入「隐私与安全性」中的「文件与文件夹」，找到贴纸桥。"))
  }
  func pasteImage() {
    guard !busy else { return }
    do { accept(try ClipboardImages.files(from: .general, scratch: access.cacheFolder())) } catch {
      notice = Notice(title: L("没有读取到图片"), body: error.localizedDescription, warning: true)
    }
  }
  func openLocal() {
    guard !busy else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.title = L("打开本地图片")
    panel.prompt = L("打开")
    panel.message = L("本次浏览所选图片或文件夹。需要长期保留的文件夹可以稍后固定。")
    presentPanel(panel) { [weak self] urls in self?.accept(urls) }
  }
  func accept(_ urls: [URL]) {
    let leases = urls.filter(\.isFileURL).map(FolderLease.init)
    guard !busy, !leases.isEmpty else { return }
    if setup { finishSetup() }
    display(Destination(origin: .temporary))
    read(.temporary, leases: leases, append: true)
  }
  func pickFolder(_ s: Source) {
    guard s != .files else {
      openLocal()
      return
    }
    guard !busy else { return }
    let panel = directoryPanel(
      title: L("连接 \(s.title)"), prompt: L("允许读取"), message: s.selectionInstructions)
    if let url = s.folder { panel.directoryURL = url }
    presentPanel(panel) { [weak self] urls in
      guard let self, let url = urls.first else { return }
      if self.dialog == .connect { self.dialog = nil }
      self.receiveSelectedFolder(url, for: s)
    }
  }
  func receiveSelectedFolder(_ url: URL, for s: Source) {
    guard !busy, s != .files, url.isFileURL else { return }
    let o = Origin.app(s)
    collapsed.remove(o.key)
    if origin != o { display(Destination(origin: o)) }
    read(o, leases: [FolderLease(url)])
  }
  func choosePin(replacing id: UUID? = nil) {
    guard !busy else { return }
    let panel = directoryPanel(
      title: L("固定本地文件夹"), prompt: L("固定到侧边栏"),
      message: L("以后可以直接打开这个文件夹。取消固定会保留原文件。"))
    panel.allowsMultipleSelection = id == nil
    presentPanel(panel) { [weak self] urls in self?.pin(urls, replacing: id) }
  }
  func pin(_ urls: [URL], replacing id: UUID? = nil) {
    guard !busy else { return }
    if setup { finishSetup() }
    var first: Origin?
    for url in urls where url.isFileURL {
      let lease = FolderLease(url)
      guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
        finish(Notice(title: L("只能固定文件夹"), body: L("把图片拖到中间区域即可临时打开。"), warning: true))
        continue
      }
      let existing = pins.first { item in
        guard
          let other = pendingPins[item.origin] ?? (try? access.resolve(.origin(item.origin)).url)
        else { return false }
        if other.standardizedFileURL.path == url.standardizedFileURL.path { return true }
        let a = try? other.resourceValues(forKeys: [.fileResourceIdentifierKey])
          .fileResourceIdentifier
        let b = try? url.resourceValues(forKeys: [.fileResourceIdentifierKey])
          .fileResourceIdentifier
        return a?.isEqual(b) == true
      }
      if let existing, id != nil && existing.id != id {
        finish(Notice(title: L("文件夹已固定"), body: L("可以从侧边栏直接打开「\(existing.name)」。"), warning: true))
        continue
      }
      let pinned = existing ?? PinnedFolder(id: id ?? UUID(), name: url.lastPathComponent)
      if existing == nil && id == nil { pins.append(pinned) }
      let o = pinned.origin
      if first == nil {
        first = o
        display(Destination(origin: o))
      }
      if (collections[o] == nil || id != nil || issues[o] != nil)
        && (loading[o] == nil || id != nil)
      {
        read(o, leases: [lease])
      }
    }
  }
  func reconnect(_ o: Origin) {
    switch o {
    case .pin(let id): choosePin(replacing: id)
    case .app(let source): pickFolder(source)
    }
  }
  func forget(_ o: Origin) {
    guard !busy else { return }
    stopRead(o)
    if o == .temporary {
      localLeases.removeAll()
      temporaryFolders = []
    }
    if case .pin(let id) = o { pins.removeAll { $0.id == id } }
    if o == .app(.qq) { received(false) }
    access.forget(.origin(o))
    sessionOnly.remove(.origin(o))
    collections[o] = nil
    groups[o] = nil
    issues[o] = nil
    collapsed.remove(o.key)
    accessVersion += 1
    Thumbnail.purge()
    if origin == o { display(nil) }
  }
  func refresh() {
    guard let origin, !busy else { return }
    restore(origin)
  }
  func save(_ lease: FolderLease, as grant: DirectoryGrant) {
    if access.remember(lease, for: grant) {
      sessionOnly.remove(grant)
    } else {
      sessionOnly.insert(grant)
    }
    accessVersion += 1
  }
  func restore(_ o: Origin) {
    if o == .temporary {
      if !localLeases.isEmpty { read(o, leases: localLeases) }
      return
    }
    guard access.known(.origin(o)) else {
      if case .pin = o, loading[o] == nil {
        issues[o] = ReadIssue(kind: .permission, message: L("没有有效的访问记录。请选择原来的文件夹重新连接。"))
      }
      return
    }
    do {
      let lease = try access.resolve(.origin(o))
      read(o, leases: [lease], restoring: true)
    } catch { readFailed(o, error: error, restoring: true) }
  }
  func stopRead(_ o: Origin) {
    loading.removeValue(forKey: o)?.task.cancel()
    pendingPins[o] = nil
    if o == .temporary { pendingLocal = nil }
    if o == .app(.qq) { stopReceived() }
  }
  private func read(
    _ o: Origin, leases: [FolderLease], restoring: Bool = false, append: Bool = false
  ) {
    guard !leases.isEmpty else { return }
    var inputs = leases
    if append, let previous = pendingLocal { inputs = previous + leases }
    stopRead(o)
    if append { pendingLocal = inputs }
    let batch = inputs
    if case .pin = o { pendingPins[o] = batch.first?.url }
    // Keep an existing recovery action available if the replacement fails.
    if !access.known(.origin(o)), collections[o] == nil { issues[o] = nil }
    let token = UUID()
    let task = Task { [self] in
      do {
        let worker = Task.detached(priority: .userInitiated) { [weak self] in
          try ScannerService().scan(o.source, roots: batch.map(\.url)) { [weak self] count in
            Task { @MainActor in
              if self?.loading[o]?.token == token { self?.loading[o]?.count = count }
            }
          }
        }
        let result = try await withTaskCancellationHandler(
          operation: { try await worker.value },
          onCancel: { worker.cancel() })
        guard loading[o]?.token == token, !Task.isCancelled else { return }
        if o == .temporary && result.assets.isEmpty {
          throw BridgeError(L("没有找到可读取的图片，请选择图片文件或表情文件夹。"))
        }
        loading[o] = nil
        pendingPins[o] = nil
        if append { pendingLocal = nil }
        loaded(o, result: result, leases: batch, append: append)
      } catch {
        guard loading[o]?.token == token, !Task.isCancelled else { return }
        loading[o] = nil
        pendingPins[o] = nil
        if append { pendingLocal = nil }
        readFailed(o, error: error, restoring: restoring)
      }
    }
    loading[o] = ScanTask(token: token, task: task)
  }

  private func readFailed(_ o: Origin, error: Error, restoring: Bool) {
    let kind = FolderFailure.classify(error)
    let message = kind.message(o.source, error: error)
    if !restoring && (access.known(.origin(o)) || collections[o] != nil) {
      // Keep a working connection when a replacement is cancelled or invalid.
      notice = Notice(title: L("未能打开新的文件夹"), body: message, warning: true)
      return
    }
    if case .pin(let id) = o, !restoring, !access.known(.origin(o)) {
      pins.removeAll { $0.id == id }
      if origin == o { display(nil) }
      notice = Notice(title: L("无法固定文件夹"), body: message, warning: true)
      return
    }
    if restoring {
      access.invalidate(.origin(o))
      collections[o] = nil
      if origin == o { updateAssets() }
    }
    issues[o] = ReadIssue(kind: kind, message: message)
    log.notice(
      "Read failed for \(o.source.rawValue,privacy:.public) · \((error as NSError).code,privacy:.public)"
    )
  }

  private func loaded(_ o: Origin, result: Scan, leases: [FolderLease], append: Bool) {
    var result = result
    let previous = collections[o]?.assets ?? []
    let previousIDs = Set(previous.map(\.id))
    if o == .temporary {
      if append {
        let newIDs = Set(result.assets.map(\.id))
        result.assets.append(contentsOf: previous.filter { !newIDs.contains($0.id) })
        for lease in leases where !localLeases.contains(where: { $0.url == lease.url }) {
          localLeases.append(lease)
        }
      }
      temporaryFolders = localLeases.map(\.url).filter {
        (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
      }
    } else if let lease = leases.first {
      save(lease, as: .origin(o))
      if case .pin(let id) = o, let index = pins.firstIndex(where: { $0.id == id }) {
        pins[index].name = lease.url.lastPathComponent
      }
    }
    if o == .app(.qq) {
      let fav = result.assets.filter { $0.category == ScannerService.favorites }
      let other = result.assets.filter { $0.category == ScannerService.otherCache }
      let regular = result.assets.filter {
        $0.category != ScannerService.favorites && $0.category != ScannerService.otherCache
      }
      result.assets =
        fav.sorted { $0.modified > $1.modified } + regular
        + other.sorted { $0.modified > $1.modified }
    }
    issues[o] = nil
    collections[o] = result
    updateGroups(o)
    if origin == o {
      if let current { remember(current) }
      updateAssets()
      if append {
        let additions = result.assets.map(\.id).filter { !previousIDs.contains($0) }
        // A folder is a collection to browse. Only explicitly opened files
        // should start selected as a group.
        if leases.contains(where: { temporaryFolders.contains($0.url) }) {
          setSelection(IndexSet(integer: 0))
        } else if !additions.isEmpty && additions.count <= 50 {
          selectIDs(additions)
        }
      }
    }
    if o == .app(.qq), readReceived { loadReceived() }
  }

  func received(_ enabled: Bool) {
    stopReceived()
    readReceived = enabled
    let o = Origin.app(.qq)
    if enabled {
      loadReceived()
      return
    }
    collections[o]?.assets.removeAll { $0.category == ScannerService.received }
    updateGroups(o)
    if origin == o {
      if category == ScannerService.received {
        display(Destination(origin: o))
      } else if category.isEmpty {
        updateAssets(preserveEmpty: true)
      }
    }
  }
  func stopReceived() {
    receiving?.task.cancel()
    receiving = nil
    receivedIssue = nil
  }
  func loadReceived() {
    let o = Origin.app(.qq)
    guard readReceived, receiving == nil, loading[o] == nil, let base = collections[o],
      let lease = access.held(.origin(o))
    else { return }
    let token = UUID()
    receivedIssue = nil
    let fast = origin == o && category == ScannerService.received
    let task = Task { [self] in
      do {
        let worker = Task.detached(priority: fast ? .userInitiated : .utility) { [weak self] in
          try ScannerService().receivedOnly(in: lease.url, excluding: base) { [weak self] count in
            Task { @MainActor in
              if self?.receiving?.token == token { self?.receiving?.count = count }
            }
          }
        }
        let more = try await withTaskCancellationHandler(
          operation: { try await worker.value },
          onCancel: { worker.cancel() })
        guard receiving?.token == token, !Task.isCancelled else { return }
        receiving = nil
        collections[o]?.assets.removeAll { $0.category == ScannerService.received }
        collections[o]?.assets.append(contentsOf: more)
        updateGroups(o)
        if origin == o && (category.isEmpty || category == ScannerService.received) {
          updateAssets(preserveEmpty: !visible.isEmpty)
        }
      } catch {
        guard receiving?.token == token, !Task.isCancelled else { return }
        receiving = nil
        receivedIssue = L("接收缓存暂时无法读取，其他分类仍可用。")
      }
    }
    receiving = ScanTask(token: token, task: task)
  }

  #if BRIDGE_TESTING
    func fixture(_ s: Source, _ result: Scan, _ category: String = "") {
      let o = Origin.app(s)
      collections[o] = result
      updateGroups(o)
      display(Destination(origin: o, category: category))
    }
  #endif
}
