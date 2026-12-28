import AppKit
import SwiftUI

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  weak var library: Library?
  var pending: [URL] = []
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    if let library { library.accept(urls) } else { pending.append(contentsOf: urls) }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if let op = library?.operation, op.canCancel { library?.cancel() }
    guard library?.operation != nil || FileDrag.pending else { return .terminateNow }
    Task { [weak self] in
      // Never interrupt a helper commit or delete a temporary original before
      // Finder has finished consuming the file promises.
      while self?.library?.operation != nil || FileDrag.pending {
        if self?.library?.operation?.canCancel == true { self?.library?.cancel() }
        try? await Task.sleep(for: .milliseconds(100))
      }
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
  func applicationWillTerminate(_ notification: Notification) { library?.close() }
}

@main struct StickerBridgeApp: App {
  @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var delegate
  @StateObject private var library = Library()
  @StateObject private var updates = Updates()
  var body: some Scene {
    Window(L("贴纸桥"), id: "library") {
      MainWindow().environmentObject(library)
        .frame(minWidth: 820, minHeight: library.setup ? 610 : 530)
        .focusedSceneObject(library)
        .onAppear {
          delegate.library = library
          library.checkWriter()
          #if BRIDGE_TESTING
            GalleryRun.start(library)
          #else
            library.start(open: delegate.pending)
          #endif
          delegate.pending.removeAll()
        }
    }
    .defaultSize(width: 1180, height: 755)
    .windowResizability(.contentMinSize)
    .commands {
      SidebarCommands()
      BridgeCommands(library: library, updates: updates)
    }
    Settings {
      BridgeSettings(updates: updates).environmentObject(library)
    }
  }
}

struct BridgeCommands: Commands {
  @ObservedObject var library: Library
  @ObservedObject var updates: Updates
  @FocusedObject private var activeLibrary: Library?
  var blocked: Bool {
    activeLibrary == nil || library.busy || library.dialog != nil || library.notice != nil
  }
  var browsing: Bool { !blocked && !library.setup && !library.all.isEmpty }
  var selection: Bool { browsing && !library.chosen.isEmpty }
  var body: some Commands {
    CommandGroup(after: .appInfo) {
      Button(L("检查更新…")) { updates.check() }
        .disabled(!updates.available || library.busy || FileDrag.pending)
    }
    CommandGroup(replacing: .newItem) {
      Button(L("打开本地图片…")) { library.openLocal() }.keyboardShortcut("o").disabled(blocked)
      Button(L("固定文件夹…")) { library.choosePin() }.disabled(blocked)
      Button(L("连接来源…")) { library.show(.connect) }.disabled(blocked)
      Button(L("从剪贴板粘贴图片")) { library.pasteImage() }
        .keyboardShortcut("v", modifiers: [.command, .shift]).disabled(blocked)
      Divider()
      Button(library.exportLabel) { library.show(.export) }.keyboardShortcut("e")
        .disabled(!selection)
      Menu(L("导出选项")) { ExportOptions(library: library) }.disabled(!browsing)
      Button(L("在访达中显示上次导出位置")) {
        if let url = library.lastExport { library.revealExport(url) }
      }.disabled(blocked || library.lastExport == nil)
      Button(library.addLabel) { library.show(.add) }
        .keyboardShortcut("m", modifiers: [.shift, .command])
        .disabled(!selection || library.limits != nil)
      Button(library.staticLabel) { library.requestAdd(animate: false) }
        .disabled(!selection || library.animationCount == 0 || library.limits != nil)
      Divider()
      Button(L("获取商城大图…")) { library.show(.download) }
        .disabled(!selection || library.downloadable.isEmpty)
      Button(L("在访达中显示源文件")) { library.revealSelection() }.disabled(!selection)
    }
    CommandGroup(after: .sidebar) {
      Button(library.showInspector ? L("隐藏预览") : L("显示预览")) { library.toggleInspector() }
        .keyboardShortcut("i", modifiers: [.command, .option]).disabled(!browsing)
      Divider()
      Button(L("放大缩略图")) { library.zoom(by: 12) }.keyboardShortcut("+")
        .disabled(!browsing || library.tileWidth >= 172)
      Button(L("缩小缩略图")) { library.zoom(by: -12) }.keyboardShortcut("-")
        .disabled(!browsing || library.tileWidth <= 90)
      Button(L("还原缩略图大小")) { library.tileWidth = 128 }.keyboardShortcut("0")
        .disabled(!browsing)
      Divider()
      Button(L("刷新来源")) { library.refresh() }.keyboardShortcut("r")
        .disabled(blocked || library.origin == nil || library.setup || library.reading)
    }
    CommandGroup(replacing: .help) {
      Button(L("贴纸桥使用说明")) { library.show(.help) }.disabled(blocked)
    }
    CommandMenu(L("表情")) {
      Button(L("全选表情")) { library.selectAll() }.keyboardShortcut("a", modifiers: [.command, .shift])
        .disabled(library.visible.isEmpty || !browsing)
      Button(L("取消选择")) { library.deselect() }.keyboardShortcut("d").disabled(!selection)
      Divider()
      Button(L("搜索表情…")) { library.requestSearch &+= 1 }.keyboardShortcut("f").disabled(!browsing)
      Menu(L("类型")) {
        Picker(L("类型"), selection: $library.media) {
          ForEach(MediaFilter.allCases) { Text($0.title).tag($0) }
        }.pickerStyle(.inline).labelsHidden()
      }.disabled(!browsing)
      Menu(L("筛选和排序")) { FilterChoices(library: library) }.disabled(!browsing)
    }
  }
}

