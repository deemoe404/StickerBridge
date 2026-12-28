import Accessibility
import AppKit
import SwiftUI

/// Standard toolbar and button styles follow macOS directly. Floating
/// notices also need an opaque backing when they cover colorful images.
struct FloatingPanel<S: Shape>: ViewModifier {
  let shape: S
  @Environment(\.accessibilityReduceTransparency) private var reduce
  @Environment(\.colorSchemeContrast) private var contrast
  #if BRIDGE_TESTING
    @EnvironmentObject private var trial: Library
  #endif
  private var solid: Bool {
    #if BRIDGE_TESTING
      return reduce || trial.trialOpaque
    #else
      return reduce
    #endif
  }
  func body(content: Content) -> some View {
    if solid {
      content.background(Color(nsColor: .windowBackgroundColor).opacity(1), in: shape)
        .overlay(
          shape.stroke(Color.primary.opacity(contrast == .increased ? 0.65 : 0.24), lineWidth: 1))
    } else {
      content.glassEffect(.regular, in: shape)
    }
  }
}

struct BridgeDialog: View {
  @EnvironmentObject private var library: Library
  @Environment(\.dismiss) private var dismiss
  let sheet: Dialog
  private var downloadDescription: String {
    let items = library.downloadable
    if items.count == 1, let item = items.first, let target = item.available {
      return "\(item.title) · \(item.format.dimensions) → \(target.dimensions) PNG"
    }
    return L("仅在你确认后查询所选图片。")
  }
  private var header: (String, String) {
    switch sheet {
    case .connect: (L("连接来源"), L("选择聊天应用，或连接 iMessage 贴纸库。"))
    case .download: (L("获取 \(library.downloadable.count) 张商城大图"), downloadDescription)
    case .add:
      (
        library.stickerIssue == nil ? L("连接 iMessage 贴纸库") : L("需要重新连接贴纸库"),
        L("已选 \(library.chosen.count) 张，连接成功后将直接添加。")
      )
    case .export: (L("检查导出位置"), L("已保留所选的 \(library.chosen.count) 张表情。"))
    case .help: (L("贴纸桥使用说明"), L("浏览表情、导出原文件或添加到「信息」。"))
    case .progress: ("", "")
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 14) {
        if [.add, .export, .download].contains(sheet),
          let item = (sheet == .download ? library.downloadable : library.chosen).first
        {
          Thumbnail(asset: item).frame(width: 54, height: 54)
        }
        VStack(alignment: .leading, spacing: 4) {
          Text(header.0).font(.title2.weight(.semibold))
          Text(header.1).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
        }
      }
      switch sheet {
      case .connect:
        ConnectionRows()
        Divider()
        StickerConnectionRow(managing: false)
      case .help: helpBody
      case .export:
        InfoParagraph("folder", L("导出位置不可用"), library.exportIssue ?? L("可以选择其他可写入的文件夹。"))
        Toggle(L("按来源、分类和表情包分文件夹"), isOn: $library.organize)
      case .add: firstAddition
      case .download:
        InfoParagraph(
          "globe", L("向腾讯查询所选大图"),
          L("只向 i.gtimg.cn 发送公开表情编号和尺寸。腾讯可看到请求和 IP 地址。不会上传本地图片、聊天或账号信息。"))
        InfoParagraph(
          "checkmark.circle", L("验证后临时使用"),
          L("只查询免费表情。画面或尺寸不匹配时保留本地版本。请在刷新或退出前导出大图。"))
      case .progress: EmptyView()
      }
      footer
    }
    .padding(22).frame(width: sheet == .help ? 554 : 484)
    .disabled(library.busy)
    .interactiveDismissDisabled(library.busy)
  }

  @ViewBuilder private var firstAddition: some View {
    if library.checkingStickers {
      HStack {
        ProgressView().controlSize(.small)
        Text(L("正在检查贴纸库权限…"))
      }
    } else if let issue = library.stickerIssue {
      InfoParagraph("exclamationmark.triangle", L("连接未完成"), issue.localizedDescription)
    } else {
      InfoParagraph(
        "folder", L("允许访问 Stickers 文件夹"),
        L("点下方按钮，在系统窗口保留当前的 Stickers 文件夹。授权有效时，下次点添加即可直接写入。"))
    }
    HStack {
      CopyLocation(url: StickerFolder.expected)
      if library.stickerIssue == .denied {
        Button(L("打开隐私设置…"), action: library.openPrivacySettings).buttonStyle(.borderless)
      }
    }
    if library.animationCount > 0 {
      Toggle(
        L("保留动画"),
        isOn: Binding(get: { !library.staticFallback }, set: { library.staticFallback = !$0 }))
      if library.staticFallback {
        Text(L("这次只添加动图的静态首帧。")).font(.callout).foregroundStyle(.secondary)
      }
    }
    InfoParagraph(
      "lock.shield", L("每批先加密备份并试写副本"),
      L("自动查重，每批最多 50 张。使用系统非公开接口，贴纸可能通过 iCloud 同步。不会发送消息。"))
  }
  private var helpBody: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        InfoParagraph(
          "sidebar.left", L("连接和恢复"),
          L("在侧边栏点 ＋ 连接常用来源，或把文件夹拖到侧边栏固定。打开时自动回到上次的分类。点齿轮或按 ⌘, 打开设置，断开连接会保留原文件。"))
        InfoParagraph(
          "folder", L("在系统窗口授权"),
          L("QQ 可选择 QQ 文件夹或单个账号的 nt_data/Emoji。按本机收藏缩略图识别收藏，优先读原图，未匹配的原图归入「其他缓存」。要浏览收到的表情，在筛选菜单中开启「读取收到的表情」。本机记录可能与在线清单不同。")
        )
        InfoParagraph(
          "bubble.left.and.bubble.right", L("其他来源"),
          L("微信读取标准图片，可选择已导出的文件夹。WhatsApp 读取 stickers 中的 WebP。Telegram 选择导出目录下的 stickers，跳过 TGS 和视频。"))
        InfoParagraph(
          "cursorarrow.and.square.on.square.dashed", L("批量选择"),
          L("在网格空白处按住鼠标拖动，⇧ 追加，⌘ 反选，Esc 还原。单击缩略图可选一张，⌘ 点选多张，⇧ 连选。直接把缩略图拖到访达可复制文件。按 ⌥⌘I 收起或显示预览，按 ⌘F 搜索。")
        )
        InfoParagraph(
          "square.and.arrow.up", L("导出原文件"),
          L("⌘O 临时打开图片或文件夹，⇧⌘V 粘贴，⌘E 导出。点工具栏导出旁的箭头或进入「设置」的「导出」页，可指定默认位置。导出到其他位置只影响这一次。"))
        InfoParagraph(
          "message", L("添加到 iMessage"),
          L("⇧⌘M 添加选中的贴纸，第一次选择系统定位的 Stickers 文件夹。授权有效时下次直接添加。写入前自动查重、加密备份并在副本试写。可能同步到 iCloud。请到「信息」的 ＋ → 贴纸中查看。")
        )
        InfoParagraph(
          "play.rectangle", L("动图与压缩"),
          L("动图预览遵循系统的自动播放和减弱动态效果设置。默认保留动画，需要有损压缩时再询问。无法通过核对的动图会单独列出。若只需首帧，在「文件」菜单中选择「只添加静态首帧」。"))
        InfoParagraph(
          "lock", L("隐私"),
          L("仅读取指定的来源。手动粘贴时读取剪贴板，主动查询商城大图时向腾讯请求图片。检查更新时会连接 GitHub。备份与 Recovery 密钥需一起妥善保留。"))
      }.padding(.vertical, 4)
    }.frame(height: 390)
  }
  @ViewBuilder private var footer: some View {
    HStack {
      Spacer()
      if sheet == .help || sheet == .connect {
        Button(L("完成")) { dismiss() }.keyboardShortcut(.defaultAction)
      } else {
        Button(L("取消"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        switch sheet {
        case .add:
          Button(L("连接并添加 \(library.chosen.count) 张…")) {
            library.selectStickerFolder(addingSelection: true)
          }.keyboardShortcut(.defaultAction)
            .disabled(library.chosen.isEmpty || library.limits != nil)
        case .export:
          Button(L("仅本次另选位置…")) { library.pickExport() }
          Button(L("重新设置并导出…")) { library.pickExport(.repairAndExport) }
            .keyboardShortcut(.defaultAction)
        case .download:
          Button(L("获取大图")) { library.download() }.keyboardShortcut(.defaultAction)
        default: EmptyView()
        }
      }
    }
  }
}

struct InfoParagraph: View {
  let icon: String, title: String, bodyText: String
  init(_ icon: String, _ title: String, _ text: String) {
    self.icon = icon
    self.title = title
    self.bodyText = text
  }
  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: icon).foregroundStyle(.secondary).font(.title3).frame(width: 23, height: 18)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(bodyText).font(.body).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
  }
}

