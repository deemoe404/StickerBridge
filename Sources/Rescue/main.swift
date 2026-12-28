import Foundation

/// Offline restore utility. It deliberately has no API to replace an active library.
umask(0o077)
do {
  let args = CommandLine.arguments
  guard args.count == 3, args[1] == "--extract-copy" else {
    throw BridgeError("用法 StickerRescue --extract-copy 一份.sbb2")
  }
  let archive = URL(fileURLWithPath: args[2]).standardizedFileURL
  guard archive.pathExtension == "sbb2" else { throw BridgeError("仅支持本应用 1.0 创建的 .sbb2 格式。") }
  let out = ProtocolInfo.appSupport.appendingPathComponent("Recovered").appendingPathComponent(
    UUID().uuidString)
  let recovered = try Recovery.unpack(archive, base: ProtocolInfo.appSupport, into: out)
  let verified = try ReadStore(recovered).inspect()
  print("备份解密并通过完整性检查，个人贴纸 \(verified.users) 张，最近项目 \(verified.recent) 张。")
  print("以下目录含明文副本，请妥善保管。现用库没有改动。")
  print(out.path)
} catch {
  FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
  exit(1)
}
