import Foundation

extension SearchResults {
  public func displayed(_ uniqueOnly: Bool) -> [SearchFile] {
    guard uniqueOnly else { return files }
    var seen = Set<String>()
    return files.filter { seen.insert($0.hash).inserted }
  }
  public var answer: String {
    let count = confirmed.reduce(0) { $0 + $1.count }
    return
      "命中 \(files.count) 份，去重后 \(unique) 份。已确认 \(confirmed.count) 组多版本文档，共 \(count) 版。另有 \(pending.count) 组待核对。"
  }
  public func markdown(
    question: String, conditions: String, coverage: Coverage, missing: Int, sources: [SearchScope],
    uniqueOnly: Bool = false
  ) -> String {
    func safe(_ value: String) -> String {
      value.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "[", with: "&#91;")
        .replacingOccurrences(of: "\u{60}", with: "&#96;")
    }
    func label(_ f: SearchFile) -> String {
      let root = sources.first { $0.id == f.scope }?.root.lastPathComponent ?? ""
      return safe(root + " / " + f.path) + " (" + f.scope.prefix(8) + ")"
    }
    var lines = [
      "# 库苗检索报告", "", ISO8601DateFormatter().string(from: Date()), "", "问题或关键词：" + safe(question),
      "", "条件：" + safe(conditions), "",
      "全库索引 \(coverage.indexed) 份，其中部分解析 \(coverage.partial) 份。无法访问目录 \(missing) 个，其他未覆盖项 \(coverage.issues.count) 个。",
      "", "## 统计", "", answer, "", "以下统计仅覆盖当前检索条件。副本按原件 SHA-256 区分。",
    ]
    for g in confirmed + pending {
      lines += ["", "### " + safe(g.id) + (g.count > 0 ? " · \(g.count) 版" : " · 待核对")]
      for f in g.files {
        lines.append("- " + label(f) + " · " + safe(f.revision + " " + f.evidence))
      }
    }
    if !duplicates.isEmpty {
      lines += ["", "## 重复文件"]
      for g in duplicates { lines.append("- " + g.files.map(label).joined(separator: "、")) }
    }
    lines += ["", "## 命中来源"]
    for f in displayed(uniqueOnly) {
      lines += [
        "", "- " + label(f) + " " + safe(f.position) + (f.partial ? "（部分解析）" : ""),
        "  - SHA-256：\(f.hash)",
      ]
      if !f.snippet.isEmpty { lines.append("  - 摘录：" + safe(f.snippet)) }
    }
    if !coverage.issues.isEmpty {
      lines += ["", "## 未覆盖项"] + coverage.issues.map { "- " + safe($0) }
    }
    return lines.joined(separator: "\n") + "\n"
  }
}
