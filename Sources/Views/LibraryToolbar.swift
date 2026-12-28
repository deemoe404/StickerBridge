import AppKit
import SwiftUI

/// Standard window toolbar items participate in AppKit overflow, customization,
/// reduced transparency, and the window's active/inactive appearance.
struct LibraryToolbar: CustomizableToolbarContent {
  @ObservedObject var library: Library

  var body: some CustomizableToolbarContent {
    ToolbarItem(id: "refresh", placement: .primaryAction) {
      Button("刷新来源", systemImage: "arrow.clockwise") { library.refresh() }
        .disabled(library.reading)
        .help("重新读取来源  ⌘R")
    }
    ToolbarItem(id: "preview", placement: .primaryAction) {
      Button(library.showInspector ? "隐藏预览" : "显示预览", systemImage: "sidebar.right") {
        library.toggleInspector()
      }
      .help(library.showInspector ? "隐藏预览  ⌥⌘I" : "显示预览  ⌥⌘I")
    }
    ToolbarItem(id: "reveal", placement: .primaryAction) {
      Button("在访达中显示源文件", systemImage: "folder") { library.revealSelection() }
        .disabled(library.chosen.isEmpty).help("在访达中显示源文件")
    }.defaultCustomization(.hidden)
    ToolbarItem(id: "download", placement: .primaryAction) {
      Button("获取商城大图…", systemImage: "arrow.down.circle") { library.show(.download) }
        .disabled(library.downloadable.isEmpty).help("获取商城大图…")
    }.defaultCustomization(.hidden)
    ToolbarSpacer(.fixed, placement: .primaryAction)
    ToolbarItem(id: "export", placement: .primaryAction) {
      Menu {
        ExportOptions(library: library)
      } label: {
        Label(library.outputName == nil ? "导出…" : "导出", systemImage: "square.and.arrow.up")
      } primaryAction: {
        library.show(.export)
      }
      .labelStyle(.titleAndIcon)
      .accessibilityLabel(library.exportLabel)
      .help(library.exportLabel + "  ⌘E")
      .disabled(library.chosen.isEmpty)
    }
    ToolbarSpacer(.fixed, placement: .primaryAction)
    ToolbarItem(id: "add", placement: .primaryAction) {
      Button {
        library.show(.add)
      } label: {
        // Counts belong in the status bar, inspector and accessibility label.
        // A growing title forces this primary action into overflow in narrow windows.
        Text(library.stickerKnown ? "添加到 iMessage" : "添加到 iMessage…")
          .fixedSize().padding(.horizontal, 6)
      }
      .buttonStyle(.borderedProminent)
      .accessibilityLabel(library.addLabel)
      .help(library.limits ?? library.addLabel + "  ⇧⌘M")
      .disabled(library.chosen.isEmpty || library.limits != nil)
      .contextMenu {
        if library.animationCount > 0 {
          Button(library.staticLabel) { library.requestAdd(animate: false) }
        }
        SettingsLink { Text("设置…") }
      }
    }
  }
}

struct FilterChoices: View {
  @ObservedObject var library: Library
  var body: some View {
    Section("排序方式") {
      Picker("排序方式", selection: $library.byName) {
        Text("来源顺序").tag(false)
        Text("按名称").tag(true)
      }.pickerStyle(.inline).labelsHidden()
    }
    Section {
      Toggle("隐藏缩略图和聊天缓存", isOn: $library.hidePreviews)
      Button("清除筛选") { library.reset() }.disabled(!library.hasFilter)
    }
    if library.origin == .app(.qq) {
      Section("QQ") { ReceivedToggle().environmentObject(library) }
    }
  }
}

struct ExportOptions: View {
  @ObservedObject var library: Library
  var body: some View {
    if library.outputName != nil {
      Button("导出到其他位置…") { library.pickExport() }.disabled(library.chosen.isEmpty)
    }
    Button(library.outputName == nil ? "设置默认导出位置…" : "更换默认导出位置…") {
      library.pickExport(.menu)
    }
    if library.outputName != nil { Button("清除默认导出位置") { library.resetOutput() } }
    Divider()
    Toggle("按来源、分类和表情包分文件夹", isOn: $library.organize)
  }
}

extension Library {
  var staticLabel: String { stickerKnown ? "只添加静态首帧" : "只添加静态首帧…" }
  func revealSelection() {
    guard !busy, !chosen.isEmpty else { return }
    NSWorkspace.shared.activateFileViewerSelecting(chosen.map { $0.originalURL ?? $0.url })
  }
  func toggleInspector() {
    guard !busy else { return }
    showInspector.toggle()
  }
  func zoom(by amount: Double) {
    tileWidth = min(172, max(90, tileWidth + amount))
  }
}