/// One native sheet owns long-running operations and exceptional decisions.
/// No second confirmation is displayed for a normal authorized addition.
struct OperationProgress: View {
  @EnvironmentObject var library: Library
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if let prompt = library.compressionPrompt {
        Text(L("这批动图需要压缩")).font(.title3.weight(.semibold))
        Text(prompt).fixedSize(horizontal: false, vertical: true)
        HStack {
          Button(L("停止添加"), role: .cancel) { library.cancel() }.keyboardShortcut(.cancelAction)
          Spacer()
          Button(L("跳过需压缩的动图")) { library.answerCompression(false) }
          Button(L("压缩并添加")) { library.answerCompression(true) }
        }
      } else if let op = library.operation {
        HStack {
          Text(op.title).font(.headline)
          Spacer()
          if op.total > 0 {
            Text("\(min(op.current, op.total)) / \(op.total)").monospacedDigit()
              .foregroundStyle(.secondary)
          }
        }
        ProgressView(
          value: op.total > 0 ? Double(min(op.current, op.total)) : nil,
          total: Double(max(1, op.total))
        )
        .progressViewStyle(.linear).accessibilityLabel(op.title)
        if op.canCancel {
          HStack {
            Spacer()
            Button(L("停止"), role: .cancel) { library.cancel() }.keyboardShortcut(.cancelAction)
          }
        }
      } else {
        Text(L("正在检查贴纸库权限…")).font(.headline)
        ProgressView().progressViewStyle(.linear)
      }
    }
    .frame(width: 376).padding(22)
    .interactiveDismissDisabled()
  }
}

