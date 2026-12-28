#if BRIDGE_TESTING
  import AppKit
  import Foundation

  extension GalleryRig {
    func startupCases() async throws {
      let key = "StickerBridge.Test." + UUID().uuidString
      let defaults = UserDefaults(suiteName: key)!
      defer { defaults.removePersistentDomain(forName: key) }
      let virgin = Library(defaults: defaults)
      virgin.start()
      try require(virgin.setup, "首次设置丢失")
      virgin.finishSetup()
      virgin.close()
      let skip = Library(defaults: defaults)
      skip.start()
      try require(!skip.setup && skip.current == nil && skip.loading.isEmpty, "跳过首次设置后又询问")
      skip.receiveSelectedFolder(source, for: .qq)
      try await settle("按需连接", skip)
      skip.open(market)
      let originalGrant = defaults.data(forKey: qq.key)
      try require(skip.showInspector && skip.settingsPane == .sources, "新装应默认展开预览")
      skip.showInspector = false
      skip.settingsPane = .export
      skip.close()
      let finder = Library(defaults: defaults)
      try require(!finder.showInspector && finder.settingsPane == .export, "未保留预览和设置面板状态")
      finder.start(open: [picture])
      try await settle("打开指定文件", finder)
      try require(
        finder.origin == .temporary && finder.chosen.count == 1 && finder.collections[qq] == nil
          && finder.access.last == market, "访达启动抢焦点")
      finder.close()
      let race = Library(defaults: defaults)
      race.start()
      try require(race.loading[qq] != nil, "未恢复上次位置")
      race.accept([picture])
      try await settle("启动期间接收", race)
      try require(
        race.origin == .temporary && race.access.last == market
          && race.collections[qq]?.assets.count == 16 && race.selected?.format.width == 126,
        "旧扫描抢走新文件焦点")
      try require(
        originalGrant != nil && defaults.data(forKey: qq.key) == originalGrant,
        "有效书签在重启后被改写")
      race.pin([local, local])
      race.pin([local])
      try require(race.pins.count == 1 && race.access.pins.isEmpty, "固定任务未完成即保存或重复")
      try await settle("连续固定", race)
      guard let pin = race.pins.first else { throw BridgeError("固定状态丢失") }
      try require(
        race.pins.count == 1 && race.access.pins == [pin] && race.access.last?.origin == pin.origin,
        "文件夹去重失败")
      race.close()
      let restored = Library(defaults: defaults)
      restored.start()
      try await settle("恢复固定文件夹", restored)
      try require(
        restored.origin == pin.origin && restored.chosen.count == 1 && restored.all.count == 2
          && restored.collections[qq] == nil, "未恢复固定来源")
      restored.forget(pin.origin)
      try require(restored.access.last == nil && restored.access.pins.isEmpty, "取消固定后导航记录未清理")
      restored.close()
      let cleared = Library(defaults: defaults)
      cleared.start()
      try require(
        cleared.current == nil && !cleared.setup && cleared.connectedSources == [.qq],
        "断开上一次来源后启动不应代为选择分类")
      cleared.open(Destination(origin: qq, category: ScannerService.favorites))
      try await settle("空分类", cleared)
      try require(
        cleared.category == ScannerService.favorites && cleared.visible.isEmpty
          && cleared.chosen.isEmpty && cleared.all.count == 16, "空分类选中了其他来源项")
      cleared.close()
      log("PASS 跳过引导、按需连接、访达启动优先、扫描切换、连续固定去重、恢复和取消固定、保留空分类")
    }

    func backgroundCases() async throws {
      let extra = try dir("分类/Emoji")
      for name in [
        "personal_emoji/Ori", "personal_emoji/Thumb",
        "BaseEmojiSyastems/EmojiSystermResource/1/png",
        "emoji-recv/2026-12/Ori", "emoji-recv/2026-11/Ori",
      ] {
        try fm.createDirectory(
          at: extra.appendingPathComponent(name), withIntermediateDirectories: true)
      }
      let gif = local.appendingPathComponent("小蓝猫.jpg")
      try fm.copyItem(
        at: source.appendingPathComponent("marketface"),
        to: extra.appendingPathComponent("marketface"))
      for (name, asset) in [
        ("personal_emoji/Ori/小蓝猫.jpg", gif), ("personal_emoji/Thumb/小蓝猫.png", picture),
        ("personal_emoji/Ori/其他.png", picture),
        ("BaseEmojiSyastems/EmojiSystermResource/1/png/1.png", picture),
        ("emoji-recv/2026-12/Ori/第一张.jpg", gif), ("emoji-recv/2026-11/Ori/第二张.png", picture),
        ("emoji-recv/2026-11/Ori/小蓝猫.jpg", gif), ("emoji-recv/2026-11/Ori/第一张.jpg", gif),
      ] {
        try fm.copyItem(at: asset, to: extra.appendingPathComponent(name))
      }
      lib.receiveSelectedFolder(extra, for: .qq)
      try await settle()
      lib.open(market)
      lib.select(2, modifiers: .shift)
      let chosen = lib.chosen
      try require(lib.all.count == 19 && chosen.count == 3, "未关闭接收缓存")
      lib.received(true)
      try require(lib.receiving != nil, "没有独立读取任务")
      try await settle()
      try require(
        lib.all.count == 21 && lib.chosen == chosen && lib.current == market
          && lib.groups[qq]?.count == 5, "接收结果覆盖已选内容或未去重")
      try await shot("categories")
      let recv = Destination(origin: qq, category: ScannerService.received)
      lib.open(recv)
      try require(lib.visible.count == 2 && lib.chosen.count == 1, "接收类别默认选区")
      let next = Library(defaults: lib.access.defaults)
      next.start()
      try await settle("恢复接收缓存", next)
      try require(
        next.current == recv && next.visible.count == 2 && next.readReceived
          && next.chosen.count == 1, "未恢复收到的表情")
      next.close()
      lib.received(false)
      try require(lib.category == "" && lib.all.count == 19, "关闭后仍停在旧的接收缓存")
      lib.open(market)
      lib.received(true)
      lib.accept([picture])
      try await settle()
      try require(
        lib.origin == .temporary && lib.chosen.count == 1
          && lib.collections[qq]?.assets.count == 21, "后台接收扫描抢走焦点")
      lib.received(false)
      lib.received(true)
      lib.received(false)
      try await wait(160)
      try require(lib.collections[qq]?.assets.count == 19 && !lib.access.received, "过期的接收任务回填")
      lib.forget(.temporary)
      lib.forget(qq)
      log("PASS QQ 五种分类与收到缓存单独读取、跨月及收藏去重、取消扫描、切换时保留选区、恢复接收分类")
    }
  }
#endif
