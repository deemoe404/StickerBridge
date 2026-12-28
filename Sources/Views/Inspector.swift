import AppKit
import SwiftUI

/// A real trailing inspector follows the window's split geometry. Export and
/// Add live in the toolbar so hiding this pane never hides either command.
struct StickerInspector: View {
  @EnvironmentObject private var library: Library
  var body: some View {
    Group {
      if let item = library.selected {
        GeometryReader { bounds in
          ScrollView {
            VStack(alignment: .leading, spacing: 16) {
              HStack(alignment: .firstTextBaseline) {
                Text(
                  library.chosen.count > 1 ? "已选 \(library.chosen.count.formatted()) 张" : item.title
                )
                .font(.title3.weight(.semibold)).lineLimit(2).truncationMode(.middle)
                .textSelection(.enabled).help(item.title)
                Spacer(minLength: 6)
                Button("在访达中显示源文件", systemImage: "folder") {
                  library.revealSelection()
                }.labelStyle(.iconOnly).buttonStyle(.borderless)
                  .help("在访达中显示源文件")
              }
              if library.chosen.count == 1 {
                SinglePreview(item: item, maximum: min(318, max(150, bounds.size.height - 340)))
                  .frame(maxWidth: .infinity).id(item.id)
                attributes(item)
              } else {
                multiple
              }
              if library.chosen.count == 1 && item.source == .qq
                && item.category == ScannerService.otherCache
              {
                note("本机没有对应的 QQ 收藏缩略图，这张原图仍可导出或添加到 iMessage。")
              }
              if !library.downloadable.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                  if let target = item.available, library.chosen.count == 1 {
                    note(
                      target.usesItemSize
                        ? "可按旧版规格查询 \(target.dimensions) PNG。匹配成功后可导出大图。"
                        : "商城提供 \(target.dimensions) PNG。获取后可按该尺寸导出。")
                  } else {
                    note("可为其中 \(library.downloadable.count) 张查询商城大图。")
                  }
                  Button(
                    library.chosen.count == 1 ? "获取商城大图…" : "获取 \(library.downloadable.count) 张大图…",
                    systemImage: "arrow.down.circle"
                  ) { library.show(.download) }
                  .buttonStyle(.bordered)
                }
              } else if library.previewCount > 0 {
                note(
                  library.chosen.count == 1
                    ? "只找到预览版本。导出时保留当前像素。"
                    : "其中 \(library.previewCount) 张为预览版本，可在筛选中隐藏。")
              }
              if let limits = library.limits { note(limits) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 16)
          }
        }
      } else {
        ContentUnavailableView {
          Label("未选择表情", systemImage: "square.dashed")
        } description: {
          Text("从空白处拖动可框选多张。")
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("贴纸预览")
  }

  private func attributes(_ item: Asset) -> some View {
    VStack(spacing: 9) {
      attribute(
        "来源",
        item.source == .files
          ? library.origin.map(library.name(of:)) ?? item.source.title
          : item.source.title + " · " + item.category)
      if !item.pack.isEmpty { attribute("表情包", item.pack) }
      attribute("版本", item.quality.title)
      attribute("尺寸", item.format.dimensions)
      attribute(
        "格式",
        item.format.ext.uppercased()
          + (item.format.animated ? " · \(item.format.frames) 帧" : ""))
      attribute("大小", item.byteText)
    }
  }
  private var multiple: some View {
    VStack(spacing: 14) {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8)
      {
        ForEach(Array(library.chosen.prefix(4))) { asset in
          Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { Thumbnail(asset: asset).padding(4) }
            .overlay {
              if library.chosen.count > 4 && asset.id == library.chosen[3].id {
                Text("+\((library.chosen.count - 4).formatted())").font(.headline)
                  .padding(.horizontal, 10).padding(.vertical, 5)
                  .background(.regularMaterial, in: Capsule())
              }
            }
        }
      }
      VStack(spacing: 9) {
        attribute("静态图片", "\((library.chosen.count - library.animationCount).formatted()) 张")
        attribute("动图", "\(library.animationCount.formatted()) 张")
        attribute("预览版本", "\(library.previewCount.formatted()) 张")
        attribute(
          "总大小", ByteCountFormatter.string(fromByteCount: library.stats.bytes, countStyle: .file))
      }
    }
  }
  private func attribute(_ name: String, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Text(name).fixedSize().foregroundStyle(.secondary)
      Spacer(minLength: 4)
      Text(value).multilineTextAlignment(.trailing).lineLimit(3).truncationMode(.middle)
        .foregroundStyle(.primary).textSelection(.enabled).help(value)
    }.accessibilityElement(children: .combine)
  }
  private func note(_ message: String) -> some View {
    Text(message).font(.callout).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}

private struct SinglePreview: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityPlayAnimatedImages) private var autoPlay
  @State private var manual: Bool?
  let item: Asset
  let maximum: CGFloat
  private var canPlay: Bool { item.format.pixels <= 8_000_000 && item.bytes <= 40_000_000 }
  private var playing: Bool { canPlay && (manual ?? (!reduceMotion && autoPlay)) }

  var body: some View {
    TransparencyGrid()
      .aspectRatio(1, contentMode: .fit).frame(maxHeight: maximum)
      .overlay {
        Thumbnail(asset: item, preview: true, play: playing).padding(11)
      }
      .overlay(alignment: .bottomTrailing) {
        if item.format.animated && canPlay {
          Button(playing ? "暂停预览" : "播放预览", systemImage: playing ? "pause.fill" : "play.fill") {
            manual = !playing
          }
          .labelStyle(.iconOnly).buttonBorderShape(.circle).buttonStyle(.glass)
          .help(playing ? "暂停预览" : "播放预览").padding(8)
        }
      }
      .onChange(of: reduceMotion) { _, _ in manual = nil }
      .onChange(of: autoPlay) { _, _ in manual = nil }
    if !canPlay && item.format.animated {
      Text("动图较大，仅预览首帧。").font(.callout).foregroundStyle(.secondary)
    }
  }
}
