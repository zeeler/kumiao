import Foundation

enum ResultPresentation {
  static func folder(_ root: String, _ path: String) -> String {
    ([root] + path.split(separator: "/").dropLast().map(String.init)).filter { !$0.isEmpty }.joined(
      separator: "  ›  ")
  }
  static func clean(_ raw: String) -> String {
    let text = raw.replacingOccurrences(
      of: #"!?\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression
    )
    .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "<br>", with: "\n")
    return text.split(separator: "\n").flatMap { line in
      line.split(separator: "|").compactMap { part -> String? in
        let cell = part.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
          .replacingOccurrences(of: #"^#{1,6} +"#, with: "", options: .regularExpression)
        if cell.isEmpty || cell.range(of: #"^:?-{3,}:?$"#, options: .regularExpression) != nil {
          return nil
        }
        return cell
      }
    }.joined(separator: " · ")
  }
  static func ranges(_ text: String, _ terms: [String]) -> [Range<String.Index>] {
    var found = [Range<String.Index>]()
    for term in Set(terms) where !term.isEmpty {
      var start = text.startIndex
      while start < text.endIndex,
        let r = text.range(of: term, options: .caseInsensitive, range: start..<text.endIndex),
        r.upperBound > start
      {
        found.append(r)
        start = r.upperBound
      }
    }
    var result = [Range<String.Index>]()
    for r in found.sorted(by: { $0.lowerBound < $1.lowerBound }) {
      if let last = result.last, last.overlaps(r) {
        result[result.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
      } else {
        result.append(r)
      }
    }
    return result
  }
}
