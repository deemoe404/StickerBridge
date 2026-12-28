import Foundation

struct ImportStatus: Sendable {
  var added = 0
  var duplicates = 0
  var rejected = [(key: String, reason: String)]()
  var batches = 0
  var stopped: String?
  var uncertain = false
  var awaitingReceipt = 0
  /// Only items known not to have reached a live write. Never automatically resubmit.
  var retryIDs = [String]()
  var hasBackup = false
  var folderIssue: StickerFolderIssue?
}
enum BatchImport {
  enum Stage: Sendable { case converting(Int), committing(Int, Int) }
  /// Bound RAM and the number of recents rotated in each independently verified append.
  static func start(
    _ items: [Asset], animate: Bool,
    approveCompression: @Sendable (Asset, StickerImage) async -> Bool = { _, _ in true },
    report: @Sendable (Stage) async -> Void,
    submit: @Sendable (BridgeBatch) throws -> BridgeReport
  ) async -> ImportStatus {
    var status = ImportStatus()
    var batch = [PreparedSticker]()
    var batchIDs = [String]()
    var total = 0
    var seen = Set<Data>()
    var index = 0
    var compressionAllowed: Bool?
    func flush() async throws {
      guard !batch.isEmpty else { return }
      try Task.checkCancellation()
      await report(.committing(status.batches + 1, batch.count))
      try Task.checkCancellation()
      let request = BridgeBatch(items: batch)
      status.uncertain = true
      status.awaitingReceipt = batch.count
      let result: BridgeReport
      do { result = try submit(request) } catch let issue as StickerFolderIssue {
        // Validation of the foreground grant failed before starting the helper.
        status.uncertain = false
        status.awaitingReceipt = 0
        status.folderIssue = issue
        throw issue
      }
      status.folderIssue = result.folderIssue
      status.added += result.added
      status.duplicates += result.duplicates
      status.hasBackup = status.hasBackup || result.backup != nil
      status.uncertain = result.error != nil && result.didStartLive
      status.awaitingReceipt =
        status.uncertain ? max(0, batch.count - result.added - result.duplicates) : 0
      if let message = result.error { throw BridgeError(message) }
      status.batches += 1
      batch.removeAll(keepingCapacity: true)
      batchIDs.removeAll(keepingCapacity: true)
      total = 0
      await report(.converting(index))
    }
    do {
      for item in items {
        try Task.checkCancellation()
        let image: PreparedSticker
        do {
          image = try autoreleasepool { try StickerRenderer.prepare(item, animated: animate) }
        } catch is CancellationError { throw CancellationError() } catch {
          status.rejected.append((item.id, L("「\(item.title)」\(error.localizedDescription)")))
          index += 1
          await report(.converting(index))
          continue
        }
        if let motion = image.animated,
          motion.contentType?.identifier == "public.heics"
            || max(motion.width, motion.height)
              < min(320, max(item.format.width, item.format.height))
            || (motion.contentType?.identifier == "com.compuserve.gif"
              && !StickerRenderer.preservesOriginal(item) && motion.data.count != item.bytes)
        {
          if compressionAllowed == nil {
            compressionAllowed = await approveCompression(item, motion)
          }
          try Task.checkCancellation()
          if compressionAllowed == false {
            status.rejected.append((item.id, L("「\(item.title)」需要压缩，已按你的选择跳过。")))
            index += 1
            await report(.converting(index))
            continue
          }
        }
        if !seen.insert(image.mainHash).inserted {
          status.duplicates += 1
        } else {
          if total + image.bytes > ProtocolInfo.maxPayload || batch.count == ProtocolInfo.maxItems {
            try await flush()
          }
          batch.append(image)
          batchIDs.append(item.id)
          total += image.bytes
        }
        index += 1
        await report(.converting(index))
      }
      try await flush()
    } catch is CancellationError {
      status.stopped = L("已取消后续处理。已完成的批次会保留。")
    } catch { status.stopped = error.localizedDescription }
    if status.stopped != nil {
      if !status.uncertain { status.retryIDs.append(contentsOf: batchIDs) }
      // When the previous batch fails to flush, the next item is still at
      // index. A failure while rendering it has the same retry boundary.
      status.retryIDs.append(contentsOf: items.dropFirst(index).map(\.id))
    }
    return status
  }
}
