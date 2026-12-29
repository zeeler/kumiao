import Foundation

public struct Source: Codable, Identifiable, Sendable {
  public let id: UUID
  public let name: String
  let bookmark: Data
  public var exclusions: Set<String>?
  public init(_ url: URL, id: UUID = UUID()) throws {
    self.id = id
    name = url.lastPathComponent
    bookmark = try url.bookmarkData(
      options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
      includingResourceValuesForKeys: nil, relativeTo: nil)
  }
  public func resolve() throws -> (url: URL, stale: Bool) {
    var stale = false
    let url = try URL(
      resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
      relativeTo: nil, bookmarkDataIsStale: &stale)
    return (url, stale)
  }
}
public func save(_ sources: [Source], _ store: UserDefaults = .standard) throws {
  store.set(try JSONEncoder().encode(sources), forKey: "roots")
}
public func load(_ store: UserDefaults = .standard) throws -> [Source] {
  guard let data = store.data(forKey: "roots") else { return [] }
  return try JSONDecoder().decode([Source].self, from: data)
}
func contains(_ root: URL, _ url: URL) -> Bool {
  url.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(
    with: root.resolvingSymlinksInPath().standardizedFileURL.pathComponents)
}
public func overlap(_ a: URL, _ b: URL) -> Bool { contains(a, b) || contains(b, a) }
public struct Entry: Identifiable, Sendable {
  public let url: URL
  public var id: URL { url }
  public let folder: Bool
  public let size: Int
  public let modified: Date?
  public var supported: Bool {
    !folder
      && ["docx", "pptx", "xlsx", "pdf", "md", "txt"].contains(url.pathExtension.lowercased())
  }
  public func matches(_ text: String) -> Bool {
    text.isEmpty || url.lastPathComponent.localizedStandardContains(text)
  }
}
public func listing(_ root: URL, _ folder: URL) throws -> [Entry] {
  guard contains(root, folder) else { throw CocoaError(.fileReadNoPermission) }
  let keys: Set<URLResourceKey> = [
    .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isRegularFileKey, .isAliasFileKey,
    .fileSizeKey, .contentModificationDateKey,
  ]
  let urls = try FileManager.default.contentsOfDirectory(
    at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
  return try urls.compactMap { url -> Entry? in
    try Task.checkCancellation()
    let v = try url.resourceValues(forKeys: keys)
    guard v.isSymbolicLink != true, v.isAliasFile != true, v.isPackage != true,
      v.isDirectory == true || v.isRegularFile == true
    else { return nil }
    return Entry(
      url: url, folder: v.isDirectory == true, size: v.fileSize ?? 0,
      modified: v.contentModificationDate)
  }.sorted { a, b in
    a.folder != b.folder
      ? a.folder
      : a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent)
        == .orderedAscending
  }
}
