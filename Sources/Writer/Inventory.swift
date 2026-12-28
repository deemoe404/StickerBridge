import CryptoKit
import Foundation
import SQLite3

struct Inventory: Equatable {
  struct Row: Equatable {
    let kind: Int
    let rank: Double
    let digest: Data
    var roles = [String: Data]()
    var blobs = [Data]()
  }
  var rows = [UUID: Row]()
  var users: Int { rows.values.filter { $0.kind == 1 }.count }
  var recent: Int { rows.values.filter { $0.kind == 0 }.count }
  var fingerprints: Set<Data> {
    Set(
      rows.values.filter { $0.kind == 1 }.compactMap {
        $0.roles[ProtocolInfo.animated] ?? $0.roles[ProtocolInfo.still] ?? $0.roles[""]
      })
  }
  func verifying(additions: [(UUID, PreparedSticker)], since old: Inventory) throws {
    guard users == old.users + additions.count, recent == min(50, old.recent + additions.count)
    else { throw BridgeError(L("个人库或最近项目数量变化异常，已停止。")) }
    let n = max(0, old.recent + additions.count - 50)
    let rotated = Set(
      old.rows.filter { $0.value.kind == 0 }.sorted { $0.value.rank < $1.value.rank }.prefix(n).map(
        \.key))
    for (id, row) in old.rows {
      guard rotated.contains(id) ? rows[id] == nil : rows[id] == row else {
        throw BridgeError(L("已有贴纸发生变化，已停止。"))
      }
    }
    let extra = rows.filter { old.rows[$0.key] == nil }
    guard extra.count == additions.count * 2,
      extra.values.filter({ $0.kind == 0 }).count == additions.count
    else { throw BridgeError(L("系统增加的记录数量不符。")) }
    for (id, sticker) in additions {
      guard let item = extra[id], item.kind == 1,
        item.roles[ProtocolInfo.still] == sha(sticker.still.data),
        item.roles[ProtocolInfo.keyboard] == sha(sticker.keyboard.data),
        item.roles[ProtocolInfo.animated] == sticker.animated.map({ sha($0.data) })
      else { throw BridgeError(L("未读到正确的贴纸图像。")) }
    }
  }
}

