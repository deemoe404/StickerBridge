import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension Checks {
  /// Generated fixtures only. No QQ media is included in the source archive.
  private static func animationSample(
    type: UTType, count: Int, noisy: Bool = false,
    alternate: Bool = false, tail: Double = 0.12
  ) throws -> Data {
    let isGIF = type == .gif
    let container = isGIF ? kCGImagePropertyGIFDictionary : kCGImagePropertyPNGDictionary
    let delay = isGIF ? kCGImagePropertyGIFDelayTime : kCGImagePropertyAPNGDelayTime
    let loop = isGIF ? kCGImagePropertyGIFLoopCount : kCGImagePropertyAPNGLoopCount
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, count, nil),
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { throw BridgeError("fixture destination") }
    CGImageDestinationSetProperties(dest, [container: [loop: 0]] as CFDictionary)
    let w = count >= 150 ? 16 : 400
    let h = count >= 150 ? 16 : (noisy ? 299 : 300)
    for i in 0..<count {
      try autoreleasepool {
        guard
          let canvas = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self)
        else { throw BridgeError("fixture canvas") }
        if noisy {
          // Dense changing imagery is too large for a 320 px lossless APNG.
          var n = UInt32(13 + i + (alternate && i > 0 ? 999 : 0))
          for pixel in 0..<(w * h) {
            let offset = pixel * 4
            for c in 0..<3 {
              n = n &* 1_664_525 &+ 1_013_904_223
              pixels[offset + c] = UInt8(n >> 24)
            }
            pixels[offset + 3] = 255
          }
          canvas.clear(CGRect(x: 0, y: 0, width: 80, height: h))
        } else {
          canvas.setFillColor(red: 0.2, green: 0.5, blue: 1, alpha: 1)
          canvas.fill(CGRect(x: (i * 7) % (w - 4), y: 0, width: w / 5, height: h / 2))
        }
        guard let frame = canvas.makeImage() else { throw BridgeError("fixture image") }
        CGImageDestinationAddImage(
          dest, frame, [container: [delay: i == count - 1 ? tail : 0.12]] as CFDictionary)
      }
    }
    guard CGImageDestinationFinalize(dest) else { throw BridgeError("fixture finalization") }
    return out as Data
  }

  static func verifyAnimationImport(in root: URL, writer: URL) async throws {
    func asset(_ data: Data, _ name: String) throws -> Asset {
      let file = root.appendingPathComponent(name)
      try data.write(to: file)
      guard let item = Asset.read(file, .files, "本地文件") else { throw BridgeError("fixture read") }
      return item
    }
    let gif = try animationSample(type: .gif, count: 39)
    let misnamed = try asset(gif, "animated.jpg")
    let prepared = try StickerRenderer.prepare(misnamed, animated: true)
    guard let motion = prepared.animated else { throw BridgeError("missing animation") }
    try check(
      motion.contentType == .gif && gif == motion.data && prepared.mainHash == sha(gif)
        && StickerRenderer.preservesOriginal(misnamed), "按文件内容识别 GIF，39 帧原始数据逐字节保留")
    try check(
      motion.width == 400 && motion.height == 300 && prepared.still.width == 320
        && prepared.still.height == 240 && prepared.keyboard.width == 96,
      "动图、静态封面、键盘预览分别使用真实尺寸")
    let source = CGImageSourceCreateWithData(motion.data as CFData, nil)!
    try check(
      CGImageSourceGetCount(source) == 39
        && (0..<39).allSatisfy {
          abs(StickerRenderer.duration(source, frame: $0) - 0.12) < 0.0001
        }, "核对 39 帧以及每帧 120 毫秒")
    let stillOnly = try StickerRenderer.prepare(misnamed, animated: false)
    try check(
      stillOnly.animated == nil && stillOnly.still.data == prepared.still.data,
      "只有手动关闭动画才改用首帧")
    let smallAPNG = try animationSample(type: .png, count: 3)
    let apng = try StickerRenderer.prepare(asset(smallAPNG, "normal.png"), animated: true)
    try check(
      apng.animated?.contentType == .png && apng.animated?.data == smallAPNG,
      "符合条件的 APNG 保留原文件")
    let other = PreparedSticker(
      name: "比例不符", still: prepared.still, keyboard: prepared.keyboard,
      animated: StickerImage(data: gif, width: 400, height: 301))
    try check((try? other.verify()) == nil, "拦截与动图实际尺寸不符的声明")
    var excessive = gif
    guard excessive.count < ProtocolInfo.imageByteLimit else { throw BridgeError("fixture size") }
    excessive.append(Data(repeating: 0, count: ProtocolInfo.imageByteLimit - excessive.count))
    let large = StickerImage(data: excessive, width: 400, height: 300)
    let invalid = PreparedSticker(
      name: "超限", still: prepared.still, keyboard: prepared.keyboard, animated: large)
    try check((try? BridgeBatch(items: [invalid]).check()) == nil, "达到 500,000 字节的图片在备份和写入之前拦截")
    try check(
      ProtocolInfo.acceptsAnimation(Format(width: 346, height: 302, frames: 284, ext: "gif"))
        && !ProtocolInfo.acceptsAnimation(
          Format(width: 1024, height: 1024, frames: 100, ext: "gif")),
      "按总解码像素和帧数限制资源，允许小画幅长动画")
    let tooLong = try asset(
      animationSample(type: .gif, count: ProtocolInfo.maxFrames + 1), "long.gif")
    let rejected = await BatchImport.start(
      [tooLong], animate: true, report: { _ in },
      submit: { _ in
        throw BridgeError("不应提交超限动图")
      })
    try check(
      rejected.rejected.count == 1 && rejected.stopped == nil && !rejected.hasBackup
        && rejected.added == 0 && rejected.batches == 0, "过长动图保留选中，未写入也未自动降为静态")
    let full = try asset(animationSample(type: .png, count: 6, noisy: true), "large.png")
    let different = try asset(
      animationSample(type: .png, count: 6, noisy: true, alternate: true), "different.png")
    try await verifyConsent(plain: misnamed, first: full, second: different, writer: writer)
    let processed = try StickerRenderer.prepare(full, animated: true)
    let repeatProcessing = try StickerRenderer.prepare(full, animated: true)
    let sameCover = try StickerRenderer.prepare(different, animated: true)
    guard let compact = processed.animated,
      let decoded = CGImageSourceCreateWithData(compact.data as CFData, nil),
      let frame = CGImageSourceCreateImageAtIndex(decoded, 0, nil),
      let context = CGContext(
        data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8,
        bytesPerRow: frame.width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw BridgeError("compression") }
    context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
    try check(
      full.bytes > 500_000 && compact.data.count < 500_000 && CGImageSourceGetCount(decoded) == 6
        && (0..<6).allSatisfy { abs(StickerRenderer.duration(decoded, frame: $0) - 0.12) < 0.005 },
      "较大的透明动图压缩后仍保留所有帧和时长")
    try check(
      context.data?.load(fromByteOffset: 3, as: UInt8.self) == 0
        && context.data?.load(fromByteOffset: (frame.width / 2) * 4 + 3, as: UInt8.self) == 255,
      "压缩后透明区与不透明区仍可分辨")
    try check(
      processed.still.data == sameCover.still.data && processed.mainHash != sameCover.mainHash,
      "相同封面可对应不同动画")
    let lastPause = try asset(
      animationSample(type: .png, count: 6, noisy: true, tail: 0.70), "pause.png")
    let held = try StickerRenderer.prepare(lastPause, animated: true)
    guard let data = held.animated?.data,
      let input = CGImageSourceCreateWithData(data as CFData, nil)
    else { throw BridgeError("held frame") }
    let delays = (0..<CGImageSourceGetCount(input)).map {
      StickerRenderer.duration(input, frame: $0)
    }
    try check(
      (6...7).contains(delays.count) && delays.prefix(5).allSatisfy { abs($0 - 0.12) < 0.005 }
        && abs(delays.dropFirst(5).reduce(0, +) - 0.70) < 0.005,
      "变速动图保留最后画面 700 毫秒的停留时长")
    let trial = try WriterClient.submit(
      BridgeBatch(items: [
        prepared, apng, processed, repeatProcessing, sameCover, held, prepared,
      ]), executable: writer)
    try check(
      trial.added == 5 && trial.duplicates == 2 && trial.error == nil,
      "独立库回读 GIF、APNG、压缩动画的格式与首选顺序，重复转码去重且保留同封面的不同动图")
    print("压缩动图验证格式", compact.contentType?.identifier ?? "?")
  }
}
