import Darwin
import Foundation

public struct Report: Sendable {
  public var changed = false
  public var written = 0, unchanged = 0, skipped = 0
  public var issues = [String]()
  public var summary: String {
    "生成 \(written) · 未变 \(unchanged) · 跳过 \(skipped) · 提示 \(issues.count)"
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
  _ requestedNotes: Bool?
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
    guard let old = previous, try verify(target, package) == old.files else {
      throw Issue("已有同名内容或手工修改，保留原稿，未更新")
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
  automatic: Bool = false, progress: @Sendable (String) -> Void = { _ in }
) throws -> Report {
  guard !overlap(root, output) else { throw Issue("来源和输出目录不能互相包含") }
  try ensure(output)
  let manifestURL = output.appendingPathComponent(".kumio-manifest.json")
  let old = try? JSONDecoder().decode(
    [String: [String: String]].self, from: Data(contentsOf: manifestURL))
  var report = Report()
  var manifest = [String: [String: String]]()
  func visit(_ folder: URL, _ dest: URL, _ prefix: String) throws {
    for e in try listing(root, folder) {
      try Task.checkCancellation()
      let name = e.url.lastPathComponent
      let path = prefix + name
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
              e.url, path, dest, root.lastPathComponent, &report, automatic ? nil : includeNotes)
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
        if let attempted {
          manifest[path]?["stamp"] = attempted
          manifest[path]?["retry"] = String(Date().addingTimeInterval(300).timeIntervalSince1970)
        }
        report.issues.append(path + " · " + error.localizedDescription)
      }
    }
  }
  try visit(root, output, "")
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
