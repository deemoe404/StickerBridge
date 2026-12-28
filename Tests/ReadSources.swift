import Foundation

@main struct ReadSources {
  static func main() throws {
    for source in [Source.qq, .whatsapp, .wechat] {
      let start = Date()
      let scan = try ScannerService().scan(source, roots: [source.folder!])
      for (k, v) in Dictionary(grouping: scan.assets, by: \.category).sorted(by: { $0.key < $1.key }
      ) {
        print(
          source.title, k, v.count, "动图", v.filter(\.format.animated).count, "预览",
          v.filter { $0.quality.isPreview }.count, "可选大图", v.filter { $0.available != nil }.count,
          "包", Set(v.map(\.pack)).count)
      }
      print(
        "总计", scan.assets.count, "跳过", scan.skipped, "耗时",
        String(format: "%.2fs", -start.timeIntervalSinceNow))
      if let a = scan.assets.first(where: {
        $0.url.lastPathComponent.hasPrefix("c9495ad7600f0367a9f0868bd680282f")
      }) {
        print("目标", a.pack, a.title, a.format.dimensions, a.quality.title)
      }
    }
  }
}
