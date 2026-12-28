import AppKit
import SwiftUI

extension Library {
  var exportLabel: String {
    if let name = outputName { return L("导出到「\(name)」") }
    return chosen.isEmpty ? L("导出文件…") : L("导出 \(chosen.count) 张…")
  }
  var addLabel: String {
    chosen.isEmpty ? L("添加到 iMessage") : L("添加 \(chosen.count) 张到 iMessage") + (stickerKnown ? "" : "…")
  }

  func revealExport(_ folder: URL) {
    // This is a Finder action, never an instruction to launch an item that
    // might have replaced the folder since the export.
    guard folder.isFileURL,
      (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
      NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
    else {
      finish(Notice(title: L("无法显示导出位置"), body: L("请检查文件夹是否已移动，或重新接入保存文件的磁盘。"), warning: true))
      return
    }
    banner = nil
  }

  func requestExport() {
    guard !busy, !chosen.isEmpty else { return }
    guard access.known(.output) else {
      pickExport()
      return
    }
    do {
      let lease = try access.resolve(.output)
      try validateOutput(lease.url)
      setOutput(lease)
      exportChosen(to: lease.url)
    } catch {
      access.invalidate(.output)
      exportIssue = L("默认导出位置暂时不可用。可重新选择默认位置，或只为本次另选文件夹。")
      dialog = .export
    }
  }
  private func validateOutput(_ url: URL) throws {
    let directory = try url.resourceValues(forKeys: [.isDirectoryKey, .isWritableKey])
    guard directory.isDirectory == true, directory.isWritable == true else {
      throw BridgeError(L("无法写入这个文件夹，请选择可写入的位置。"))
    }
  }
  private func setOutput(_ lease: FolderLease) {
    save(lease, as: .output)
    outputName = lease.url.lastPathComponent
    access.outputName = outputName
    exportIssue = nil
  }
  func resetOutput() {
    access.forget(.output)
    sessionOnly.remove(.output)
    outputName = nil
    exportIssue = nil
    accessVersion += 1
  }
  enum ExportDestination {
    case export, settings, menu, repairAndExport
  }
  func pickExport(_ purpose: ExportDestination = .export) {
    let setDefault = purpose != .export
    let exportAfter = purpose == .export || purpose == .repairAndExport
    guard !busy, !exportAfter || !chosen.isEmpty else { return }
    let panel = directoryPanel(
      title: setDefault ? L("选择默认导出位置") : L("导出 \(chosen.count) 张表情"),
      prompt: setDefault ? (exportAfter ? L("设为默认并导出") : L("设为默认")) : L("导出"),
      message: setDefault
        ? L("以后点导出就会保存到这里。你可以随时更换或清除默认位置。")
        : L("保留源文件和动图。同名文件会自动加序号。"))
    panel.canCreateDirectories = true
    panel.directoryURL = lastExport ?? access.held(.output)?.url
    let offerDefault = !setDefault && !access.known(.output)
    let check = NSButton(checkboxWithTitle: L("设为默认导出位置"), target: nil, action: nil)
    if offerDefault {
      check.state = .off
      check.sizeToFit()
      panel.accessoryView = check
      panel.isAccessoryViewDisclosed = true
    }
    presentPanel(panel) { [weak self] urls in
      guard let self, let url = urls.first else { return }
      let lease = FolderLease(url)
      do {
        try self.validateOutput(url)
        var remember = setDefault || (offerDefault && check.state == .on)
        #if BRIDGE_TESTING
          if offerDefault && self.trialPanelDefault { remember = true }
        #endif
        if remember { self.setOutput(lease) }
        if exportAfter {
          self.dialog = nil
          self.exportChosen(to: url)
        }
      } catch {
        // Choosing a preference must never turn into an export of whatever
        // happens to be selected in a different window.
        switch purpose {
        case .settings:
          self.exportIssue = L("无法写入所选文件夹。原设置未更改，请选择其他位置。")
        case .menu:
          self.finish(
            Notice(
              title: L("未更改默认导出位置"),
              body: L("无法写入所选文件夹，请选择其他位置。"), warning: true))
        case .export, .repairAndExport:
          self.exportIssue = L("无法写入所选文件夹，请检查权限或更换位置。")
          if self.dialog == nil { self.dialog = .export }
        }
      }
    }
  }
  func exportChosen(to destination: URL) {
    guard !chosen.isEmpty, !busy else { return }
    let batch = chosen
    let folders = organize
    banner = nil
    operation = OperationState(title: L("正在导出源文件"), total: batch.count)
    let output = FolderLease(destination)
    running = Task { [self] in
      defer {
        operation = nil
        running = nil
      }
      let step: @Sendable (Int) -> Void = { [weak self] n in
        if n.isMultiple(of: 8) || n == batch.count {
          Task { @MainActor in self?.operation?.current = n }
        }
      }
      let worker = Task.detached(priority: .userInitiated) {
        Exporter.write(batch, into: output.url, organize: folders, progress: step)
      }
      let report = await withTaskCancellationHandler(
        operation: { await worker.value },
        onCancel: { worker.cancel() })
      if !report.files.isEmpty { lastExport = destination }
      let ratio = "\(report.files.count) / \(batch.count)"
      let details =
        report.errors.isEmpty
        ? L("已核对导出文件，源文件保持不变。") : report.errors.prefix(3).joined(separator: "\n")
      finish(
        Notice(
          title: report.cancelled ? L("已停止，导出 \(ratio) 张") : L("已导出 \(ratio) 张"),
          body: details, folder: report.files.isEmpty ? nil : destination,
          warning: !report.errors.isEmpty))
    }
  }

  // Connecting through setup or settings never owns an add request. Only
  // an explicit add action supplies an immutable snapshot to this path.
  func requestAdd(animate: Bool = true) {
    guard !busy, dialog == nil, limits == nil, !chosen.isEmpty else { return }
    staticFallback = !animate
    guard stickerKnown else {
      dialog = .add
      return
    }
    do {
      let lease = try access.resolve(.stickers)
      checkStickerFolder(lease, adding: chosen, animate: animate)
    } catch {
      stickerAccess = nil
      stickerIssue = .stale
      dialog = .add
    }
  }
  func selectStickerFolder(addingSelection add: Bool = false) {
    // Settings is a separate window. Connecting there must never inherit
    // a pending import from the library window.
    guard !busy, limits == nil, (dialog == .add) == add else { return }
    guard !add || !chosen.isEmpty else { return }
    let items: [Asset]? = add ? chosen : nil
    let animate = !staticFallback
    let panel = directoryPanel(
      title: L("连接 iMessage 贴纸库"), prompt: add ? L("连接并添加 \(chosen.count) 张") : L("连接贴纸库"),
      message: add
        ? L("请选中当前的 Stickers 文件夹。连接后会备份并添加本次所选的贴纸。")
        : L("保持在系统定位的 Stickers 文件夹，点「连接贴纸库」。这一步只检查访问权限。"))
    panel.resolvesAliases = false
    panel.directoryURL = StickerFolder.expected
    presentPanel(panel) { [weak self] urls in
      guard let self, urls.count == 1, let folder = urls.first, (self.dialog == .add) == add else {
        return
      }
      self.checkStickerFolder(FolderLease(folder), adding: items, animate: animate)
    }
  }
  private func checkStickerFolder(_ lease: FolderLease, adding items: [Asset]?, animate: Bool) {
    guard !busy, limits == nil else { return }
    stickerCheck = items == nil ? .connection : .addition
    stickerIssue = nil
    banner = nil
    let candidate = StickerFolderAccess(lease.url)
    let initialDialog = dialog
    Task { [self] in
      let failure = await Task.detached(priority: .userInitiated) { () -> StickerFolderIssue? in
        do {
          try candidate.check()
          return nil
        } catch { return StickerFolderIssue.classify(error) }
      }.value
      stickerCheck = nil
      guard dialog == initialDialog else { return }
      if let failure {
        stickerAccess = nil
        access.invalidate(.stickers)
        stickerIssue = failure
        if items != nil { dialog = .add }
        return
      }
      stickerAccess = candidate
      save(lease, as: .stickers)
      if let items {
        guard chosen.map(\.id) == items.map(\.id) else {
          dialog = nil
          finish(Notice(title: L("选择已变化，请重新添加"), body: L("未提交之前的选区。"), warning: true))
          return
        }
        dialog = nil
        submit(items, animate: animate, permit: candidate)
      }
    }
  }
  func forgetStickerFolder() {
    guard !busy else { return }
    stickerAccess = nil
    stickerIssue = nil
    access.forget(.stickers)
    sessionOnly.remove(.stickers)
    accessVersion += 1
  }
  private func askCompression(_ item: Asset, motion: StickerImage) async -> Bool {
    guard !Task.isCancelled else { return false }
    return await withCheckedContinuation { reply in
      compressionReply = reply
      compressionPrompt =
        L("「\(item.title)」需要压缩为 \(motion.width) × \(motion.height) 才能保留动画。画质可能降低，原文件不会改动。以下选择仅用于这次需要压缩的动图。")
    }
  }
  func answerCompression(_ yes: Bool) {
    compressionPrompt = nil
    let reply = compressionReply
    compressionReply = nil
    reply?.resume(returning: yes)
  }
  private func submit(_ items: [Asset], animate: Bool, permit: StickerFolderAccess) {
    guard !busy, !items.isEmpty, stickerReady, limits == nil else { return }
    operation = OperationState(title: L("正在准备贴纸"), total: items.count)
    running = Task { [self] in
      defer {
        operation = nil
        running = nil
      }
      let progress: @Sendable (BatchImport.Stage) async -> Void = { [weak self] stage in
        await self?.importProgress(stage, count: items.count)
      }
      let approve: @Sendable (Asset, StickerImage) async -> Bool = { [weak self] item, motion in
        await self?.askCompression(item, motion: motion) ?? false
      }
      let worker = Task.detached(priority: .userInitiated) {
        await BatchImport.start(
          items, animate: animate, approveCompression: approve, report: progress,
          submit: { try WriterClient.submit($0, access: permit) })
      }
      let status = await withTaskCancellationHandler(
        operation: { await worker.value },
        onCancel: { worker.cancel() })
      #if BRIDGE_TESTING
        trialCompletions += 1
      #endif
      var details = [String]()
      if status.duplicates > 0 { details.append(L("已跳过 \(status.duplicates) 张重复贴纸。")) }
      if !status.rejected.isEmpty {
        details.append(L("\(status.rejected.count) 张未完成，已保留选中状态。"))
        details.append(contentsOf: status.rejected.prefix(2).map(\.reason))
      }
      let retry = status.rejected.map(\.key) + status.retryIDs
      if !retry.isEmpty || status.stopped != nil {
        selectIDs(retry)
      }
      if !status.retryIDs.isEmpty {
        details.append(L("还有 \(status.retryIDs.count) 张未写入，已保留选中状态。"))
      }
      if let issue = status.folderIssue {
        stickerAccess = nil
        access.invalidate(.stickers)
        stickerIssue = issue
      }
      if let stop = status.stopped { details.append(stop) }
      if status.uncertain {
        let count = status.awaitingReceipt > 0 ? L("\(status.awaitingReceipt) 张") : L("部分")
        details.append(L("\(count)贴纸的结果待核实。请先查看「信息」中的贴纸，避免重复添加。"))
      }
      let title: String
      if status.uncertain {
        title = L("确认添加 \(status.added) 张，其余需要核对")
      } else if status.stopped != nil {
        title = L("已停止，添加 \(status.added) 张")
      } else if status.added > 0 {
        title =
          L("已添加 \(status.added) 张贴纸")
          + (status.duplicates > 0 ? L(" · 跳过 \(status.duplicates) 张重复") : "")
      } else if !status.rejected.isEmpty {
        title = L("没有新增贴纸")
      } else {
        title = L("已跳过 \(status.duplicates) 张重复贴纸")
      }
      #if BRIDGE_TESTING
        if status.added > 0 { details.append(L("已完成测试副本读回核对。")) }
      #else
        if status.hasBackup { details.append(L("可在「设置」的 iMessage 页查看本机加密备份。")) }
      #endif
      finish(
        Notice(
          title: title, body: details.joined(separator: "\n"),
          warning: status.stopped != nil || !status.rejected.isEmpty || status.uncertain))
    }
  }
  private func importProgress(_ stage: BatchImport.Stage, count: Int) {
    switch stage {
    case .converting(let n):
      operation = OperationState(title: L("正在准备贴纸"), current: n, total: count)
    case .committing(let i, let n):
      operation = OperationState(title: L("正在备份并核对第 \(i) 批，共 \(n) 张"), canCancel: false)
    }
  }
  func download() {
    let batch = downloadable
    guard !busy, !batch.isEmpty, let o = origin else { return }
    dialog = nil
    banner = nil
    operation = OperationState(title: L("正在核对商城图片"), total: batch.count)
    running = Task { [self] in
      defer {
        operation = nil
        running = nil
      }
      var updates = [String: Asset]()
      var failures = [String]()
      do {
        let temp = try access.cacheFolder()
        for item in batch {
          if Task.isCancelled { break }
          do {
            let image = try await PublicImageService.larger(item, in: temp)
            updates[item.id] = image
          } catch {
            if !Task.isCancelled {
              failures.append("\(item.title) · \(error.localizedDescription)")
            }
          }
          operation?.current += 1
        }
        collections[o]?.assets = all.map { updates[$0.id] ?? $0 }
        filter()
        let details =
          failures.isEmpty
          ? L("已核对图片。请在刷新或退出前导出大图。")
          : L("未通过验证的项目继续使用本地版本。\n") + failures.prefix(2).joined(separator: "\n")
        finish(
          Notice(
            title: L("已获取 \(updates.count) / \(batch.count) 张大图"), body: details,
            warning: !failures.isEmpty))
      } catch {
        finish(Notice(title: L("无法保存临时图片"), body: error.localizedDescription, warning: true))
      }
    }
  }
}
