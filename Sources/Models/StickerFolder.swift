import Darwin
import Foundation

/// User-facing failures which are safe to report without leaking a database path.
enum StickerFolderIssue: String, Error, LocalizedError, Codable, Sendable {
  case wrongFolder, missing, unsafe, denied, noWrite, stale, busy, unsupported, unavailable
  var errorDescription: String? {
    switch self {
    case .wrongFolder: return L("请只选系统定位的 Stickers 文件夹。其他目录或单个文件不能用作贴纸库。")
    case .missing: return L("找不到贴纸库。请先在「信息」中打开一次「贴纸」，再重新选择文件夹。")
    case .unsafe: return L("贴纸库的位置或文件类型异常。为保护原库，已停止。")
    case .denied: return L("macOS 拒绝访问贴纸库。请重新选择 Stickers 文件夹，或在「隐私与安全性」中检查贴纸桥的文件访问权限。")
    case .noWrite: return L("贴纸库只读，暂时无法添加。可以先导出图片。")
    case .stale: return L("贴纸库的授权已失效，请重新选择 Stickers 文件夹。")
    case .busy: return L("贴纸库正在使用中，请稍后再检查。")
    case .unsupported: return L("这版贴纸库的结构尚未支持，请先导出图片。")
    case .unavailable: return L("无法读取贴纸库，请稍后重试。也可以先导出图片。")
    }
  }
  static func classify(_ e: Error) -> Self {
    if let issue = e as? Self { return issue }
    // FileHandle(forReadingFrom:) can wrap EACCES as Cocoa 513. This path
    // performs only reads. Only a separate W_OK check can diagnose read-only.
    if let error = e as? CocoaError, error.code == .fileWriteNoPermission { return .denied }
    switch FolderFailure.classify(e) {
    case .permission: return .denied
    case .missing: return .missing
    case .other: return .unavailable
    }
  }
}

enum StickerFolder {
  static let relative = "Library/Group Containers/com.apple.stickersd.group/Stickers"
  static let filename = "stickers.stickerdb"
  static let maxBookmark = 128 * 1024

  static var system: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(relative, isDirectory: true)
  }
  #if BRIDGE_TESTING
    // The trial helper can only use a fresh directory below the local temporary root.
    static let trialSession: UUID? = {
      let args = CommandLine.arguments
      guard let i = args.firstIndex(of: "--trial-domain"), args.indices.contains(i + 1) else {
        return nil
      }
      return UUID(uuidString: args[i + 1])
    }()
    static let fixtureID = trialSession ?? UUID()
    static var trialSuite: String { "StickerBridge.Trial." + (trialSession ?? UUID()).uuidString }
    static func fixture(_ id: UUID) -> URL {
      FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("StickerBridge-Fixture-" + id.uuidString, isDirectory: true)
        .appendingPathComponent("Stickers", isDirectory: true)
    }
    static var expected: URL { fixture(fixtureID) }
  #else
    static var expected: URL { system }
  #endif

  // Foundation may return /private/var for a bookmark created with /var.
  // Compare those spellings without following a symlink supplied by the user.
  static func canonicalPath(_ path: String) -> String {
    path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
  }

  /// No path from the open panel or from a helper request becomes a write destination.
  /// The check happens before probing the selected directory or opening anything inside.
  static func validate(_ folder: URL, against expected: URL) throws -> URL {
    guard folder.isFileURL, canonicalPath(folder.path) == canonicalPath(expected.path),
      canonicalPath(folder.standardizedFileURL.path)
        == canonicalPath(expected.standardizedFileURL.path)
    else { throw StickerFolderIssue.wrongFolder }
    let db = expected.appendingPathComponent(filename, isDirectory: false)
    do {
      let dir = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard dir.isDirectory == true, dir.isSymbolicLink == false,
        canonicalPath(folder.resolvingSymlinksInPath().path) == canonicalPath(expected.path)
      else { throw StickerFolderIssue.unsafe }
      let file = try db.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      guard file.isRegularFile == true, file.isSymbolicLink == false,
        canonicalPath(db.resolvingSymlinksInPath().path) == canonicalPath(db.path)
      else { throw StickerFolderIssue.unsafe }
      return db
    } catch { throw StickerFolderIssue.classify(error) }
  }

  /// An implicit security-scoped bookmark transfers the panel's access to this
  /// particular child. Never persist it in settings, a backup or an argument.
  static func transfer(_ folder: URL) throws -> Data {
    _ = try validate(folder, against: expected)
    do {
      let data = try folder.bookmarkData(
        options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
      guard !data.isEmpty, data.count <= maxBookmark else { throw StickerFolderIssue.stale }
      return data
    } catch {
      throw FolderFailure.classify(error) == .permission
        ? StickerFolderIssue.denied : StickerFolderIssue.stale
    }
  }
  static func withGrant<T>(_ data: Data?, expecting expected: URL, _ body: (URL) throws -> T) throws
    -> T
  {
    guard let data, !data.isEmpty, data.count <= maxBookmark else { throw StickerFolderIssue.stale }
    var stale = false
    let folder: URL
    do {
      folder = try URL(
        resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
        relativeTo: nil, bookmarkDataIsStale: &stale)
    } catch {
      throw FolderFailure.classify(error) == .permission
        ? StickerFolderIssue.denied : StickerFolderIssue.stale
    }
    defer { folder.stopAccessingSecurityScopedResource() }
    guard !stale else { throw StickerFolderIssue.stale }
    return try body(validate(folder, against: expected))
  }
}
