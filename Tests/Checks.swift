import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main struct Checks {
  static func check(_ ok: @autoclosure () throws -> Bool, _ description: String) throws {
    guard try ok() else { throw BridgeError("FAILED · " + description) }
    print("PASS", description)
  }
  static func makeGIF(_ source: Data) throws -> Data {
    let out = NSMutableData()
    let enc = CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, 3, nil)!
    let img = CGImageSourceCreateImageAtIndex(
      CGImageSourceCreateWithData(source as CFData, nil)!, 0, nil)!
    for i in 1...3 {
      let frame = img.cropping(to: CGRect(x: 0, y: 0, width: 88, height: 48))!
      CGImageDestinationAddImage(
        enc, frame,
        [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1 * Double(i)]]
          as CFDictionary)
    }
    guard CGImageDestinationFinalize(enc) else { throw BridgeError("test gif") }
    return out as Data
  }
  static func run() async throws {
    umask(0o077)
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "StickerBridge-Check-" + UUID().uuidString)
    let favorites = root.appendingPathComponent("QQ/nt_qq_test/nt_data/Emoji/personal_emoji/Ori")
    let thumb = favorites.deletingLastPathComponent().appendingPathComponent("Thumb")
    let market = favorites.deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("marketface")
    let pack = market.appendingPathComponent("2035")
    let json = market.appendingPathComponent("json")
    let telegram = root.appendingPathComponent("Telegram/stickers")
    let other = root.appendingPathComponent("WeChat/business/emoticon/Persist/a3")
    let out = root.appendingPathComponent("out")
    let folders = [favorites, thumb, pack, json, telegram, other, out]
    for u in folders { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
    defer { try? fm.removeItem(at: root) }
    let icon = URL(fileURLWithPath: "work/mac/AppIcon.iconset/icon_128x128.png")
    let src = try Data(contentsOf: icon)
    let gif = try makeGIF(src)
    let hash = String(repeating: "a", count: 32)
    let fake = favorites.appendingPathComponent(hash + ".jpg")
    try gif.write(to: fake)
    try src.write(to: thumb.appendingPathComponent(hash + ".png"))
    try src.write(to: thumb.appendingPathComponent("fallback.png"))
    try src.write(to: pack.appendingPathComponent(hash + "_thu.png"))
    try Data("unsupported format".utf8).write(to: pack.appendingPathComponent(hash))
    let manifest: [String: Any] = [
      "name": "../测试/中文",
      "imgs": [["name": "../选项:一", "id": hash], ["name": "malformed", "id": "../../outside"]],
      "price": 0, "isApng": 0, "supportSize": [["Width": 300, "Height": 300]],
    ]
    try JSONSerialization.data(withJSONObject: manifest).write(
      to: json.appendingPathComponent("2035.jtmp"))
    try src.write(to: other.appendingPathComponent(hash))
    try src.write(to: telegram.appendingPathComponent("one.png"))
    try src.write(to: telegram.deletingLastPathComponent().appendingPathComponent("outside.png"))
    try Data([1, 2, 3]).write(to: telegram.appendingPathComponent("file.tgs"))
    try fm.createSymbolicLink(
      at: telegram.appendingPathComponent("link.jpg"), withDestinationURL: fake)
    let reader = ScannerService()
    let wrapped = NSError(
      domain: NSCocoaErrorDomain, code: CocoaError.fileReadUnknown.rawValue,
      userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))])
    try check(
      FolderFailure.classify(wrapped) == .permission
        && FolderFailure.classify(CocoaError(.fileReadNoPermission)) == .permission
        && FolderFailure.classify(POSIXError(.EACCES)) == .permission, "区分系统与文件夹访问拒绝，包括嵌套 EPERM")
    try check(
      FolderFailure.classify(CocoaError(.fileReadNoSuchFile)) == .missing
        && FolderFailure.classify(BridgeError("wrong")) == .other, "目录不存在和选错文件夹分开处理")
    try check(
      Source.qq.folder?.path.hasSuffix("com.tencent.qq/Data/Library/Application Support/QQ") == true
        && Source.telegram.folder == nil && Source.files.folder == nil, "默认位置只作为选择框提示")
    try check(
      Source.qq.isBroadFolder(fm.homeDirectoryForCurrentUser)
        && !Source.qq.isBroadFolder(favorites), "阻止把用户主目录当作 IM 来源")
    let rootQQ = root.appendingPathComponent("QQ")
    let account = rootQQ.appendingPathComponent("nt_qq_test")
    let emoji = account.appendingPathComponent("nt_data/Emoji")
    var missingIssue: FolderFailure?
    do { _ = try reader.scan(.qq, roots: [root.appendingPathComponent("not-here")]) } catch {
      missingIssue = FolderFailure.classify(error)
    }
    try check(missingIssue == .missing, "真正缺失的目录")
    var wrong: String?
    do { _ = try reader.scan(.qq, roots: [out]) } catch { wrong = error.localizedDescription }
    try check(wrong?.contains("nt_data/Emoji") == true, "选错目录提示正确位置")
    var nestedIssue: FolderFailure?
    do {
      try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: favorites.path)
      defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: favorites.path) }
      do { _ = try reader.scan(.qq, roots: [emoji]) } catch {
        nestedIssue = FolderFailure.classify(error)
      }
    }
    try check(nestedIssue == .permission, "收藏子目录被拒时保留原始权限错误")
    let q = try reader.scan(.qq, roots: [root.appendingPathComponent("QQ")])
    for depth in [account, account.appendingPathComponent("nt_data"), emoji] {
      let scoped = try reader.scan(.qq, roots: [depth])
      try check(
        scoped.assets.map(\.id) == q.assets.map(\.id), "缩小授权范围至 \(depth.lastPathComponent) 后结果一致")
    }
    try check(
      q.assets.count == 3 && q.assets.filter({ $0.quality == .thumbnail }).count == 2,
      "QQ 分类、原图优先、缺图降级、拒绝清单路径注入")
    let first = q.assets.first(where: { $0.format.animated })!
    try check(
      first.format.ext == "gif" && first.format.frames == 3 && first.quality == .original,
      "扩展名伪装为 JPEG 的 GIF，检测帧数")
    try check(
      first.category == ScannerService.favorites
        && q.assets.contains {
          $0.title == "fallback" && $0.category == ScannerService.favorites
            && $0.quality == .thumbnail
        }, "收藏保留动图原件，缺原图时保留有效缩略图")
    try verifyQQCategories(in: root, still: src, animated: gif)
    let fallback = q.assets.first(where: { $0.category == ScannerService.market })!
    try check(
      fallback.available?.address?.host == "i.gtimg.cn" && !fallback.title.contains("/")
        && !fallback.pack.contains("/"), "仅固定腾讯域名和规范文件名")
    try check(
      PublicVersion(resourceID: "../../etc", width: 300, height: 300).address == nil,
      "异常资源 ID 不会发出请求")
    try verifyMarketSizes(root, still: src, gif: gif)
    let t = try reader.scan(.telegram, roots: [telegram.deletingLastPathComponent()])
    try check(t.assets.count == 1 && t.skipped == 1, "Telegram 只读 stickers，跳过 TGS 和符号链接")
    let w = try ScannerService(findWeChatResource: { nil }).scan(.wechat, roots: [root.appendingPathComponent("WeChat")])
    try check(w.assets.count == 1, "微信普通图片，识别无扩展名的 PNG")
    // One synthetic uncompressed PNG leaf. No installed WeChat or account required.
    func be(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
    let name = "expression_1.png"
    let payload = be(src.count) + src
    let names = Data([0, UInt8(name.count)]) + be(0) + name.data(using: .utf16BigEndian)!
    let tree = 24 + payload.count + names.count
    var rcc = Data("qres".utf8)
    for word in [3, tree, 24, 24 + payload.count, 0] { rcc.append(be(word)) }
    rcc.append(payload)
    rcc.append(names)
    rcc.append(Data(repeating: 0, count: 22))
    let resource = root.appendingPathComponent("emoji.rcc")
    try rcc.write(to: resource)
    let wechatItems = try WeChatEmoji.load(resource, cache: root)
    try check(wechatItems.count == 1 && wechatItems[0].category == ScannerService.builtIn
      && wechatItems[0].searchable.contains("微笑") && wechatItems[0].sourceData() == src,
      "微信系统表情可单独读取、搜索，保留 PNG 原件")
    try Data([0]).write(to: wechatItems[0].url)
    let repaired = try WeChatEmoji.load(resource, cache: root)
    try check(repaired.count == 1 && repaired[0].sourceData() == src, "自动修复微信表情缓存")
    for offset in [4, 8, 12, 16, 24, tree, tree + 4, tree + 10] {
      var bad = rcc
      bad[offset] = 255
      try check(WeChatEmoji.images(in: bad).isEmpty, "拒绝异常微信资源字段 \(offset)")
    }
    try check(WeChatEmoji.images(in: rcc.dropLast()).isEmpty, "拒绝截断的微信资源")
    let manual = try reader.scan(.files, roots: [fake, fake, telegram])
    try check(manual.assets.count == 2, "多选文件、文件夹和重复路径")
    let result = Exporter.write(q.assets + [first], into: out, organize: true)
    try check(
      result.files.count == 4 && result.errors.isEmpty && Set(result.files).count == 4,
      "重复导出不覆盖，按类别打包")
    for (file, asset) in zip(result.files, q.assets + [first]) {
      guard try Data(contentsOf: file) == asset.sourceData(),
        file.pathExtension == asset.format.ext,
        file.standardizedFileURL.path.hasPrefix(out.path + "/")
      else { throw BridgeError("file changed") }
    }
    print("PASS 所有输出逐字节一致")
    let bypass = root.appendingPathComponent("unsafe")
    try fm.createDirectory(at: bypass, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: bypass.appendingPathComponent("QQ"), withDestinationURL: out)
    try check(Exporter.write([first], into: bypass, organize: true).files.isEmpty, "导出不会跟随分类软链接")
    let a = try StickerRenderer.prepare(first, animated: true)
    let b = try StickerRenderer.prepare(first, animated: false)
    let c = try StickerRenderer.prepare(fallback, animated: true)
    try check(
      a.animated != nil && b.animated == nil && a.still.data == b.still.data && a.still.width == 320
        && a.still.height == 175 && a.keyboard.width == 96, "长宽比、96 像素预览和动图首帧开关")
    let apng = CGImageSourceCreateWithData(a.animated!.data as CFData, nil)!
    try check(
      CGImageSourceGetCount(apng) == 3
        && abs(StickerRenderer.duration(apng, frame: 2) - 0.3) < 0.02, "APNG 帧数和帧时长")
    let invalid = BridgeBatch(items: Array(repeating: c, count: 51))
    try check((try? invalid.check()) == nil, "超量添加被阻止")
    let path = URL(fileURLWithPath: "work/mac/native/TrialWriter")
    try check(ProtocolInfo.supportsWriter(major: 26, build: "25A354")
        && ProtocolInfo.supportsWriter(major: 27, build: "26D5036g")
        && !ProtocolInfo.supportsWriter(major: 27, build: "26D000")
        && !ProtocolInfo.supportsWriter(major: 26, build: "")
        && !ProtocolInfo.supportsWriter(major: 28, build: "27A1"), "系统范围与未知版本保护")
    try check(!WriterClient.probe(executable: URL(fileURLWithPath: "/usr/bin/true"))
      && !WriterClient.probe(executable: root.appendingPathComponent("missing")),
      "助手缺失或没有回执时禁用添加")
    try check(WriterClient.probe(executable: path), "独立临时库自检静态图和 GIF")
    let r = try WriterClient.submit(BridgeBatch(items: [a, b, c, a]), executable: path)
    try check(
      r.added == 3 && r.duplicates == 1 && r.error == nil && r.backup != nil,
      "独立进程备份、解密、试写、三张回读、重复跳过")
    try await verifyAnimationImport(in: root, writer: path)
    try await verifyWorkflows(in: root, writer: path)
    try verifyStickerAccess(path, item: b)
    try src.write(to: fake)
    try check(Exporter.write([first], into: out, organize: false).files.isEmpty, "扫描后源文件替换时停止")
    let tiny = root.appendingPathComponent("partial.png")
    try src.prefix(10).write(to: tiny)
    try check(Asset.read(tiny, .files, "") == nil, "拒绝截断图片")
    print("All checks passed.")
  }
  static func verifyStickerAccess(_ executable: URL, item: PreparedSticker) throws {
    let fm = FileManager.default
    let folder = StickerFolder.expected
    let root = folder.deletingLastPathComponent()
    let db = folder.appendingPathComponent(StickerFolder.filename)
    try WriterClient.createFixture(executable: executable)
    defer { try? fm.removeItem(at: root) }
    let old = try Data(contentsOf: db)
    let folderAccess = StickerFolderAccess(folder)
    try folderAccess.check(executable: executable)
    try check(try Data(contentsOf: db) == old, "主程序与独立助手都能访问，读取检查未改动测试库")
    let rejected: (Data, StickerFolderIssue) throws -> Bool = { data, issue in
      do {
        try WriterClient.checkAccess(data, executable: executable)
        return false
      } catch let actual as StickerFolderIssue { return issue == actual }
    }
    try check(try rejected(Data(), .stale), "没有文件夹凭据不能进入添加流程")
    try check(try rejected(Data("invalid".utf8), .stale), "损坏的文件夹凭据被拒绝")
    let other = root.appendingPathComponent("Elsewhere/Stickers")
    try fm.createDirectory(at: other, withIntermediateDirectories: true)
    try check(
      (try? StickerFolder.transfer(other)) == nil && (try? StickerFolder.transfer(root)) == nil,
      "拒绝同名文件夹和上级目录")
    let stray = try other.bookmarkData(
      options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    try check(try rejected(stray, .wrongFolder), "助手独立核对目录，拒绝替换过的请求")
    let transfer = try StickerFolder.transfer(folder)
    let unchecked = BridgeBatch(items: [item])
    let result = try WriterClient.submit(unchecked, access: folderAccess, executable: executable)
    try check(
      result.added == 1 && result.error == nil && result.backup != nil && result.ids.count == 1
        && !result.accessChecked, "使用同一次文件夹选择在独立副本完成备份、添加和读回")
    try check(try Data(contentsOf: db) == old, "测试助手只在副本上写入，所选库保持不变")
    let temporary = root.appendingPathComponent("hold.sqlite")
    try fm.moveItem(at: db, to: temporary)
    try check(try rejected(transfer, .missing), "选择后库文件消失，提示打开「信息」初始化")
    try fm.createSymbolicLink(at: db, withDestinationURL: temporary)
    try check(try rejected(transfer, .unsafe), "拒绝将贴纸库文件替换为软链接")
    try fm.removeItem(at: db)
    try fm.moveItem(at: temporary, to: db)
    try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: db.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: db.path) }
    try check(try rejected(transfer, .noWrite), "只读贴纸库不进入写入")
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: db.path)
    var problem: StickerFolderIssue?
    do { try folderAccess.check(executable: executable) } catch { problem = .classify(error) }
    try check(problem == .denied, "主窗口在 FileHandle 读取被拒时报告访问失败")
    try check(try rejected(transfer, .denied), "助手识别 SQLite 权限拒绝，不要求等待弹窗")
    let refused = try WriterClient.submit(unchecked, access: folderAccess, executable: executable)
    try check(
      refused.folderIssue == .denied && refused.added == 0 && !refused.didStartLive
        && refused.backup == nil && refused.ids.isEmpty, "检查后撤权，写入前再次拦截")
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: db.path)
    try folderAccess.check(executable: executable)
    try check(try Data(contentsOf: db) == old, "重新选择后可恢复检查且原文件未变")
  }
  static func verifyMarketSizes(_ root: URL, still: Data, gif: Data) throws {
    let id = String(repeating: "b", count: 32)
    let second = String(repeating: "c", count: 32)
    let item: [String: Any] = [
      "id": id, "name": "首张", "wWidthInPhone": 256, "wHeightInPhone": "256",
    ]
    let another: [String: Any] = [
      "id": second, "name": "另一张", "wWidthInPhone": "200", "wHeightInPhone": 200,
    ]
    let pack: [String: Any] = ["price": 0, "feetype": "1", "name": "旧版", "imgs": [item, another]]
    let dims = MarketSizing(pack)
    let v = dims?.version(id: id, item: item)
    try check(
      v?.usesItemSize == true && v?.width == 256 && v?.height == 256
        && v?.address?.absoluteString
          == "https://i.gtimg.cn/club/item/parcel/item/bb/\(id)/256x256.png",
      "旧版清单支持单张尺寸，固定为腾讯公开地址")
    try check(
      dims?.version(id: second, item: another)?.width == 200
        && dims?.version(id: id, item: [:]) == nil
        && dims?.version(id: id, item: ["wWidthInPhone": 0, "wHeightInPhone": 200]) == nil
        && dims?.version(id: id, item: ["wWidthInPhone": 3000, "wHeightInPhone": 3000]) == nil,
      "同包不同尺寸独立处理，缺失或异常尺寸不猜测")
    var malformed = item
    malformed["wWidthInPhone"] = "256?host=other"
    try check(
      dims?.version(id: id, item: malformed) == nil
        && dims?.version(id: "../url", item: item) == nil, "不接受清单注入的路径或非法尺寸")
    let ineligible: [[String: Any]] = [
      ["feetype": 1], ["price": 0], ["price": false, "feetype": 1], ["price": 1, "feetype": 1],
      ["price": 0, "feetype": 1, "rights": "vip"], ["price": 0, "feetype": 1, "isApng": 1],
      ["price": 0, "feetype": 1, "isApng": "unknown"],
      ["price": 0, "feetype": 1, "isApng": 0, "supportSize": []],
    ]
    try check(ineligible.allSatisfy { MarketSizing($0) == nil }, "未标价、付费、受限、动图与损坏清单均不自动推测")
    try check(
      dims?.version(id: id, item: item.merging(["isApng": 1]) { $1 }) == nil
        && dims?.version(id: id, item: item.merging(["price": 1]) { $1 }) == nil, "逐张付费和动图标记优先")
    let modern = MarketSizing([
      "price": "0", "isApng": 0,
      "supportSize": [["Width": 300, "Height": 300], ["Width": 200, "Height": 200]],
    ])?.version(id: id, item: item)
    try check(modern?.width == 300 && modern?.usesItemSize == false, "新版清单优先取最大的明确规格")
    let fm = FileManager.default
    let base = root.appendingPathComponent("legacy/Emoji")
    let market = base.appendingPathComponent("marketface")
    let docs = market.appendingPathComponent("json")
    let dir = market.appendingPathComponent("12345")
    for folder in [docs, dir] {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try JSONSerialization.data(withJSONObject: pack).write(
      to: docs.appendingPathComponent("12345.jtmp"))
    let thumb = dir.appendingPathComponent(id + "_thu.png")
    try still.write(to: thumb)
    try gif.write(to: dir.appendingPathComponent(second + "_thu.png"))
    let result = try ScannerService().scan(.qq, roots: [base])
    guard let a = result.assets.first(where: { $0.title == "首张" }) else {
      throw BridgeError("旧版清单缺少图片")
    }
    try check(
      result.assets.count == 2 && a.available == v
        && result.assets.first(where: { $0.title == "另一张" })?.available == nil,
      "扫描旧版清单只给静态缩略图提供查询入口")
    let target = root.appendingPathComponent("download")
    try fm.createDirectory(at: target, withIntermediateDirectories: true)
    let large = try Data(
      contentsOf: URL(fileURLWithPath: "work/mac/AppIcon.iconset/icon_256x256.png"))
    let image = try PublicImageService.verified(large, replacing: a, in: target)
    try check(
      image.id == a.id && image.quality == .publicImage && image.originalURL == a.url
        && a.url.standardizedFileURL == thumb.standardizedFileURL
        && image.available == nil && (try image.sourceData() == large)
        && (try a.sourceData() == still), "大图保持选中状态与原始字节，不改动缩略图")
    let bad = NSMutableData()
    let dest = CGImageDestinationCreateWithData(bad, UTType.png.identifier as CFString, 1, nil)!
    let ctx = CGContext(
      data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { throw BridgeError("生成测试图失败") }
    let invalid = [bad as Data, still, gif, Data([0, 1, 2]), Data(large.prefix(20))]
    try check(
      invalid.allSatisfy { (try? PublicImageService.verified($0, replacing: a, in: target)) == nil }
        && (try fm.contentsOfDirectory(atPath: target.path).count == 1),
      "画面错误、尺寸错误、非 PNG 和截断响应均不会替换预览")
  }

  static func verifyQQCategories(in root: URL, still: Data, animated: Data) throws {
    let fm = FileManager.default
    let directory = root.appendingPathComponent("two-accounts")
    let first = directory.appendingPathComponent("nt_qq_first/nt_data/Emoji/personal_emoji")
    let second = directory.appendingPathComponent("nt_qq_second/nt_data/Emoji/personal_emoji")
    let originals = first.appendingPathComponent("Ori")
    let previews = first.appendingPathComponent("Thumb")
    let other = second.appendingPathComponent("Ori")
    for dir in [originals, previews, other] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    try animated.write(to: originals.appendingPathComponent("Pair.gif"))
    try still.write(to: previews.appendingPathComponent("PAIR.png"))
    try animated.write(to: originals.appendingPathComponent("Unmatched.gif"))
    try still.write(to: originals.appendingPathComponent("OnlyImage.jpg"))
    try still.write(to: other.appendingPathComponent("Pair.jpg"))
    try still.write(to: originals.appendingPathComponent("BrokenThumb.png"))
    try Data([1]).write(to: previews.appendingPathComponent("BrokenThumb.png"))
    try Data([1]).write(to: originals.appendingPathComponent("BrokenOriginal.jpg"))
    try still.write(to: previews.appendingPathComponent("BrokenOriginal.png"))
    try fm.createSymbolicLink(
      at: previews.appendingPathComponent("OnlyImage.png"),
      withDestinationURL: previews.appendingPathComponent("PAIR.png"))
    let s = ScannerService()
    let scan = try s.scan(.qq, roots: [directory])
    let favorites = scan.assets.filter { $0.category == ScannerService.favorites }
    let cached = scan.assets.filter { $0.category == ScannerService.otherCache }
    try check(favorites.count == 2 && cached.count == 4 && scan.rootsFound == 2, "两账号独立匹配，未配对项全部保留")
    try check(
      favorites.contains { $0.title == "Pair" && $0.format.animated && $0.quality == .original }
        && cached.contains { $0.title == "Unmatched" && $0.format.animated }
        && cached.contains { $0.title == "OnlyImage" },
      "按同编号匹配，兼容大小写，保留真正收藏的 GIF，不按后缀或日期过滤")
    try check(
      cached.contains { $0.title == "BrokenThumb" }
        && favorites.contains { $0.title == "BrokenOriginal" && $0.quality == .thumbnail },
      "无效缩略图不作为依据，原图损坏时回退缩略图")
    let unindexed = try s.scan(.qq, roots: [second.deletingLastPathComponent()])
    try check(
      unindexed.assets.count == 1 && unindexed.assets.first?.category == ScannerService.otherCache,
      "没有 Thumb 目录的账号不借用其他账号的收藏记录")
    let out = root.appendingPathComponent("output-favorites")
    try fm.createDirectory(at: out, withIntermediateDirectories: true)
    let export = Exporter.write(scan.assets, into: out, organize: true)
    try check(
      export.errors.isEmpty && export.files.count == scan.assets.count
        && (try zip(export.files, scan.assets).allSatisfy { file, asset in
          try file.deletingLastPathComponent().lastPathComponent == asset.category
            && Data(contentsOf: file) == asset.sourceData()
        }), "收藏与未核实缓存分目录导出，所有源文件字节一致")
    try still.write(to: previews.appendingPathComponent("Unmatched.png"))
    let next = try s.scan(.qq, roots: [directory])
    try check(
      next.assets.count == scan.assets.count
        && next.assets.filter { $0.title == "Unmatched" && $0.category == ScannerService.favorites }
          .count == 1,
      "刷新后新增缩略图使对应原图归入收藏，无副本残留")
  }
  static func main() async {
    do { try await run() } catch {
      print(error.localizedDescription)
      exit(1)
    }
  }
}
