import CoreGraphics
import Foundation
import ImageIO

struct ExportResult: Sendable {
  var files = [URL]()
  var errors = [String]()
  var cancelled = false
  var verifiedBytes = 0
}

enum Exporter {
  static func writeVerified(_ bytes: Data, to destination: URL) throws {
    try bytes.write(to: destination, options: .withoutOverwriting)
    let verify = try Data(contentsOf: destination, options: .mappedIfSafe)
    guard verify == bytes else { throw BridgeError(L("写入后核对失败。")) }
  }
  static func write(
    _ assets: [Asset], into folder: URL, organize: Bool,
    progress: @Sendable (Int) -> Void = { _ in }
  ) -> ExportResult {
    var output = ExportResult()
    for (i, asset) in assets.enumerated() {
      if Task.isCancelled {
        output.cancelled = true
        break
      }
      do {
        try autoreleasepool {
          var dir = folder.resolvingSymlinksInPath().standardizedFileURL
          if organize {
            let groups = [asset.source.title, asset.category.categoryTitle, asset.pack].filter { !$0.isEmpty }
            var previous = ""
            for part in groups where part != previous {
              let child = dir.appendingPathComponent(part.cleanName, isDirectory: true)
              if !FileManager.default.fileExists(atPath: child.path) {
                try FileManager.default.createDirectory(
                  at: child, withIntermediateDirectories: false)
              }
              let v = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
              guard v.isDirectory == true, v.isSymbolicLink != true else {
                throw BridgeError(L("目标文件夹是链接或同名文件。"))
              }
              dir = child
              previous = part
            }
          }
          let bytes = try asset.sourceData()
          let stem = asset.title.cleanName
          let ext = asset.format.ext
          for serial in 1...10000 {
            let name = stem + (serial == 1 ? "" : " \(serial)") + "." + ext
            let destination = dir.appendingPathComponent(name)
            do {
              try writeVerified(bytes, to: destination)
            } catch let e as CocoaError where e.code == .fileWriteFileExists { continue }
            output.files.append(destination)
            output.verifiedBytes += bytes.count
            return
          }
          throw BridgeError(L("目标目录中同名文件过多。"))
        }
      } catch { output.errors.append("\(asset.title) · \(error.localizedDescription)") }
      progress(i + 1)
    }
    return output
  }
}

/// No credentials, cookies, cache, arbitrary URL, redirects or source uploads.
private final class ImagePolicy: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) { completionHandler(nil) }
}

enum PublicImageService {
  static func larger(_ item: Asset, in temporary: URL) async throws -> Asset {
    guard item.source == .qq, item.category == ScannerService.market, let version = item.available,
      let remote = version.address
    else { throw BridgeError(L("没有公开大图地址。")) }
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCache = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 10
    config.timeoutIntervalForResource = 18
    let session = URLSession(configuration: config, delegate: ImagePolicy(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let (stream, response) = try await session.bytes(from: remote)
    if (response as? HTTPURLResponse)?.statusCode == 404 {
      throw BridgeError(L("腾讯未提供 \(version.dimensions) 的公开 PNG，已保留本地版本。"))
    }
    guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == remote,
      response.mimeType == "image/png", response.expectedContentLength <= 4_194_304
    else { throw BridgeError(L("腾讯服务器未返回可验证的 PNG。")) }
    var data = Data()
    for try await byte in stream {
      guard data.count < 4_194_304 else { throw BridgeError(L("返回文件过大。")) }
      data.append(byte)
    }
    try Task.checkCancellation()
    return try verified(data, replacing: item, in: temporary)
  }

  static func verified(_ data: Data, replacing item: Asset, in temporary: URL) throws -> Asset {
    guard item.source == .qq, item.category == ScannerService.market,
      let version = item.available, version.address != nil, data.count <= 4_194_304
    else { throw BridgeError(L("没有有效的商城大图规格。")) }
    let local = try item.sourceData()
    guard let src = CGImageSourceCreateWithData(data as CFData, nil), let f = Format.sniff(src),
      f.ext == "png", !f.animated,
      f.width == version.width, f.height == version.height, f.pixels > item.format.pixels,
      CGImageSourceGetStatus(src) == .statusComplete,
      let original = CGImageSourceCreateWithData(local as CFData, nil), let a = pixels(original),
      let b = pixels(src),
      zip(a, b).reduce(0, { $0 + abs(Int($1.0) - Int($1.1)) }) < a.count * 27
    else { throw BridgeError(L("图片尺寸或内容不符，已保留本地版本。")) }
    let url = temporary.appendingPathComponent(UUID().uuidString + ".png")
    try data.write(to: url, options: .withoutOverwriting)
    guard
      var upgraded = Asset.read(
        url, .qq, item.category, pack: item.pack, title: item.title, keywords: item.keywords,
        quality: .publicImage)
    else { throw BridgeError(L("无法载入大图。")) }
    upgraded.id = item.id
    upgraded.originalURL = item.url
    return upgraded
  }
  static func pixels(_ source: CGImageSource) -> [UInt8]? {
    guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
        data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 96, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 24))
    guard let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    return Array(UnsafeBufferPointer(start: p, count: 2304))
  }
}