struct MainWindow: View {
  @EnvironmentObject var library: Library
  @State private var hovering = false
  @State private var columns: NavigationSplitViewVisibility = .all
  @State private var progressVisible = false
  #if BRIDGE_TESTING
    @Environment(\.openSettings) private var openSettings
  #endif

  var body: some View {
    Group {
      if library.setup {
        SetupView().navigationTitle(L("选择来源"))
          .overlay { if hovering { DropCue(pin: false) } }
          .dropDestination(for: URL.self, action: openTemporary, isTargeted: track)
      } else {
        NavigationSplitView(columnVisibility: $columns) {
          Sidebar().navigationSplitViewColumnWidth(min: 196, ideal: 216, max: 270)
        } detail: {
          Group {
            if library.all.isEmpty { Welcome() } else { Browser() }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .navigationTitle(library.title)
          .navigationSubtitle(library.subtitle)
          .overlay { if hovering { DropCue(pin: false) } }
          .dropDestination(for: URL.self, action: openTemporary, isTargeted: track)
          .overlay(alignment: .bottom) {
            if let result = library.banner { StatusBanner(result: result) }
          }
        }
      }
    }
    .disabled(library.busy)
    #if BRIDGE_TESTING
      .onChange(of: library.trialOpenSettings) { _, _ in openSettings() }
      .overlay(alignment: .trailing) {
        if let view = library.trialTarget {
          DropHarness(view: view).frame(width: 230, height: 220).padding(.trailing, 20)
        }
      }
    #endif
    .task(id: processing) {
      guard processing else {
        progressVisible = false
        return
      }
      // Keep a fast export or a quick permission check from flashing a sheet.
      try? await Task.sleep(for: .milliseconds(400))
      if !Task.isCancelled && processing { progressVisible = true }
    }
    .sheet(item: presentedDialog) { sheet in
      Group {
        if sheet == .progress { OperationProgress() } else { BridgeDialog(sheet: sheet) }
      }
      .environmentObject(library)
      .alert(item: notice(inSheet: true), content: alert)
    }
    .alert(item: notice(inSheet: false), content: alert)
  }

  private var processing: Bool {
    library.operation != nil
      || (library.stickerCheck == .addition && library.dialog == nil)
  }
  private var presentedDialog: Binding<Dialog?> {
    Binding(
      get: {
        library.dialog
          ?? (processing && (progressVisible || library.compressionPrompt != nil)
            ? .progress : nil)
      },
      set: { newValue in
        if !processing { library.dialog = newValue }
      })
  }

  private func track(_ value: Bool) { hovering = value && !FileDrag.isLocalDrag }
  private func openTemporary(_ urls: [URL], _ location: CGPoint) -> Bool {
    guard !library.busy, !FileDrag.isLocalDrag, urls.contains(where: \.isFileURL) else {
      return false
    }
    library.accept(urls)
    return true
  }
  private func notice(inSheet: Bool) -> Binding<Notice?> {
    Binding(
      get: { (library.dialog != nil) == inSheet ? library.notice : nil },
      set: { if (library.dialog != nil) == inSheet { library.notice = $0 } })
  }
  private func alert(_ n: Notice) -> Alert {
    if let folder = n.folder {
      return Alert(
        title: Text(n.title), message: Text(n.body),
        primaryButton: .default(Text(L("在访达中显示"))) { NSWorkspace.shared.open(folder) },
        secondaryButton: .cancel(Text(L("完成"))))
    }
    return Alert(title: Text(n.title), message: Text(n.body), dismissButton: .default(Text(L("好"))))
  }
}
