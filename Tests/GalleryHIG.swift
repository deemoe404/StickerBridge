#if BRIDGE_TESTING
  import AppKit

  extension GalleryRig {
    /// Check the actual visible document rect after a split or window resize.
    func verifySelected() throws {
      let board = try grid()
      try require(
        lib.selectionIndexes.count == 1
          && board.visibleRect.intersects(board.geometry.frame(lib.selectionIndexes.first!)),
        "窗口重排后选中项不可见")
    }
    func checkSort() async throws {
      let original = lib.selected
      lib.byName = true
      try await shot("sorted")
      try require(lib.selected == original, "切换排序丢失选区")
      try verifySelected()
      lib.byName = false
      try await wait(440)
      try require(lib.selected == original, "还原排序丢失选区")
      try verifySelected()
      log("PASS 窄窗口切换排序保留选区并定位")
    }
    func checkToolbar() throws {
      guard let toolbar = window.toolbar, toolbar.allowsUserCustomization else {
        throw BridgeError("工具栏不可自定")
      }
      let visible = Set((toolbar.visibleItems ?? []).map(\.itemIdentifier.rawValue))
      try require(
        Set(["refresh", "preview", "add", "export"]).isSubset(of: visible)
          && visible.isDisjoint(with: ["download", "reveal"]), "默认工具栏分组异常 \(visible)")
    }
    func checkFeedback() throws {
      for flags in 0..<32 {
        let timeout = StatusBanner.canDismiss(
          active: flags & 1 != 0, hovering: flags & 2 != 0, focused: flags & 4 != 0,
          voiceOver: flags & 8 != 0, switchControl: flags & 16 != 0)
        try require(timeout == (flags == 1), "完成提示的自动关闭条件不正确")
      }
      let absent = qa.appendingPathComponent(UUID().uuidString, isDirectory: true)
      lib.revealExport(absent)
      try require(lib.notice?.title == L("无法显示导出位置") && lib.operation == nil, "未拦截已移动的导出目录")
      lib.notice = nil
      log("PASS 完成提示的 32 组自动关闭条件和导出目录失效处理")
    }
    func checkKeys() async throws {
      let board = try grid()
      let selected = lib.chosen
      let prior = board.visibleRect.origin
      board.scroll(.zero)
      lib.select(0)
      try await wait(130)
      try require(window.makeFirstResponder(board), "无法聚焦网格")
      func move(right: Bool, extend: Bool) throws {
        let text = right ? "\u{f703}" : "\u{f702}"
        guard
          let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero,
            modifierFlags: extend ? [.function, .shift] : [.function],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: right ? 124 : 123)
        else { throw BridgeError("不能创建按键") }
        window.sendEvent(event)
      }
      try move(right: true, extend: false)
      try require(lib.selectionIndexes == [1], "方向键点选失败")
      try move(right: true, extend: true)
      try move(right: true, extend: true)
      try require(lib.selectionIndexes == [1, 2, 3], "方向键连续选择失败")
      try move(right: false, extend: true)
      try require(lib.selectionIndexes == [1, 2], "方向键缩小选择失败")
      lib.selectIDs(selected.map(\.id))
      board.scroll(prior)
      log("PASS 系统工具栏允许自定，方向键和 ⇧ 连续选择、缩小选区")
    }
    func windowLayout() async throws {
      lib.start()
      lib.finishSetup()
      lib.receiveSelectedFolder(source, for: .qq)
      try await settle()
      lib.open(market)
      lib.tileWidth = 114
      lib.select(14)
      try await shot("overview", delay: 950)
      try checkToolbar()
      try await checkKeys()
      let board = try grid()
      func location() {
        log(
          "content=\(window.contentLayoutRect) grid=\(board.convert(board.visibleRect, to: nil)) clip=\(board.visibleRect) inset=\(String(describing: board.enclosingScrollView?.contentInsets))"
        )
        log("toolbar=\(window.toolbar?.visibleItems?.map { $0.itemIdentifier.rawValue } ?? [])")
      }
      location()
      window.setContentSize(NSSize(width: 960, height: 635))
      try await shot("compact")
      try verifySelected()
      location()
      lib.tileWidth = 172
      try await wait(310)
      board.scroll(NSPoint(x: 0, y: 112))
      try await shot("scrolled")
      location()
      window.setContentSize(NSSize(width: 820, height: 530))
      lib.selectAll()
      try await shot("smallest")
      location()
      log("customizable=\(window.toolbar?.allowsUserCustomization ?? false)")
      lib.tileWidth = 114
      lib.select(0)
      board.scroll(.zero)
      try await shot("usable")
      try await checkSort()
      lib.showInspector = false
      try await shot("closed")
      window.setContentSize(NSSize(width: 960, height: 635))
      lib.showInspector = true
      lib.pin([local])
      try await settle()
      try await openPreferences(.sources)
      try await shot("sources", settings: true)
      lib.settingsPane = .export
      try await shot("export", settings: true)
      lib.settingsPane = .stickers
      try await shot("im", settings: true)
      try await closePreferences()
      log("PASS 快速窗口检查")
    }

    func openPreferences(_ pane: SettingsPane = .stickers) async throws {
      lib.settingsPane = pane
      lib.trialOpenSettings &+= 1
      for _ in 0..<80 {
        if let settings = lib.trialSettingsWindow, settings.isVisible {
          settings.collectionBehavior.subtract([.primary, .auxiliary])
          settings.collectionBehavior.insert(.canJoinAllApplications)
          settings.center()
          settings.makeKeyAndOrderFront(nil)
          NSApp.activate()
          try require(
            settings != window && window.attachedSheet == nil,
            "设置应为独立窗口")
          try await wait(240)
          return
        }
        try await wait(80)
      }
      throw BridgeError("没有打开系统设置窗口")
    }

    func closePreferences() async throws {
      lib.trialSettingsWindow?.performClose(nil)
      try await wait(510)
      try require(lib.trialSettingsWindow?.isVisible != true, "未能关闭设置窗口")
      window.makeKeyAndOrderFront(nil)
    }

    func verifyPreferenceFailure() async throws {
      let initial = response
      defer { response = initial }
      let standard = try dir("表情包")
      let destination = try dir("更换位置")
      let before = try fm.contentsOfDirectory(atPath: standard.path).sorted()
      let selection = lib.chosen
      try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: destination.path)
      defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destination.path) }
      response = [destination]
      lib.pickExport(.settings)
      try await settle()
      try require(
        lib.exportIssue != nil && lib.dialog == nil && lib.notice == nil && lib.outputName == "表情包"
          && lib.chosen == selection && window.attachedSheet == nil, "设置失败误开导出或覆盖已保存目录")
      try await shot("settings-warning", settings: true)
      lib.pickExport(.menu)
      try require(
        lib.notice?.title == L("未更改默认导出位置") && lib.dialog == nil && lib.chosen == selection,
        "更换目录失败不应提交导出")
      lib.notice = nil
      response = [standard]
      lib.pickExport(.settings)
      try await settle()
      try require(
        lib.outputName == "表情包" && lib.exportIssue == nil && lib.dialog == nil && lib.banner == nil
          && (try? fm.contentsOfDirectory(atPath: standard.path).sorted()) == before
          && (try? fm.contentsOfDirectory(atPath: destination.path)) == [],
        "从设置页重选目录不应导出文件")
      log("PASS 设置页选择只读目录保留原默认位置，原地纠错，不弹出导出对话框、不生成文件")
    }

    /// Existing screenshots cover library actions. These states exercise window
    /// controls only. The progress and compression states are staged, no I/O.
    func additionalStates() async throws {
      try checkToolbar()
      try await checkKeys()
      let selected = lib.chosen
      let width = lib.tileWidth
      let previous = try grid().geometry.width
      lib.showInspector = false
      try await shot("preview-hidden", delay: 860)
      try require(
        try grid().geometry.width > previous + 150 && lib.chosen == selected, "隐藏预览没有释放网格空间")
      lib.showInspector = true
      try await wait(820)
      try require(try grid().geometry.width < previous + 100 && lib.chosen == selected, "显示预览改变选区")
      lib.tileWidth = 172
      try await wait(410)
      let board = try grid()
      try require(board.bounds.height > board.visibleRect.height + 100, "大图浏览不可滚动")
      board.scroll(NSPoint(x: 0, y: 112))
      try await shot("scrolled")
      board.scroll(.zero)
      lib.tileWidth = width
      try await wait(360)
      lib.show(.help)
      try await shot("help", sheet: true)
      try await closeSheet()
      lib.operation = OperationState(title: L("正在导出源文件"), current: 13, total: 24)
      try await shot("progress", sheet: true, delay: 1020)
      lib.operation = OperationState(title: L("正在准备贴纸"))
      lib.compressionPrompt = L("「\("小蓝猫")」需要压缩为 \(320) × \(240) 才能保留动画。画质可能降低，原文件不会改动。以下选择仅用于这次需要压缩的动图。")
      try await shot("compression", sheet: true)
      lib.compressionPrompt = nil
      lib.operation = nil
      try await wait(410)
      try require(lib.chosen == selected && lib.showInspector, "窗口状态测试改变选区")
      log("PASS 收展预览保留选区、缩放并滚动、帮助与模拟进度和压缩提示")
    }
  }
#endif
