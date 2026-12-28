import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ProtocolInfo {
  // A candidate still has to pass an isolated store round trip on this Mac.
  static func supportsWriter(major: Int, build: String) -> Bool {
    (major == 26 && build.hasPrefix("25")) || (major == 27 && build == "26D5036g")
  }
  static var writerCandidate: Bool {
    supportsWriter(major: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                   build: currentBuild)
  }
  static var currentBuild: String {
    let url = URL(fileURLWithPath: "/System/Library/CoreServices/SystemVersion.plist")
    guard let data = try? Data(contentsOf: url),
      let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil))
        as? [String: Any]
    else { return "" }
    return dict["ProductBuildVersion"] as? String ?? ""
  }
  static let maxItems = 50
  static let maxPayload = 48_000_000
  // Use the stricter decimal interpretation of MSSticker's "less than 500 KB".
  // This is a per-image bound, distinct from the size of a whole IPC batch.
  static let imageByteLimit = 500_000
  static let maxAnimationEdge = 618
  static let maxFrames = 300
  static let maxFramePixels = 100_000_000
  static func acceptsAnimation(_ format: Format) -> Bool {
    (2...maxFrames).contains(format.frames) && format.pixels <= maxFramePixels / format.frames
  }
  static let still = "com.apple.stickers.role.still"
  static let keyboard = "com.apple.stickers.role.keyboard"
  static let animated = "com.apple.stickers.role.animated"
  static var appSupport: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Application Support/StickerBridge")
  }
}

struct StickerImage: Codable, Sendable {
  let data: Data
  let width: Int
  let height: Int
  var size: CGSize { CGSize(width: width, height: height) }
  var contentType: UTType? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil),
      let identifier = CGImageSourceGetType(src) as String?
    else { return nil }
    return UTType(identifier)
  }
  func validate(edge: Int, animated: Bool = false) throws {
    guard data.count < ProtocolInfo.imageByteLimit else {
      throw BridgeError(L("单张贴纸图像须小于 500 KB，请导出原文件或只添加首帧。"))
    }
    guard min(width, height) >= 1,
      animated ? (128...edge).contains(max(width, height)) : max(width, height) == edge,
      let src = CGImageSourceCreateWithData(data as CFData, nil), let format = Format.sniff(src),
      format.ext == "png" || (animated && ["gif", "heics"].contains(format.ext)),
      animated ? ProtocolInfo.acceptsAnimation(format) : format.frames == 1, format.width == width,
      format.height == height, CGImageSourceGetStatus(src) == .statusComplete
    else { throw BridgeError(L("贴纸的画布或帧数据不完整。")) }
    // A decodable poster does not tell us if the rest of a GIF is usable.
    for index in 0..<format.frames {
      try Task.checkCancellation()
      let ok = autoreleasepool {
        guard
          let frame = CGImageSourceCreateImageAtIndex(
            src, index,
            [kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: true]
              as CFDictionary)
        else { return false }
        return frame.width == width && frame.height == height
          && CGImageSourceGetStatusAtIndex(src, index) == .statusComplete
      }
      guard ok else { throw BridgeError(L("无法完整读取贴纸第 \(index + 1) 帧。")) }
    }
  }
}
struct PreparedSticker: Codable, Sendable {
  let name: String
  let still: StickerImage
  let keyboard: StickerImage
  let animated: StickerImage?
  var bytes: Int { still.data.count + keyboard.data.count + (animated?.data.count ?? 0) }
  var mainHash: Data { sha(animated?.data ?? still.data) }
  func verify() throws {
    guard !name.isEmpty, name.cleanName == name else { throw BridgeError(L("贴纸名称无效。")) }
    try still.validate(edge: 320)
    try keyboard.validate(edge: 96)
    if let animated {
      try animated.validate(edge: ProtocolInfo.maxAnimationEdge, animated: true)
      // Animation and cover can differ in resolution. Allow for pixel rounding
      // in both renditions but never silently change their aspect ratio.
      let error = abs(animated.width * still.height - animated.height * still.width)
      let tolerance = max(animated.width, animated.height) + max(still.width, still.height)
      guard error <= tolerance else { throw BridgeError(L("动图比例与封面不一致。")) }
    }
  }
}
struct BridgeReport: Codable, Sendable {
  var added = 0
  var duplicates = 0
  var backup: String?
  var error: String?
  var ids = [String]()
  var didStartLive = false
  var accessChecked = false
  var probePassed = false
  var folderIssue: StickerFolderIssue?
}
struct BridgeBatch: Codable, Sendable {
  let items: [PreparedSticker]
  var libraryBookmark: Data? = nil
  func checkLimits() throws {
    guard !items.isEmpty, items.count <= ProtocolInfo.maxItems,
      items.reduce(0, { $0 + $1.bytes }) <= ProtocolInfo.maxPayload
    else { throw BridgeError(L("单次请添加 1 至 50 张，转换后总量不超过 48 MB。")) }
  }
  func check() throws {
    try checkLimits()
    try items.forEach { try $0.verify() }
  }
}
