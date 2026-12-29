import AppKit
import SwiftUI

struct CopyLocation: View {
  let url: URL
  @State private var copied = false
  var body: some View {
    Button {
      let board = NSPasteboard.general
      board.clearContents()
      copied = board.setString(url.path, forType: .string)
    } label: {
      Label(copied ? L("已复制，按 ⇧⌘G 前往") : L("复制文件夹路径"), systemImage: copied ? "checkmark" : "doc.on.doc")
    }
    .buttonStyle(.borderless).font(.callout)
    .help(L("若打开了其他位置，在选择器按 ⇧⌘G 并粘贴路径。\n") + url.path)
    .task(id: copied) {
      guard copied else { return }
      try? await Task.sleep(for: .seconds(4))
      if !Task.isCancelled { copied = false }
    }
  }
}

extension Source {
  var brief: String {
    switch self {
    case .qq: L("我的收藏、商城和系统表情")
    case .wechat: L("系统表情和本地图片")
    case .whatsapp: L("本地 WebP 贴纸包")
    case .telegram: L("Telegram Desktop 导出的贴纸")
    case .files: L("临时浏览图片或文件夹")
    }
  }
}

struct SetupView: View {
  @EnvironmentObject var library: Library
  private var hasConnections: Bool {
    library.connectedSources.contains { library.access.known(.origin(.app($0))) }
      || library.stickerKnown
  }
  var body: some View {
    VStack(spacing: 16) {
      VStack(spacing: 5) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable().frame(width: 76, height: 76).accessibilityHidden(true)
        Text(L("从哪里打开表情？")).font(.largeTitle.bold())
        Text(L("连接一次，以后直接浏览。也可以先打开本地图片。"))
          .foregroundStyle(.secondary)
      }
      VStack(spacing: 10) {
        ConnectionRows()
        Divider()
        StickerConnectionRow(managing: false)
      }
      Divider()
      HStack(spacing: 10) {
        HelpLink { library.show(.help) }.help(L("贴贴使用说明"))
        Button(L("打开本地图片…"), action: library.openLocal)
        Spacer()
        Button(hasConnections ? L("开始浏览") : L("暂时跳过")) { library.finishSetup() }
          .keyboardShortcut(.defaultAction)
      }
    }
    .frame(width: 474)
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct ConnectionRows: View {
  @EnvironmentObject var library: Library
  var managing = false
  var body: some View {
    if managing {
      ForEach(Library.appSources) { source in
        ConnectionRow(source: source, managing: true)
      }
    } else {
      VStack(alignment: .leading, spacing: 0) {
        Text(L("只读访问所选文件夹")).font(.subheadline).foregroundStyle(.secondary)
          .padding(.bottom, 5)
        ForEach(Library.appSources) { source in
          ConnectionRow(source: source, managing: false)
          if source != Library.appSources.last { Divider().padding(.leading, 36) }
        }
      }
    }
  }
}

struct ConnectionRow: View {
  @EnvironmentObject var library: Library
  let source: Source
  var managing: Bool
  private var o: Origin { .app(source) }
  private var problem: ReadIssue? { library.issues[o] }
  private var valid: Bool { library.access.known(.origin(o)) || library.collections[o] != nil }
  private var detail: String {
    if let issue = problem {
      return issue.kind == .missing ? L("文件夹暂时不可用") : L("请选择 \(source.grantFolderName) 文件夹")
    }
    if library.loading[o] != nil { return L("正在读取表情…") }
    if library.sessionOnly.contains(.origin(o)) { return L("仅本次可用，下次需要重新选择") }
    if let count = library.collections[o]?.assets.count { return L("已连接 · \(count.formatted()) 张") }
    if valid { return L("已连接，浏览时读取") }
    return source.brief
  }
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: source.symbol).font(.title2).foregroundStyle(.tint)
        .frame(width: 24).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(source.title).font(.headline)
        Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 6)
      if library.loading[o] != nil {
        ProgressView().controlSize(.small)
      } else if problem != nil {
        Button(problem?.kind == .missing && valid ? L("重试") : L("重新连接…")) {
          if problem?.kind == .missing && valid { library.restore(o) } else { library.reconnect(o) }
        }
      } else if !valid {
        if source == .wechat, let resource = WeChatEmoji.installed {
          Button(L("系统表情")) {
            if library.dialog == .connect { library.dialog = nil }
            library.receiveSelectedFolder(resource, for: .wechat)
          }.help(L("只读取微信自带的表情，无需选择账号文件夹。"))
        }
        Button(L("连接…")) { library.pickFolder(source) }.accessibilityLabel(L("连接 \(source.title)"))
      } else if !managing {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
          .accessibilityLabel(L("已连接"))
      }
      if managing && (valid || problem != nil) {
        Menu(L("管理")) {
          Button(L("重新连接…")) { library.reconnect(o) }
          Button(L("断开连接")) { library.forget(o) }
        }.fixedSize().accessibilityLabel(L("管理 \(source.title)"))
      }
    }
    .frame(minHeight: managing ? 36 : 48)
    .help(problem?.message ?? source.selectionInstructions)
    .contextMenu {
      if let folder = source.folder { CopyLocation(url: folder) }
      if valid { Button(L("断开连接")) { library.forget(o) } }
    }
  }
}

struct StickerConnectionRow: View {
  @EnvironmentObject var library: Library
  var managing: Bool
  var detail: String {
    if let limits = library.limits { return limits }
    if let issue = library.stickerIssue { return issue.localizedDescription }
    if library.checkingStickers { return L("正在检查贴纸库权限…") }
    if library.sessionOnly.contains(.stickers) { return L("仅本次可用，下次需要重新连接。") }
    if library.stickerReady { return L("已连接，添加贴纸前会自动备份。") }
    if library.stickerKnown { return L("已连接，添加前会再次检查。") }
    return L("可稍后连接。连接只检查权限，点添加时才写入。")
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 12) {
        Image(systemName: "message.fill").font(.title2).foregroundStyle(.tint)
          .frame(width: 24).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(L("iMessage 贴纸库")).font(.headline)
          Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer(minLength: 5)
        if library.checkingStickers {
          ProgressView().controlSize(.small)
        } else if !library.stickerKnown || library.stickerIssue != nil {
          Button(library.stickerIssue == nil ? L("连接…") : L("重新连接…")) { library.selectStickerFolder() }
            .disabled(!library.writerSupported).accessibilityLabel(L("连接贴纸库"))
        } else if !managing {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
            .accessibilityLabel(L("已连接"))
        }
        if managing && library.stickerKnown {
          Menu(L("管理")) {
            Button(L("重新连接…")) { library.selectStickerFolder() }
            Button(L("断开连接")) { library.forgetStickerFolder() }
          }.fixedSize().accessibilityLabel(L("管理贴纸库"))
        }
      }
      if library.stickerIssue != nil {
        HStack {
          CopyLocation(url: StickerFolder.expected)
          if library.stickerIssue == .denied {
            Button(L("打开隐私设置…"), action: library.openPrivacySettings).buttonStyle(.borderless)
          }
        }.padding(.leading, 36)
      }
      if !managing {
        Text(L("添加使用系统非公开接口，贴纸可能通过 iCloud 同步。"))
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          .padding(.leading, 36)
      }
    }.padding(.vertical, 4)
  }
}
