#if BRIDGE_TESTING
  import AppKit
  import Foundation
  import ImageIO

  extension GalleryRig {
    func dir(_ name: String) throws -> URL {
      let url = qa.appendingPathComponent(name, isDirectory: true)
      try fm.createDirectory(at: url, withIntermediateDirectories: true)
      return url
    }
    func localAndExport(work: Asset) async throws {
      let standard = try dir("表情包")
      let other = try dir("临时导出")
      let dragged = try dir("拖出")
      lib.organize = false
      response = [other]
      lib.show(.export)
      try await settle()
      try require(
        lib.outputName == nil && lib.banner?.title == L("已导出 \("3 / 3") 张")
          && lib.lastExport == other, "本次导出不应设置默认")
      try await shot("export")
      lib.accept([picture])
      try await settle()
      try require(lib.banner == nil && lib.lastExport == other, "关闭提示应保留本次会话的导出位置")
      try require(
        lib.chosen.first?.format.width == 126 && lib.access.last == market, "临时图片不应覆盖恢复位置")
      try await shot("local")
      let board = NSPasteboard.withUniqueName()
      let sample = try Data(contentsOf: picture)
      board.setData(sample, forType: .png)
      let files = try ClipboardImages.files(from: board, scratch: lib.access.cacheFolder())
      board.releaseGlobally()
      try require(files.count == 1 && (try? Data(contentsOf: files[0])) == sample, "粘贴改变原图")
      lib.forget(.temporary)
      lib.accept([local])
      try await settle()
      try require(
        lib.temporaryFolders.count == 1 && lib.pins.isEmpty && lib.access.last == market
          && lib.chosen.count == 1 && lib.selected == lib.all.first, "临时打开")
      try await shot("temporary")
      lib.pin(lib.temporaryFolders)
      try await settle()
      lib.pin([local])
      try await settle()
      try require(
        lib.pins.count == 1 && lib.origin == lib.pins.first?.origin && lib.all.count == 2,
        "固定重复或未加载")
      guard let gif = lib.all.first(where: { $0.format.animated }) else {
        throw BridgeError("GIF 未加载")
      }
      let bytes = try gif.sourceData()
      if let still = lib.all.first(where: { !$0.format.animated }) {
        try await promises(gif, still)
      }
      try require(
        gif.format.ext == "gif" && gif.url.pathExtension == "jpg" && gif.format.frames > 1, "伪扩展名")
      lib.select(gif)
      lib.trialPanelDefault = true
      response = [standard]
      lib.show(.export)
      try await settle()
      lib.trialPanelDefault = false
      try require(lib.outputName == "表情包" && lib.access.stored(.output), "主动设为默认失败")
      let file = standard.appendingPathComponent(gif.exportName)
      try require(try Data(contentsOf: file) == bytes, "默认位置字节不一致")
      lib.banner = nil
      try await shot("pinned")
      response = [other]
      lib.pickExport()
      try await settle()
      let before = prompts.count
      lib.show(.export)
      try await settle()
      try require(
        prompts.count == before && lib.outputName == "表情包"
          && (try? Data(contentsOf: other.appendingPathComponent(gif.exportName))) == bytes
          && (try? Data(contentsOf: standard.appendingPathComponent(gif.title + " 2.gif")))
            == bytes,
        "改选位置覆盖默认目录或已有文件")
      var copy = gif
      copy.id = "second"
      let names = FilePromise.names(for: [gif, copy])
      try require(names == [gif.exportName, gif.title + " 2.gif"], "拖出同名冲突")
      let descriptor = FilePromise(asset: gif, name: names[0], leases: lib.localLeases) { _ in }
      let provider = descriptor.provider()
      try require(
        provider.fileType == "com.compuserve.gif"
          && descriptor.filePromiseProvider(provider, fileNameForType: provider.fileType)
            == gif.exportName,
        "拖出文件类型")
      lib.open(market)
      lib.select(work)
      let url = dragged.appendingPathComponent(gif.exportName)
      try require(!fm.fileExists(atPath: url.path), "取消前不应写入")
      let delivered: Bool = await withCheckedContinuation { done in
        descriptor.filePromiseProvider(provider, writePromiseTo: url) { err in
          done.resume(returning: err == nil)
        }
      }
      var rejected = false
      do { try descriptor.write(to: url) } catch { rejected = true }
      try require(
        delivered && rejected && (try? Data(contentsOf: url)) == bytes
          && (try? gif.sourceData()) == bytes,
        "拖出数据或防覆盖错误")
      log(
        "PASS 选取、固定去重、剪贴板、导出到默认及临时位置、跨分类拖出回调和同名保护。GIF \(bytes.count) 字节，\(gif.format.frames) 帧，输入为 .jpg"
      )
      try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: standard.path)
      lib.show(.export)
      try await settle()
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: standard.path)
      try require(lib.dialog == .export && lib.outputName == "表情包", "默认位置撤权后没有提供恢复")
      try await shot("export-offline", sheet: true)
      try await closeSheet()
      lib.exportIssue = nil
      lib.forget(.temporary)
      try require(lib.pins.count == 1 && fm.fileExists(atPath: gif.url.path), "临时来源清空影响固定来源")
    }

    func stickers(scan: Scan) async throws {
      try WriterClient.createFixture()
      try StickerFolder.fixtureID.uuidString.write(
        to: qa.appendingPathComponent("owns-fixture"),
        atomically: true, encoding: .utf8)
      let empty = try Data(contentsOf: db)
      try empty.write(to: qa.appendingPathComponent("untouched.db"))
      var fixed = scan
      guard let idx = fixed.assets.firstIndex(where: { $0.title == "好的" }) else {
        throw BridgeError("缺少样本")
      }
      let target = try Data(contentsOf: qa.appendingPathComponent("target.png"))
      let sticker = try PublicImageService.verified(
        target, replacing: scan.assets[idx], in: lib.access.cacheFolder())
      try require(
        sticker.format.width == 300 && sticker.format.height == 300 && sticker.pack == "迪莫的日常",
        "大图未验证")
      fixed.assets[idx] = sticker
      lib.fixture(.qq, fixed, ScannerService.market)
      lib.pack = sticker.pack
      lib.tileWidth = 128
      lib.select(sticker)
      let download = try dir("large")
      let promise = FilePromise(asset: sticker, name: sticker.exportName, leases: []) { _ in }
      let file = download.appendingPathComponent(promise.name)
      try promise.write(to: file)
      try require(try Data(contentsOf: file) == target, "大图拖出版本错误")
      try await shot("add-selected")
      lib.show(.add)
      try await shot("add-first", sheet: true)
      let before = prompts.count
      lib.selectStickerFolder()
      try require(prompts.count == before && lib.dialog == .add, "设置中的连接继承了待添加请求")
      response = nil
      lib.selectStickerFolder(addingSelection: true)
      try require(
        lib.dialog == .add && prompts.last == L("连接并添加 \(1) 张") && !lib.stickerKnown
          && lib.selected == sticker && lib.trialCompletions == 0, "取消贴纸库授权")
      response = [source]
      lib.selectStickerFolder(addingSelection: true)
      try await settle()
      try require(lib.stickerIssue == .wrongFolder && lib.trialCompletions == 0, "接受了错误的贴纸库")
      try await shot("add-wrong", sheet: true)
      response = [fixture]
      try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: db.path)
      lib.selectStickerFolder(addingSelection: true)
      try await settle()
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: db.path)
      try require(lib.stickerIssue == .denied && lib.trialCompletions == 0, "未拦截拒绝访问")
      try await shot("add-denied", sheet: true)
      lib.selectStickerFolder(addingSelection: true)
      lib.show(.add)
      try await settle()
      try require(
        lib.trialCompletions == 1 && lib.dialog == nil && lib.notice == nil && lib.stickerReady
          && lib.banner?.title == L("已添加 \(1) 张贴纸") && prompts.count == before + 4 && configured,
        "连接后直接添加或防重复提交错误")
      try await shot("add-success")
      lib.trialOpaque = true
      try await shot("opaque")
      lib.trialOpaque = false
      lib.banner = nil
      try await openPreferences(.sources)
      try await shot("manage-sources", settings: true)
      lib.settingsPane = .general
      try await shot("manage-general", settings: true)
      lib.settingsPane = .export
      try await shot("manage-export", settings: true)
      try await verifyPreferenceFailure()
      lib.settingsPane = .stickers
      try await shot("manage-ready", settings: true)
      lib.forgetStickerFolder()
      try require(!lib.stickerKnown && !lib.stickerReady, "断开访问未生效")
      try await shot("manage-first", settings: true)
      lib.selectStickerFolder()
      try require(lib.stickerCheck == .connection, "在设置中连接不能变成添加任务")
      try await settle()
      try require(
        lib.stickerReady && lib.access.stored(.stickers) && lib.trialCompletions == 1
          && prompts.last == L("连接贴纸库") && (try? Data(contentsOf: db)) == empty, "管理连接不应提交")
      try await closePreferences()
      try await shot("add-ready")
      let connected = prompts.count
      lib.show(.add)
      lib.show(.add)
      try await settle()
      try require(
        lib.trialCompletions == 2 && lib.notice == nil && lib.dialog == nil
          && lib.banner?.title == L("已添加 \(1) 张贴纸") && prompts.count == connected, "已连接时重复询问")
      try require(try Data(contentsOf: db) == empty, "改变了测试库原件")
      try await shot("direct-add")
      log("PASS 选择「好的」300×300，无授权时连接并添加，误选、拒绝、取消、设置不写入、重复点击防护、直接添加、副本读回")
    }

    func prepareRestore(work: Asset) async throws {
      lib.open(market)
      lib.refresh()
      try await settle()
      lib.select(work)
      lib.tileWidth = 114
      lib.banner = nil
      NSApp.appearance = NSAppearance(named: .darkAqua)
      try await shot("dark")
      window.setContentSize(NSSize(width: 960, height: 687))
      try await shot("compact")
      try verifySelected()
      window.setContentSize(NSSize(width: 820, height: 582))
      try await shot("narrow")
      try verifySelected()
      try await checkSort()
      window.setContentSize(NSSize(width: 1180, height: 755))
      NSApp.appearance = NSAppearance(named: .accessibilityHighContrastAqua)
      lib.trialContrast = true
      try await shot("contrast")
      try require(
        try grid().tileStyle == TileStyle(contrast: true, markSelection: true), "对比度未传给网格")
      lib.trialContrast = false
      NSApp.appearance = NSAppearance(named: .aqua)
      lib.receiveSelectedFolder(local, for: .telegram)
      try await settle()
      lib.open(market)
      lib.selectAll()
      try await shot("expanded")
      lib.collapsed.insert(qq.key)
      lib.accept([picture])
      try await settle()
      try require(
        lib.access.last == market && lib.pins.count == 1 && lib.access.stored(.stickers)
          && lib.outputName != nil && lib.current?.origin == .temporary, "临时内容破坏导航记录")
      lib.settingsPane = .export
      lib.showInspector = false
      log("PASS 退出前保留 QQ 分类、Telegram、固定文件夹、贴纸库、导出默认位置及临时浏览")
    }

    func restoredRun() async throws {
      lib.start()
      try await settle()
      try require(
        !lib.setup && lib.current == market && !lib.collapsed.contains(qq.key)
          && lib.chosen.count == 1 && lib.selected == lib.all.first && lib.visible.count == 16
          && lib.pins.count == 1 && lib.collections[.temporary] == nil
          && lib.collections[.app(.telegram)] == nil
          && lib.connectedSources.contains(.telegram) && lib.stickerKnown && lib.outputName == "表情包"
          && lib.trialCompletions == 0 && lib.lastExport == nil && prompts.isEmpty, "跨进程恢复失败")
      if phase == "upgrade" {
        try require(lib.showInspector && lib.settingsPane == .sources, "从旧版升级后面板默认状态异常")
        try await shot("upgraded")
        log("PASS 从 1.1.0 保留分类、来源、贴纸库、导出位置和固定目录，未重新询问")
      } else {
        try require(!lib.showInspector && lib.settingsPane == .export, "设置或预览栏未记住状态")
        lib.showInspector = true
        try await shot("restored", delay: 850)
        log("PASS 新进程记住设置标签和预览栏显隐")
      }
      let untouched = try Data(contentsOf: qa.appendingPathComponent("untouched.db"))
      try require(try Data(contentsOf: db) == untouched, "重开后意外写入")
      let pin = lib.pins[0]
      lib.open(Destination(origin: pin.origin))
      try await settle()
      guard let gif = lib.all.first(where: { $0.format.animated }) else {
        throw BridgeError("固定文件夹恢复失败")
      }
      lib.select(gif)
      lib.show(.export)
      try await settle()
      let output = qa.appendingPathComponent("表情包/" + gif.title + " 3.gif")
      try require(try Data(contentsOf: output) == gif.sourceData(), "跨启动默认导出内容错误")
      lib.show(.add)
      try await settle()
      try require(
        lib.stickerReady && lib.trialCompletions == 1 && lib.dialog == nil && lib.notice == nil
          && lib.banner?.title == L("已添加 \(1) 张贴纸") && prompts.isEmpty
          && (try? Data(contentsOf: db)) == untouched,
        "恢复贴纸授权或 GIF 直接添加失败")
      try await shot("readback")
      lib.forget(pin.origin)
      try require(
        lib.pins.isEmpty && lib.access.last == nil && lib.stickerKnown && lib.outputName == "表情包"
          && fm.fileExists(atPath: gif.url.path), "断开影响其他授权")
      lib.open(Destination(origin: .app(.telegram)))
      try await settle()
      try require(lib.visible.count == 2 && lib.chosen.count == 1 && prompts.isEmpty, "按需读取其他来源")
      lib.open(market)
      lib.accept([picture])
      try await settle()
      try require(lib.origin == .temporary && lib.access.last == market, "访达优先失效")
      log("PASS 新进程直接恢复分类、首张、懒加载和固定来源，临时文件不恢复，默认目录原字节导出和 GIF 贴纸副本读回，弹窗次数 0")
    }
  }
#endif
