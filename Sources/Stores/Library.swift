import AppKit
import OSLog
import SwiftUI

enum MediaFilter: String, CaseIterable, Identifiable {
  case all, still, moving
  var title: String {
    switch self {
    case .all: L("全部")
    case .still: L("静态")
    case .moving: L("动图")
    }
  }
  var id: Self { self }
}
enum Dialog: String, Identifiable {
  case connect, help, download, add, export, progress
  var id: String { rawValue }
}
enum SettingsPane: String {
  case sources, export, stickers, general
}
struct Notice: Identifiable {
  let id = UUID()
  var title: String
  var body: String
  var folder: URL? = nil
  var warning = false
}
struct OperationState {
  var title: String
  var current = 0
  var total = 0
  var canCancel = true
}
struct ReadIssue {
  var kind: FolderFailure
  var message: String
}
struct SectionCount: Identifiable, Equatable {
  let name: String
  let count: Int
  var id: String { name }
}
struct ScanTask {
  let token: UUID
  let task: Task<Void, Never>
  var count = 0
}
struct SelectionStats {
  var previews = 0, animations = 0, bytes: Int64 = 0
  var downloadable = [Asset]()
  init(_ items: [Asset] = []) {
    for item in items {
      if item.quality.isPreview { previews += 1 }
      if item.format.animated { animations += 1 }
      if item.available != nil { downloadable.append(item) }
      bytes += Int64(item.bytes)
    }
  }
}

