#if BRIDGE_TESTING
  import AppKit
  import SwiftUI

  struct DropHarness: NSViewRepresentable {
    let view: TrialDropView
    func makeNSView(context: Context) -> TrialDropView { view }
    func updateNSView(_ nsView: TrialDropView, context: Context) {}
  }

  /// A Finder-style URL provider, available only in the interactive test window.
  /// Its destination is the unmodified sidebar or content area.
  final class TrialFileSource: NSView, NSDraggingSource {
    let folder: URL
    let run: GalleryRig
    init(folder: URL, run: GalleryRig) {
      self.run = run
      self.folder = folder
      super.init(frame: .zero)
      let label = NSTextField(labelWithString: "拖入测试文件夹")
      label.sizeToFit()
      label.frame.origin = CGPoint(x: 22, y: 8)
      addSubview(label)
      wantsLayer = true
      layer?.backgroundColor = NSColor.white.cgColor
      layer?.cornerRadius = 8
    }
    required init?(coder: NSCoder) { fatalError() }
    private var dragging = false
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) {
      dragging = false
      run.log("按下文件夹")
    }
    override func mouseDragged(with event: NSEvent) {
      guard !dragging else { return }
      dragging = true
      let item = NSDraggingItem(pasteboardWriter: folder as NSURL)
      let p = convert(event.locationInWindow, from: nil)
      item.setDraggingFrame(
        NSRect(x: p.x - 18, y: p.y - 18, width: 36, height: 36),
        contents: NSWorkspace.shared.icon(forFile: folder.path))
      let session = beginDraggingSession(with: [item], event: event, source: self)
      run.log("发送文件夹 \(session.draggingPasteboard.types?.map(\.rawValue) ?? [])")
    }
    func draggingSession(
      _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
      context == .withinApplication ? .copy : []
    }
    func draggingSession(
      _ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation
    ) {
      run.log("结束文件夹拖动 \(operation.rawValue) · \(point) · \(run.window.frame)")
      Task {
        try? await run.wait(600)
        run.log("落下后固定 \(run.lib.pins.count) 临时 \(run.lib.temporaryFolders.count)")
      }
    }
  }

  /// Only attached on the interactive QA route. AppKit's real drag loop requests
  /// the data. No system pasteboard writes outside the user's current drag.
  @MainActor final class TrialDropView: NSView {
    private var runner: GalleryRig!
    private var target: URL!
    private var expected = [String: Data]()
    private var receivers = [NSFilePromiseReceiver]()
    private var count = 0
    private var problems = [String]()
    private let reads = OperationQueue()
    private let title = NSTextField(wrappingLabelWithString: "拖到这里\n核对系统接收文件")
    func prepare(_ test: GalleryRig) throws {
      runner = test
      target = try test.dir("交付验证-" + UUID().uuidString)
      registerForDraggedTypes(
        NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
      wantsLayer = true
      layer?.backgroundColor = NSColor.controlAccentColor.cgColor
      layer?.cornerRadius = 18
      title.frame = CGRect(x: 12, y: 55, width: bounds.width - 24, height: 96)
      title.font = .boldSystemFont(ofSize: 17)
      title.textColor = .white
      title.alignment = .center
      addSubview(title)
      let folder = try test.dir("临时拖入")
      let file = folder.appendingPathComponent("验收图片.png")
      if !FileManager.default.fileExists(atPath: file.path) {
        try FileManager.default.copyItem(at: test.picture, to: file)
      }
      let source = TrialFileSource(folder: folder, run: test)
      source.frame = CGRect(x: 44, y: 12, width: 142, height: 32)
      addSubview(source)
      reads.maxConcurrentOperationCount = 1
      runner.log("接收区就绪，已选 \(test.lib.chosen.count) 张")
    }
    override func hitTest(_ p: NSPoint) -> NSView? {
      guard let hit = super.hitTest(p) else { return nil }
      return hit === title ? self : hit
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
      guard FileDrag.isLocalDrag else { return [] }
      runner.log("进入接收区 \(sender.draggingPasteboard.pasteboardItems?.count ?? 0)")
      title.stringValue = "松开鼠标\n接收文件"
      return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
      title.stringValue = "拖到这里\n核对系统接收文件"
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
      guard FileDrag.isLocalDrag else { return false }
      receivers =
        (sender.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self])
          as? [NSFilePromiseReceiver]) ?? []
      let files = runner.lib.chosen
      expected.removeAll()
      for (f, name) in zip(files, FilePromise.names(for: files)) {
        expected[name] = try? f.sourceData()
      }
      count = 0
      problems.removeAll()
      runner.log("系统接收器 \(receivers.count) 个，预期 \(expected.count) 项")
      return !receivers.isEmpty && receivers.count == expected.count
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
      for r in receivers {
        r.receivePromisedFiles(atDestination: target, options: [:], operationQueue: reads) {
          [weak self] url, error in
          let bytes = error == nil ? try? Data(contentsOf: url) : nil
          Task { @MainActor in
            guard let self else { return }
            let name = url.lastPathComponent
            if bytes == nil || bytes != self.expected[name] || error != nil {
              self.problems.append(error?.localizedDescription ?? "不匹配 " + name)
            }
            self.runner.log("接收 \(name)，\(bytes?.count ?? 0) 字节")
            self.count += 1
            if self.count == self.expected.count {
              let result =
                self.problems.isEmpty
                ? "PASS 拖放 \(self.count) 份源文件，逐字节核对通过"
                : "error: " + self.problems.joined(separator: ", ")
              self.runner.log(result)
              self.title.stringValue = result
              try? await self.runner.shot("drag-lab")
            }
          }
        }
      }
      return true
    }
  }
#endif
