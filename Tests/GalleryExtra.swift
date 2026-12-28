#if BRIDGE_TESTING
  import AppKit
  import Foundation
  import UniformTypeIdentifiers

  /// Check registered types without writing files. AppKit requires an active
  /// drop for delivery, exercised separately in GalleryDrop.swift.
  extension GalleryRig {
    func promises(_ gif: Asset, _ still: Asset) async throws {
      let target = try dir("系统接收")
      let board = NSPasteboard.withUniqueName()
      defer { board.releaseGlobally() }
      let items = [gif, still, gif]
      let names = FilePromise.names(for: items)
      let senders = zip(items, names).map { asset, name in
        FilePromise(asset: asset, name: name, leases: lib.localLeases) { _ in }.provider()
      }
      try require(board.writeObjects(senders), "AppKit 拒绝文件提供者")
      guard
        let receivers = board.readObjects(forClasses: [NSFilePromiseReceiver.self])
          as? [NSFilePromiseReceiver],
        receivers.count == items.count
      else {
        throw BridgeError("AppKit 没有返回全部文件接收器")
      }
      for (receiver, item) in zip(receivers, items) {
        let type = UTType(filenameExtension: item.format.ext)?.identifier
        try require(
          receiver.fileTypes.first == type && receiver.fileNames.isEmpty, "AppKit 类型或时机错误")
      }
      try require(try fm.contentsOfDirectory(atPath: target.path).isEmpty, "用户松手之前写出了文件")
      withExtendedLifetime(senders) {}
      log("PASS 三个 NSFilePromiseProvider 与接收器逐项匹配原格式，取消前未生成文件")
    }

    func checkGeometry() throws {
      var comparisons = 0
      for width: CGFloat in [386, 409, 454, 557, 689, 709, 1280] {
        for size: CGFloat in [90, 114, 128, 172] {
          let g = GridGeometry(width: width, preferred: size, count: 113)
          for index in 0..<g.count {
            let f = g.frame(index)
            try require(g.item(at: CGPoint(x: f.midX, y: f.midY)) == index, "点选位置偏移")
            try require(g.hits(f) == IndexSet(integer: index), "单张边界")
            try require(
              g.hits(CGRect(x: f.maxX, y: f.minY, width: g.gap, height: f.height)).isEmpty,
              "列间隙被识别为贴纸")
            try require(
              g.hits(CGRect(x: f.minX, y: f.maxY, width: f.width, height: g.rowGap)).isEmpty,
              "行间隙被识别为贴纸")
            let rect = CGRect(x: f.midX, y: f.midY, width: -(f.midX - 5), height: -(f.midY - 3))
            let expected = IndexSet(
              (0..<g.count).filter { i in
                let overlap = rect.standardized.intersection(g.frame(i))
                return !overlap.isNull && overlap.width > 0 && overlap.height > 0
              })
            try require(g.hits(rect) == expected, "反向框选错误")
            comparisons += 1
          }
        }
      }
      log("PASS \(comparisons) 组布局检查，覆盖间隙、反向框选、末行不满、不同缩放和窗口宽度")
    }
  }
#endif