struct StatusBanner: View {
  @EnvironmentObject var library: Library
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
  @Environment(\.appearsActive) private var active
  @State private var hovering = false
  @FocusState private var focused: Action?
  private enum Action { case view, close }
  let result: Notice

  static func canDismiss(
    active: Bool, hovering: Bool, focused: Bool, voiceOver: Bool, switchControl: Bool
  ) -> Bool {
    active && !hovering && !focused && !voiceOver && !switchControl
  }
  private var countdown: UUID? {
    Self.canDismiss(
      active: active, hovering: hovering, focused: focused != nil,
      voiceOver: voiceOver, switchControl: switchControl) ? result.id : nil
  }
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
        .accessibilityHidden(true)
      Text(result.title).font(.body).lineLimit(2).help(result.body)
      if let folder = result.folder {
        Button(L("查看")) { library.revealExport(folder) }.buttonStyle(.borderless)
          .focused($focused, equals: .view)
          .accessibilityLabel(L("在访达中显示导出位置"))
          .help(L("在访达中显示导出位置"))
      }
      Button {
        library.banner = nil
      } label: {
        Image(systemName: "xmark").font(.callout).frame(width: 20, height: 20)
          .contentShape(Rectangle())
      }
      .buttonStyle(.borderless).accessibilityLabel(L("关闭提示")).help(L("关闭提示"))
      .focused($focused, equals: .close)
    }.padding(.horizontal, 16).padding(.vertical, 12)
      .modifier(FloatingPanel(shape: Capsule()))
      .onHover { hovering = $0 }
      .task(id: result.id) {
        if voiceOver { AccessibilityNotification.Announcement(result.title).post() }
      }
      .task(id: countdown) {
        guard let id = countdown else { return }
        do { try await Task.sleep(for: .seconds(4)) } catch { return }
        if !Task.isCancelled && library.banner?.id == id { library.banner = nil }
      }
      .padding(.horizontal, 20).padding(.bottom, 46)
  }
}
