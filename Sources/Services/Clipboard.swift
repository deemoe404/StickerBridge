import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Called only from a user-initiated Paste action. Text and URL strings are never read.
@MainActor enum ClipboardImages {
  static func files(from board: NSPasteboard, scratch: URL) throws -> [URL] {
    let candidates =
      board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
      as? [URL] ?? []
    let urls = candidates.filter { url in
      guard url.isFileURL else { return false }
      return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
    if !urls.isEmpty { return urls }
    let preferred = [
      UTType.gif, UTType.webP, UTType.png, UTType.heic, UTType.jpeg, UTType.tiff, UTType.bmp,
    ]
    var result = [URL]()
    for item in (board.pasteboardItems ?? []).prefix(50) {
      for type in preferred {
        let candidate = NSPasteboard.PasteboardType(type.identifier)
        guard item.types.contains(candidate), let data = item.data(forType: candidate),
          data.count <= 100_000_000,
          let src = CGImageSourceCreateWithData(data as CFData, nil), let format = Format.sniff(src)
        else { continue }
        let destination = scratch.appendingPathComponent(
          L("粘贴的图片 ") + UUID().uuidString.prefix(6) + "." + format.ext)
        try data.write(to: destination, options: .withoutOverwriting)
        result.append(destination)
        break
      }
    }
    guard !result.isEmpty else { throw BridgeError(L("剪贴板中没有可读取的图片。可在聊天应用里复制图片，或直接选择图片文件。")) }
    return result
  }
}
