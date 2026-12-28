import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum StickerRenderer {
  static func preservesOriginal(_ item: Asset) -> Bool {
    let f = item.format
    return f.animated && ["gif", "png"].contains(f.ext)
      && item.bytes < ProtocolInfo.imageByteLimit
      && (300...ProtocolInfo.maxAnimationEdge).contains(max(f.width, f.height))
      && ProtocolInfo.acceptsAnimation(f)
  }

  static func prepare(_ item: Asset, animated: Bool) throws -> PreparedSticker {
    let data = try item.sourceData(max: 100_000_000)
    guard
      let src = CGImageSourceCreateWithData(
        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetStatus(src) == .statusComplete
    else { throw BridgeError(L("图片未下载完整。")) }
    let size = item.format
    if animated && size.animated && !ProtocolInfo.acceptsAnimation(size) {
      throw BridgeError(L("动图超过 \(ProtocolInfo.maxFrames) 帧或像素总量太大。可只添加首帧，或原样导出。"))
    }
    let first = try draw(src, 0, format: size)
    let still = try png(first)
    guard let stillSource = CGImageSourceCreateWithData(still.data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        stillSource, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 96, kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    else { throw BridgeError(L("无法制作键盘缩略图。")) }
    let preview = try png(image)
    let animation: StickerImage?
    if !size.animated || !animated {
      animation = nil
    } else if preservesOriginal(item) {
      animation = StickerImage(data: data, width: size.width, height: size.height)
    } else {
      animation = try animate(src, format: size, original: data, first: first)
    }
    let result = PreparedSticker(
      name: item.title.cleanName, still: still, keyboard: preview, animated: animation)
    try result.verify()
    return result
  }
  static func dimensions(_ format: Format, edge: Int = 320, even: Bool = false) -> (Int, Int) {
    let ratio = Double(edge) / Double(max(format.width, format.height))
    // HEICS rounds odd edges up to even. Render to the closest even pixel
    // ourselves so the encoded size is exact and no blank row is introduced.
    let unit = even ? 2 : 1
    func scale(_ n: Int) -> Int {
      max(1, Int((Double(n) * ratio / Double(unit)).rounded())) * unit
    }
    return (scale(format.width), scale(format.height))
  }
  private static func draw(
    _ source: CGImageSource, _ index: Int, format: Format,
    edge: Int = 320, even: Bool = false
  ) throws -> CGImage {
    let (w, h) = dimensions(format, edge: edge, even: even)
    let p = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
    let oriented = (p?[kCGImagePropertyOrientation] as? Int ?? 1) != 1
    let frame: CGImage?
    if oriented || format.pixels > 8_000_000 {
      let opts: [CFString: Any] = [
        kCGImageSourceThumbnailMaxPixelSize: 1280,
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCache: false,
      ]
      frame = CGImageSourceCreateThumbnailAtIndex(source, index, opts as CFDictionary)
    } else {
      frame = CGImageSourceCreateImageAtIndex(
        source, index, [kCGImageSourceShouldCache: false] as CFDictionary)
    }
    guard let frame, let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw BridgeError(L("无法解码第 \(index + 1) 帧。")) }
    context.interpolationQuality = .high
    context.setBlendMode(.copy)
    context.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let rendered = context.makeImage() else { throw BridgeError(L("无法生成贴纸图像。")) }
    return rendered
  }

  private static func png(_ image: CGImage) throws -> StickerImage {
    let bytes = NSMutableData()
    guard
      let encoder = CGImageDestinationCreateWithData(
        bytes, UTType.png.identifier as CFString, 1, nil)
    else { throw BridgeError(L("无法初始化 PNG 编码器。")) }
    CGImageDestinationAddImage(encoder, image, nil)
    guard CGImageDestinationFinalize(encoder) else { throw BridgeError(L("PNG 编码失败。")) }
    return StickerImage(data: bytes as Data, width: image.width, height: image.height)
  }

  static func duration(_ source: CGImageSource, frame: Int) -> Double {
    let info = CGImageSourceCopyPropertiesAtIndex(source, frame, nil) as? [CFString: Any]
    for (key, u, c) in [
      (
        kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime,
        kCGImagePropertyGIFDelayTime
      ),
      (
        kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime,
        kCGImagePropertyAPNGDelayTime
      ),
      (
        kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime,
        kCGImagePropertyWebPDelayTime
      ),
      (
        kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime,
        kCGImagePropertyHEICSDelayTime
      ),
    ] {
      if let values = info?[key] as? [CFString: Any],
        let time = (values[u] ?? values[c]) as? Double, time.isFinite, time > 0
      {
        return max(0.01, min(60, time))
      }
    }
    return 0.1
  }

  private enum MotionCodec: Hashable {
    case apng, heics, gif

    var type: String {
      switch self {
      case .apng: UTType.png.identifier
      case .heics: "public.heics"
      case .gif: UTType.gif.identifier
      }
    }

    var keys: (dictionary: CFString, loop: CFString, delay: CFString, unclamped: CFString) {
      switch self {
      case .apng:
        (
          kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGLoopCount,
          kCGImagePropertyAPNGDelayTime, kCGImagePropertyAPNGUnclampedDelayTime
        )
      case .heics:
        (
          kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSLoopCount,
          kCGImagePropertyHEICSDelayTime, kCGImagePropertyHEICSUnclampedDelayTime
        )
      case .gif:
        (
          kCGImagePropertyGIFDictionary, kCGImagePropertyGIFLoopCount,
          kCGImagePropertyGIFDelayTime, kCGImagePropertyGIFUnclampedDelayTime
        )
      }
    }
  }

  private enum EncodingFailure: Error { case unsupported }

  private static func animate(
    _ source: CGImageSource, format: Format, original: Data, first: CGImage
  )
    throws -> StickerImage
  {
    let times = (0..<format.frames).map { duration(source, frame: $0) }
    let longest = max(format.width, format.height)
    // Prefer a full-sized lossless result, then the original small file if
    // resampling enlarged it too much. HEICS supports alpha and compact motion.
    // Use a palette fallback only for GIFs so a source with partial alpha is
    // never silently quantized to a binary transparency mask.
    var attempts: [(MotionCodec, Int, Double?)] = [
      (.apng, 320, nil), (.heics, 320, 0.86), (.heics, 320, 0.64),
      (.heics, 256, 0.55), (.heics, 208, 0.46), (.heics, 168, 0.42), (.heics, 128, 0.40),
    ]
    if format.ext == "gif" {
      attempts += [320, 256, 208, 168, 128].map { (.gif, $0, nil) }
    }
    attempts += [256, 208, 168, 128].map { (.apng, $0, nil) }
    var unavailable = Set<MotionCodec>()
    for (codec, edge, quality) in attempts {
      try Task.checkCancellation()
      if codec != .apng, (128..<300).contains(longest), ["gif", "png"].contains(format.ext),
        original.count < ProtocolInfo.imageByteLimit
      {
        return StickerImage(data: original, width: format.width, height: format.height)
      }
      if unavailable.contains(codec) { continue }
      do {
        if let image = try autoreleasepool(invoking: {
          try encodeAnimation(
            source, format: format, first: first, edge: edge, times: times,
            codec: codec, quality: quality)
        }) {
          return image
        }
      } catch EncodingFailure.unsupported {
        unavailable.insert(codec)
      }
    }
    throw BridgeError(L("未能在 500 KB 以内保留全部帧和播放时长，已跳过。可导出原动图或只添加首帧。"))
  }

  private static func encodeAnimation(
    _ source: CGImageSource, format: Format, first: CGImage,
    edge: Int, times inputTimes: [Double], codec: MotionCodec, quality: Double?
  ) throws -> StickerImage? {
    let even = codec == .heics
    var times = inputTimes
    // Here ImageIO uses the penultimate sample's duration for the last HEICS
    // sample. Split a different final hold between two copies of the same
    // frame. Require a complete timing round-trip or fall back to another codec.
    if codec == .heics, times.count < ProtocolInfo.maxFrames, times.count >= 2,
      let last = times.last, last >= 0.04, abs(times[times.count - 2] - last) > 0.001
    {
      times[times.count - 1] = last / 2
      times.append(last / 2)
    }
    let (width, height) = dimensions(format, edge: edge, even: even)
    let bytes = NSMutableData()
    let keys = codec.keys
    var options: [CFString: Any] = [keys.dictionary: [keys.loop: 0]]
    if let quality { options[kCGImageDestinationLossyCompressionQuality] = quality }
    guard
      let encoder = CGImageDestinationCreateWithData(
        bytes, codec.type as CFString,
        times.count, quality == nil ? nil : options as CFDictionary)
    else { throw EncodingFailure.unsupported }
    CGImageDestinationSetProperties(encoder, options as CFDictionary)
    for i in times.indices {
      try Task.checkCancellation()
      try autoreleasepool {
        let reuse = i == 0 && first.width == width && first.height == height
        let frame =
          reuse
          ? first
          : try draw(
            source, min(i, format.frames - 1),
            format: format, edge: edge, even: even)
        var props: [CFString: Any] = [
          keys.dictionary: [keys.delay: times[i], keys.unclamped: times[i]]
        ]
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(encoder, frame, props as CFDictionary)
      }
      if bytes.length >= ProtocolInfo.imageByteLimit { return nil }
    }
    guard CGImageDestinationFinalize(encoder) else { throw EncodingFailure.unsupported }
    guard bytes.length < ProtocolInfo.imageByteLimit else { return nil }
    guard let check = CGImageSourceCreateWithData(bytes as CFData, nil),
      let f = Format.sniff(check), f.frames == times.count, f.width == width, f.height == height,
      CGImageSourceGetType(check) as String? == codec.type
    else { throw EncodingFailure.unsupported }
    let delays = times.indices.map { duration(check, frame: $0) }
    guard zip(times, delays).allSatisfy({ abs($0 - $1) < 0.0051 }),
      abs(times.reduce(0, +) - delays.reduce(0, +)) < 0.011
    else { throw EncodingFailure.unsupported }
    return StickerImage(data: bytes as Data, width: width, height: height)
  }
}
