import CryptoKit
import Foundation

enum Recovery {
  static let fm = FileManager.default
  static let database = StickerFolder.filename
  static let support = ".stickers_SUPPORT"
  static let maxSize = 256_000_000
  static let header = Data("StickerBridge 2\n".utf8)

  static func privateFolder(_ folder: URL) throws {
    if !fm.fileExists(atPath: folder.path) {
      try fm.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    let values = try fm.attributesOfItem(atPath: folder.path)
    guard (values[.type] as? FileAttributeType) == .typeDirectory,
      values[.ownerAccountID] as? UInt32 == getuid(),
      let permissions = values[.posixPermissions] as? Int, permissions & 0o077 == 0
    else { throw BridgeError(L("备份目录必须仅当前用户可访问。")) }
  }
  static func writePrivate(_ bytes: Data, to url: URL) throws {
    try bytes.write(to: url, options: .withoutOverwriting)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.synchronize()
    guard bytes == (try Data(contentsOf: url)) else { throw BridgeError(L("备份写入后核对失败。")) }
  }
  static func snapshot(_ source: ReadStore, in folder: URL) throws -> [String: Data] {
    try privateFolder(folder)
    let max = maxSize
    let target = folder.appendingPathComponent(database)
    guard let size = try source.url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= max
    else { throw BridgeError(L("库文件超过本版安全备份上限 256 MB。")) }
    try source.clone(to: target)
    let body = try Data(contentsOf: target)
    var files = [database: body]
    var total = body.count
    guard total <= max else { throw BridgeError(L("快照超过 256 MB，已停止。")) }
    let root = source.url.deletingLastPathComponent().appendingPathComponent(support)
    if fm.fileExists(atPath: root.path) {
      let props = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard props.isDirectory == true, props.isSymbolicLink != true else {
        throw BridgeError(L("外部贴纸目录异常。"))
      }
      let local = folder.appendingPathComponent(support)
      try privateFolder(local)
      for sub in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
        guard sub.lastPathComponent == "_EXTERNAL_DATA",
          try sub.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isDirectory
            == true,
          try sub.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
        else { throw BridgeError(L("发现未知的外部文件目录，已停止。")) }
        let out = local.appendingPathComponent("_EXTERNAL_DATA")
        try privateFolder(out)
        for file in try fm.contentsOfDirectory(at: sub, includingPropertiesForKeys: nil) {
          let v = try file.resourceValues(forKeys: [
            .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey,
          ])
          guard v.isRegularFile == true, v.isSymbolicLink == false, let size = v.fileSize,
            size <= max - total
          else { throw BridgeError(L("外部素材过大或路径不安全。")) }
          let data = try Data(contentsOf: file)
          guard size == data.count else { throw BridgeError(L("外部素材在备份期间改变。")) }
          files[support + "/_EXTERNAL_DATA/" + file.lastPathComponent] = data
          total += data.count
          try writePrivate(data, to: out.appendingPathComponent(file.lastPathComponent))
        }
      }
    }
    return files
  }
  static func protect(_ files: [String: Data], base: URL, verification: URL, inventory: Inventory)
    throws -> URL
  {
    let keys = base.appendingPathComponent("Recovery")
    let backups = base.appendingPathComponent("Backups")
    try privateFolder(keys)
    try privateFolder(backups)
    let token = UUID().uuidString
    let key = SymmetricKey(size: .bits256)
    let keyFile = keys.appendingPathComponent(token + ".key")
    let archive = backups.appendingPathComponent(token + ".sbb2")
    let coder = PropertyListEncoder()
    coder.outputFormat = .binary
    let plain = try coder.encode(files)
    let aad = header + Data(token.utf8)
    let encrypted = try AES.GCM.seal(plain, using: key, authenticating: aad)
    guard let box = encrypted.combined else { throw BridgeError(L("无法安全封装备份。")) }
    try writePrivate(key.withUnsafeBytes { Data($0) }, to: keyFile)
    try writePrivate(aad + box, to: archive)
    let db = try unpack(archive, base: base, into: verification)
    for (name, bytes) in files {
      guard try Data(contentsOf: verification.appendingPathComponent(name)) == bytes else {
        throw BridgeError(L("备份解密后核对失败。"))
      }
    }
    guard try ReadStore(db).inspect() == inventory else { throw BridgeError(L("备份与当前库不一致。")) }
    return archive
  }
  static func unpack(_ archive: URL, base: URL, into folder: URL) throws -> URL {
    guard !fm.fileExists(atPath: folder.path),
      let size = try archive.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      size <= maxSize + 8_000_000
    else { throw BridgeError(L("目标目录已存在或备份过大。")) }
    let bytes = try Data(contentsOf: archive)
    let aad = Data(bytes.prefix(header.count + 36))
    guard aad.starts(with: header),
      let token = String(data: aad.dropFirst(header.count), encoding: .utf8),
      let id = UUID(uuidString: token), id.uuidString == token
    else { throw BridgeError(L("备份格式无效。")) }
    let keyData = try Data(contentsOf: base.appendingPathComponent("Recovery/" + token + ".key"))
    guard keyData.count == 32 else { throw BridgeError(L("备份密钥无效。")) }
    let box = try AES.GCM.SealedBox(combined: bytes.dropFirst(aad.count))
    let plain = try AES.GCM.open(box, using: SymmetricKey(data: keyData), authenticating: aad)
    let files = try PropertyListDecoder().decode([String: Data].self, from: plain)
    guard files[database] != nil else { throw BridgeError(L("备份中缺少库文件。")) }
    try privateFolder(folder)
    let relative = support + "/_EXTERNAL_DATA/"
    for (name, data) in files {
      if name != database {
        let last = String(name.dropFirst(relative.count))
        guard name.hasPrefix(relative), !last.isEmpty, last != ".", last != "..",
          !last.contains("/"), !last.contains("\0")
        else { throw BridgeError(L("备份路径异常。")) }
        try privateFolder(folder.appendingPathComponent(relative))
      }
      try writePrivate(data, to: folder.appendingPathComponent(name))
    }
    return folder.appendingPathComponent(database)
  }
}
