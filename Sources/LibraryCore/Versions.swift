import Foundation

struct Revision: Codable, Sendable {
  var group: String
  var revision: String
  var evidence: String
  var trusted: Bool
  static func identify(_ path: String, _ text: String) -> Revision {
    func capture(_ pattern: String, _ value: String) -> String? {
      guard
        let re = try? NSRegularExpression(
          pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]),
        let m = re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
        let r = Range(m.range(at: 1), in: value)
      else { return nil }
      return String(value[r])
    }
    let number = capture(
      #"^[ \t]*(?:制度|文档|文件|规范|标准)编号[ \t]*[:：][ \t]*([\p{L}0-9._/-]+)[ \t]*$"#, text)
    let rev = capture(
      #"^[ \t]*(?:版本号?|修订号|修订版)[ \t]*[:：][ \t]*v?([0-9]+(?:\.[0-9]+)*)[ \t]*$"#, text)
    if let number, let rev {
      return Revision(
        group: number, revision: rev, evidence: "正文编号 " + number + " · 修订号 " + rev, trusted: true)
    }
    let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    let suffix = #"(?i)[\s_.-]*(?:v(?:ersion)?|版本|修订版?)[ _-]*([0-9]+(?:\.[0-9]+)*)$"#
    let tag = capture(suffix, stem)
    let name = stem.replacingOccurrences(of: suffix, with: "", options: .regularExpression)
    return Revision(
      group: number ?? name, revision: rev ?? tag ?? "",
      evidence: number != nil ? "正文编号，缺少明确修订号" : tag != nil ? "文件名版本后缀" : "仅名称线索", trusted: false)
  }
}
public struct SearchFile: Identifiable, Sendable {
  public let id, scope, path, hash, snippet, location: String
  public var position: String { Self.position(location) }
  static func position(_ location: String) -> String {
    let parts = location.split(separator: ":", maxSplits: 1)
    guard parts.count == 2 else { return location }
    let n = parts[1]
    switch parts[0] {
    case "paragraph": return "第 " + n + " 段"
    case "slide": return "幻灯片 " + n
    case "table": return "表 " + n
    case "page": return "第 " + n + " 页"
    case "sheet": return "工作表 " + n.replacingOccurrences(of: "!", with: " · ")
    default: return location
    }
  }
  public let partial: Bool
  let key: String
  let version: Revision
  public var group: String { version.group }
  public var revision: String { version.revision }
  public var evidence: String { version.evidence }
  public var manual: Bool { version.evidence == "人工确认" }
}
public struct VersionGroup: Identifiable, Sendable {
  public let id: String
  public let files: [SearchFile]
  public let count: Int
  public let conflict: Bool
}
public struct SearchResults: Sendable {
  public let files: [SearchFile]
  public let unique: Int
  public let duplicates: [VersionGroup]
  public var confirmed = [VersionGroup]()
  public var pending = [VersionGroup]()
  public init(_ files: [SearchFile] = []) {
    self.files = files
    let hashes = Dictionary(grouping: files, by: { $0.hash })
    unique = hashes.count
    duplicates = hashes.filter { $0.value.count > 1 }.map {
      VersionGroup(id: $0.key, files: $0.value, count: $0.value.count, conflict: false)
    }.sorted { $0.id < $1.id }
    let groups = Dictionary(grouping: files.filter { !$0.group.isEmpty }, by: { $0.group })
    for key in groups.keys.sorted() {
      guard let entries = groups[key], Set(entries.map(\.hash)).count > 1 else { continue }
      let byVersion = Dictionary(
        grouping: entries.filter { $0.version.trusted }, by: { $0.revision })
      let conflict = Set(
        byVersion.filter { Set($0.value.map(\.hash)).count > 1 && !$0.value.allSatisfy(\.manual) }
          .keys)
      let valid = entries.filter { $0.version.trusted && !conflict.contains($0.revision) }
      let count = Set(valid.map(\.revision)).count
      if count > 1 && Set(valid.map(\.hash)).count > 1 {
        confirmed.append(VersionGroup(id: key, files: valid, count: count, conflict: false))
      }
      if valid.count != entries.count {
        pending.append(VersionGroup(id: key, files: entries, count: 0, conflict: !conflict.isEmpty))
      }
    }
  }
}
