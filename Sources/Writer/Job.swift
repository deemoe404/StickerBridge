import CryptoKit
import Foundation
import ImageIO
import Stickers
import UniformTypeIdentifiers

enum BridgeJob {
  // ImageIO includes encoding timestamps in HEICS. Never change the media
  // bytes to deduplicate. For matching covers only, compare every decoded
  // frame and duration so two animations sharing a poster stay distinct.
  private static func motionKey(_ data: Data) throws -> Data {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil),
      let f = Format.sniff(src), f.ext == "heics", ProtocolInfo.acceptsAnimation(f),
      max(f.width, f.height) <= ProtocolInfo.maxAnimationEdge,
      let color = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: f.width, height: f.height, bitsPerComponent: 8,
        bytesPerRow: f.width * 4, space: color,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let address = context.data
    else { throw BridgeError(L("无法核对动图内容。")) }
    context.setBlendMode(.copy)
    var hash = SHA256()
    hash.update(data: Data("\(f.dimensions)-\(f.frames)".utf8))
    for index in 0..<f.frames {
      try autoreleasepool {
        guard
          let frame = CGImageSourceCreateImageAtIndex(
            src, index,
            [kCGImageSourceShouldCache: false] as CFDictionary),
          let info = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any],
          let props = info[kCGImagePropertyHEICSDictionary] as? [CFString: Any],
          let time =
            (props[kCGImagePropertyHEICSUnclampedDelayTime] ?? props[kCGImagePropertyHEICSDelayTime])
            as? Double
        else { throw BridgeError(L("无法核对动图帧数据。")) }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: f.width, height: f.height))
        hash.update(bufferPointer: UnsafeRawBufferPointer(start: address, count: f.pixels * 4))
        withUnsafeBytes(of: time.bitPattern.littleEndian) { hash.update(bufferPointer: $0) }
      }
    }
    return Data(hash.finalize())
  }

  private static func uniqueItems(_ items: [PreparedSticker], db: ReadStore, inventory: Inventory)
    throws -> [PreparedSticker]
  {
    var seen = inventory.fingerprints
    let pending = items.filter { seen.insert($0.mainHash).inserted }
    let animatedCovers = pending.compactMap { item -> Data? in
      item.animated?.contentType?.identifier == "public.heics" ? sha(item.still.data) : nil
    }
    guard !animatedCovers.isEmpty else { return pending }
    var covers = Set<Data>()
    var compare = Set<Data>()
    for cover in animatedCovers where !covers.insert(cover).inserted { compare.insert(cover) }
    var candidates = Set<Data>()
    for row in inventory.rows.values where row.kind == 1 {
      guard let poster = row.roles[ProtocolInfo.still], covers.contains(poster),
        let motion = row.roles[ProtocolInfo.animated]
      else { continue }
      compare.insert(poster)
      candidates.insert(motion)
    }
    guard !compare.isEmpty else { return pending }
    var decoded = Set<Data>()
    try db.matchingAnimations(candidates) { bytes in
      if let key = try? motionKey(bytes) { decoded.insert(key) }
    }
    return try pending.filter { item in
      guard let animation = item.animated, animation.contentType?.identifier == "public.heics",
        compare.contains(sha(item.still.data))
      else { return true }
      return try decoded.insert(motionKey(animation.data)).inserted
    }
  }

  private static func matches(_ reps: [NSObject], _ item: PreparedSticker) -> Bool {
    var expected = [(ProtocolInfo.still, item.still), (ProtocolInfo.keyboard, item.keyboard)]
    if let motion = item.animated { expected.insert((ProtocolInfo.animated, motion), at: 0) }
    guard expected.count == reps.count else { return false }
    for (i, entry) in expected.enumerated() {
      let (role, image) = entry
      let stored = reps[i]
      guard let type = image.contentType,
        stored.value(forKey: "role") as? String == role,
        stored.value(forKey: "uti") as? UTType == type,
        (stored.value(forKey: "size") as? NSValue)?.sizeValue == image.size,
        stored.value(forKey: "isPreferred") as? Bool == (i == 0),
        stored.value(forKey: "isAnimated") as? Bool == (role == ProtocolInfo.animated),
        stored.value(forKey: "data") as? Data == image.data
      else { return false }
    }
    return true
  }

  static func add(
    _ items: [PreparedSticker], to url: URL, expected: Inventory,
    using existing: StickerStore? = nil, record: (UUID) -> Void
  ) throws {
    let store = existing ?? StickerStore(persistence: .customFile(url))
    guard try store.count(type: .userContent) == expected.users,
      try store.count(type: .recent) == expected.recent
    else { throw BridgeError(L("系统返回的贴纸数与快照不同，已停止。")) }
    var saved = [(UUID, PreparedSticker)]()
    for item in items {
      let still = Sticker.Representation(
        data: item.still.data, uti: .png, size: item.still.size, role: ProtocolInfo.still,
        isPreferred: item.animated == nil)
      let preview = Sticker.Representation(
        data: item.keyboard.data, uti: .png, size: item.keyboard.size, role: ProtocolInfo.keyboard,
        isPreferred: false)
      var images = [still, preview]
      if let motion = item.animated {
        guard let type = motion.contentType else { throw BridgeError(L("无法识别动图格式。")) }
        // The picker can inspect the first representation independently of
        // isPreferred. Keep both signals consistent with the actual bytes.
        images.insert(
          Sticker.Representation(
            data: motion.data, uti: type, size: motion.size, role: ProtocolInfo.animated,
            isPreferred: true), at: 0)
      }
      let sticker = Sticker(
        type: .userContent, representations: images, name: item.name, metadata: nil,
        externalURI: nil)
      sticker.setValue(item.name, forKey: "accessibilityName")
      sticker.setValue(item.name, forKey: "searchText")
      let written = try store.addSticker(sticker)
      guard let id = written.value(forKey: "identifier") as? UUID else {
        throw BridgeError(L("系统没有返回新增贴纸的编号。"))
      }
      record(id)
      guard expected.rows[id] == nil,
        let found = try store.sticker(identifier: id, representationSpecifier: .all),
        found.value(forKey: "externalURI") as? String == "sticker:///user/identifier/"
          + id.uuidString,
        let reps = found.value(forKey: "representations") as? [NSObject],
        matches(reps, item)
      else { throw BridgeError(L("系统框架未返回完整的贴纸，请检查贴纸面板。")) }
      saved.append((id, item))
    }
    let current = try ReadStore(url).inspect()
    try current.verifying(additions: saved, since: expected)
  }

  /// The caller chooses the production constant or an isolated test store, never a path from a request.
  static func perform(
    _ batch: BridgeBatch, target: URL, appFolder: URL, scratch: URL, report: inout BridgeReport
  ) throws {
    // main.swift fully decoded and validated the batch before resolving the
    // destination. Avoid decoding hundreds of frames again on every replay.
    try batch.checkLimits()
    let db = try ReadStore(target)
    let stamp = try db.version()
    let state = try db.inspect()
    let unique = try uniqueItems(batch.items, db: db, inventory: state)
    report.duplicates = batch.items.count - unique.count
    if unique.isEmpty { return }
    let trial = scratch.appendingPathComponent("Trial")
    let files = try Recovery.snapshot(db, in: trial)
    let testDB = trial.appendingPathComponent(Recovery.database)
    guard try ReadStore(testDB).inspect() == state, try db.version() == stamp else {
      throw BridgeError(L("快照期间贴纸库已变化，请稍后再试。"))
    }
    let verified = scratch.appendingPathComponent("Verified")
    let archive = try Recovery.protect(
      files, base: appFolder, verification: verified, inventory: state)
    report.backup = archive.lastPathComponent
    try autoreleasepool {
      try add(unique, to: testDB, expected: state, record: { _ in })
    }
    guard try db.inspect() == state, try db.version() == stamp,
      try ReadStore(target).inspect() == state
    else { throw BridgeError(L("试写期间现用库已变化。没有向现用库写入，请稍后重试。")) }
    report.didStartLive = true
    try add(unique, to: target, expected: state) { id in
      report.added += 1
      report.ids.append(id.uuidString)
    }
  }
}
