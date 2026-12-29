import Darwin
import Foundation

public struct Report: Sendable {
  public var changed = false
  public var written = 0, unchanged = 0, skipped = 0
  public var conflicts = [String: URL]()
  public var failures = [String]()
  public var issues = [String]()
  public var summary: String {
    "生成 \(written) · 未变 \(unchanged) · 跳过 \(skipped) · 失败 \(failures.count)"
  }
}
private struct Stamp: Codable {
  let id, hash, parser: String
  let files: [String: String]
  let warnings: [String]
}

private let fm = FileManager.default
private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
private func ensure(_ folder: URL) throws {
  guard (try? fm.destinationOfSymbolicLink(atPath: folder.path)) == nil else {
    throw Issue("输出目录不能是链接")
  }
  try fm.createDirectory(at: folder, withIntermediateDirectories: true)
}
private func verify(_ target: URL, _ package: Bool) throws -> [String: String] {
  var files = [String: String]()
  func check(_ url: URL, _ path: String) throws {
    let attr = try url.resourceValues(forKeys: [
      .isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey,
    ])
    guard attr.isSymbolicLink != true else { throw Issue("输出包含链接") }
    if attr.isDirectory == true {
      guard path.isEmpty || path == "assets/" else { throw Issue("存在用户目录，已保留") }
      for child in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
        let name = child.lastPathComponent
        if name == ".DS_Store" { continue }
        try check(child, path + name + (name == "assets" ? "/" : ""))
      }
    } else if attr.isRegularFile == true {
      files[path] = digest(try Data(contentsOf: url))
    } else {
      throw Issue("无法校验整理稿")
    }
  }
  try check(target, package ? "" : "index.md")
  return files
}
private func convert(
  _ file: URL, _ relative: String, _ parent: URL, _ alias: String, _ report: inout Report,
  _ requestedNotes: Bool?, allowCopy: Bool = true
) throws -> Stamp {
  let name = file.lastPathComponent
  let ext = file.pathExtension.lowercased()
  let package = !["txt", "md"].contains(ext)
  let target = parent.appendingPathComponent(package ? name : name + ".md")
  let side = parent.appendingPathComponent(".kumio-" + digest(Data(name.utf8)) + ".json")
  let previous = try? JSONDecoder().decode(Stamp.self, from: Data(contentsOf: side))
  let notes = requestedNotes ?? (previous?.parser == "0.2.0+notes")
  let parser = notes && ext == "pptx" ? "0.2.0+notes" : "0.2.0"
  let attr = try file.resourceValues(forKeys: [
    .creationDateKey, .contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey,
  ])
  guard attr.isSymbolicLink != true, (attr.fileSize ?? 0) <= 128 * 1024 * 1024 else {
    throw Issue("链接或文件超过 128 MiB")
  }
  let data = try Data(contentsOf: file)
  let hash = digest(data)
  if exists(target) {
    guard let old = previous else { throw Issue("同名文件已保留，未覆盖") }
    guard (try? verify(target, package)) == old.files else {
      guard allowCopy else { throw Issue("冲突副本也已修改，已保留两份手工稿") }
      let conflicts = parent.appendingPathComponent(".kumio-conflicts")
      try ensure(conflicts)
      let dir = conflicts.appendingPathComponent(digest(Data((relative + hash).utf8)))
      try ensure(dir)
      var separate = Report()
      _ = try convert(file, relative, dir, alias, &separate, notes, allowCopy: false)
      report.conflicts[relative] = dir
      throw Issue("保留手工稿，新稿已另存为冲突副本")
    }
    if old.hash == hash && old.parser == parser {
      report.unchanged += 1
      report.issues += old.warnings.map { relative + " · " + $0 }
      return old
    }
  }
  let doc = try Document.parse(data, ext)
  guard !doc.blocks.isEmpty else { throw Issue(doc.warnings.first ?? "无可提取内容") }
  let id = previous?.id ?? UUID().uuidString
  let formatter = ISO8601DateFormatter()
  var lines = [
    "---", "schema_version: \"1.0\"", "id: " + quote(id), "type: document",
    "title: " + quote(doc.properties["title"] ?? name), "source:", "  library: " + quote(alias),
    "  path: " + quote(relative), "  filename: " + quote(name), "  format: " + ext,
    "  size_bytes: \(data.count)", "  sha256: " + quote(hash), "file:",
  ]
  for (key, date) in [
    ("created_at", attr.creationDate), ("modified_at", attr.contentModificationDate),
  ] { if let date { lines.append("  " + key + ": " + quote(formatter.string(from: date))) } }
  if !doc.properties.isEmpty {
    lines.append("document:")
    for k in doc.properties.keys.sorted() {
      lines.append("  " + k + ": " + quote(doc.properties[k]!))
    }
  }
  lines += [
    "processing:", "  parser_version: " + quote(parser),
    "  extracted_at: " + quote(formatter.string(from: Date())),
    "  status: " + (doc.warnings.isEmpty ? "completed" : "partial"),
  ]
  if !doc.warnings.isEmpty {
    lines.append("  warnings:")
    lines += doc.warnings.map { "    - " + quote($0) }
  }
  let md = lines.joined(separator: "\n") + "\n---\n\n" + doc.blocks.joined(separator: "\n\n") + "\n"
  let encoder = JSONEncoder()
  encoder.keyEncodingStrategy = .convertToSnakeCase
  encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
  var files = doc.images
  if notes && !doc.notes.isEmpty {
    files["speaker-notes.txt"] = Data(doc.notes.joined(separator: "\n\n").utf8)
  }
  files["index.md"] = Data(md.utf8)
  if package {
    files["metadata.json"] = try encoder.encode(
      Metadata(
        schemaVersion: "1.0", documentId: id, assets: doc.assets, properties: doc.properties,
        sheets: doc.sheets))
  }
  let stamp = Stamp(
    id: id, hash: hash, parser: parser, files: files.mapValues(digest), warnings: doc.warnings)
  let staging = parent.appendingPathComponent(".stage-" + UUID().uuidString)
  defer { try? fm.removeItem(at: staging) }
  for (path, bytes) in files {
    let url = package ? staging.appendingPathComponent(path) : staging
    try ensure(url.deletingLastPathComponent())
    try bytes.write(to: url, options: .withoutOverwriting)
  }
  try Task.checkCancellation()
  if exists(target) {
    guard let previous, try verify(target, package) == previous.files else {
      throw Issue("整理期间文件已被修改")
    }
    _ = try fm.replaceItemAt(target, withItemAt: staging)
  } else {
    try fm.moveItem(at: staging, to: target)
  }
  try encoder.encode(stamp).write(to: side, options: .atomic)
  report.written += 1
  report.issues += doc.warnings.map { relative + " · " + $0 }
  return stamp
}

