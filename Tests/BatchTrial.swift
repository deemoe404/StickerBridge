import Foundation

@main struct BatchTrial {
  static func main() async throws {
    let root = Source.qq.folder!
    let store = try ScannerService().scan(.qq, roots: [root])
    let rows = Array(store.assets.filter { $0.category == ScannerService.market }.prefix(56))
    precondition(rows.count == 56)
    let executable = URL(fileURLWithPath: "work/mac/native/TrialWriter")
    var removed = rows[0]
    removed.id = "gone"
    removed.url = URL(fileURLWithPath: "work/this-image-no-longer-exists-test.png")
    let result = await BatchImport.start(
      rows + [removed, rows[0]], animate: true,
      report: { if case .committing(let index, let count) = $0 { print("Batch", index, count) } },
      submit: { batch in
        let r = try WriterClient.submit(batch, executable: executable)
        return r
      })
    print(
      "Added", result.added, "duplicates", result.duplicates, "rejected", result.rejected.count,
      "backup", result.hasBackup, "error", result.stopped ?? "none")
    guard result.added + result.duplicates == 57, result.batches == 2, result.duplicates >= 1,
      result.rejected.count == 1, result.stopped == nil, result.hasBackup
    else { exit(1) }
  }
}
