import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum Source: String, CaseIterable, Codable, Identifiable, Sendable {
  case qq, wechat, whatsapp, telegram, files
  var id: Self { self }
  var title: String {
    switch self {
    case .qq: "QQ"
    case .wechat: L("微信")
    case .whatsapp: "WhatsApp"
    case .telegram: "Telegram"
    case .files: L("本地文件")
    }
  }
  var symbol: String {
    switch self {
    case .qq: "bubble.left.fill"
    case .wechat: "bubble.left.and.bubble.right.fill"
    case .whatsapp: "phone.bubble.fill"
    case .telegram: "paperplane.fill"
    case .files: "folder.fill"
    }
  }
  var folder: URL? {
    guard let relative = initialDirectoryPath else { return nil }
    return FileManager.default.homeDirectoryForCurrentUser.appending(
      path: relative, directoryHint: .isDirectory)
  }
  var explanation: String {
    switch self {
    case .qq: L("读取 QQ 的收藏原图和商城表情包清单。也可以只选一个账号下的 Emoji 文件夹。")
    case .wechat: L("读取微信能直接打开的表情图片。若缓存为专用格式，请选择已导出的表情文件夹。")
    case .whatsapp: L("从 WhatsApp 的 stickers 文件夹读取本地 WebP 贴纸，按贴纸包分组。")
    case .telegram: L("选择 Telegram Desktop 导出结果中的 stickers 文件夹。支持 WebP 等图片，跳过 TGS 和视频。")
    case .files: L("选择一张、多张图片或整个文件夹。可直接拖入窗口。")
    }
  }
}

enum Quality: Int, Codable, Sendable {
  case thumbnail, cache, local, original, publicImage
  var title: String {
    switch self {
    case .original: L("本地原图")
    case .cache: L("聊天缓存")
    case .thumbnail: L("缩略图")
    case .local: L("源文件")
    case .publicImage: L("商城大图")
    }
  }
  var isPreview: Bool { self == .thumbnail || self == .cache }
}

struct BridgeError: LocalizedError, Sendable {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

extension String {
  var cleanName: String {
    let unsafe = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(
      .illegalCharacters)
    let s = String(unicodeScalars.filter { !unsafe.contains($0) }).trimmingCharacters(
      in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    var name = ""
    for char in s.prefix(76) {
      if name.utf8.count + String(char).utf8.count > 164 { break }
      name.append(char)
    }
    return name.isEmpty ? L("贴纸") : name
  }
  var looksLikeHash: Bool { count == 32 && utf8.count == 32 && allSatisfy(\.isHexDigit) }
}

struct Format: Codable, Hashable, Sendable {
  var width: Int
  var height: Int
  var frames: Int
  var ext: String
  var dimensions: String { "\(width) × \(height)" }
  var animated: Bool { frames > 1 }
  var pixels: Int { width * height }
  static func sniff(_ source: CGImageSource) -> Format? {
    guard let type = CGImageSourceGetType(source) as String?, let ext = extensions[type],
      let info = CGImageSourceCopyPropertiesAtIndex(
        source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any],
      let w = info[kCGImagePropertyPixelWidth] as? Int,
      let h = info[kCGImagePropertyPixelHeight] as? Int,
      w > 0, h > 0, w <= 32768, h <= 32768, w * h <= 130_000_000
    else { return nil }
    let transpose = (5...8).contains(info[kCGImagePropertyOrientation] as? Int ?? 1)
    let n =
      ["png", "gif", "webp", "heics", "avifs"].contains(ext) ? CGImageSourceGetCount(source) : 1
    guard n > 0 else { return nil }
    return Format(width: transpose ? h : w, height: transpose ? w : h, frames: n, ext: ext)
  }
  static let extensions = [
    "public.png": "png", "public.jpeg": "jpg", "com.compuserve.gif": "gif",
    "org.webmproject.webp": "webp",
    "public.heic": "heic", "public.heics": "heics", "public.heif": "heif", "public.avif": "avif",
    "public.avifs": "avifs",
    "public.tiff": "tiff", "com.microsoft.bmp": "bmp", "public.jpeg-2000": "jp2",
    "public.jxl": "jxl",
  ]
}

struct PublicVersion: Hashable, Sendable {
  let resourceID: String
  let width: Int
  let height: Int
  var usesItemSize = false
  var dimensions: String { "\(width) × \(height)" }
  var address: URL? {
    guard resourceID.looksLikeHash, (128...1024).contains(width), (128...1024).contains(height)
    else { return nil }
    return URL(
      string:
        "https://i.gtimg.cn/club/item/parcel/item/\(resourceID.prefix(2))/\(resourceID)/\(width)x\(height).png"
    )
  }
}

struct Asset: Identifiable, Hashable, Sendable {
  var id: String
  var url: URL
  var source: Source
  var category: String
  var pack: String
  var title: String
  var keywords: String
  var quality: Quality
  var format: Format
  var bytes: Int
  var modified: Date
  var available: PublicVersion?
  var originalURL: URL?
  var byteText: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
  var searchable: String {
    [title, keywords, pack, category, category.categoryTitle, url.lastPathComponent].joined(separator: " ")
  }
  var groupName: String { pack.isEmpty ? category.categoryTitle : pack }
  var exportName: String { title.cleanName + "." + format.ext }

  static func read(
    _ url: URL, _ source: Source, _ category: String, pack: String = "", title: String? = nil,
    keywords: String = "", quality: Quality = .local, publicVersion: PublicVersion? = nil
  ) -> Asset? {
    guard
      let values = try? url.resourceValues(forKeys: [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
      ]),
      values.isRegularFile == true, values.isSymbolicLink != true,
      let bytes = values.fileSize, (12...512_000_000).contains(bytes),
      let image = CGImageSourceCreateWithURL(
        url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
      let format = Format.sniff(image)
    else { return nil }
    let name = url.deletingPathExtension().lastPathComponent
    let fallback = name.looksLikeHash ? String(name.prefix(8)) : name
    return Asset(
      id: source.rawValue + "|" + url.standardizedFileURL.path, url: url, source: source,
      category: category, pack: pack,
      title: (title?.isEmpty == false ? title! : fallback).cleanName, keywords: keywords,
      quality: quality, format: format, bytes: bytes,
      modified: values.contentModificationDate ?? .distantPast,
      available: publicVersion.flatMap {
        $0.width * $0.height > format.pixels && !format.animated ? $0 : nil
      })
  }

  func sourceData(max: Int = 512_000_000) throws -> Data {
    guard bytes <= max else { throw BridgeError(L("文件过大，请先导出源文件。")) }
    guard let fresh = Asset.read(url, source, category), fresh.bytes == bytes,
      fresh.modified == modified, fresh.format == format
    else { throw BridgeError(L("源文件已变化或无法读取，请刷新来源。")) }
    let data = try Data(contentsOf: url)
    guard data.count == bytes, let checked = CGImageSourceCreateWithData(data as CFData, nil),
      Format.sniff(checked) == format
    else { throw BridgeError(L("无法验证源文件。")) }
    return data
  }
}

struct Scan: Sendable {
  var assets: [Asset] = []
  var skipped = 0
  var notices: [String] = []
  var rootsFound = 0
  var previews: Int { assets.filter { $0.quality.isPreview }.count }
  mutating func include(_ a: Asset?) {
    if let a { assets.append(a) } else { skipped += 1 }
  }
}

func sha(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
