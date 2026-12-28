import AppKit
import SwiftUI

struct Browser: View {
  @EnvironmentObject private var library: Library
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
  @FocusState private var searching: Bool

  // NSCollectionView recycles separate NSHostingViews. Forward the parent
  // window's preferences so offscreen and newly reused tiles agree.
  private var tileStyle: TileStyle {
    #if BRIDGE_TESTING
      if library.trialContrast { return TileStyle(contrast: true, markSelection: true) }
    #endif
    return TileStyle(contrast: contrast == .increased, markSelection: differentiate)
  }

  private var extendArtwork: Bool {
    #if BRIDGE_TESTING
      if library.trialOpaque { return false }
    #endif
    return !reduceTransparency && !tileStyle.contrast
  }

  var body: some View {
    VStack(spacing: 0) {
      if library.visible.isEmpty {
        unavailable
      } else {
        StickerGrid(library: library, style: tileStyle)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .backgroundExtensionEffect(isEnabled: extendArtwork)
          // Keep the real grid opaque. Allow a softer horizontal extension under
          // sidebar and inspector, never under the filter text or title bar.
          .mask {
            Rectangle()
              .background {
                Color.white.opacity(0.40).ignoresSafeArea(.container, edges: .horizontal)
              }
          }
      }
    }
    .safeAreaBar(edge: .bottom, spacing: 0) { GridStatus() }
    .safeAreaBar(edge: .top, spacing: 0) { GridFilters() }
    .scrollEdgeEffectStyle(.soft, for: .vertical)
    .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
    .inspector(isPresented: $library.showInspector) {
      StickerInspector().environmentObject(library)
        .inspectorColumnWidth(min: 228, ideal: 270, max: 420)
    }
    .toolbar(id: "library.browser") { LibraryToolbar(library: library) }
    .searchable(text: $library.query, placement: .toolbar, prompt: L("搜索名称或表情包"))
    .searchFocused($searching)
    .onChange(of: library.requestSearch) { _, _ in searching = true }
  }

  @ViewBuilder private var unavailable: some View {
    if library.category == ScannerService.received && library.receiving != nil {
      ProgressView().accessibilityLabel(L("正在读取收到的表情"))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if library.hasFilter {
      ContentUnavailableView {
        Label(L("没有匹配的表情"), systemImage: "magnifyingglass")
      } description: {
        Text(L("试试其他名称，或清除筛选条件。"))
      } actions: {
        Button(L("清除筛选")) { library.reset() }
      }.frame(maxHeight: .infinity)
    } else {
      ContentUnavailableView {
        Label(L("此分类中没有表情"), systemImage: "square.stack")
      } description: {
        Text(
          library.category == ScannerService.received
            ? library.receivedIssue ?? L("在 QQ 中收到表情后，可在这里重新读取。")
            : L("可以重新读取，或在侧边栏切换分类。"))
      } actions: {
        HStack {
          Button(L("重新读取")) { library.refresh() }
          if let o = library.origin {
            Button(L("查看全部")) { library.open(Destination(origin: o)) }
          }
        }
      }.frame(maxHeight: .infinity)
    }
  }
}

/// Both pickers change the scope of this collection. Neither runs a command.
private struct GridFilters: View {
  @EnvironmentObject private var library: Library
  var body: some View {
    ViewThatFits(in: .horizontal) {
      controls(compact: false)
      controls(compact: true)
    }.padding(.horizontal, 16).padding(.vertical, 10)
  }

  private var media: some View {
    Picker(L("类型"), selection: $library.media) {
      ForEach(MediaFilter.allCases) { Text($0.title).tag($0) }
    }.labelsHidden()
  }

