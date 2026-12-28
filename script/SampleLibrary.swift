import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Standalone, offline fixtures for the source distribution. All artifacts
// live inside a new run-specific test directory. No account or network needed.
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
  .resolvingSymlinksInPath()
let fm = FileManager.default
guard root.lastPathComponent.hasPrefix("StickerBridge-UI-"),
  root.deletingLastPathComponent().path == fm.temporaryDirectory.resolvingSymlinksInPath().path
else { exit(2) }
func make(_ path: String, edge: Int, tint: Int, frames: Int = 1) throws {
  let file = root.appendingPathComponent(path)
  try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
  let bytes = NSMutableData()
  let type: UTType = frames > 1 ? .gif : .png
  let out = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, frames, nil)!
  if frames > 1 {
    CGImageDestinationSetProperties(
      out,
      [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
  }
  for k in 0..<frames {
    let h = frames == 1 ? edge : edge * 3 / 4
    let ctx = CGContext(
      data: nil, width: edge, height: h, bitsPerComponent: 8, bytesPerRow: 4 * edge,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(edge) / 100, y: CGFloat(h) / 100)
    ctx.setFillColor(red: CGFloat((tint * 29) % 100) / 112, green: 0.48, blue: 0.92, alpha: 1)
    ctx.fillEllipse(in: CGRect(x: 7, y: 7, width: 86, height: 86))
    ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    let offset = sin(CGFloat(k) * 2 * .pi / CGFloat(frames)) * 9
    for x in [30, 59] {
      ctx.fillEllipse(in: CGRect(x: CGFloat(x) + offset, y: 53, width: 11, height: 16))
    }
    ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 1)
    ctx.setLineWidth(6)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: 33 + offset, y: 37))
    ctx.addQuadCurve(to: CGPoint(x: 67 + offset, y: 37), control: CGPoint(x: 50 + offset, y: 15))
    ctx.strokePath()
    let info = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.12]] as CFDictionary
    CGImageDestinationAddImage(out, ctx.makeImage()!, frames == 1 ? nil : info)
  }
  guard CGImageDestinationFinalize(out) else { exit(3) }
  try (bytes as Data).write(to: file, options: .withoutOverwriting)
}
let qa = "work/qa/"
try make(qa + "local/周末表情/小蓝猫.jpg", edge: 400, tint: 2, frames: 39)
try make(qa + "local/周末表情/电脑前流泪.png", edge: 126, tint: 4)
try make("outputs/电脑前流泪.png", edge: 126, tint: 4)
try make(qa + "target.png", edge: 300, tint: 1)
let folder = qa + "input/Emoji/marketface/"
let names = [
  "好的", "我吗", "在吗", "饿了", "emm", "举手", "可怜", "哭唧唧", "搓脸", "少看扁我", "摸鱼", "羞涩", "咯噔", "爱你", "上班",
  "快递",
]
var entries = [[String: String]]()
for (index, name) in names.enumerated() {
  let id = String(format: "%032x", index + 1)
  try make(folder + "246968/" + id + "_thu.png", edge: 126, tint: index + 1)
  entries.append(["id": id, "name": name])
}
let manifest: [String: Any] = [
  "name": "迪莫的日常", "imgs": entries, "price": 0, "isApng": 0,
  "supportSize": [["Width": 300, "Height": 300]],
]
let json = root.appendingPathComponent(folder + "json/246968.jtmp")
try fm.createDirectory(at: json.deletingLastPathComponent(), withIntermediateDirectories: true)
try JSONSerialization.data(withJSONObject: manifest).write(to: json, options: .withoutOverwriting)