@MainActor final class Library: ObservableObject {
  let access: SourceAccess
  let log = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "local.stickerbridge.mac",
    category: "Library")
  enum WriterState { case unchecked, checking, ready, failed, unavailable }
  @Published private(set) var writerState: WriterState = WriterClient.canProbe ? .unchecked : .unavailable
  var writerSupported: Bool { writerState == .ready }
  func checkWriter() {
    guard writerState == .unchecked || writerState == .failed else { return }
    writerState = .checking
    Task { [weak self] in
      let passed = await Task.detached(priority: .utility) { WriterClient.probe() }.value
      self?.writerState = passed ? .ready : .failed
    }
  }
  static let appSources = Source.allCases.filter { $0 != .files }
  @Published var setup: Bool
  @Published var current: Destination?
  @Published var collections: [Origin: Scan] = [:]
  @Published var groups = [Origin: [SectionCount]]()
  // A row may be visible while validating its folder. Persist only pins with
  // a usable bookmark, not half-created rows left behind by a quick quit.
  @Published var pins: [PinnedFolder] {
    didSet { access.pins = pins.filter { access.stored(.origin($0.origin)) } }
  }
  @Published var collapsed: Set<String> { didSet { access.collapsed = collapsed } }
  @Published var readReceived: Bool { didSet { access.received = readReceived } }
  @Published var loading = [Origin: ScanTask]()
  @Published var receiving: ScanTask?
  @Published var receivedIssue: String?
  @Published var issues = [Origin: ReadIssue]()
  @Published var accessVersion = 0
  @Published var pack = "" { didSet { if oldValue != pack { filter() } } }
  @Published var query = "" { didSet { if oldValue != query { filter() } } }
  @Published var media = MediaFilter.all { didSet { if oldValue != media { filter() } } }
  @Published var hidePreviews = false { didSet { if oldValue != hidePreviews { filter() } } }
  @Published var byName = false { didSet { if oldValue != byName { filter() } } }
  @Published var tileWidth: Double {
    didSet { access.defaults.set(tileWidth, forKey: "grid.width") }
  }
  @Published var showInspector: Bool {
    didSet { access.defaults.set(showInspector, forKey: "inspector.visible") }
  }
  @Published var settingsPane: SettingsPane {
    didSet { access.defaults.set(settingsPane.rawValue, forKey: "preferences.pane") }
  }
  @Published var requestSearch = 0
  @Published private(set) var visible = [Asset]()
  @Published private(set) var packs = [String]()
  @Published private(set) var picked = Set<String>()
  @Published private(set) var chosen = [Asset]()
  @Published var operation: OperationState?
  @Published var dialog: Dialog?
  @Published var notice: Notice?
  @Published var banner: Notice?
  @Published var organize: Bool {
    didSet { access.defaults.set(organize, forKey: "export.organize") }
  }
  @Published var activeMenu = false
  @Published var stickerAccess: StickerFolderAccess?
  enum StickerCheck { case connection, addition }
  @Published var stickerCheck: StickerCheck?
  var checkingStickers: Bool { stickerCheck != nil }
  @Published var stickerIssue: StickerFolderIssue?
  @Published var exportIssue: String?
  @Published var outputName: String?
  @Published var temporaryFolders = [URL]()
  @Published var sessionOnly = Set<DirectoryGrant>()
  @Published var staticFallback = false
  @Published var compressionPrompt: String?
  var compressionReply: CheckedContinuation<Bool, Never>?
  @Published var lastExport: URL?
  private(set) var stats = SelectionStats()
  private(set) var gridRevision: UInt64 = 0
  private(set) var selectionIndexes = IndexSet()
  private(set) var anchor: Int?
  private var indices = [String: Int]()
  private var changing = false
  var localLeases = [FolderLease]()
  var pendingLocal: [FolderLease]?
  var pendingPins: [Origin: URL] = [:]
  var running: Task<Void, Never>?
  var didStart = false
  #if BRIDGE_TESTING
    @Published var trialOpenSettings = 0
    weak var trialSettingsWindow: NSWindow?
    var trialPanelResponse: ((NSOpenPanel) -> [URL]?)?
    @Published var trialTarget: TrialDropView?
    @Published var trialOpaque = false
    @Published var trialContrast = false
    var trialCompletions = 0
    var trialPanelDefault = false
  #endif

  init(defaults: UserDefaults? = nil) {
    let store = SourceAccess(defaults: defaults)
    access = store
    pins = store.pins
    collapsed = store.collapsed
    readReceived = store.received
    outputName = store.outputName
    organize = store.defaults.object(forKey: "export.organize") as? Bool ?? true
    let width = store.defaults.double(forKey: "grid.width")
    tileWidth = (90...172).contains(width) ? width : 128
    showInspector = store.defaults.object(forKey: "inspector.visible") as? Bool ?? true
    settingsPane =
      SettingsPane(rawValue: store.defaults.string(forKey: "preferences.pane") ?? "") ?? .sources
    let existing = Self.appSources.contains { store.known(.origin(.app($0))) }
    setup = !store.configured && !existing && store.pins.isEmpty && !store.known(.stickers)
    if existing { store.configured = true }
  }
  var connectedSources: [Source] {
    Self.appSources.filter { s in
      let o = Origin.app(s)
      return access.known(.origin(o)) || collections[o] != nil || loading[o] != nil
        || issues[o] != nil
    }
  }
  var availableOrigins: [Origin] {
    connectedSources.map(Origin.app) + pins.map(\.origin)
      + (collections[.temporary] == nil ? [] : [.temporary])
  }
  var origin: Origin? { current?.origin }
  var source: Source { origin?.source ?? .files }
  var category: String { current?.category ?? "" }
  var scan: Scan? { origin.flatMap { collections[$0] } }
  var all: [Asset] { scan?.assets ?? [] }
  var selected: Asset? { chosen.first }
  var previewCount: Int { stats.previews }
  var animationCount: Int { stats.animations }
  var downloadable: [Asset] { stats.downloadable }
  var hasFilter: Bool { !query.isEmpty || !pack.isEmpty || media != .all || hidePreviews }
  var busy: Bool { operation != nil || checkingStickers || activeMenu }
  var reading: Bool { origin.map { loading[$0] != nil } ?? false }
  var connectionIssue: ReadIssue? { origin.flatMap { issues[$0] } }
  var stickerReady: Bool { stickerAccess != nil && stickerIssue == nil && !checkingStickers }
  var stickerKnown: Bool { access.known(.stickers) }
  var limits: String? {
    switch writerState {
    case .unchecked, .checking: L("正在用临时贴纸库检查兼容性…")
    case .failed: L("临时贴纸库自检未通过。可在设置中重试，或导出原图。")
    case .unavailable: L("当前系统尚未通过贴纸库写入验证，仍可导出文件。")
    case .ready: nil
    }
  }
  var title: String {
    if setup { return L("选择来源") }
    if origin == nil { return L("表情库") }
    return category.isEmpty ? name(of: origin!) : category.categoryTitle
  }
  var subtitle: String {
    guard let origin, !setup else { return "" }
    if !category.isEmpty { return name(of: origin) }
    if origin == .temporary { return L("本次打开") }
    if case .pin = origin { return L("已固定") }
    return scan.map { L("\($0.assets.count.formatted()) 张表情") } ?? ""
  }
  func name(of origin: Origin) -> String {
    switch origin {
    case .app(let s): return s == .files ? L("本地图片") : s.title
    case .pin(let id): return pins.first { $0.id == id }?.name ?? L("本地文件夹")
    }
  }
  func start(open urls: [URL] = []) {
    guard !didStart else { return }
    didStart = true
    if !urls.isEmpty {
      accept(urls)
      return
    }
    guard !setup else { return }
    if let last = access.last, availableOrigins.contains(last.origin), last.origin != .temporary {
      open(last)
    } else if !access.configured || access.defaults.object(forKey: "navigation.started") == nil {
      if let first = connectedSources.first { open(Destination(origin: .app(first))) }
    }
    access.defaults.set(true, forKey: "navigation.started")
  }
  func finishSetup() {
    access.configured = true
    access.defaults.set(true, forKey: "navigation.started")
    setup = false
    if let current {
      remember(current)
    } else if let first = availableOrigins.first {
      open(Destination(origin: first))
    }
  }
  func remember(_ destination: Destination) {
    if destination.origin != .temporary && access.known(.origin(destination.origin)) {
      access.last = destination
    }
  }
  func open(_ destination: Destination) {
    guard !busy else { return }
    let o = destination.origin
    collapsed.remove(o.key)
    if current != destination { display(destination) }
    if collections[o] == nil && loading[o] == nil && issues[o] == nil { restore(o) }
    if o == .app(.qq), destination.category == ScannerService.received,
      readReceived, receiving == nil, collections[o] != nil,
      groups[o]?.contains(where: { $0.name == ScannerService.received }) != true
    {
      loadReceived()
    }
  }
  func display(_ destination: Destination?) {
    changing = true
    current = destination
    pack = ""
    query = ""
    media = .all
    hidePreviews = false
    setSelection([])
    banner = nil
    changing = false
    if let destination { remember(destination) }
    updateAssets()
  }
  func updateAssets(preserveEmpty: Bool = false) {
    let section = category
    packs = Set(
      all.lazy.filter { section.isEmpty || $0.category == section }
        .map(\.pack).filter { !$0.isEmpty }
    )
    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    if !pack.isEmpty && !packs.contains(pack) {
      changing = true
      pack = ""
      changing = false
    }
    filter(preserveEmpty: preserveEmpty)
  }
  func updateGroups(_ o: Origin) {
    let order = [
      ScannerService.favorites, ScannerService.market, ScannerService.builtIn,
      ScannerService.received, ScannerService.otherCache,
    ]
    let counts = (collections[o]?.assets ?? []).reduce(into: [String: Int]()) {
      $0[$1.category, default: 0] += 1
    }
    groups[o] = counts.map { SectionCount(name: $0.key, count: $0.value) }.sorted {
      (order.firstIndex(of: $0.name) ?? 20, $0.name) < (
        order.firstIndex(of: $1.name) ?? 20, $1.name
      )
    }
  }
  func filter(preserveEmpty: Bool = false) {
    guard !changing else { return }
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let section = category
    let previousAnchor = anchor.flatMap { visible.indices.contains($0) ? visible[$0].id : nil }
    var filtered = all.filter { a in
      (section.isEmpty || a.category == section) && (pack.isEmpty || a.pack == pack)
        && (media == .all || a.format.animated == (media == .moving))
        && (!hidePreviews || !a.quality.isPreview)
        && (q.isEmpty || a.searchable.localizedStandardContains(q))
    }
    if byName { filtered.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
    visible = filtered
    gridRevision &+= 1
    indices.removeAll(keepingCapacity: true)
    for i in visible.indices { indices[visible[i].id] = i }
    var kept = IndexSet(picked.compactMap { indices[$0] })
    if kept.isEmpty && !filtered.isEmpty && !(preserveEmpty && picked.isEmpty) { kept.insert(0) }
    let pivot = previousAnchor.flatMap { indices[$0] }
    setSelection(kept, anchor: pivot.flatMap { kept.contains($0) ? $0 : nil }, force: true)
  }
  func reset() {
    changing = true
    query = ""
    pack = ""
    media = .all
    hidePreviews = false
    changing = false
    filter()
  }
  func setSelection(_ values: IndexSet, anchor newAnchor: Int? = nil, force: Bool = false) {
    let indexes = values.intersection(IndexSet(visible.indices))
    anchor = newAnchor ?? indexes.first
    guard force || indexes != selectionIndexes else { return }
    selectionIndexes = indexes
    let items = indexes.map { visible[$0] }
    picked = Set(items.map(\.id))
    chosen = items
    stats = SelectionStats(items)
    if dialog != .add { staticFallback = false }
  }
  func selectIDs(_ ids: [String]) { setSelection(IndexSet(ids.compactMap { indices[$0] })) }
  func select(_ asset: Asset, modifiers: NSEvent.ModifierFlags = []) {
    guard let index = indices[asset.id] else { return }
    select(index, modifiers: modifiers)
  }
  func select(_ index: Int, modifiers: NSEvent.ModifierFlags = []) {
    guard visible.indices.contains(index) else { return }
    if modifiers.contains(.shift), let anchor {
      var range = IndexSet(integersIn: min(anchor, index)...max(anchor, index))
      if modifiers.contains(.command) { range.formUnion(selectionIndexes) }
      setSelection(range, anchor: anchor)
    } else if modifiers.contains(.command) {
      setSelection(selectionIndexes.symmetricDifference(IndexSet(integer: index)), anchor: index)
    } else {
      setSelection(IndexSet(integer: index), anchor: index)
    }
  }
  func selectAll() { setSelection(IndexSet(visible.indices)) }
  func deselect() { setSelection([]) }
  func cancel() {
    guard operation?.canCancel == true else { return }
    running?.cancel()
    answerCompression(false)
  }
  func show(_ sheet: Dialog) {
    guard !busy, dialog == nil else { return }
    switch sheet {
    case .add: requestAdd()
    case .export: requestExport()
    case .download: if !downloadable.isEmpty { dialog = sheet }
    default: dialog = sheet
    }
  }
  func finish(_ result: Notice) {
    if result.warning {
      banner = nil
      notice = result
      return
    }
    banner = result
  }
  func close() {
    loading.values.forEach { $0.task.cancel() }
    receiving?.task.cancel()
    localLeases.removeAll()
    stickerAccess = nil
    access.close()
  }
}
