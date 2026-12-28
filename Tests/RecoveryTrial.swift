import Foundation
import SQLite3

@main struct RecoveryTrial {
  static func main() throws {
    umask(0o077)
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.appendingPathComponent(
      "StickerBridge-RecoveryCheck-" + UUID().uuidString)
    try Recovery.privateFolder(temp)
    defer { try? fm.removeItem(at: temp) }
    let db = temp.appendingPathComponent(Recovery.database)
    var connection: OpaquePointer?
    guard sqlite3_open(db.path, &connection) == SQLITE_OK else {
      throw BridgeError("SQLite unavailable")
    }
    let schemas = """
      CREATE TABLE ZMANAGEDSTICKER (Z_PK INTEGER, ZTYPE INTEGER,ZLIBRARYINDEX REAL,ZIDENTIFIER BLOB);
      CREATE TABLE ZMANAGEDREPRESENTATION (Z_PK INTEGER, ZSTICKER INTEGER,ZROLE TEXT,ZDATA BLOB);
      INSERT INTO ZMANAGEDSTICKER VALUES(1,1,12.0,randomblob(16));
      INSERT INTO ZMANAGEDREPRESENTATION VALUES(1,1,'com.apple.stickers.role.still',randomblob(1030));
      """
    guard sqlite3_exec(connection, schemas, nil, nil, nil) == SQLITE_OK,
      sqlite3_close(connection) == SQLITE_OK
    else { throw BridgeError("fixture error") }
    let external = temp.appendingPathComponent(".stickers_SUPPORT/_EXTERNAL_DATA")
    try Recovery.privateFolder(external)
    let content = Data("fixture for external files".utf8)
    try content.write(to: external.appendingPathComponent("external-asset"))
    let src = try ReadStore(db)
    let state = try src.inspect()
    let snapshot = try Recovery.snapshot(src, in: temp.appendingPathComponent("trial"))
    let backup = try Recovery.protect(
      snapshot, base: temp, verification: temp.appendingPathComponent("verified"), inventory: state)
    let recovered = try Recovery.unpack(
      backup, base: temp, into: temp.appendingPathComponent("separate"))
    let check = try ReadStore(recovered).inspect()
    guard state == check,
      try Data(
        contentsOf: recovered.deletingLastPathComponent().appendingPathComponent(
          ".stickers_SUPPORT/_EXTERNAL_DATA/external-asset")) == content
    else { throw BridgeError("recovery differs") }
    print("PASS 加密备份和外部图片可独立恢复到新目录")
    var damage = try Data(contentsOf: backup)
    damage[damage.count - 1] ^= 1
    let invalid = temp.appendingPathComponent("tampered.sbb2")
    try damage.write(to: invalid)
    let bad = temp.appendingPathComponent("bad")
    guard (try? Recovery.unpack(invalid, base: temp, into: bad)) == nil,
      !fm.fileExists(atPath: bad.path),
      (try? Recovery.unpack(backup, base: temp, into: temp)) == nil
    else { throw BridgeError("untrusted input accepted") }
    print("PASS 损坏的备份和已存在的目标目录均被拒绝")
  }
}
