import Foundation

public struct Draft: Identifiable, Sendable {
  public let url: URL
  public let path: String
  public var id: String { path }
  public var originalName: String { (path as NSString).lastPathComponent }
  public var displayName: String { (originalName as NSString).deletingPathExtension + ".md" }
  public func matches(_ query: String) -> Bool {
    query.isEmpty || path.localizedStandardContains(query)
      || displayName.localizedStandardContains(query)
  }
  public static func catalog(_ root: URL) throws -> [Draft] {
    var docs = [Draft]()
    func visit(_ dir: URL, _ prefix: String) throws {
      let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
      for url in try FileManager.default.contentsOfDirectory(
        at: dir, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
      {
        try Task.checkCancellation()
        let v = try url.resourceValues(forKeys: keys)
        guard v.isSymbolicLink != true else { continue }
        let name = url.lastPathComponent
        if v.isDirectory == true {
          try visit(url, prefix + name + "/")
        } else if v.isRegularFile == true && url.pathExtension.lowercased() == "md" {
          let path =
            name == "index.md" && !prefix.isEmpty
            ? String(prefix.dropLast()) : prefix + url.deletingPathExtension().lastPathComponent
          docs.append(Draft(url: url, path: path))
        }
      }
    }
    try visit(root, "")
    return docs.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
  }
}
public enum Reading: Equatable, Sendable {
  case heading(String, Int)
  case text(String)
  case code(String)
  case picture(String, String)
  case table([[String]])
  public static func imageURL(_ path: String, _ dir: URL) -> URL? {
    let parts = path.components(separatedBy: "/")
    guard parts.count == 2, parts[0] == "assets", !parts[1].hasPrefix("."), !parts[1].isEmpty else {
      return nil
    }
    let url = dir.appendingPathComponent(path)
    guard contains(dir, url),
      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    else { return nil }
    return url
  }
  public static func parse(_ source: String) -> [Reading] {
    parseLocated(source, location: "", fragment: "").0
  }
  public static func parseLocated(_ source: String, location: String, fragment: String) -> (
    [Reading], Int?
  ) {
    var first: Int?
    var exact: Int?
    var active = false
    let piece = String(fragment.split(separator: "\n").max(by: { $0.count < $1.count }) ?? "")
      .trimmingCharacters(in: .whitespaces)
    let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    var i = 0
    if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { i = end + 1 }
    var output = [Reading]()
    func cells(_ s: String) -> [String] {
      s.replacingOccurrences(of: "\\|", with: "\u{1f}").dropFirst().dropLast().components(
        separatedBy: "|"
      ).map {
        $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{1f}", with: "|")
          .replacingOccurrences(of: "<br>", with: "\n")
      }
    }
    while i < lines.count {
      let line = lines[i].trimmingCharacters(in: .whitespaces)
      i += 1
      if line.hasPrefix("<!-- kumio:block ") {
        active = !location.isEmpty && line.hasSuffix(" loc=" + location + " -->")
        continue
      }
      if line.isEmpty { continue }
      if active {
        if first == nil { first = output.count }
        if exact == nil && !piece.isEmpty && line.contains(piece) { exact = output.count }
      }
      if line.hasPrefix("\u{60}\u{60}\u{60}") || line.hasPrefix("~~~") {
        let fence = String(line.prefix(while: { $0 == line.first }))
        let start = i
        while i < lines.count && !lines[i].hasPrefix(fence) { i += 1 }
        output.append(.code(lines[start..<i].joined(separator: "\n")))
        i += 1
      } else if line.hasPrefix("|"), line.hasSuffix("|"), line.count > 1, i < lines.count,
        lines[i].contains("---"), lines[i].contains("|"),
        lines[i].allSatisfy({ "| -:".contains($0) })
      {
        var rows = [cells(line)]
        i += 1
        while i < lines.count, lines[i].hasPrefix("|"), lines[i].hasSuffix("|"), lines[i].count > 1
        {
          rows.append(cells(lines[i]))
          i += 1
        }
        output.append(.table(rows))
      } else if line.hasPrefix("!["), let split = line.range(of: "]("), line.hasSuffix(")") {
        output.append(
          .picture(
            String(line[..<split.lowerBound].dropFirst(2)),
            String(line[split.upperBound...].dropLast())))
      } else {
        let level = line.prefix(while: { $0 == "#" }).count
        if (1...6).contains(level), line.dropFirst(level).first == " " {
          output.append(.heading(String(line.dropFirst(level + 1)), level))
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
          output.append(.text("•  " + line.dropFirst(2)))
        } else {
          output.append(.text(line))
        }
      }
    }
    return (output, exact ?? first)
  }
}

extension Draft {
  public static func active(_ root: URL) throws -> [Draft] {
    let url = root.appendingPathComponent(".kumio-manifest.json")
    let all = try catalog(root)
    guard FileManager.default.fileExists(atPath: url.path) else { return all }
    let current = try JSONDecoder().decode(
      [String: [String: String]].self, from: Data(contentsOf: url))
    return all.filter { draft in
      if current[draft.path] != nil { return true }
      let source = root.appendingPathComponent(draft.path)
      let marker = source.deletingLastPathComponent().appendingPathComponent(
        ".kumio-" + digest(Data(source.lastPathComponent.utf8)) + ".json")
      return !FileManager.default.fileExists(atPath: marker.path)
    }
  }
}