final class ReadStore {
  private let db: OpaquePointer
  let url: URL
  static func failure(_ connection: OpaquePointer?, fallback: StickerFolderIssue = .unavailable)
    -> StickerFolderIssue
  {
    guard let connection else { return fallback }
    if sqlite3_extended_errcode(connection) == (SQLITE_CANTOPEN | (6 << 8)) {
      return .unsafe // SQLITE_CANTOPEN_SYMLINK
    }
    switch sqlite3_errcode(connection) & 0xff {
    case SQLITE_BUSY, SQLITE_LOCKED: return .busy
    case SQLITE_PERM, SQLITE_AUTH: return .denied
    case SQLITE_READONLY: return .noWrite
    case SQLITE_CANTOPEN, SQLITE_IOERR:
      switch sqlite3_system_errno(connection) {
      case EPERM, EACCES: return .denied
      case ENOENT, ENOTDIR: return .missing
      case ELOOP: return .unsafe
      default: return .unavailable
      }
    case SQLITE_NOTADB, SQLITE_CORRUPT: return .unsupported
    default: return fallback
    }
  }
  init(_ file: URL) throws {
    let v = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard v.isRegularFile == true, v.isSymbolicLink != true else {
      throw BridgeError(L("找不到安全可读的本机贴纸库。"))
    }
    url = file
    // SQLite NOFOLLOW rejects macOS's own /var and /tmp aliases as well.
    // Expand only those system aliases. Do not resolve links inside user data.
    let path = StickerFolder.canonicalPath(file.path)
    var conn: OpaquePointer?
    let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
    guard sqlite3_open_v2(path, &conn, flags, nil) == SQLITE_OK, let conn
    else {
      let issue = Self.failure(conn)
      sqlite3_close(conn)
      throw issue
    }
    db = conn
    sqlite3_busy_timeout(db, 2500)
  }
  deinit { sqlite3_close(db) }
  private func query(_ sql: String, action: (OpaquePointer) throws -> Void) throws {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
      #if BRIDGE_TESTING
        fputs(
          "schema \(url.deletingLastPathComponent().lastPathComponent) \(sql) \(String(cString:sqlite3_errmsg(db)))\n",
          stderr)
      #endif
      throw Self.failure(db, fallback: .unsupported)
    }
    defer { sqlite3_finalize(stmt) }
    while true {
      switch sqlite3_step(stmt) {
      case SQLITE_ROW: try action(stmt)
      case SQLITE_DONE: return
      default:
        #if BRIDGE_TESTING
          fputs(
            "step \(url.deletingLastPathComponent().lastPathComponent) \(sql) \(String(cString:sqlite3_errmsg(db)))\n",
            stderr)
        #endif
        throw Self.failure(db)
      }
    }
  }
  /// Only open the existing database for reading. No snapshot, framework store,
  /// live transaction, or test insert is needed to check access.
  func checkAccess() throws {
    guard sqlite3_db_readonly(db, "main") == 1 else { throw StickerFolderIssue.unsafe }
    _ = try version()
    try query("SELECT Z_PK,ZTYPE,ZLIBRARYINDEX,ZIDENTIFIER FROM ZMANAGEDSTICKER LIMIT 0") { _ in }
    try query("SELECT Z_PK,ZSTICKER,ZROLE,ZDATA,ZUTI FROM ZMANAGEDREPRESENTATION LIMIT 0") { _ in }
    guard access(url.path, W_OK) == 0, access(url.deletingLastPathComponent().path, W_OK | X_OK) == 0
    else { throw StickerFolderIssue.noWrite }
  }
  func version() throws -> Int {
    var result = -1
    try query("PRAGMA data_version") { result = Int(sqlite3_column_int64($0, 0)) }
    guard result >= 0 else { throw BridgeError(L("无法确认贴纸库版本。")) }
    return result
  }
  // Only fetch animated assets whose existing cover matches one of the
  // incoming HEICS covers. Inventory verification still compares exact bytes.
  func matchingAnimations(_ hashes: Set<Data>, visit: (Data) throws -> Void) throws {
    if hashes.isEmpty { return }
    try query("""
      SELECT ZDATA FROM ZMANAGEDREPRESENTATION WHERE ZUTI='public.heics'
        AND ZROLE='com.apple.stickers.role.animated' AND length(ZDATA) < \(ProtocolInfo.imageByteLimit)
      """) { statement in
      let data = bytes(statement, 0)
      if hashes.contains(sha(data)) { try visit(data) }
    }
  }
  func clone(to target: URL) throws {
    guard !FileManager.default.fileExists(atPath: target.path), target != url else {
      throw BridgeError(L("备份目录不可用。"))
    }
    var copy: OpaquePointer?
    guard
      sqlite3_open_v2(target.path, &copy, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil)
        == SQLITE_OK, let copy
    else {
      sqlite3_close(copy)
      throw BridgeError(L("无法创建备份。"))
    }
    defer { sqlite3_close(copy) }
    guard let b = sqlite3_backup_init(copy, "main", db, "main") else {
      throw BridgeError(L("无法初始化快照。"))
    }
    let status = sqlite3_backup_step(b, -1)
    let finish = sqlite3_backup_finish(b)
    // Make only the fresh clone standalone, so a read-only verifier does not need a WAL/SHM pair.
    guard status == SQLITE_DONE, finish == SQLITE_OK,
      sqlite3_exec(copy, "PRAGMA journal_mode=DELETE", nil, nil, nil) == SQLITE_OK
    else { throw BridgeError(L("快照未完成，请等系统同步结束再试。")) }
  }

  private func bytes(_ stmt: OpaquePointer, _ col: Int32) -> Data {
    guard let ptr = sqlite3_column_blob(stmt, col) else { return Data() }
    return Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, col)))
  }
  private func rowHash(_ stmt: OpaquePointer) -> Data {
    var h = SHA256()
    for col in 0..<sqlite3_column_count(stmt) {
      let type = UInt8(sqlite3_column_type(stmt, col))
      let data = bytes(stmt, col)
      h.update(data: Data([type]))
      withUnsafeBytes(of: Int64(data.count).littleEndian) { h.update(bufferPointer: $0) }
      h.update(data: data)
    }
    return Data(h.finalize())
  }
  func inspect(full: Bool = true) throws -> Inventory {
    try query("BEGIN") { _ in }
    defer { try? query("ROLLBACK") { _ in } }
    var records = Inventory()
    if full {
      var status = [String]()
      try query("PRAGMA integrity_check") {
        status.append(String(cString: sqlite3_column_text($0, 0)))
      }
      guard status == ["ok"] else { throw BridgeError(L("贴纸库完整性检查未通过。")) }
    }
    var ids = [Int64: UUID]()
    try query("SELECT Z_PK,ZTYPE,ZLIBRARYINDEX,ZIDENTIFIER,* FROM ZMANAGEDSTICKER") { statement in
      let key = sqlite3_column_int64(statement, 0)
      let id = bytes(statement, 3)
      guard id.count == 16 else { throw BridgeError(L("库中存在未知标识，无法安全写入。")) }
      let uuid = UUID(uuid: id.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
      let kind = Int(sqlite3_column_int64(statement, 1))
      guard records.rows[uuid] == nil, [0, 1].contains(kind) else {
        throw BridgeError(L("存在未支持的贴纸记录类型。"))
      }
      ids[key] = uuid
      records.rows[uuid] = .init(
        kind: kind, rank: sqlite3_column_double(statement, 2), digest: rowHash(statement))
    }
    guard records.recent <= 50 else { throw BridgeError(L("最近项目结构已变化。")) }
    try query("SELECT ZSTICKER,ZROLE,ZDATA,* FROM ZMANAGEDREPRESENTATION ORDER BY Z_PK") { s in
      guard let identifier = ids[sqlite3_column_int64(s, 0)] else {
        throw BridgeError(L("贴纸库里有失去关联的图片。"))
      }
      let role = String(data: bytes(s, 1), encoding: .utf8) ?? ""
      records.rows[identifier]?.roles[role] = sha(bytes(s, 2))
      records.rows[identifier]?.blobs.append(rowHash(s))
    }
    return records
  }
}
