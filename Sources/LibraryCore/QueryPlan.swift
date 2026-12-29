import Foundation

public struct QueryPlan: Codable, Equatable, Sendable {
  public static let formats = ["md", "txt", "docx", "xlsx", "pptx", "pdf"]
  public var topics = [[String]]()
  public var match = "any", format = "", exclude = [String](), from = "", to = "", sort = "none",
    unique = false, view = "files"
  public init() {}
  public static func day(_ date: Date) -> String {
    let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }
  public func validate() throws {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    f.isLenient = false
    for value in [from, to] where !value.isEmpty {
      guard let date = f.date(from: value), f.string(from: date) == value else {
        throw Issue("修改日期应为有效的 YYYY-MM-DD")
      }
    }
    guard from.isEmpty || to.isEmpty || from <= to,
      ["any", "all"].contains(match), ["newest", "oldest", "none"].contains(sort),
      ["files", "duplicates", "versions", "pending"].contains(view),
      format.isEmpty || Self.formats.contains(format), !exclude.contains(format),
      exclude.count <= 6, exclude.allSatisfy(Self.formats.contains), topics.count <= 8,
      topics.allSatisfy({ group in
        (1...5).contains(group.count)
          && group.allSatisfy { term in
            !term.trimmingCharacters(in: .whitespaces).isEmpty && term.count <= 80
              && term.rangeOfCharacter(from: .controlCharacters) == nil
          }
      })
    else { throw Issue("查询条件不支持或存在冲突，请调整后重试。") }
  }
  public var summary: String {
    var parts = [
      topics.isEmpty
        ? "全部主题"
        : topics.map { $0.joined(separator: " / ") }.joined(
          separator: match == "all" ? " 且 " : " 或 ")
    ]
    if !format.isEmpty { parts.append(format.uppercased()) }
    if !exclude.isEmpty { parts.append("排除 " + exclude.joined(separator: "、")) }
    if !from.isEmpty { parts.append("修改自 " + from) }
    if !to.isEmpty { parts.append("修改至 " + to) }
    if sort != "none" { parts.append(sort == "newest" ? "最新在前" : "最早在前") }
    if unique { parts.append("隐藏副本") }
    return parts.joined(separator: " · ")
  }
}
extension SearchIndex {
  public func search(plan: QueryPlan, scope: String?, sources: [SearchScope]) throws
    -> SearchResults
  {
    try plan.validate()
    let files = try search(
      "", all: plan.match == "all", scope: scope, format: plan.format.isEmpty ? nil : plan.format,
      topics: plan.topics
    ).files
    var dates = [String: String]()
    var filtered = [SearchFile]()
    for file in files {
      if plan.exclude.contains((file.path as NSString).pathExtension.lowercased()) { continue }
      if !plan.from.isEmpty || !plan.to.isEmpty || plan.sort != "none" {
        guard
          let url = sources.first(where: { $0.id == file.scope })?.root.appendingPathComponent(
            file.path),
          let date = try url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate
        else { throw Issue("无法读取修改时间，请刷新索引。") }
        let day = QueryPlan.day(date)
        if (!plan.from.isEmpty && day < plan.from) || (!plan.to.isEmpty && day > plan.to) {
          continue
        }
        dates[file.id] = ISO8601DateFormatter().string(from: date)
      }
      filtered.append(file)
    }
    if plan.sort != "none" {
      filtered.sort { a, b in
        let lhs = dates[a.id] ?? ""
        let rhs = dates[b.id] ?? ""
        return plan.sort == "newest" ? lhs > rhs : lhs < rhs
      }
    }
    return SearchResults(filtered)
  }
}
