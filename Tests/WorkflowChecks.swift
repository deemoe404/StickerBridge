import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

private actor PromptCounter {
  var prompts = 0
  func decide(_ yes: Bool) -> Bool {
    prompts += 1
    return yes
  }
}

extension Checks {
  static func verifyWorkflows(in root: URL, writer: URL) async throws {
    let space = CGColorSpaceCreateDeviceRGB()
    let items = try (0..<(ProtocolInfo.maxItems + 6)).map { i -> Asset in
      let n = 12
      let file = root.appendingPathComponent("sample-\(i).png")
      guard
        let ctx = CGContext(
          data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else {
        throw BridgeError("fixture")
      }
      ctx.setFillColor(red: CGFloat(i) / 64, green: 0.6, blue: 0.7, alpha: 1)
      ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))
      guard let frame = ctx.makeImage(),
        let out = CGImageDestinationCreateWithURL(
          file as CFURL, UTType.png.identifier as CFString, 1, nil)
      else { throw BridgeError("no frame") }
      CGImageDestinationAddImage(out, frame, nil)
      guard CGImageDestinationFinalize(out), let asset = Asset.read(file, .files, "本地文件") else {
        throw BridgeError("sample file")
      }
      return asset
    }
    var missing = items[0]
    missing.id = "removed"
    missing.url = root.appendingPathComponent("missing.png")
    let sent = await BatchImport.start(
      items + [missing, items[3]], animate: true,
      report: { _ in }, submit: { try WriterClient.submit($0, executable: writer) })
    try check(
      sent.batches == 2 && sent.added == items.count && sent.duplicates == 1
        && sent.hasBackup && sent.rejected.map(\.key) == ["removed"] && sent.stopped == nil
        && sent.awaitingReceipt == 0 && !sent.uncertain,
      "56 张分两批在独立库回读，跨批去重，单张源文件缺失不影响其他项")

    let cancelled = await Task.detached {
      await BatchImport.start(
        items, animate: true,
        report: { phase in
          if case .converting(let n) = phase, n == ProtocolInfo.maxItems + 1 {
            withUnsafeCurrentTask { $0?.cancel() }
          }
        }, submit: { try WriterClient.submit($0, executable: writer) })
    }.value
    try check(
      cancelled.batches == 1 && cancelled.added == ProtocolInfo.maxItems && cancelled.stopped != nil
        && !cancelled.uncertain && cancelled.awaitingReceipt == 0
        && cancelled.retryIDs.count == 6, "第二批开始前取消，保留首批回执，六张未提交项目可重选")
    let uncertain = await BatchImport.start(
      items, animate: true, report: { _ in },
      submit: { batch in
        guard batch.items.count == ProtocolInfo.maxItems else { throw BridgeError("意外重试") }
        return BridgeReport(
          added: 1, duplicates: 1, error: "测试回执中断", ids: ["1"], didStartLive: true)
      })
    try check(
      uncertain.stopped == "测试回执中断" && uncertain.added == 1 && uncertain.duplicates == 1
        && uncertain.uncertain && uncertain.awaitingReceipt == 48 && uncertain.retryIDs.count == 6,
      "模拟中途缺回执，结果待核实的 48 张不会自动重试")
    let head = Array(items.prefix(3))
    let earlyFailure = await BatchImport.start(
      head, animate: true, report: { _ in },
      submit: { _ in
        throw StickerFolderIssue.denied
      })
    try check(
      earlyFailure.stopped != nil && earlyFailure.folderIssue == .denied
        && !earlyFailure.uncertain && earlyFailure.awaitingReceipt == 0 && earlyFailure.added == 0
        && earlyFailure.retryIDs == head.map(\.id),
      "助手启动前权限失效，所选项目均未写入且保留")
    let lost = await BatchImport.start(
      head, animate: true, report: { _ in },
      submit: { _ in
        throw BridgeError("测试助手失去响应")
      })
    try check(
      lost.uncertain && lost.awaitingReceipt == head.count && lost.retryIDs.isEmpty
        && lost.added == 0, "助手启动后无回执，三张均需核实，不当作已成功或可自动重试")
  }

  static func verifyConsent(plain: Asset, first: Asset, second: Asset, writer: URL) async throws {
    for yes in [false, true] {
      let count = PromptCounter()
      let result = await BatchImport.start(
        [plain, first, second], animate: true,
        approveCompression: { _, _ in await count.decide(yes) }, report: { _ in },
        submit: { try WriterClient.submit($0, executable: writer) })
      let requested = await count.prompts
      try check(
        requested == 1 && result.stopped == nil && result.batches == 1
          && result.added == (yes ? 3 : 1) && result.rejected.count == (yes ? 0 : 2)
          && !result.uncertain,
        yes ? "同一次添加的多张动图仅确认一次压缩" : "拒绝压缩仅跳过两张大动图，正常动图保留")
    }
  }
}
