import CoreGraphics
import Foundation
import ImageIO
import Stickers
import UniformTypeIdentifiers

/// Runs inside the helper only. No bookmark, user files or system store path.
enum WriterProbe {
  static func run() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("StickerBridge-Probe-" + UUID().uuidString)
    try Recovery.privateFolder(root)
    defer { try? FileManager.default.removeItem(at: root) }
    let db = root.appendingPathComponent(Recovery.database)
    let store = StickerStore(persistence: .customFile(db))
    guard try store.count(type: .userContent) == 0 else { throw StickerFolderIssue.unsupported }
    let reader = try ReadStore(db)
    try reader.checkAccess()
    let before = try reader.inspect()
    guard before.rows.isEmpty else { throw StickerFolderIssue.unsupported }
    let still = try image(320)
    let preview = try image(96)
    let items = [
      PreparedSticker(name: "Still", still: still, keyboard: preview, animated: nil),
      PreparedSticker(name: "Motion", still: still, keyboard: preview, animated: try image(320, gif: true))
    ]
    let batch = BridgeBatch(items: items)
    try batch.check()
    // Reuse the same store to avoid registering two Core Data models for
    // the same classes. Test recovery against a non-empty temporary store.
    try BridgeJob.add(items, to: db, expected: before, using: store, record: { _ in })
    let after = try reader.inspect()
    guard after.users == items.count else { throw StickerFolderIssue.unsupported }
    let files = try Recovery.snapshot(reader, in: root.appendingPathComponent("Snapshot"))
    _ = try Recovery.protect(files, base: root.appendingPathComponent("Support"),
      verification: root.appendingPathComponent("Verified"), inventory: after)
  }

  private static func image(_ edge: Int, gif: Bool = false) throws -> StickerImage {
    let bytes = NSMutableData()
    let type = gif ? UTType.gif : UTType.png
    let frames = gif ? 2 : 1
    guard let context = CGContext(data: nil, width: edge, height: edge, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let destination = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, frames, nil)
    else { throw StickerFolderIssue.unavailable }
    for i in 0..<frames {
      context.setFillColor(red: CGFloat(i), green: 0.5, blue: 1, alpha: 1)
      context.fillEllipse(in: CGRect(x: 0, y: 0, width: edge, height: edge))
      guard let frame = context.makeImage() else { throw StickerFolderIssue.unavailable }
      let options: [CFString: Any] = gif
        ? [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.15]] : [:]
      CGImageDestinationAddImage(destination, frame, options as CFDictionary)
    }
    guard CGImageDestinationFinalize(destination) else { throw StickerFolderIssue.unavailable }
    return StickerImage(data: bytes as Data, width: edge, height: edge)
  }
}
