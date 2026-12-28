import Darwin
import Foundation

/// Keep the panel's original URL alive through every child process in this session.
/// Releasing this object balances only the access that this app actually started.
final class StickerFolderAccess: Sendable {
  let url: URL
  private let scoped: Bool
  init(_ url: URL) {
    self.url = url
    scoped = url.startAccessingSecurityScopedResource()
  }
  deinit { if scoped { url.stopAccessingSecurityScopedResource() } }

  func check(executable: URL = WriterClient.helper) throws {
    let db = try StickerFolder.validate(url, against: StickerFolder.expected)
    // Make the first read in the foreground app after explicit user intent.
    // The helper must then independently open the database and verify its schema.
    do { try FileHandle(forReadingFrom: db).close() } catch {
      throw StickerFolderIssue.classify(error)
    }
    try WriterClient.checkAccess(StickerFolder.transfer(url), executable: executable)
  }
}

enum WriterClient {
  static var helper: URL {
    #if BRIDGE_TESTING
      Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/TrialWriter")
    #else
      Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/StickerWriter")
    #endif
  }
  static var canProbe: Bool {
    ProtocolInfo.writerCandidate
      && FileManager.default.isExecutableFile(atPath: helper.path)
  }
  // Run outside the main process: dyld or an incompatible private ABI may
  // terminate the helper before it can return a structured error.
  static func probe(executable: URL = helper, timeout: TimeInterval = 15) -> Bool {
    guard ProtocolInfo.writerCandidate,
      let report = try? invoke(Data(), arguments: ["--probe"], executable: executable,
                              checking: true, timeout: timeout)
    else { return false }
    return report.probePassed && report.error == nil && !report.accessChecked
      && report.folderIssue == nil && report.backup == nil && !report.didStartLive
      && report.ids.isEmpty && report.added == 0 && report.duplicates == 0
  }

  #if BRIDGE_TESTING
    static func createFixture(executable: URL = helper) throws {
      let report = try invoke(
        Data(), arguments: ["--init-trial", StickerFolder.fixtureID.uuidString],
        executable: executable, checking: true)
      if let message = report.error { throw BridgeError(message) }
    }
  #endif

  static func checkAccess(_ bookmark: Data, executable: URL = helper) throws {
    var arguments = ["--check-access"]
    #if BRIDGE_TESTING
      arguments.append(StickerFolder.fixtureID.uuidString)
    #endif
    let result = try invoke(bookmark, arguments: arguments, executable: executable, checking: true)
    if let issue = result.folderIssue { throw issue }
    guard !result.probePassed, result.error == nil, result.accessChecked, !result.didStartLive, result.ids.isEmpty,
      result.backup == nil, result.added == 0, result.duplicates == 0
    else { throw StickerFolderIssue.unavailable }
  }

  static func submit(
    _ batch: BridgeBatch, access: StickerFolderAccess? = nil, executable: URL = helper
  )
    throws -> BridgeReport
  {
    // The renderer has checked every frame. The receiving process repeats
    // full verification before opening any store.
    try batch.checkLimits()
    var request = batch
    request.libraryBookmark = nil
    if let access { request.libraryBookmark = try StickerFolder.transfer(access.url) }
    #if BRIDGE_TESTING
      let arguments =
        access == nil ? ["--trial"] : ["--trial-selected", StickerFolder.fixtureID.uuidString]
    #else
      guard request.libraryBookmark != nil else { throw StickerFolderIssue.stale }
      let arguments = ["--add-confirmed"]
    #endif
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    let result = try invoke(
      encoder.encode(request), arguments: arguments, executable: executable,
      checking: false)
    guard !result.probePassed, !result.accessChecked,
      result.error != nil
        || (result.added + result.duplicates == batch.items.count
          && result.added == result.ids.count)
    else { throw BridgeError(incomplete) }
    return result
  }

  private static let incomplete = L("系统贴纸服务未返回完整结果。请先在「信息」中检查是否已添加，备份位于「设置」的 iMessage 页。")
  private static func invoke(_ request: Data, arguments: [String], executable: URL, checking: Bool,
                             timeout: TimeInterval? = nil)
    throws -> BridgeReport
  {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    // The command-line helper has its own defaults domain. Honor the main
    // app's per-app language even if it differs from the system language.
    if let language = Bundle.main.preferredLocalizations.first {
      var environment = ProcessInfo.processInfo.environment
      environment["STICKERBRIDGE_LANGUAGE"] = language
      process.environment = environment
    }
    let input = Pipe()
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    signal(SIGPIPE, SIG_IGN)
    try process.run()
    // Only the disposable, empty-store probe has a deadline. Never kill a
    // process that could be modifying the user's library.
    if let timeout {
      DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak process] in
        if let process, process.isRunning { process.terminate() }
      }
    }
    // An early rejection can close the input before the whole payload is consumed.
    try? input.fileHandleForWriting.write(contentsOf: request)
    try? input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard let result = try? JSONDecoder().decode(BridgeReport.self, from: data),
      process.terminationReason == .exit,
      result.error != nil || process.terminationStatus == 0
    else {
      if checking { throw StickerFolderIssue.unavailable }
      throw BridgeError(incomplete)
    }
    return result
  }
}
