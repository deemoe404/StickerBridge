#if BRIDGE_TESTING
  import AppKit
  import Foundation

  extension GalleryRig {
    /// Interactive, opt-in test only. Both processes are confined to a unique
    /// trial database with its own suite. No user messages or personal stickers.
    func nativePanel() async throws {
      try WriterClient.createFixture()
      try StickerFolder.fixtureID.uuidString.write(
        to: qa.appendingPathComponent("owns-fixture"),
        atomically: true, encoding: .utf8)
      try Data(contentsOf: db).write(to: qa.appendingPathComponent("untouched.db"))
      lib.start()
      lib.finishSetup()
      lib.pin([local])
      try await settle()
      try require(
        lib.pins.count == 1 && lib.chosen.first?.format.animated == true && !lib.stickerKnown,
        "样本无效")
      lib.trialPanelResponse = nil
      lib.lastExport = try dir("验收导出")
      try await openPreferences()
      log("等待系统选择器，目标为临时数据库")
      for _ in 0..<1800 {
        try await wait(200)
        if lib.access.stored(.stickers) && lib.stickerReady && lib.trialCompletions == 0 {
          try require(
            try Data(contentsOf: db) == Data(contentsOf: qa.appendingPathComponent("untouched.db")),
            "连接操作改变了原件")
          lib.access.defaults.synchronize()
          log("PASS 使用系统文件夹选择器保存测试贴纸库，连接未写入")
          try await closePreferences()
          try await wait(350)
          lib.show(.export)
          for _ in 0..<1200 {
            try await wait(200)
            if lib.access.stored(.output), lib.outputName == "验收导出",
              lib.banner?.title == L("已导出 \("1 / 1") 张")
            {
              try await settle()
              lib.access.defaults.synchronize()
              log("PASS 系统导出选择器勾选默认位置并导出")
              try await shot("real-panel-result")
              lib.close()
              log("complete")
              NSApp.terminate(nil)
              return
            }
            if lib.notice != nil { throw BridgeError(lib.notice!.body) }
          }
          break
        }
      }
      throw BridgeError("等待人工操作超时")
    }
    func checkPanelRestart() async throws {
      let original = try Data(contentsOf: qa.appendingPathComponent("untouched.db"))
      lib.start()
      try await settle()
      guard let gif = lib.selected, gif.format.animated,
        lib.stickerKnown, lib.outputName == "验收导出", lib.access.stored(.output),
        lib.trialCompletions == 0, try Data(contentsOf: db) == original
      else { throw BridgeError("授权未保留") }
      lib.show(.export)
      try await settle()
      let lease = try lib.access.resolve(.output)
      let found = FileManager.default.enumerator(at: lease.url, includingPropertiesForKeys: nil)
      let copies = (found?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "gif" }
      try require(
        copies.count == 2
          && copies.allSatisfy { (try? Data(contentsOf: $0)) == (try? gif.sourceData()) },
        "默认导出不完整或不一致")
      lib.show(.add)
      try await settle()
      try require(
        lib.stickerReady && lib.trialCompletions == 1 && prompts.isEmpty && lib.notice == nil
          && lib.banner?.title == L("已添加 \(1) 张贴纸") && (try? Data(contentsOf: db)) == original,
        "系统选择器返回后重启未能直接添加到测试副本")
      try await shot("panel-reopened")
      log("PASS 系统选择器返回后重启，直接导出、添加到测试副本并回读，文件均为 \(gif.bytes) 字节，未再次询问")
    }
  }
#endif
