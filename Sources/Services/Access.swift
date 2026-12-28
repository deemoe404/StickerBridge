import AppKit
import Foundation

/// An app, a separately pinned folder, or the temporary .files collection.
/// Category names are scanner keys, never the currently displayed array index.
enum Origin: Hashable, Codable, Identifiable, Sendable {
  case app(Source)
  case pin(UUID)
  static let temporary = Origin.app(.files)
  var id: Self { self }
  var source: Source {
    if case .app(let s) = self { return s }
    return .files
  }
  var key: String {
    switch self {
    case .app(let source): return "selected.source." + source.rawValue  // 1.0.5
    case .pin(let id): return "pinned." + id.uuidString
    }
  }
}
struct Destination: Hashable, Codable, Sendable {
  var origin: Origin
  var category = ""
}
struct PinnedFolder: Identifiable, Codable, Equatable, Sendable {
  let id: UUID
  var name: String
  var origin: Origin { .pin(id) }
}
enum DirectoryGrant: Hashable {
  case origin(Origin)
  case stickers, output
  var key: String {
    switch self {
    case .origin(let o): return o.key
    case .stickers: return "destination.stickerLibrary"
    case .output: return "destination.export"
    }
  }
  var readOnly: Bool {
    if case .origin = self { return true }
    return false
  }
}

/// A strong reference keeps a running read or a promised drag alive even
/// when the corresponding row is removed while the operation is outstanding.
final class FolderLease: Sendable {
  let url: URL
  private let scoped: Bool
  fileprivate let restored: (grant: DirectoryGrant, stale: Bool)?
  convenience init(_ url: URL) { self.init(url, restored: nil) }
  fileprivate init(_ url: URL, restored: (grant: DirectoryGrant, stale: Bool)?) {
    self.url = url
    self.restored = restored
    scoped = url.startAccessingSecurityScopedResource()
  }
  deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

@MainActor final class SourceAccess {
  private var active = [DirectoryGrant: FolderLease]()
  let defaults: UserDefaults
  let temp: URL
  init(defaults: UserDefaults? = nil) {
    #if BRIDGE_TESTING
      self.defaults = defaults ?? UserDefaults(suiteName: StickerFolder.trialSuite)!
    #else
      self.defaults = defaults ?? .standard
    #endif
    temp = FileManager.default.temporaryDirectory.appendingPathComponent(
      "StickerBridge-Public-" + UUID().uuidString, isDirectory: true)
  }
  func cacheFolder() throws -> URL {
    try FileManager.default.createDirectory(
      at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return temp
  }

  var configured: Bool {
    get { defaults.bool(forKey: "setup.complete") }
    set { defaults.set(newValue, forKey: "setup.complete") }
  }
  var pins: [PinnedFolder] {
    get { read("pinned.folders") ?? [] }
    set { write(newValue, "pinned.folders") }
  }
  var last: Destination? {
    get { read("navigation.last") }
    set {
      if let newValue, newValue.origin != .temporary {
        write(newValue, "navigation.last")
      } else {
        defaults.removeObject(forKey: "navigation.last")
      }
    }
  }
  var outputName: String? {
    get { defaults.string(forKey: "destination.exportName") }
    set { defaults.set(newValue, forKey: "destination.exportName") }
  }
  var received: Bool {
    get { defaults.bool(forKey: "qq.received") }
    set { defaults.set(newValue, forKey: "qq.received") }
  }
  var collapsed: Set<String> {
    get { Set(defaults.stringArray(forKey: "navigation.collapsed") ?? []) }
    set { defaults.set(Array(newValue), forKey: "navigation.collapsed") }
  }
  private func read<T: Decodable>(_ key: String) -> T? {
    guard let data = defaults.data(forKey: key) else { return nil }
    return try? PropertyListDecoder().decode(T.self, from: data)
  }
  private func write<T: Encodable>(_ value: T, _ key: String) {
    if let data = try? PropertyListEncoder().encode(value) { defaults.set(data, forKey: key) }
  }

  /// Save only the application's own bookmark. WriterClient creates a new,
  /// implicit handoff for every helper call; it must never be stored here.
  @discardableResult func remember(_ lease: FolderLease, for grant: DirectoryGrant) -> Bool {
    guard grant != .origin(.temporary) else { return false }
    let reused = active[grant] === lease
    active[grant] = lease
    // A successful read needs to renew a stale bookmark, but an ordinary
    // refresh, export or add should not recreate a working authorization.
    let restored = lease.restored?.grant == grant
    if (reused || restored) && lease.restored?.stale != true && stored(grant) {
      return true
    }
    let options: URL.BookmarkCreationOptions =
      grant.readOnly
      ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess] : [.withSecurityScope]
    // The unsandboxed build can also use a normal file bookmark for location.
    // This fallback contains no implicit transferable sandbox extension.
    let data =
      (try? lease.url.bookmarkData(
        options: options, includingResourceValuesForKeys: nil,
        relativeTo: nil))
      ?? (try? lease.url.bookmarkData(
        options: [.withoutImplicitSecurityScope],
        includingResourceValuesForKeys: nil, relativeTo: nil))
    guard let data, !data.isEmpty else {
      // A temporary failure to refresh a stale bookmark should not erase
      // the only record of that location. Explicit new choices are separate.
      if restored { return false }
      defaults.removeObject(forKey: grant.key)
      return false
    }
    defaults.set(data, forKey: grant.key)
    return true
  }
  func stored(_ grant: DirectoryGrant) -> Bool { defaults.data(forKey: grant.key) != nil }
  func known(_ grant: DirectoryGrant) -> Bool { active[grant] != nil || stored(grant) }
  func held(_ grant: DirectoryGrant) -> FolderLease? { active[grant] }
  func resolve(_ grant: DirectoryGrant) throws -> FolderLease {
    if let lease = active[grant] { return lease }
    guard let data = defaults.data(forKey: grant.key) else {
      throw CocoaError(.fileNoSuchFile)
    }
    var stale = false
    let url: URL
    do {
      url = try URL(
        resolvingBookmarkData: data,
        options: [.withSecurityScope, .withoutUI, .withoutMounting], relativeTo: nil,
        bookmarkDataIsStale: &stale)
    } catch {
      url = try URL(
        resolvingBookmarkData: data,
        options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
    }
    guard url.isFileURL else { throw CocoaError(.fileReadNoPermission) }
    // Re-save only after the caller has validated the actual directory.
    return FolderLease(url, restored: (grant, stale))
  }
  func invalidate(_ grant: DirectoryGrant) { active.removeValue(forKey: grant) }
  func forget(_ grant: DirectoryGrant) {
    invalidate(grant)
    defaults.removeObject(forKey: grant.key)
    if case .origin(let origin) = grant {
      collapsed.remove(origin.key)
      if last?.origin == origin { last = nil }
      if origin == .app(.qq) { received = false }
    }
    if grant == .output { outputName = nil }
  }
  func close() {
    active.removeAll()
    if FileManager.default.fileExists(atPath: temp.path) {
      try? FileManager.default.removeItem(at: temp)
    }
  }
}
