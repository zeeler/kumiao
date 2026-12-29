import LibraryCore
import SwiftUI

@MainActor final class Browser: ObservableObject {
  @Published var sources: [Source] = []
  @Published var active: UUID?
  @Published var folder: URL?
  @Published var items: [Entry] = []
  @Published var selected: URL?
  @Published var filter = ""
  @Published var busy = false
  @Published var problem: String?
  @Published var notice: String?
  private var scopes: [UUID: URL] = [:]
  private var locations: [UUID: URL] = [:]
  private var job: Task<Void, Never>?
  private var readable = true
  func searchScopes(_ organizer: Organizer) -> [SearchScope] {
    sources.compactMap { s in
      guard let root = locations[s.id] else { return nil }
      return SearchScope(
        id: s.id.uuidString, root: root, output: organizer.folder(root, s.id, nil),
        exclusions: s.exclusions ?? [])
    }
  }
  var excluded: Set<String> { sources.first { $0.id == active }?.exclusions ?? [] }
  var root: URL? { active.flatMap { locations[$0] } }
  var backReturnsHome: Bool {
    guard let folder, let root else { return true }
    return folder.standardizedFileURL.path == root.standardizedFileURL.path
  }
  var visible: [Entry] { items.filter { $0.matches(filter) } }
  var chosen: Entry? { items.first { $0.id == selected } }
  let store: UserDefaults
  init(store: UserDefaults = .standard) {
    self.store = store
    do {
      sources = try LibraryCore.load(store)
      for s in sources { try? connect(s) }
      if let first = sources.first { select(first) }
    } catch {
      readable = false
      notice = "无法读取已添加的文件夹列表，已暂停写入。"
    }
  }
  func connect(_ source: Source) throws {
    guard locations[source.id] == nil else { return }
    let result = try source.resolve()
    if result.url.startAccessingSecurityScopedResource() { scopes[source.id] = result.url }
    locations[source.id] = result.url
    if result.stale, let i = sources.firstIndex(where: { $0.id == source.id }) {
      sources[i] = try Source(result.url, id: source.id)
      sources[i].exclusions = source.exclusions
      try save(sources, store)
    }
  }
  func choose() -> FolderSelection? {
    guard readable else {
      notice = "无法读取已添加的文件夹列表"
      return nil
    }
    let p = NSOpenPanel()
    p.canChooseFiles = false
    p.canChooseDirectories = true
    p.allowsMultipleSelection = true
    p.prompt = "添加文件夹"
    guard p.runModal() == .OK else { return nil }
    return FolderSelection(urls: p.urls)
  }
  func add(_ selected: [URL: Set<String>]) {
    var first: Source?
    var skipped = [String]()
    for url in selected.keys.sorted(by: { $0.pathComponents.count < $1.pathComponents.count }) {
      do {
        if locations.values.contains(where: { overlap($0, url) }) {
          skipped.append(url.lastPathComponent)
          continue
        }
        var s = try Source(url)
        s.exclusions = selected[url]
        try connect(s)
        try save(sources + [s], store)
        sources.append(s)
        if first == nil { first = s }
      } catch { skipped.append(url.lastPathComponent) }
    }
    if let first { select(first) }
    if !skipped.isEmpty { notice = "文件夹已添加、与现有文件夹重叠或无法访问：" + skipped.joined(separator: "、") }
  }
  func remove() {
    guard let id = active else { return }
    let next = sources.filter { $0.id != id }
    do { try save(next, store) } catch {
      notice = error.localizedDescription
      return
    }
    sources = next
    scopes.removeValue(forKey: id)?.stopAccessingSecurityScopedResource()
    locations[id] = nil
    reset()
    active = nil
    folder = nil
    if let s = next.first { select(s) }
  }
  func reset() {
    job?.cancel()
    items = []
    selected = nil
    filter = ""
    problem = nil
    busy = false
  }
  func select(_ s: Source) {
    reset()
    active = s.id
    folder = nil
    do {
      try connect(s)
      if let root { show(root) }
    } catch { problem = "文件夹授权已失效。请移除后重新添加。" }
  }
  func refresh() {
    if let folder {
      show(folder)
    } else if let s = sources.first(where: { $0.id == active }) {
      select(s)
    }
  }
  func show(_ url: URL) {
    guard let root else { return }
    reset()
    folder = url
    busy = true
    job = Task {
      let task = Task.detached(priority: .userInitiated) { try listing(root, url) }
      do {
        let result = try await withTaskCancellationHandler(
          operation: { try await task.value }, onCancel: { task.cancel() })
        guard !Task.isCancelled else { return }
        items = result.filter { entry in
          let path = entry.url.pathComponents.dropFirst(root.pathComponents.count).joined(
            separator: "/")
          return !isExcluded(path, from: excluded)
        }
      } catch {
        guard !Task.isCancelled else { return }
        problem = "请检查磁盘连接或文件夹权限。" + error.localizedDescription
      }
      busy = false
    }
  }
}
