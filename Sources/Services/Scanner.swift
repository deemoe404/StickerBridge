import Foundation

/// The two QQ manifests describe different things. A package's supportSize
/// lists published variants, while older items only suggest a display size.
/// Never treat that size as proof that a larger image exists.
enum MarketSizing {
  case declared(Int, Int)
  case perItem

  private static func number(_ value: Any?) -> Int? {
    if let string = value as? String, !string.isEmpty, string.utf8.count <= 8,
      string.utf8.allSatisfy({ (48...57).contains($0) })
    {
      return Int(string)
    }
    guard let number = value as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID()
    else { return nil }
    return Int(number.stringValue)
  }

  private static func size(_ x: Any?, _ y: Any?) -> (Int, Int)? {
    guard let width = number(x), let height = number(y),
      (128...1024).contains(width), (128...1024).contains(height)
    else { return nil }
    return (width, height)
  }

  init?(_ record: [String: Any]) {
    guard Self.number(record["price"]) == 0,
      record["isApng"] == nil || Self.number(record["isApng"]) == 0,
      record["rights"] == nil || (record["rights"] as? String) == ""
    else { return nil }
    if let sizes = record["supportSize"] {
      guard Self.number(record["isApng"]) == 0, let list = sizes as? [[String: Any]],
        let best = list.compactMap({ Self.size($0["Width"], $0["Height"]) })
          .max(by: { $0.0 * $0.1 < $1.0 * $1.1 })
      else { return nil }
      self = .declared(best.0, best.1)
    } else {
      // Do not infer a zero price from the legacy fee category alone.
      guard Self.number(record["feetype"]) == 1 else { return nil }
      self = .perItem
    }
  }

  func version(id: String, item: [String: Any]) -> PublicVersion? {
    guard id.looksLikeHash, item["isApng"] == nil || Self.number(item["isApng"]) == 0,
      item["price"] == nil || Self.number(item["price"]) == 0
    else { return nil }
    switch self {
    case .declared(let width, let height):
      return PublicVersion(resourceID: id, width: width, height: height)
    case .perItem:
      guard let (width, height) = Self.size(item["wWidthInPhone"], item["wHeightInPhone"]) else {
        return nil
      }
      return PublicVersion(resourceID: id, width: width, height: height, usesItemSize: true)
    }
  }
}

struct ScannerService {
  let fm = FileManager.default
  var findWeChatResource: @Sendable () -> URL? = { WeChatEmoji.installed }
  static let favorites = "我的收藏"
  static let market = "商城表情"
  static let builtIn = "系统表情"
  static let received = "收到的表情"
  static let otherCache = "其他缓存"
  static let local = "本地文件"
  typealias Report = @Sendable (Int) -> Void

