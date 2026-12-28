import ImageIO
import SwiftUI

private actor ThumbCache {
  static let shared = ThumbCache()
  private let cache = NSCache<NSString, CGImage>()
  init() { cache.totalCostLimit = 56 * 1024 * 1024 }
  func image(_ asset: Asset, edge: Int) -> CGImage? {
    let key = "\(asset.url.path)|\(asset.modified.timeIntervalSince1970)|\(edge)" as NSString
    if let cached = cache.object(forKey: key) { return cached }
    guard !Task.isCancelled,
      let src = CGImageSourceCreateWithURL(
        asset.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceThumbnailMaxPixelSize: edge, kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
      return nil
    }
    cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
    return image
  }
  func clear() { cache.removeAllObjects() }
}
private actor Player {
  let source: CGImageSource?
  init(_ url: URL) {
    source = CGImageSourceCreateWithURL(
      url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
  }
  func next(_ index: Int) -> (CGImage, Double)? {
    guard !Task.isCancelled, let source, index < CGImageSourceGetCount(source) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 648,
      kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let im = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    else { return nil }
    return (im, StickerRenderer.duration(source, frame: index))
  }
}

struct Thumbnail: View {
  let asset: Asset
  var preview = false
  var play = false
  @State private var image: CGImage?
  @State private var loaded: Asset?
  @State private var frameIndex = 0
  @State private var unavailable = false
  var body: some View {
    ZStack {
      if let image {
        Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
      } else if unavailable {
        Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary).font(.title)
      } else {
        RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5))
      }
    }
    .accessibilityLabel(asset.title)
    .task(id: Playback(asset: asset, preview: preview, play: play)) {
      // Toggling pause must keep the visible frame. A reused item or newly
      // downloaded original, on the other hand, must never inherit a frame.
      if loaded != asset || image == nil {
        image = nil
        frameIndex = 0
        unavailable = false
        let first = await ThumbCache.shared.image(asset, edge: preview ? 680 : 416)
        guard !Task.isCancelled else { return }
        loaded = asset
        image = first
        unavailable = first == nil
      }
      guard preview, play, asset.format.animated, asset.format.pixels <= 8_000_000,
        asset.bytes <= 40_000_000
      else { return }
      let player = Player(asset.url)
      var i = frameIndex
      while !Task.isCancelled {
        guard let (frame, time) = await player.next(i), !Task.isCancelled else { break }
        frameIndex = i
        image = frame
        try? await Task.sleep(for: .seconds(max(0.025, time)))
        i = (i + 1) % asset.format.frames
      }
    }
  }
  private struct Playback: Equatable {
    let asset: Asset
    let preview: Bool
    let play: Bool
  }
  static func purge() { Task { await ThumbCache.shared.clear() } }
}

struct TransparencyGrid: View {
  var body: some View {
    Canvas { ctx, size in
      let side: CGFloat = 10
      var path = Path()
      for y in 0...Int(size.height / side) {
        for x in 0...Int(size.width / side) where (x + y).isMultiple(of: 2) {
          path.addRect(
            CGRect(x: CGFloat(x) * side, y: CGFloat(y) * side, width: side, height: side))
        }
      }
      ctx.fill(path, with: .color(.primary.opacity(0.04)))
    }
    .background(.primary.opacity(0.022))
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
  }
}
