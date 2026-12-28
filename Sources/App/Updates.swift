import AppKit
import Sparkle
import SwiftUI

@MainActor final class Updates: ObservableObject {
  @Published private(set) var canCheck = false
  @Published private(set) var checks = false
  @Published private(set) var downloads = false
  @Published private var locatingFeed = false
  private let controller: SPUStandardUpdaterController
  private var updater: SPUUpdater { controller.updater }

  init() {
    controller = SPUStandardUpdaterController(
      startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    #if BRIDGE_TESTING
      // UI tests must never contact GitHub or replace the trial bundle.
      canCheck = true
      checks = true
    #else
      controller.startUpdater()
      updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
      updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checks)
      updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$downloads)
    #endif
  }

  var available: Bool { canCheck && !locatingFeed }
  func setChecks(_ value: Bool) {
    #if BRIDGE_TESTING
      checks = value
    #else
      updater.automaticallyChecksForUpdates = value
    #endif
  }

  func setDownloads(_ value: Bool) {
    guard checks else { return }
    #if BRIDGE_TESTING
      downloads = value
    #else
      updater.automaticallyDownloadsUpdates = value
    #endif
  }

  func check() {
    #if !BRIDGE_TESTING
      guard available, let url = updater.feedURL else { return }
      locatingFeed = true
      Task {
        defer { locatingFeed = false }
        // Pre-Sparkle releases don't have an appcast. A missing asset does
        // not mean the installed version is up to date. Leave every other
        // response (including network errors) to Sparkle's normal UI.
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let response = try? await session.data(for: request).1 as? HTTPURLResponse
        guard response?.statusCode != 404 else {
          let alert = NSAlert()
          alert.messageText = L("更新清单尚未发布")
          alert.informativeText = L("GitHub 最新正式版暂时没有更新清单。请稍后再试，或在设置中查看发布记录。")
          alert.addButton(withTitle: L("好"))
          alert.runModal()
          return
        }
        if updater.canCheckForUpdates { updater.checkForUpdates() }
      }
    #endif
  }
}

struct UpdateSettings: View {
  @ObservedObject var updates: Updates
  private var version: String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "–"
    let build = info?["CFBundleVersion"] as? String ?? "–"
    return "\(version) (\(build))"
  }

  var body: some View {
    Form {
      Section {
        LabeledContent(L("当前版本")) {
          Text(version).foregroundStyle(.secondary)
          Button(L("检查更新…")) { updates.check() }.disabled(!updates.available)
        }
        Toggle(L("自动检查更新"), isOn: Binding(get: { updates.checks }, set: updates.setChecks))
        Toggle(L("自动下载并在退出时安装"), isOn: Binding(
          get: { updates.checks && updates.downloads }, set: updates.setDownloads))
          .disabled(!updates.checks)
      } header: {
        Text(L("软件更新"))
      } footer: {
        VStack(alignment: .leading, spacing: 5) {
          Text(L("每天从 GitHub 检查一次正式版，安装前验证签名。检查更新不会上传贴纸。"))
          Link(L("在 GitHub 查看发布记录"), destination: URL(string: "https://github.com/deemoe404/StickerBridge/releases")!)
        }
      }
      Section {
        LabeledContent(L("语言")) {
          Text(verbatim: Bundle.main.preferredLocalizations.first == "en" ? "English" : "简体中文")
        }
      } footer: {
        Text(L("可在「系统设置 → 通用 → 语言与地区 → 应用程序」中单独为贴纸桥选择语言。"))
      }
    }
  }
}
