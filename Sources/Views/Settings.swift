import AppKit
import SwiftUI

struct BridgeSettings: View {
  @EnvironmentObject private var library: Library
  @ObservedObject var updates: Updates
  @State private var showingHelp = false

  var body: some View {
    TabView(selection: $library.settingsPane) {
      Tab(L("来源"), systemImage: "sidebar.left", value: SettingsPane.sources) {
        sourceOptions
      }
      Tab(L("导出"), systemImage: "square.and.arrow.up", value: SettingsPane.export) {
        exportOptions
      }
      Tab("iMessage", systemImage: "message", value: SettingsPane.stickers) {
        stickerOptions
      }
      Tab(L("通用"), systemImage: "gearshape", value: SettingsPane.general) {
        UpdateSettings(updates: updates)
      }
    }
    .formStyle(.grouped)
    .padding(.bottom, 42)
    .overlay(alignment: .bottomLeading) {
      HStack {
        HelpLink { showingHelp = true }.help(L("贴纸桥使用说明"))
        Spacer()
      }.padding(.horizontal, 18).padding(.bottom, 14)
    }
    .frame(width: 532, height: paneHeight)
    .disabled(library.busy || library.dialog != nil)
    .sheet(isPresented: $showingHelp) {
      BridgeDialog(sheet: .help).environmentObject(library)
    }
    #if BRIDGE_TESTING
      .background(TestWindowReader { [weak library] in library?.trialSettingsWindow = $0 })
    #endif
  }
  private var paneHeight: CGFloat {
    switch library.settingsPane {
    case .sources: library.pins.isEmpty ? 480 : 548
    case .general: 400
    case .export: 228
    case .stickers: library.stickerIssue == nil ? 404 : 466
    }
  }

  private var sourceOptions: some View {
    Form {
      Section {
        ConnectionRows(managing: true)
        if library.connectedSources.contains(.qq) {
          ReceivedToggle()
        }
      } header: {
        Text(L("聊天应用"))
      } footer: {
        Text(L("只读取已连接的文件夹。断开连接会保留原文件。"))
      }
      Section(L("固定文件夹")) {
        ForEach(library.pins) { pin in
          HStack {
            Label(pin.name, systemImage: "folder").lineLimit(1).truncationMode(.middle).help(
              pin.name)
            Spacer()
            Menu(L("管理")) {
              Button(L("重新连接…")) { library.reconnect(pin.origin) }
              Button(L("取消固定")) { library.forget(pin.origin) }
            }.fixedSize().accessibilityLabel(L("管理 \(pin.name)"))
          }
        }
        Button(L("固定文件夹…")) { library.choosePin() }
      }
      if library.collections[.temporary] != nil {
        Section(L("本次打开")) {
          LabeledContent(L("本地图片")) {
            Button(L("清空")) { library.forget(.temporary) }
          }
        }
      }
    }
  }

  private var exportOptions: some View {
    Form {
      Section {
        LabeledContent(L("默认位置")) {
          Text(library.outputName ?? L("每次选择文件夹")).lineLimit(1).truncationMode(.middle)
            .foregroundStyle(.secondary)
          Button(library.outputName == nil ? L("设置…") : L("更换…")) { library.pickExport(.settings) }
          if library.outputName != nil { Button(L("清除")) { library.resetOutput() } }
        }
        Toggle(L("按来源、分类和表情包分文件夹"), isOn: $library.organize)
      } header: {
        Text(L("导出文件"))
      } footer: {
        if let issue = library.exportIssue {
          Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.primary)
        } else if library.sessionOnly.contains(.output) {
          Text(L("位置仅本次可用，下次导出时将重新选择。"))
        } else {
          Text(L("保留原格式和动图，同名文件自动加序号。使用“导出到其他位置”可单独更改本次的保存位置。"))
        }
      }
    }
  }

  private var stickerOptions: some View {
    Form {
      Section {
        StickerConnectionRow(managing: true)
        LabeledContent(L("兼容性自检")) {
          if library.writerSupported {
            Label(L("静态图和 GIF 已在临时库通过"), systemImage: "checkmark.circle")
          } else if library.writerState == .failed {
            Button(L("重试自检")) { library.checkWriter() }
          } else if library.writerState == .unavailable {
            Text(L("不可用"))
          } else {
            ProgressView().controlSize(.small)
          }
        }
      } header: {
        Text(L("贴纸库"))
      } footer: {
        Text(L("添加使用系统非公开接口，贴纸可能通过 iCloud 同步。断开连接会保留已添加的贴纸。"))
      }
      Section {
        LabeledContent(L("加密备份")) {
          let folder = ProtocolInfo.appSupport.appendingPathComponent("Backups")
          Button(L("在访达中查看")) { NSWorkspace.shared.open(folder) }
            .disabled(!FileManager.default.fileExists(atPath: folder.path))
        }
      } header: {
        Text(L("本机备份"))
      } footer: {
        Text(L("添加前自动备份到 StickerBridge/Backups。恢复时还需要 Recovery 文件夹中的密钥，请一并保留。"))
      }
    }
  }
}

#if BRIDGE_TESTING
  private struct TestWindowReader: NSViewRepresentable {
    let find: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
      DispatchQueue.main.async {
        if let window = view.window { find(window) }
      }
    }
  }
#endif