  // Optional subfolders may be absent. A permission failure must not look
  // like a missing account, an empty library or an invalid QQ directory.
  private func isDir(_ url: URL) throws -> Bool {
    do {
      let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
      return values.isDirectory == true && values.isSymbolicLink != true
    } catch  where FolderFailure.classify(error) == .missing { return false }
  }
  private func direct(_ url: URL) throws -> [URL] {
    guard try isDir(url) else { return [] }
    return try fm.contentsOfDirectory(
      at: url,
      includingPropertiesForKeys: [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey,
        .contentModificationDateKey,
      ], options: [.skipsHiddenFiles]
    ).filter {
      (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
    }.sorted { $0.lastPathComponent < $1.lastPathComponent }
  }
  private func containedDir(_ base: URL, _ relative: String) throws -> URL? {
    var url = base
    for component in relative.split(separator: "/") {
      guard component != ".", component != ".." else { return nil }
      url.appendPathComponent(String(component), isDirectory: true)
      guard try isDir(url) else { return nil }
    }
    return url
  }
  private func probe(_ u: URL) throws {
    let v = try u.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
    guard v.isSymbolicLink != true else { throw BridgeError(L("请直接选择源文件或文件夹，不能选择符号链接。")) }
    if v.isDirectory == true {
      _ = try fm.contentsOfDirectory(atPath: u.path)
    } else if v.isRegularFile != true {
      throw BridgeError(L("未找到可读取的文件。"))
    }
  }

  func scan(
    _ source: Source, roots: [URL], includeReceived: Bool = false, report: Report = { _ in }
  ) throws -> Scan {
    let wechatResource = source == .wechat ? findWeChatResource() : nil
    var result = Scan()
    for root in roots {
      try Task.checkCancellation()
      if source != .files && source.isBroadFolder(root) {
        throw BridgeError(L("这个目录包含其他文件。请只选表情所在的文件夹。"))
      }
      do { try probe(root) } catch  where roots.count > 1 {
        result.skipped += 1
        continue
      }
      switch source {
      case .qq:
        let emoji = try qqFolders(root)
        guard !emoji.isEmpty else {
          throw BridgeError(L("未找到表情目录。请选 QQ 数据文件夹、nt_qq_… 账号文件夹或其中的 nt_data/Emoji。"))
        }
        for q in emoji {
          try favorites(q, &result)
          try marketplace(q, &result)
          try system(q, &result)
          if includeReceived { try received(q, &result, report: report) }
          result.rootsFound += 1
        }
      case .wechat:
        if root == wechatResource {
          result.rootsFound += 1
        } else {
          try wechat(root, &result, report: report)
        }
      case .whatsapp, .telegram, .files:
        let folder = source == .files ? root : try containedDir(root, "stickers") ?? root
        if source == .telegram && folder == root
          && ["photos", "messages.html", "result.json", "chats", "files"].contains(where: {
            fm.fileExists(atPath: root.appendingPathComponent($0).path)
          })
        {
          throw BridgeError(L("请选择导出文件夹里的 stickers 子文件夹，以免混入聊天图片。"))
        }
        try general(folder, source, source == .files ? Self.local : "贴纸包", &result, report: report)
        result.rootsFound += 1
      }
    }
    if source == .wechat, let resource = wechatResource {
      let builtIns = (try? WeChatEmoji.load(resource)) ?? []
      try Task.checkCancellation()
      if builtIns.isEmpty {
        let message = L("未能读取微信系统表情。请检查本机安装的微信版本。")
        if roots == [resource] { throw BridgeError(message) }
        result.notices.append(message)
      }
      result.assets.append(contentsOf: builtIns)
    }
    var seen = Set<String>()
    result.assets.removeAll { !seen.insert($0.id).inserted }
    if source == .qq {
      if result.rootsFound > 1 {
        result.notices.append(L("已合并 \(result.rootsFound) 个账号的本地表情。可单独选择某个账号文件夹。"))
      }
      let unmatched = result.assets.lazy.filter { $0.category == Self.otherCache }.count
      if unmatched > 0 {
        result.notices.append(L("\(unmatched) 张原图缺少同账号的收藏缩略图，已归入「其他缓存」。这些图片仍可查看、导出或添加到 iMessage。"))
      }
      if result.assets.contains(where: { $0.category == Self.favorites }) {
        result.notices.append(L("收藏依据 QQ 本机的缩略图记录识别，优先读取同编号原图。缓存与当前账号的在线收藏可能有差异。"))
      }
      if result.previews > 0 {
        result.notices.append(L("\(result.previews) 张使用可读取的缓存。商城分组来自本机清单，不代表当前订阅状态。"))
      }
    }
    if source == .wechat && result.skipped > 0 {
      result.notices.append(L("\(result.skipped) 个文件无法作为普通图片读取。可选择由微信导出的图片，App 不读取密钥或聊天数据库。"))
    }
    if source == .telegram && result.skipped > 0 {
      result.notices.append(L("跳过 \(result.skipped) 个非图片或暂不支持的 TGS、视频等文件。"))
    }
    return result
  }

  /// Keep slow receive caches off the path to the ordinary browser.
  /// Preserve the full scan's per-file exclusion rule across QQ accounts.
  func receivedOnly(in root: URL, excluding base: Scan, report: Report = { _ in }) throws -> [Asset]
  {
    try probe(root)
    var result = Scan(assets: base.assets.filter { $0.category != Self.received })
    let start = result.assets.count
    for folder in try qqFolders(root) {
      try Task.checkCancellation()
      try received(folder, &result) { report($0 - start) }
    }
    return Array(result.assets.dropFirst(start))
  }

  private func qqFolders(_ root: URL) throws -> [URL] {
    func recognize(_ folder: URL) throws -> Bool {
      try ["personal_emoji", "marketface", "BaseEmojiSyastems", "emoji-recv"].contains {
        try containedDir(folder, $0) != nil
      }
    }
    if try recognize(root) { return [root] }
    for sub in ["Emoji", "nt_data/Emoji"] {
      if let q = try containedDir(root, sub), try recognize(q) { return [q] }
    }
    var found = [URL]()
    let containers = try [
      root, containedDir(root, "Data/Library/Application Support/QQ"),
      containedDir(root, "Library/Application Support/QQ"),
    ].compactMap { $0 }
    for r in containers {
      for user in try direct(r) where user.lastPathComponent.hasPrefix("nt_qq_") {
        if let q = try containedDir(user, "nt_data/Emoji"), try recognize(q) { found.append(q) }
      }
    }
    return found
  }

  private func favorites(_ q: URL, _ result: inout Scan) throws {
    guard let base = try containedDir(q, "personal_emoji") else { return }
    // Ori also contains material cached outside the user's favorites. Build
    // evidence per account, never by file type, mtime, list position or a
    // hardcoded number of items. The actual data can be a GIF inside .jpg.
    func key(_ file: URL) -> String {
      file.deletingPathExtension().lastPathComponent.lowercased()
    }
    var thumbs = [String: Asset]()
    for file in try direct(base.appendingPathComponent("Thumb", isDirectory: true)) {
      try Task.checkCancellation()
      let id = key(file)
      guard thumbs[id] == nil else { continue }
      if let preview = autoreleasepool(invoking: {
        Asset.read(file, .qq, Self.favorites, quality: .thumbnail)
      }) {
        thumbs[id] = preview
      } else {
        result.skipped += 1
      }
    }
    var known = Set<String>()
    for file in try direct(base.appendingPathComponent("Ori", isDirectory: true)) {
      try Task.checkCancellation()
      let id = key(file)
      guard !known.contains(id) else { continue }
      let category = thumbs[id] == nil ? Self.otherCache : Self.favorites
      if let original = autoreleasepool(invoking: {
        Asset.read(file, .qq, category, quality: .original)
      }) {
        known.insert(id)
        result.assets.append(original)
      } else if thumbs[id] == nil {
        result.skipped += 1
      }
    }
    // Keep thumbnail-only entries selectable when an original is missing
    // or damaged. Never put unreadable thumbnails in the matching index.
    for id in thumbs.keys.sorted() where !known.contains(id) {
      if let preview = thumbs[id] { result.assets.append(preview) }
    }
  }

  private func marketplace(_ q: URL, _ result: inout Scan) throws {
    guard let market = try containedDir(q, "marketface"),
      let docs = try containedDir(market, "json")
    else {
      return
    }
    for manifest in try direct(docs)
    where ["jtmp", "json"].contains(manifest.pathExtension.lowercased()) {
      try Task.checkCancellation()
      let packID = manifest.deletingPathExtension().lastPathComponent
      guard !packID.isEmpty, packID.count <= 16, packID.allSatisfy(\.isNumber),
        let dir = try containedDir(market, packID),
        let length = try manifest.resourceValues(forKeys: [.fileSizeKey]).fileSize,
        length < 4_000_000,
        let data = try? Data(contentsOf: manifest),
        let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
        let items = record["imgs"] as? [[String: Any]], items.count <= 2000
      else { continue }
      let pack = ((record["name"] as? String) ?? L("商城 \(packID)")).cleanName
      let sizing = MarketSizing(record)
      let files = Dictionary(grouping: try direct(dir)) { file -> String in
        String(file.deletingPathExtension().lastPathComponent.lowercased().prefix(32))
      }
      for item in items {
        try Task.checkCancellation()
        guard let id = (item["id"] as? String)?.lowercased(), id.looksLikeHash else { continue }
        let title =
          (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String(id.prefix(8))
        let keywords = ((item["keywords"] as? [String]) ?? []).joined(separator: " ") + " " + packID
        let upgrade = sizing?.version(id: id, item: item)
        let choices = autoreleasepool {
          (files[id] ?? []).compactMap { url -> Asset? in
            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            let quality: Quality
            switch stem {
            case id: quality = .original
            case id + "_aio": quality = .cache
            case id + "_thu": quality = .thumbnail
            default: return nil
            }
            return Asset.read(
              url, .qq, Self.market, pack: pack, title: title, keywords: keywords, quality: quality,
              publicVersion: upgrade)
          }
        }
        result.include(
          choices.max {
            ($0.format.animated ? 1 : 0, $0.format.pixels, $0.quality.rawValue) < (
              $1.format.animated ? 1 : 0, $1.format.pixels, $1.quality.rawValue
            )
          })
      }
    }
  }

  private func system(_ q: URL, _ result: inout Scan) throws {
    guard let root = try containedDir(q, "BaseEmojiSyastems/EmojiSystermResource") else { return }
    for dir in try direct(root) where try isDir(dir) {
      try Task.checkCancellation()
      let name = dir.lastPathComponent
      for kind in ["apng", "png"] {
        guard let folder = try containedDir(dir, kind) else { continue }
        let file = folder.appendingPathComponent(name + ".png")
        if let asset = autoreleasepool(invoking: {
          Asset.read(file, .qq, Self.builtIn, title: "QQ \(name)", quality: .original)
        }) {
          result.assets.append(asset)
          break
        }
      }
    }
  }
  private func received(_ q: URL, _ result: inout Scan, report: Report) throws {
    guard let folder = try containedDir(q, "emoji-recv") else { return }
    var known = Set(
      result.assets.map { $0.url.deletingPathExtension().lastPathComponent.lowercased() })
    for month in try direct(folder).reversed() {
      guard let dir = try containedDir(month, "Ori") else { continue }
      for file in try direct(dir) {
        try Task.checkCancellation()
        let key = file.deletingPathExtension().lastPathComponent.lowercased()
        if known.contains(key) { continue }
        if let asset = autoreleasepool(invoking: {
          Asset.read(file, .qq, Self.received, pack: month.lastPathComponent, quality: .original)
        }) {
          result.assets.append(asset)
          known.insert(key)
          if result.assets.count % 100 == 0 { report(result.assets.count) }
        }
      }
    }
  }

  private func wechat(_ root: URL, _ result: inout Scan, report: Report) throws {
    let r =
      try containedDir(root, "Data/Documents/xwechat_files") ?? containedDir(
        root, "Documents/xwechat_files") ?? containedDir(root, "xwechat_files") ?? root
    var dirs = [URL]()
    if r.lastPathComponent == "emoticon" { dirs.append(r) }
    if let direct = try containedDir(r, "business/emoticon") { dirs.append(direct) }
    if r.lastPathComponent == "xwechat_files" {
      for account in try direct(r) {
        if let dir = try containedDir(account, "business/emoticon") { dirs.append(dir) }
      }
    }
    if dirs.isEmpty {
      guard
        !["xwechat_files", "com.tencent.xinWeChat", "Documents", "Data", "business"].contains(
          r.lastPathComponent)
      else { throw BridgeError(L("没有找到微信表情目录。可改选已导出的表情文件夹。")) }
      try general(r, .wechat, "微信导出", &result, report: report)
      result.rootsFound += 1
      return
    }
    for dir in dirs {
      result.rootsFound += 1
      var seen = Set<String>()
      for folder in ["Persist", "PersistStore", "Thumb", "ThumbStore"] {
        let group = folder.hasSuffix("Store") ? Self.market : Self.favorites
        guard let base = try containedDir(dir, folder) else { continue }
        let files = try direct(base).flatMap { try isDir($0) ? direct($0) : [$0] }
        for url in files where try !isDir(url) && url.pathExtension.lowercased() != "icon" {
          try Task.checkCancellation()
          let key = group + url.deletingPathExtension().lastPathComponent
          if seen.contains(key) { continue }
          if let a = autoreleasepool(invoking: {
            Asset.read(
              url, .wechat, group, quality: folder.hasPrefix("Thumb") ? .thumbnail : .local)
          }) {
            result.assets.append(a)
            seen.insert(key)
          } else {
            result.skipped += 1
          }
        }
      }
    }
  }

  private func general(
    _ root: URL, _ source: Source, _ category: String, _ result: inout Scan, report: Report
  ) throws {
    var stack = [(root, 0)]
    var processed = 0
    while let (file, depth) = stack.popLast() {
      try Task.checkCancellation()
      if try isDir(file) {
        guard depth < 12, (try? file.resourceValues(forKeys: [.isPackageKey]).isPackage) != true
        else {
          result.skipped += 1
          continue
        }
        let files = try direct(file)
        if files.count + stack.count + processed > 100_000 {
          throw BridgeError(L("目录过大，请只选包含表情的子文件夹。"))
        }
        stack.append(contentsOf: files.reversed().map { ($0, depth + 1) })
        continue
      }
      let ext = file.pathExtension.lowercased()
      if source == .whatsapp
        && (file.deletingPathExtension().lastPathComponent.lowercased().contains("tray")
          || ext != "webp")
      {
        continue
      }
      if depth > 0
        && ![
          "jpg", "png", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif", "apng", "avif",
          "heics", "jxl", "jp2", "jfif", "",
        ].contains(ext)
      {
        result.skipped += 1
        continue
      }
      processed += 1
      let folder = file.deletingLastPathComponent().lastPathComponent
      let pack = depth > 1 ? (folder.count >= 40 ? L("贴纸包 ") + String(folder.prefix(6)) : folder) : ""
      let title = source == .whatsapp ? L("贴纸 ") + String(file.lastPathComponent.prefix(8)) : nil
      result.include(
        autoreleasepool { Asset.read(file, source, category, pack: pack, title: title) })
      if processed % 100 == 0 { report(result.assets.count) }
    }
  }
}