  private func controls(compact: Bool) -> some View {
    HStack(spacing: compact ? 6 : 12) {
      if !library.packs.isEmpty {
        Picker(L("表情包"), selection: $library.pack) {
          Text(L("全部表情包")).tag("")
          ForEach(library.packs, id: \.self) { Text($0).tag($0) }
        }
        .labelsHidden().pickerStyle(.menu).lineLimit(1).truncationMode(.middle)
        .frame(minWidth: 92, idealWidth: 122, maxWidth: compact ? 132 : 124, alignment: .leading)
        .help(library.pack.isEmpty ? L("选择表情包") : library.pack)
      }
      if compact {
        media.pickerStyle(.menu).fixedSize()
      } else {
        media.pickerStyle(.segmented).fixedSize().frame(minWidth: 156)
      }
      Spacer(minLength: 0)
      if library.reading { ProgressView().controlSize(.small).accessibilityLabel(L("正在读取")) }
      Menu {
        FilterChoices(library: library)
        if compact {
          Divider()
          selection
        }
      } label: {
        Label(
          L("筛选和排序"),
          systemImage: library.hidePreviews || library.byName
            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
      }
      .labelStyle(.iconOnly).menuIndicator(.visible).menuStyle(.borderlessButton).fixedSize()
      .help(L("筛选和排序"))
      if !compact { selection.buttonStyle(.borderless).fixedSize() }
    }
  }

  private var selection: some View {
    let every = !library.chosen.isEmpty && library.chosen.count == library.visible.count
    return Button(every ? L("取消全选") : L("全选")) {
      if every { library.deselect() } else { library.selectAll() }
    }.disabled(library.visible.isEmpty)
      .help(every ? L("取消全选  ⌘D") : L("全选当前结果  ⇧⌘A"))
  }
}

private struct GridStatus: View {
  @EnvironmentObject private var library: Library
  @State private var showInfo = false

  var body: some View {
    HStack(spacing: 8) {
      let total = library.visible.count.formatted()
      let chosen = library.chosen.count.formatted()
      let count = library.chosen.isEmpty ? L("共 \(total) 张") : L("已选 \(chosen) 张，共 \(total) 张")
      ViewThatFits(in: .horizontal) {
        Text(count).fixedSize()
        Text("\(chosen) / \(total)").fixedSize()
        Text(L("已选 \(chosen)")).lineLimit(1)
      }.accessibilityLabel(count).help(count).monospacedDigit()
      if let scan = library.scan, !scan.notices.isEmpty || scan.skipped > 0 {
        Button(L("读取详情"), systemImage: "info.circle") { showInfo.toggle() }
          .labelStyle(.iconOnly).buttonStyle(.borderless).help(L("读取详情"))
          .popover(isPresented: $showInfo) {
            ScrollView {
              VStack(alignment: .leading, spacing: 8) {
                Text(L("读取详情")).font(.headline)
                ForEach(scan.notices, id: \.self) { text in
                  Text(text).fixedSize(horizontal: false, vertical: true)
                }
                if scan.skipped > 0 && scan.notices.isEmpty {
                  Text(L("跳过 \(scan.skipped) 个无法读取或格式不支持的文件。"))
                }
              }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.frame(width: 310, height: min(320, CGFloat(86 + scan.notices.count * 64)))
          }
      }
      Spacer(minLength: 4)
      if library.origin == .temporary && !library.temporaryFolders.isEmpty {
        Button {
          library.pin(library.temporaryFolders)
        } label: {
          ViewThatFits {
            Label(L("固定到侧边栏"), systemImage: "pin").fixedSize()
            Image(systemName: "pin")
          }
        }.buttonStyle(.borderless).accessibilityLabel(L("固定到侧边栏"))
          .help(L("把本次打开的文件夹固定到侧边栏"))
        Spacer(minLength: 4)
      }
      Slider(value: $library.tileWidth, in: 90...172, step: 2) {
        Text(L("缩略图大小"))
      } minimumValueLabel: {
        Image(systemName: "square.grid.3x3")
      } maximumValueLabel: {
        Image(systemName: "square.grid.2x2")
      }
      .labelsHidden().controlSize(.small).frame(minWidth: 88, idealWidth: 128, maxWidth: 148)
      .accessibilityValue(L("\(Int(library.tileWidth)) 点"))
      .help(L("调整缩略图大小"))
    }
    .font(.callout).foregroundStyle(.secondary)
    .padding(.horizontal, 18).padding(.vertical, 9)
  }
}
