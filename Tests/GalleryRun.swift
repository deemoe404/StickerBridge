#if BRIDGE_TESTING
  import AppKit
  import ScreenCaptureKit
  import SwiftUI

  /// Built only into the independent QA application, which has no production
  /// writer and cannot address the user's sticker database.
  @MainActor enum GalleryRun {
    static var active = false
    static func start(_ library: Library) {
      func argument(_ name: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: name), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
      }
      guard !active, let dir = argument("--capture"), let phase = argument("--phase"),
        StickerFolder.trialSession != nil,
        ["wechat", "capture", "restore", "upgrade", "layout", "migration", "demo", "panel", "reopen-panel"]
          .contains(
            phase)
      else { return }
      active = true
      let root = URL(fileURLWithPath: dir, isDirectory: true).resolvingSymlinksInPath()
      guard
        root.deletingLastPathComponent().path
          == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path,
        root.lastPathComponent.hasPrefix("StickerBridge-UI-")
      else { return }
      Task {
        // Cold starts with window restoration or Stage Manager may not have
        // an onscreen main window on the first run loop.
        var candidate: NSWindow?
        for _ in 0..<100 {
          try? await Task.sleep(for: .milliseconds(100))
          if let found = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) {
            candidate = found
            break
          }
        }
        guard let window = candidate else {
          try? "error: 主窗口未显示\n".write(
            to: root.appendingPathComponent("work/qa/\(phase).txt"),
            atomically: true, encoding: .utf8)
          NSApp.terminate(nil)
          return
        }
        try? await Task.sleep(for: .milliseconds(400))
        let test = GalleryRig(library: library, window: window, root: root, phase: phase)
        do {
          try test.prepare()
          switch phase {
          case "wechat": try await test.wechatRun()
          case "capture": try await test.captureRun()
          case "restore", "upgrade": try await test.restoredRun()
          case "layout": try await test.windowLayout()
          case "migration": try await test.migrationRun()
          case "demo":
            try await test.demoRun()
            return
          case "panel":
            try await test.nativePanel()
            return
          case "reopen-panel": try await test.checkPanelRestart()
          default: return
          }
          library.dialog = nil
          library.notice = nil
          library.close()
          if phase != "capture" { test.cleanupSession() }
          library.access.defaults.synchronize()
          test.log("complete")
        } catch {
          test.cleanupSession()
          test.log("error: \(error.localizedDescription)")
        }
        library.dialog = nil
        library.notice = nil
        try? await Task.sleep(for: .milliseconds(200))
        NSApp.terminate(nil)
      }
    }
  }

  @MainActor final class GalleryRig {
    let lib: Library, window: NSWindow, root: URL, phase: String
    let fm = FileManager.default
    var qa: URL { root.appendingPathComponent("work/qa") }
    var source: URL { qa.appendingPathComponent("input/Emoji") }
    var local: URL { qa.appendingPathComponent("local/周末表情") }
    var picture: URL { root.appendingPathComponent("outputs/电脑前流泪.png") }
    var fixture: URL { StickerFolder.expected }
    var db: URL { fixture.appendingPathComponent(StickerFolder.filename) }
    var snapshots: URL { qa.appendingPathComponent("shots") }
    let qq = Origin.app(.qq)
    let market = Destination(origin: .app(.qq), category: ScannerService.market)
    var records = [String]()
    var prompts = [String]()
    var response: [URL]?
    var configured = true
    init(library: Library, window: NSWindow, root: URL, phase: String) {
      self.lib = library
      self.window = window
      self.root = root
      self.phase = phase
    }
    func prepare() throws {
      try fm.createDirectory(at: snapshots, withIntermediateDirectories: true)
      // Keep the temporary QA window at normal size if Stage Manager is active.
      // This is per-window only and never affects the shipping application.
      window.collectionBehavior.subtract([.primary, .auxiliary])
      window.collectionBehavior.insert(.canJoinAllApplications)
      window.setContentSize(NSSize(width: 1180, height: 755))
      window.center()
      window.makeKeyAndOrderFront(nil)
      NSApp.activate()
      NSApp.appearance = NSAppearance(named: .aqua)
      let language = Bundle.main.preferredLocalizations.first
      let expected = ["en": ("Stickie", "English"), "zh-Hans": ("贴贴", "简体中文"),
                      "zh-Hant": ("貼貼", "繁體中文")][language ?? ""]
      try require(L("贴贴") == expected?.0 && L("简体中文") == expected?.1
        && ScannerService.market.categoryTitle == (language == "en" ? "Store" : "商城表情"),
        "本地化资源缺失")
      log("locale " + (language ?? "unknown"))
      log("phase \(phase), pid \(ProcessInfo.processInfo.processIdentifier)")
      lib.trialPanelResponse = { [weak self] panel in
        guard let self else { return nil }
        let prompt = panel.prompt ?? ""
        self.prompts.append(prompt)
        if prompt == L("连接贴纸库") || prompt == L("连接并添加 \(self.lib.chosen.count) 张") {
          self.configured =
            self.configured && panel.canChooseDirectories && !panel.canChooseFiles
            && !panel.canCreateDirectories && !panel.allowsMultipleSelection
            && !panel.resolvesAliases
        }
        if prompt == L("允许读取") {
          self.configured =
            self.configured && panel.canChooseDirectories && !panel.canChooseFiles
            && !panel.canCreateDirectories && !panel.allowsMultipleSelection
        }
        return self.response
      }
    }
    func cleanupSession() {
      lib.access.defaults.removePersistentDomain(forName: StickerFolder.trialSuite)
      let marker = qa.appendingPathComponent("owns-fixture")
      if let id = try? String(contentsOf: marker, encoding: .utf8),
        id == StickerFolder.fixtureID.uuidString
      {
        try? fm.removeItem(at: fixture.deletingLastPathComponent())
      }
    }
    func log(_ note: String) {
      records.append(note)
      try? (records.joined(separator: "\n") + "\n").write(
        to: qa.appendingPathComponent(phase + ".txt"), atomically: true, encoding: .utf8)
    }
    func require(_ success: Bool, _ message: String) throws {
      if !success {
        throw BridgeError(message + (lib.notice.map { " · " + $0.title + " " + $0.body } ?? ""))
      }
    }
    func wait(_ ms: Int = 350) async throws { try await Task.sleep(for: .milliseconds(ms)) }
    func settle(_ name: String = "任务", _ model: Library? = nil) async throws {
      let m = model ?? lib
      for _ in 0..<800 {
        if !m.busy && m.loading.isEmpty && m.receiving == nil { return }
        try await wait(40)
      }
      throw BridgeError(name + "超时 " + (m.compressionPrompt ?? m.operation?.title ?? ""))
    }
    func shot(_ name: String, sheet: Bool = false, settings: Bool = false, delay: Int = 610)
      async throws
    {
      try await wait(delay)
      let target =
        settings
        ? (lib.trialSettingsWindow ?? window) : (sheet ? window.attachedSheet ?? window : window)
      if !NSApp.isActive || !target.isKeyWindow {
        target.makeKeyAndOrderFront(nil)
        NSApp.activate()
        try await wait(330)
      }
      guard let content = target.contentView, !(sheet || settings) || target !== window else {
        throw BridgeError(name + " 窗口未出现")
      }
      let view = content.superview ?? content
      view.layoutSubtreeIfNeeded()
      view.displayIfNeeded()
      let frame = view.bounds
      if !sheet, !settings, !lib.setup {
        func sidebar(in view: NSView) -> NSScrollView? {
          if let table = view as? NSTableView, let scroll = table.enclosingScrollView,
            scroll.bounds.width < 280
          {
            return scroll
          }
          for child in view.subviews {
            if let scroll = sidebar(in: child) { return scroll }
          }
          return nil
        }
        if let scroll = sidebar(in: view) {
          let rect = scroll.convert(scroll.bounds, to: nil)
          let bounds = view.convert(view.bounds, to: nil)
          try require(
            rect.minY >= bounds.minY + 36 && rect.maxY <= bounds.maxY + 1
              && rect.minX >= bounds.minX - 1,
            "侧边栏超出窗口，底部操作不可见 \(name) \(rect) · \(bounds)")
        } else {
          throw BridgeError("未检测到侧边栏 \(name)")
        }
      }
      // The software cache cannot draw the composited glass in a native sidebar.
      // Current process only, and only the explicit QA window or its own attached sheet.
      let available = try await SCShareableContent.currentProcess
      guard
        let own = available.windows.first(where: { $0.windowID == CGWindowID(target.windowNumber) }
        ),
        target === window || window.attachedSheet === target
          || (settings && target === lib.trialSettingsWindow),
        own.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
      else { throw BridgeError("无法识别验收版自己的窗口") }
      let config = SCStreamConfiguration()
      config.width = Int(frame.width * target.backingScaleFactor)
      config.height = Int(frame.height * target.backingScaleFactor)
      config.showsCursor = false
      config.ignoreShadowsSingleWindow = true
      config.ignoreGlobalClipSingleWindow = true
      config.includeChildWindows = false
      for attempt in 1...5 {
        let displayImage: CGImage
        do {
          displayImage = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: own), configuration: config)
        } catch {
          // Retry only a transient start or internal capture failure for this
          // same QA window. Never retry denial or switch to display capture.
          let err = error as NSError
          guard attempt < 5, err.domain == SCStreamErrorDomain,
            [-3802, -3811].contains(err.code)
          else { throw error }
          log("\(name) 等待系统窗口截图服务恢复，\(err.code)")
          try await wait(attempt * 450)
          continue
        }
        let bitmap = NSBitmapImageRep(cgImage: displayImage)
        // Stage Manager can supply a tiny transformed thumbnail with a full-size
        // transparent canvas. Never pass such a frame on to the review gallery.
        let probes = [(1, 1), (9, 1), (1, 9), (9, 9), (5, 5)]
        guard
          probes.allSatisfy({ p in
            (bitmap.colorAt(x: bitmap.pixelsWide * p.0 / 10, y: bitmap.pixelsHigh * p.1 / 10)?
              .alphaComponent ?? 0) > 0.5
          })
        else {
          if attempt == 1 {
            log("\(name) 等待本应用的窗口就绪，\(frame)，目标 \(target.frame)")
            target.makeKeyAndOrderFront(nil)
            NSApp.activate()
          }
          try await wait(440)
          continue
        }
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
          throw BridgeError("截图编码失败")
        }
        try png.write(to: snapshots.appendingPathComponent(name + ".png"))
        log(
          "\(name): \(Int(frame.width))x\(Int(frame.height)) · min \(window.contentMinSize.width)x\(window.contentMinSize.height)"
        )
        return
      }
      throw BridgeError("测试窗口未完整显示 " + name)
    }
    func closeSheet() async throws {
      lib.dialog = nil
      try await wait(380)
    }

    func wechatRun() async throws {
      lib.start()
      try await shot("setup")
      let folder = qa.appendingPathComponent("xwechat_files")
      let persist = folder.appendingPathComponent("fixture/business/emoticon/Persist")
      try fm.createDirectory(at: persist, withIntermediateDirectories: true)
      try Data(repeating: 0, count: 32).write(to: persist.appendingPathComponent("unsupported"))
      response = [folder]
      lib.pickFolder(.wechat)
      try await settle()
      lib.finishSetup()
      try await wait()
      try await shot("wechat")
      guard let resource = WeChatEmoji.installed else { throw BridgeError("需要安装微信") }
      let items = lib.all
      try require(!items.isEmpty && items.allSatisfy { $0.category == ScannerService.builtIn },
        "未加载微信系统表情")
      let original = WeChatEmoji.images(in: try Data(contentsOf: resource))
      try require(original.count == items.count, "系统表情数量不一致")
      let out = try dir("微信导出测试")
      let names = FilePromise.names(for: items)
      for (index, item) in items.enumerated() {
        let url = out.appendingPathComponent(names[index])
        try FilePromise(asset: item, name: names[index], leases: []) { _ in }.write(to: url)
        let exported = try Data(contentsOf: url)
        try require(exported == original[index].png, "拖出改变了 PNG")
      }
      let export = Exporter.write(items, into: try dir("批量导出"), organize: true)
      try require(export.errors.isEmpty && export.files.count == items.count, "批量导出失败")
      log("PASS PNG × \(items.count) · 逐张拖出写入和批量导出")
      lib.forget(.app(.wechat))
      lib.receiveSelectedFolder(resource, for: .wechat)
      try await settle()
      try require(lib.all == items && lib.access.stored(.origin(.app(.wechat))), "独立连接失败")
      lib.access.invalidate(.origin(.app(.wechat)))
      lib.restore(.app(.wechat))
      try await settle()
      try require(lib.all == items && lib.issues[.app(.wechat)] == nil, "恢复失败")
      log("PASS 系统表情独立连接与书签恢复")
    }

    func captureRun() async throws {
      try checkGeometry()
      try checkFeedback()
      try await startupCases()
      lib.start()
      try require(lib.setup && lib.current == nil && prompts.isEmpty, "错误的首次设置")
      try await shot("start")
      try require(lib.writerSupported, "临时库兼容性检查未通过")
      response = nil
      for s in Library.appSources { lib.pickFolder(s) }
      try require(configured && prompts.count == 4 && lib.connectedSources.isEmpty, "首次取消")
      response = [source]
      lib.pickFolder(.qq)
      try await settle()
      try require(lib.setup && lib.all.count == 16 && lib.access.stored(.origin(qq)), "首次连接")
      try await shot("setup-qq")
      lib.finishSetup()
      try await wait()
      lib.forget(qq)
      try await shot("home")
      lib.show(.connect)
      try await shot("choose", sheet: true)
      try await closeSheet()
      try await reconnectCases()
      try await backgroundCases()
      let old = qa.appendingPathComponent("legacy/Emoji")
      if fm.fileExists(atPath: old.path) {
        lib.receiveSelectedFolder(old, for: .qq)
        try await settle()
        lib.open(market)
        guard let beam = lib.visible.first(where: { $0.title == "动感光波" }),
          lib.visible.count == 26, beam.available?.width == 200,
          beam.format.width == 126, lib.visible.allSatisfy({ $0.available?.usesItemSize == true })
        else { throw BridgeError("旧版商城清单识别失败") }
        lib.select(beam)
        try await shot("legacy")
        lib.show(.download)
        try await shot("legacy-confirm", sheet: true)
        try await closeSheet()
        log("PASS 26 张旧版表情与规格。仅使用本地清单，没有联网。")
      }
      lib.receiveSelectedFolder(source, for: .qq)
      try await settle()
      lib.open(market)
      guard let scan = lib.scan, let work = scan.assets.first(where: { $0.title == "上班" }),
        scan.assets.count == 16, lib.chosen == [scan.assets[0]]
      else { throw BridgeError("商城自动选中或样本错误") }
      lib.tileWidth = 114
      lib.pack = work.pack
      lib.select(work)
      try await shot("market")
      try await additionalStates()
      lib.query = "上班"
      try require(lib.chosen == [work] && lib.visible.count == 1, "筛选保留")
      try await shot("search")
      lib.show(.download)
      try await shot("download", sheet: true)
      try await closeSheet()
      lib.query = "不存在的测试项目"
      try require(lib.visible.isEmpty && lib.chosen.isEmpty, "空结果")
      try await shot("empty-results")
      lib.show(.add)
      lib.show(.export)
      try require(!lib.busy && lib.dialog == nil, "空结果触发操作")
      lib.query = ""
      try require(lib.chosen == [scan.assets[0]], "清空筛选后未选中第一项")
      lib.select(2, modifiers: .shift)
      try require(lib.chosen.count == 3, "⇧ 连选")
      try await shot("batch")
      try await gestures(scan)
      try await localAndExport(work: work)
      try await stickers(scan: scan)
      try await prepareRestore(work: work)
    }

    func reconnectCases() async throws {
      response = [root.appendingPathComponent("outputs")]
      lib.pickFolder(.qq)
      try await settle()
      try require(lib.connectionIssue?.kind == .other && !lib.access.known(.origin(qq)), "错误文件夹被记录")
      try await shot("wrong")
      let denied = qa.appendingPathComponent("denied")
      try fm.createDirectory(at: denied, withIntermediateDirectories: true)
      try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
      defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
      response = [denied]
      lib.reconnect(qq)
      try await settle()
      try require(
        lib.connectionIssue?.kind == .permission && !lib.access.known(.origin(qq)), "拒绝未处理")
      try await shot("refusal")
      let lost = qa.appendingPathComponent("old-folder")
      try fm.createDirectory(at: lost, withIntermediateDirectories: true)
      lib.save(FolderLease(lost), as: .origin(qq))
      try fm.removeItem(at: lost)
      let before = prompts.count
      lib.restore(qq)
      try await settle()
      try require(
        lib.connectionIssue?.kind == .missing && lib.access.stored(.origin(qq))
          && prompts.count == before, "离线流程")
      try await shot("missing")
      response = nil
      lib.reconnect(qq)
      try require(prompts.count == before + 1 && lib.issues[qq] != nil, "取消后丢失入口")
      response = [root.appendingPathComponent("outputs")]
      lib.reconnect(qq)
      try await settle()
      try require(
        lib.notice != nil && lib.issues[qq]?.kind == .missing && lib.access.stored(.origin(qq)),
        "重选错误后丢失原连接或重试操作")
      lib.notice = nil
      lib.save(FolderLease(denied), as: .origin(qq))
      lib.restore(qq)
      try await settle()
      try require(
        lib.connectionIssue?.kind == .permission && lib.access.stored(.origin(qq))
          && prompts.count == before + 2, "撤权后循环")
      response = [source]
      lib.reconnect(qq)
      try await settle()
      try require(lib.all.count == 16 && lib.connectionIssue == nil, "重连失效")
      lib.forget(qq)
      try require(
        lib.current == nil && lib.access.last == nil && !lib.access.known(.origin(qq)), "断开不彻底")
      log("PASS 选择器配置、取消、目录错误、拒绝、离线、重选、断开")
    }

    func migrationRun() async throws {
      lib.start()
      try await settle()
      try require(
        lib.all.count == 16 && lib.origin == qq && !lib.setup && prompts.isEmpty, "旧版书签未迁移")
      try await shot("upgraded")
      log("PASS 旧版来源授权恢复，无选择器或添加")
    }
    func demoRun() async throws {
      lib.start()
      lib.finishSetup()
      lib.receiveSelectedFolder(source, for: .qq)
      try await settle()
      lib.open(market)
      lib.tileWidth = 114
      if CommandLine.arguments.contains("--drag-lab") {
        let duplicate = local.appendingPathComponent("同名")
        try? fm.createDirectory(at: duplicate, withIntermediateDirectories: true)
        let gif = local.appendingPathComponent("小蓝猫.jpg")
        let copy = duplicate.appendingPathComponent("小蓝猫.jpg")
        if !fm.fileExists(atPath: copy.path) { try fm.copyItem(at: gif, to: copy) }
        lib.accept([gif, local.appendingPathComponent("电脑前流泪.png"), copy])
        try await settle()
        lib.selectAll()
        try await wait(550)
        let target = TrialDropView(frame: NSRect(x: 0, y: 0, width: 230, height: 220))
        try target.prepare(self)
        lib.trialTarget = target
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
      }
      try await shot("demo")
    }
  }
#endif
