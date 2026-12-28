import Foundation
import ImageIO

@main struct RenderTrial {
  static func main() throws {
    let urls = [
      URL(fileURLWithPath: "outputs/电脑前流泪.png"), URL(fileURLWithPath: "outputs/上班-商城300.png"),
    ]
    let cached = try Data(contentsOf: URL(fileURLWithPath: "outputs/电脑前流泪-320.png"))
    var items = try urls.map {
      try StickerRenderer.prepare(Asset.read($0, .files, "测试")!, animated: true)
    }
    guard items[0].still.data == cached else { throw BridgeError("与单张验证的 320 版本不一致。") }
    let q = try ScannerService().scan(.qq, roots: [Source.qq.folder!])
    for ext in ["png", "gif"] {
      guard
        let sample = q.assets.first(where: {
          $0.format.animated && $0.format.frames < 25 && $0.format.ext == ext && $0.bytes < 60000
        })
      else { continue }
      let img = try StickerRenderer.prepare(sample, animated: true)
      guard let data = img.animated?.data,
        let src = CGImageSourceCreateWithData(data as CFData, nil),
        CGImageSourceGetCount(src) == sample.format.frames
      else { throw BridgeError("动图不完整。") }
      items.append(img)
      print(ext, sample.format.frames, data.count)
    }
    items.append(items[0])
    let b = BridgeBatch(items: items)
    try b.check()
    let coder = PropertyListEncoder()
    coder.outputFormat = .binary
    try coder.encode(b).write(to: URL(fileURLWithPath: "work/test.plist"))
    print("已生成", items.count, "项，首张与实发 320 版 PNG 完全相同。")
  }
}
