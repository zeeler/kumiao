import Foundation

public func isExcluded(_ path: String, from rules: Set<String>) -> Bool {
  rules.contains { path == $0 || path.hasPrefix($0 + "/") }
}
func ignored(_ entry: Entry) -> Bool {
  let name = entry.url.lastPathComponent
  if name.hasPrefix("~$") || name.hasPrefix(".~") { return true }
  if entry.folder {
    return FileManager.default.fileExists(
      atPath: entry.url.appendingPathComponent(".kumio-manifest.json").path)
  }
  return name.range(of: #"^检索报告-[a-fA-F0-9]{8}\.md$"#, options: .regularExpression) != nil
}
public struct Inventory: Sendable {
  public var folders = [String]()
  public var paths = [String]()
  public var skipped = 0
  public var inaccessible = [String]()
  public var counts: [String: Int] {
    Dictionary(grouping: paths) { ($0 as NSString).pathExtension.lowercased() }.mapValues(\.count)
  }
  public init(_ root: URL, excluding rules: Set<String> = []) throws {
    try visit(root, root, "", rules)
  }
  private mutating func visit(_ root: URL, _ dir: URL, _ prefix: String, _ rules: Set<String>)
    throws
  {
    for item in try listing(root, dir) {
      let path = prefix + item.url.lastPathComponent
      if isExcluded(path, from: rules) || ignored(item) { continue }
      if item.folder {
        folders.append(path)
        do { try visit(root, item.url, path + "/", rules) } catch is CancellationError {
          throw CancellationError()
        } catch { inaccessible.append(path) }
      } else if item.supported {
        paths.append(path)
      } else {
        skipped += 1
      }
    }
  }
}
