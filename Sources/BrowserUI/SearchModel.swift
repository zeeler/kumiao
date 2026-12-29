import LibraryCore
import SwiftUI

@MainActor final class SearchModel: ObservableObject {
  let index: SearchIndex
  let sources: [SearchScope]
  let unavailable: Int
  @Published var natural = false
  @Published var question = ""
  @Published var lastQuestion = ""
  @Published var plan: QueryPlan?
  @Published var planning = false
  @Published var aiError = ""
  @Published var history = [String]()
  @Published var follow = false
  @Published var query = ""
  @Published private(set) var omitted = Set<String>()
  private var original: SearchResults?
  func omit(_ file: SearchFile) {
    if original == nil { original = result }
    omitted.insert(file.id)
    result = SearchResults(result.files.filter { $0.id != file.id })
  }
  func restoreResults() {
    if let original { result = original }
    original = nil
    omitted = []
  }
  func related(_ file: SearchFile) async throws -> [SearchFile] {
    guard !file.group.isEmpty else { return [] }
    let database = index
    let ids = Set(result.files.map(\.id)).union(omitted)
    let valid = Set(sources.map(\.id))
    return try await Task.detached {
      try database.search("").files.filter {
        valid.contains($0.scope) && $0.group == file.group && !ids.contains($0.id)
      }
    }.value
  }
  var shown: [SearchFile] { result.displayed(natural && plan?.unique == true) }
  var conditions: String {
    var region = sources.first { $0.id == scope }?.root.lastPathComponent ?? LibraryCopy.allFolders
    if !omitted.isEmpty { region += " · 手动排除 " + String(omitted.count) + " 份" }
    if natural, let plan { return region + " · " + plan.summary }
    return region + " · " + (every ? "全部词" : "任一词") + " · " + (format.isEmpty ? "全部格式" : format)
      + " · " + submitted
  }
  func report() -> String {
    result.markdown(
      question: natural ? lastQuestion : submitted, conditions: conditions, coverage: coverage,
      missing: unavailable, sources: sources, uniqueOnly: natural && plan?.unique == true)
  }
  func ask(_ client: Planner) async {
    guard !planning, !busy else { return }
    planning = true
    aiError = ""
    defer { planning = false }
    do {
      let input = question
      let p = try await client.plan(input, previous: follow ? plan : nil)
      try Task.checkCancellation()
      if !follow { history = [] }
      lastQuestion = input
      history.append(input)
      question = ""
      follow = true
      await apply(p)
    } catch { aiError = error.localizedDescription }
  }
  func apply(_ p: QueryPlan) async {
    do { try p.validate() } catch {
      aiError = error.localizedDescription
      return
    }
    plan = p
    aiError = ""
    tab = ["files", "duplicates", "versions", "pending"].firstIndex(of: p.view) ?? 0
    await execute()
  }
  @Published var every = false
  @Published var scope = ""
  @Published var format = ""
  @Published var tab = 0
  @Published var busy = false
  @Published var errorText = ""
  @Published var ready = false
  @Published var coverage = Coverage()
  @Published var result = SearchResults()
  @Published var submitted = ""
  init(_ sources: [SearchScope], missing: Int = 0, index: SearchIndex = SearchIndex()) {
    self.sources = sources
    self.index = index
    unavailable = missing
  }
  func origin(_ f: SearchFile) -> SearchScope? { sources.first { $0.id == f.scope } }
  func execute(
    refresh: Bool = false, rebuild: Bool = false, edit: SearchFile? = nil, group: String = "",
    revision: String = ""
  ) async {
    guard !busy else { return }
    busy = true
    errorText = ""
    defer { busy = false }
    let current = natural ? plan : nil
    let text = query
    let all = every
    let source = scope
    let ext = format
    let db = index
    let roots = sources
    let sync = refresh || rebuild || !ready
    let worker = Task.detached(priority: .userInitiated) { () -> (Coverage?, SearchResults) in
      if let edit { try db.setVersion(edit, group: group, revision: revision) }
      let report = sync ? try db.sync(roots, force: rebuild) : nil
      if let current {
        return (
          report, try db.search(plan: current, scope: source.isEmpty ? nil : source, sources: roots)
        )
      }
      return try (
        report,
        db.search(
          text, all: all, scope: source.isEmpty ? nil : source, format: ext.isEmpty ? nil : ext)
      )
    }
    do {
      let response = try await withTaskCancellationHandler(
        operation: { try await worker.value }, onCancel: { worker.cancel() })
      if let report = response.0 { coverage = report }
      restoreResults()
      result = response.1
      ready = true
      submitted = text
    } catch is CancellationError {} catch {
      errorText = error.localizedDescription
      restoreResults()
      result = SearchResults()
      ready = false
    }
  }
}
