import AppKit
import SwiftUI

struct DropCue: View {
  var pin: Bool
  var body: some View {
    RoundedRectangle(cornerRadius: 14, style: .continuous)
      .fill(Color.accentColor.opacity(0.08))
      .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 4]))
      .overlay {
        Label(pin ? L("固定到侧边栏") : L("临时打开"), systemImage: pin ? "pin.fill" : "photo.badge.plus")
          .font(.headline).padding(.horizontal, 16).padding(.vertical, 10)
          .background(.regularMaterial, in: Capsule())
      }
      .padding(6).allowsHitTesting(false)
  }
}

struct Sidebar: View {
  @EnvironmentObject var library: Library
  @State private var dragOver = false
  // A removed section can otherwise leave an orphaned selected outline row
  // when AppKit is still animating an earlier insertion. Replace the outline
  // only when its sections change, never on selection or count updates.
  private var topology: [Origin] {
    library.connectedSources.map(Origin.app) + library.pins.map(\.origin)
      + (hasTemporary ? [.temporary] : [])
  }
  private var hasTemporary: Bool {
    library.collections[.temporary] != nil || library.loading[.temporary] != nil
      || library.issues[.temporary] != nil
  }
  private var selection: Binding<Destination?> {
    Binding(
      get: { library.current },
      set: { value in
        if let value, value != library.current { library.open(value) }
      })
  }
  var body: some View {
    VStack(spacing: 0) {
      List(selection: selection) {
        if !library.connectedSources.isEmpty {
          Section(L("来源")) {
            ForEach(library.connectedSources) { SourceTree(source: $0) }
          }
        }
        if !library.pins.isEmpty {
          Section(L("固定文件夹")) {
            ForEach(library.pins) { pin in
              OriginLabel(title: pin.name, symbol: "folder", origin: pin.origin)
                .help(pin.name).tag(Destination(origin: pin.origin))
                .contextMenu {
                  Button(L("重新读取")) { library.restore(pin.origin) }
                  Button(L("重新连接…")) { library.choosePin(replacing: pin.id) }
                  Divider()
                  Button(L("取消固定")) { library.forget(pin.origin) }
                }
            }
          }
        }
        if hasTemporary {
          Section(L("本次打开")) {
            OriginLabel(title: L("本地图片"), symbol: "photo.on.rectangle", origin: .temporary)
              .tag(Destination(origin: .temporary))
              .contextMenu {
                if !library.temporaryFolders.isEmpty {
                  Button(L("固定到侧边栏")) { library.pin(library.temporaryFolders) }
                }
                Button(L("清空本次打开")) { library.forget(.temporary) }
              }
          }
        }
        if library.availableOrigins.isEmpty && library.loading.isEmpty
          && library.issues[.temporary] == nil
        {
          Section(L("来源")) {
            Label(L("拖入文件夹来固定"), systemImage: "pin").foregroundStyle(.secondary)
              .selectionDisabled().lineLimit(2)
          }
        }
      }.listStyle(.sidebar).id(topology)
      HStack(spacing: 8) {
        Menu {
          Button(L("连接来源…"), systemImage: "link") { library.show(.connect) }
          Button(L("固定文件夹…"), systemImage: "pin") { library.choosePin() }
          Divider()
          Button(L("打开本地图片…"), systemImage: "photo.on.rectangle") { library.openLocal() }
        } label: {
          Label(L("添加来源"), systemImage: "plus")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help(L("连接来源、固定文件夹或打开本地图片"))
        Spacer(minLength: 4)
        SettingsLink { Label(L("设置"), systemImage: "gearshape") }
          .buttonStyle(.borderless).labelStyle(.iconOnly)
          .help(L("设置与管理连接  ⌘,"))
      }.padding(.horizontal, 16).padding(.vertical, 11)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay { if dragOver { DropCue(pin: true) } }
    .dropDestination(for: URL.self) { urls, _ in
      guard !library.busy, !FileDrag.isLocalDrag, urls.contains(where: \.isFileURL) else {
        return false
      }
      library.pin(urls)
      return true
    } isTargeted: {
      dragOver = $0 && !FileDrag.isLocalDrag
    }
  }
}

private struct OriginLabel: View {
  @EnvironmentObject var library: Library
  let title: String
  let symbol: String
  let origin: Origin
  var body: some View {
    Label {
      HStack {
        Text(title).lineLimit(1).truncationMode(.middle)
        if library.loading[origin] != nil {
          Spacer(minLength: 1)
          ProgressView().controlSize(.mini).accessibilityLabel(L("正在读取"))
        } else if let issue = library.issues[origin] {
          Spacer(minLength: 1)
          Image(
            systemName: issue.kind == .missing
              ? "externaldrive.badge.exclamationmark" : "exclamationmark.triangle"
          )
          .help(issue.message).accessibilityLabel(issue.message)
        } else if library.sessionOnly.contains(.origin(origin)) {
          Spacer(minLength: 1)
          Image(systemName: "clock").help(L("本次有效，下次需要重新连接"))
            .accessibilityLabel(L("仅本次可用"))
        }
      }
    } icon: {
      Image(systemName: symbol)
    }
    .badge(library.collections[origin]?.assets.count ?? 0)
  }
}

struct ReceivedToggle: View {
  @EnvironmentObject private var library: Library
  var body: some View {
    Toggle(
      L("读取收到的表情"),
      isOn: Binding(
        get: { library.readReceived }, set: { library.received($0) })
    )
    .help(L("在后台读取 QQ 的接收缓存，可以随时停止。"))
  }
}

struct SourceTree: View {
  @EnvironmentObject var library: Library
  let source: Source
  private var o: Origin { .app(source) }
  private var expanded: Binding<Bool> {
    Binding(
      get: { !library.collapsed.contains(o.key) },
      set: { opening in
        if opening { library.collapsed.remove(o.key) } else { library.collapsed.insert(o.key) }
      })
  }
  private var groups: [SectionCount] {
    var rows = library.groups[o] ?? []
    if source == .qq && library.readReceived
      && !rows.contains(where: { $0.name == ScannerService.received })
    {
      rows.append(SectionCount(name: ScannerService.received, count: 0))
    }
    if let current = library.current, current.origin == o, !current.category.isEmpty,
      !rows.contains(where: { $0.name == current.category })
    {
      rows.append(SectionCount(name: current.category, count: 0))
    }
    return rows
  }
  var body: some View {
    DisclosureGroup(isExpanded: expanded) {
      if groups.isEmpty {
        Button {
          library.open(Destination(origin: o))
        } label: {
          Label(
            library.issues[o] == nil ? L("全部贴纸") : L("查看连接"),
            systemImage: library.issues[o] == nil ? "square.grid.2x2" : "link"
          )
          .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).selectionDisabled()
      } else {
        ForEach(groups) { row in
          let waiting = row.name == ScannerService.received && library.receiving != nil
          let only = source != .qq && groups.count == 1 && row.name != ScannerService.builtIn
          Label {
            HStack {
              Text(only ? L("全部贴纸") : row.name.categoryTitle).lineLimit(1)
              if waiting {
                Spacer(minLength: 2)
                ProgressView().controlSize(.mini).accessibilityLabel(L("正在读取"))
              }
            }
          } icon: {
            Image(systemName: only ? "square.grid.2x2" : symbol(row.name))
          }
          .badge(waiting || only ? 0 : row.count)
          .help(groupHint(row.name))
          .tag(Destination(origin: o, category: row.name))
        }
      }
    } label: {
      OriginLabel(title: source.title, symbol: source.symbol, origin: o)
        .contextMenu {
          if library.access.known(.origin(o)) { Button(L("重新读取")) { library.restore(o) } }
          if source == .qq { ReceivedToggle() }
          Button(L("重新连接…")) { library.reconnect(o) }
          Divider()
          Button(L("断开 \(source.title)")) { library.forget(o) }
        }
    }.tag(Destination(origin: o))
  }
  private func symbol(_ name: String) -> String {
    switch name {
    case ScannerService.market: "storefront"
    case ScannerService.favorites: "heart"
    case ScannerService.received: "tray.and.arrow.down"
    case ScannerService.otherCache: "archivebox"
    case ScannerService.builtIn: "face.smiling"
    default: "square.stack"
    }
  }
  private func groupHint(_ group: String) -> String {
    guard source == .qq else { return group.categoryTitle }
    switch group {
    case ScannerService.otherCache: return L("QQ 在本机保存的其他原图，未匹配到收藏缩略图。")
    case ScannerService.favorites: return L("按本机收藏缩略图识别，查看和导出时优先使用原图。")
    default: return group.categoryTitle
    }
  }
}

struct Welcome: View {
  @EnvironmentObject private var library: Library
  var body: some View {
    Group {
      if let origin = library.origin {
        if library.reading {
          VStack(spacing: 10) {
            ProgressView().accessibilityLabel(L("正在读取\(library.name(of: origin))"))
            if let n = library.loading[origin]?.count, n > 0 {
              Text(L("已查找 \(n) 张")).monospacedDigit().foregroundStyle(.secondary)
            }
          }
        } else if let issue = library.connectionIssue {
          let offline = issue.kind == .missing
          ContentUnavailableView {
            Label(
              offline ? L("找不到「\(library.name(of: origin))」") : L("需要重新连接\(library.name(of: origin))"),
              systemImage: offline
                ? "externaldrive.badge.exclamationmark" : "folder.badge.questionmark"
            )
            .lineLimit(2).truncationMode(.middle)
          } description: {
            Text(offline ? L("请接入包含此文件夹的硬盘后重试。也可以继续浏览其他来源。") : issue.message)
          } actions: {
            HStack {
              if issue.kind == .permission {
                Button(L("打开隐私设置…"), action: library.openPrivacySettings)
              }
              if offline && library.access.known(.origin(origin)) {
                Button(L("重新连接…")) { library.reconnect(origin) }
                Button(L("重试")) { library.restore(origin) }.buttonStyle(.borderedProminent)
              } else {
                Button(L("重新连接…")) { library.reconnect(origin) }.buttonStyle(.borderedProminent)
              }
            }
            if let url = library.source.folder { CopyLocation(url: url) }
          }
        } else {
          ContentUnavailableView {
            Label(L("没有可用的表情"), systemImage: "photo.stack")
          } description: {
            Text(library.scan?.notices.first ?? library.source.explanation)
          } actions: {
            Button(L("更换文件夹…")) { library.reconnect(origin) }
            Button(L("重新读取")) { library.refresh() }
          }
        }
      } else {
        ContentUnavailableView {
          Label(
            library.availableOrigins.isEmpty ? L("添加表情来源") : L("选择一个来源"),
            systemImage: "photo.on.rectangle.angled")
        } description: {
          Text(
            library.availableOrigins.isEmpty
              ? L("把图片拖到这里临时浏览，或把常用文件夹拖到侧边栏固定。")
              : L("在侧边栏中选择分类，或把图片拖到这里。"))
        } actions: {
          HStack {
            Button(L("打开本地图片…"), action: library.openLocal)
            Button(L("连接来源…")) { library.show(.connect) }.buttonStyle(.borderedProminent)
          }
          Button(L("从剪贴板粘贴图片"), action: library.pasteImage).buttonStyle(.borderless)
        }
      }
    }
    .frame(minWidth: 390, maxWidth: .infinity, maxHeight: .infinity)
    .overlay(alignment: .bottomTrailing) {
      HelpLink { library.show(.help) }.help(L("贴贴使用说明")).padding(16)
    }
  }
}
