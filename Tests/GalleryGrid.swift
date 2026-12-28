#if BRIDGE_TESTING
  import AppKit
  import Foundation

  extension GalleryRig {
    func grid() throws -> StickerCollection {
      func find(_ view: NSView) -> StickerCollection? {
        if let board = view as? StickerCollection { return board }
        for sub in view.subviews {
          if let found = find(sub) { return found }
        }
        return nil
      }
      guard let content = window.contentView, let board = find(content) else {
        throw BridgeError("没有表情网格")
      }
      return board
    }
    func mouse(
      _ type: NSEvent.EventType, _ grid: StickerCollection, _ p: CGPoint,
      _ flags: NSEvent.ModifierFlags = []
    ) throws {
      let point = grid.convert(p, to: nil)
      guard
        let event = NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: flags,
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
      else {
        throw BridgeError("无法创建鼠标事件")
      }
      window.sendEvent(event)
    }
    func gestures(_ scan: Scan) async throws {
      let board = try grid()
      let g = board.geometry
      log(
        "网格 \(g.columns) 列，单元格 \(g.edge)，可见 \(board.visibleItems().count) 项，区域 \(board.visibleRect)"
      )
      try require(g.columns >= 3 && !board.visibleItems().isEmpty && board.isFlipped, "未能布局")
      let first = CGPoint(x: g.frame(0).midX, y: g.frame(0).midY)
      let second = CGPoint(x: g.frame(1).midX, y: g.frame(1).midY)
      let start = CGPoint(x: g.frame(0).maxX + 6, y: g.frame(0).minY - 7)
      let end = CGPoint(x: g.frame(2).maxX - 10, y: g.frame(g.columns).maxY - 10)
      try mouse(.leftMouseDown, board, first)
      try mouse(.leftMouseUp, board, first)
      try require(lib.selectionIndexes == [0], "鼠标点选失败 \(String(describing:window.firstResponder))")
      try mouse(.leftMouseDown, board, second, .command)
      try mouse(.leftMouseUp, board, second, .command)
      try require(lib.selectionIndexes == [0, 1], "⌘ 点选失败")
      try mouse(.leftMouseDown, board, start)
      try mouse(.leftMouseDragged, board, end)
      let expected = IndexSet([1, 2, g.columns + 1, g.columns + 2])
      try require(lib.selectionIndexes == expected, "实时框选不正确 \(Array(lib.selectionIndexes))")
      try await shot("marquee", delay: 290)
      guard
        let escape = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
          isARepeat: false, keyCode: 53)
      else { throw BridgeError("Esc 事件创建失败") }
      window.sendEvent(escape)
      try mouse(.leftMouseUp, board, end)
      try require(lib.selectionIndexes == [0, 1], "Esc 没有还原选区")
      for mod: NSEvent.ModifierFlags in [.shift, .command, []] {
        let initial = lib.selectionIndexes
        try mouse(.leftMouseDown, board, start, mod)
        try mouse(.leftMouseDragged, board, end, mod)
        try mouse(.leftMouseUp, board, end, mod)
        let result =
          mod == .shift
          ? expected.union(initial)
          : (mod == .command ? expected.symmetricDifference(initial) : expected)
        try require(result == lib.selectionIndexes, "修饰键框选出错")
      }
      try require(
        board.dragAssets(at: 1) == lib.chosen && board.dragAssets(at: 0) == [lib.visible[0]],
        "拖出选中或未选中项的文件列表不正确")
      try mouse(.leftMouseDown, board, start)
      try mouse(.leftMouseUp, board, start)
      try require(lib.chosen.isEmpty, "空白处取消选择")
      try await shot("deselected")
      lib.select(0)
      let large = (0..<10433).map { i -> Asset in
        var item = scan.assets[i % scan.assets.count]
        item.id = "fixture-\(i)"
        return item
      }
      lib.fixture(.qq, Scan(assets: large), ScannerService.market)
      try await wait(520)
      let bulk = try grid()
      try require(bulk.geometry.count == 10433 && bulk.visibleItems().count < 100, "复用网格异常")
      let boundary = CGPoint(x: bulk.visibleRect.maxX - 9, y: bulk.visibleRect.maxY - 3)
      let margin = CGPoint(x: 5, y: 5)
      try mouse(.leftMouseDown, bulk, margin)
      try mouse(.leftMouseDragged, bulk, boundary)
      let initialCount = lib.chosen.count
      try await wait(470)
      try require(
        bulk.visibleRect.minY > 0 && lib.chosen.count > initialCount,
        "拖动到边缘未向下滚动 \(bulk.visibleRect.minY) \(initialCount) \(lib.chosen.count)")
      let y = bulk.visibleRect.minY
      try mouse(.leftMouseDragged, bulk, CGPoint(x: boundary.x, y: y + 2))
      try await wait(350)
      try require(bulk.visibleRect.minY < y, "未向上自动滚动")
      bulk.cancelOperation(nil)
      try mouse(.leftMouseUp, bulk, margin)
      try require(lib.selectionIndexes == [0], "滚动后 Esc 还原错误")
      let geometry = bulk.geometry
      let begin = ProcessInfo.processInfo.systemUptime
      for i in 0..<600 {
        let rect = CGRect(
          x: 6, y: 7, width: geometry.width - 11, height: CGFloat(i + 1) * geometry.height / 600)
        lib.setSelection(geometry.hits(rect))
      }
      let elapsed = ProcessInfo.processInfo.systemUptime - begin
      try require(
        lib.chosen.count == 10433 && lib.picked.count == 10433 && !lib.busy, "10433 选区不完整")
      log(String(format: "PASS 10433 项复用，600 次连续选择 %.3f 秒，双向边缘滚动、Esc、空白清空及拖出名单", elapsed))
      let size = window.frame
      window.setContentSize(NSSize(width: 820, height: 530))
      try await shot("large-selection", delay: 720)
      try checkToolbar()
      try require(lib.chosen.count == 10433 && lib.addLabel.filter(\.isNumber) == "10433", "最小窗口多选状态丢失")
      window.setFrame(size, display: true)
      try await wait(420)
      lib.fixture(.qq, scan, ScannerService.market)
      lib.select(2, modifiers: .shift)
      try await wait(280)
    }
  }
#endif
