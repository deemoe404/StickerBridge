import Foundation

@main struct FetchPublic {
  static func main() async {
    do {
      let url = URL(fileURLWithPath: "outputs/电脑前流泪.png")
      let out = URL(fileURLWithPath: "work/public-sample")
      try FileManager.default.createDirectory(
        at: out, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let source = Asset.read(
        url, .qq, ScannerService.market, pack: "迪莫的日常", title: "上班", quality: .thumbnail,
        publicVersion: PublicVersion(
          resourceID: "c9495ad7600f0367a9f0868bd680282f", width: 300, height: 300))!
      let file = try await PublicImageService.larger(source, in: out)
      print(file.format.dimensions, file.bytes, file.format.ext, file.url.lastPathComponent)
    } catch {
      print(error)
      exit(1)
    }
  }
}
