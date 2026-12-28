import Darwin
import Foundation
import Stickers

umask(0o077)
var report = BridgeReport()
let fm = FileManager.default

func input(limit: Int) throws -> Data {
  var data = Data()
  while let part = try FileHandle.standardInput.read(upToCount: 256 * 1024), !part.isEmpty {
    guard data.count + part.count <= limit else { throw BridgeError(L("输入过大。")) }
    data.append(part)
  }
  return data
}

/// Only called after a confirmed request has resolved and passed all target checks.
func runJob(_ batch: BridgeBatch, db: URL, home: URL, scratch: URL) throws {
  try Recovery.privateFolder(home.appendingPathComponent("Backups"))
  let lock = open(
    home.appendingPathComponent("Backups/.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
  guard lock >= 0 else { throw BridgeError(L("无法开启备份目录。")) }
  defer { close(lock) }
  guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw BridgeError(L("另一个窗口正在添加贴纸。")) }
  try BridgeJob.perform(batch, target: db, appFolder: home, scratch: scratch, report: &report)
  #if BRIDGE_TESTING
    let again = scratch.appendingPathComponent("Duplicate")
    try Recovery.privateFolder(again)
    var duplicate = BridgeReport()
    try BridgeJob.perform(batch, target: db, appFolder: home, scratch: again, report: &duplicate)
    guard duplicate.added == 0, duplicate.duplicates == batch.items.count, duplicate.backup == nil
    else { throw BridgeError(L("重复添加测试失败。")) }
  #endif
}

func execute() throws {
  guard ProtocolInfo.writerCandidate else {
    throw BridgeError(L("当前系统版本尚未验证，贴纸库写入已关闭。"))
  }
  let arguments = Array(CommandLine.arguments.dropFirst())
  if arguments == ["--probe"] {
    try autoreleasepool { try WriterProbe.run() }
    report.probePassed = true
    return
  }
  let expected: URL
  #if BRIDGE_TESTING
    if arguments.count == 2, let id = UUID(uuidString: arguments[1]) {
      expected = StickerFolder.fixture(id)
      if arguments[0] == "--init-trial" {
        try fm.createDirectory(at: expected.deletingLastPathComponent(), withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        try Recovery.privateFolder(expected)
        let empty = StickerStore(persistence: .customFile(expected.appendingPathComponent(Recovery.database)))
        guard try empty.count(type: .userContent) == 0 else { throw BridgeError(L("测试库非空。")) }
        return
      }
      guard ["--check-access", "--trial-selected"].contains(arguments[0])
      else { throw BridgeError(L("测试程序只可操作新建副本。")) }
    } else {
      guard arguments == ["--trial"] || arguments == ["--trial-copy"] else {
        throw BridgeError(L("测试程序只可操作新建副本。"))
      }
      expected = StickerFolder.expected
    }
  #else
    guard arguments == ["--check-access"] || arguments == ["--add-confirmed"]
    else { throw BridgeError(L("请从贴纸桥中确认添加。")) }
    expected = StickerFolder.system
  #endif

  if arguments.first == "--check-access" {
    try StickerFolder.withGrant(input(limit: StickerFolder.maxBookmark), expecting: expected) { file in
      try ReadStore(file).checkAccess()
    }
    report.accessChecked = true
    return
  }

  var batch = try PropertyListDecoder().decode(BridgeBatch.self,
    from: input(limit: ProtocolInfo.maxPayload + 2_000_000))
  let bookmark = batch.libraryBookmark
  batch.libraryBookmark = nil
  try batch.check()
  let scratch = fm.temporaryDirectory.appendingPathComponent("StickerBridge-" + UUID().uuidString)
  try Recovery.privateFolder(scratch)
  defer { try? fm.removeItem(at: scratch) }

  // Never rely on a probe result supplied by the parent. Release the probe's
  // Core Data objects before opening any snapshot or the destination.
  try autoreleasepool { try WriterProbe.run() }
  #if BRIDGE_TESTING
    let home = scratch.appendingPathComponent("App")
    let db = scratch.appendingPathComponent("Sandbox").appendingPathComponent(Recovery.database)
    try Recovery.privateFolder(db.deletingLastPathComponent())
    if arguments.first == "--trial-selected" {
      try StickerFolder.withGrant(bookmark, expecting: expected) { file in
        let source = try ReadStore(file)
        try source.checkAccess()
        _ = try Recovery.snapshot(source, in: db.deletingLastPathComponent())
      }
    } else if arguments == ["--trial-copy"] {
      let source = StickerFolder.system.appendingPathComponent(Recovery.database)
      _ = try Recovery.snapshot(ReadStore(source), in: db.deletingLastPathComponent())
    } else {
      let empty = StickerStore(persistence: .customFile(db))
      guard try empty.count(type: .userContent) == 0 else { throw BridgeError(L("试验目录非空。")) }
    }
    try runJob(batch, db: db, home: home, scratch: scratch)
  #else
    try StickerFolder.withGrant(bookmark, expecting: expected) { file in
      try ReadStore(file).checkAccess()
      try runJob(batch, db: file, home: ProtocolInfo.appSupport, scratch: scratch)
    }
  #endif
}
do { try execute() } catch {
  if let issue = error as? StickerFolderIssue { report.folderIssue = issue }
  report.error = error.localizedDescription
}
if let output = try? JSONEncoder().encode(report) { FileHandle.standardOutput.write(output) }
exit(report.error == nil ? 0 : 1)