private func fingerprint(_ file: URL) throws -> String {
  var info = stat()
  guard lstat(file.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
    throw Issue("无法读取文件信息")
  }
  return
    "\(info.st_ino)-\(info.st_size)-\(info.st_mtimespec.tv_sec)-\(info.st_mtimespec.tv_nsec)-\(info.st_ctimespec.tv_sec)-\(info.st_ctimespec.tv_nsec)"
}
public func exportFolder(
  _ root: URL, to output: URL, includeNotes: Bool = false,
  automatic: Bool = false, excluding rules: Set<String> = [], retry: String? = nil,
  progress: @Sendable (String) -> Void = { _ in }
) throws -> Report {
  guard !overlap(root, output) else { throw Issue("来源和输出目录不能互相包含") }
  try ensure(output)
  let manifestURL = output.appendingPathComponent(".kumio-manifest.json")
  let old = try? JSONDecoder().decode(
    [String: [String: String]].self, from: Data(contentsOf: manifestURL))
  var report = Report()
  var manifest = retry == nil ? [:] : (old ?? [:]).filter { !isExcluded($0.key, from: rules) }
  if retry != nil && old == nil { throw Issue("找不到原整理清单，请重新整理整个文件夹。") }
  var retried = false
  func visit(_ folder: URL, _ dest: URL, _ prefix: String) throws {
    for e in try listing(root, folder) {
      try Task.checkCancellation()
      let name = e.url.lastPathComponent
      let path = prefix + name
      if isExcluded(path, from: rules) || ignored(e) { continue }
      if let retry, path != retry && !(e.folder && retry.hasPrefix(path + "/")) { continue }
      if path == retry {
        retried = true
        manifest[path] = nil
      }
      var attempted: String?
      do {
        if e.folder {
          let next = dest.appendingPathComponent(name)
          try ensure(next)
          try visit(e.url, next, path + "/")
        } else if e.supported && !name.hasPrefix("~$") {
          let before = try fingerprint(e.url)
          attempted = before
          if automatic, let cached = old?[path], cached["status"] == "failed",
            cached["stamp"] == before, let until = Double(cached["retry"] ?? ""),
            until > Date().timeIntervalSince1970
          {
            manifest[path] = cached
            report.issues.append(path + " · " + (cached["reason"] ?? "稍后重试"))
            continue
          }
          if automatic, let cached = old?[path], cached["stamp"] == before, cached["sha256"] != nil
          {
            let leaf =
              ["txt", "md"].contains(e.url.pathExtension.lowercased())
              ? name + ".md" : name + "/index.md"
            if exists(dest.appendingPathComponent(leaf)) {
              manifest[path] = cached
              report.unchanged += 1
              if let warning = cached["warning"] { report.issues.append(path + " · " + warning) }
              continue
            }
          }
          progress(path)
          let record = try autoreleasepool {
            try convert(
              e.url, path, dest, root.lastPathComponent, &report,
              automatic || retry != nil ? nil : includeNotes)
          }
          guard try fingerprint(e.url) == before else { throw Issue("文件正在修改，将在下次检查时重试") }
          manifest[path] = [
            "stamp": before,
            "id": record.id, "sha256": record.hash,
            "status": record.warnings.isEmpty ? "completed" : "partial",
          ]
          if !record.warnings.isEmpty {
            manifest[path]?["warning"] = record.warnings.joined(separator: " · ")
          }
        } else {
          report.skipped += 1
        }
      } catch is CancellationError { throw CancellationError() } catch {
        manifest[path] = ["status": "failed", "reason": error.localizedDescription]
        if let dir = report.conflicts[path] { manifest[path]?["copyID"] = dir.lastPathComponent }
        if let attempted {
          manifest[path]?["stamp"] = attempted
          manifest[path]?["retry"] = String(Date().addingTimeInterval(300).timeIntervalSince1970)
        }
        report.issues.append(path + " · " + error.localizedDescription)
      }
    }
  }
  try visit(root, output, "")
  if retry != nil && !retried { throw Issue("文件已移除或无法访问，请刷新。") }
  report.failures = manifest.filter { $0.value["status"] == "failed" }.keys.sorted()
  for path in report.failures {
    if let key = manifest[path]?["copyID"], key.count == 64, key.allSatisfy({ $0.isHexDigit }),
      !path.split(separator: "/").contains("..")
    {
      report.conflicts[path] = output.appendingPathComponent(path).deletingLastPathComponent()
        .appendingPathComponent(".kumio-conflicts").appendingPathComponent(key)
    }
  }
  if retry != nil {
    for path in report.failures where path != retry {
      report.issues.append(path + " · " + (manifest[path]?["reason"] ?? "未完成"))
    }
  }
  try Task.checkCancellation()
  report.changed = old != manifest || report.written > 0
  if automatic && !report.changed { return report }
  try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys, .prettyPrinted])
    .write(to: manifestURL, options: .atomic)
  return report
}

func verifiedDraft(_ file: SearchFile, scope: SearchScope) -> Bool {
  let relative = scope.output.appendingPathComponent(file.path)
  let parent = relative.deletingLastPathComponent()
  let name = relative.lastPathComponent
  let marker = parent.appendingPathComponent(".kumio-" + digest(Data(name.utf8)) + ".json")
  let draft =
    ["md", "txt"].contains(relative.pathExtension.lowercased())
    ? relative.appendingPathExtension("md") : relative.appendingPathComponent("index.md")
  guard contains(scope.output, marker), contains(scope.output, draft),
    let data = try? Data(contentsOf: marker),
    let stamp = try? JSONDecoder().decode(Stamp.self, from: data),
    stamp.hash == file.hash, let body = try? Data(contentsOf: draft)
  else { return false }
  return stamp.files["index.md"] == digest(body)
}
