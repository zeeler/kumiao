import CArchive
import Foundation

extension XMLNode {
  fileprivate func nodes(_ names: String) -> [XMLNode] {
    let condition = names.split(separator: " ").map { "local-name()='\($0)'" }.joined(
      separator: " or ")
    return (try? nodes(forXPath: ".//*[\(condition)]")) ?? []
  }
  fileprivate func attr(_ name: String) -> String? {
    (self as? XMLElement)?.attributes?.first { $0.name == name }?.stringValue
  }
  fileprivate var text: String { nodes("t").map { $0.stringValue ?? "" }.joined() }
}
private func cell(_ s: String) -> String {
  s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>")
}
private func table(_ rows: [[String]]) -> String {
  guard let width = rows.map(\.count).max(), width > 0 else { return "" }
  var lines = rows.map { row in
    "| " + (row.map(cell) + Array(repeating: "", count: width - row.count)).joined(separator: " | ")
      + " |"
  }
  lines.insert("|" + String(repeating: " --- |", count: width), at: 1)
  return lines.joined(separator: "\n")
}
struct Office {
  var parts = [String: Data]()
  init(_ bytes: Data) throws {
    let bad = Issue("Office 文件损坏、加密或解压超过限制")
    try bytes.withUnsafeBytes { raw in
      guard let a = archive_read_new() else { throw bad }
      defer { archive_read_free(a) }
      guard archive_read_support_format_zip(a) == 0,
        archive_read_open_memory(a, raw.baseAddress, raw.count) == 0
      else { throw bad }
      var budget = 256 * 1024 * 1024
      var entry: OpaquePointer?
      while true {
        try Task.checkCancellation()
        let code = archive_read_next_header(a, &entry)
        if code == 1 { break }
        guard code == 0, let e = entry, let path = archive_entry_pathname(e) else { throw bad }
        let name = String(cString: path)
        guard name.hasSuffix(".xml") || name.hasSuffix(".rels") || name.contains("/media/") else {
          continue
        }
        let size = Int(archive_entry_size(e))
        guard size >= 0, size <= budget, size <= 64 * 1024 * 1024, parts.count < 20000,
          parts[name] == nil
        else { throw bad }
        budget -= size
        var data = Data(count: size)
        try data.withUnsafeMutableBytes { raw in
          var done = 0
          while done < size {
            let n = archive_read_data(a, raw.baseAddress!.advanced(by: done), size - done)
            guard n > 0 else { throw bad }
            done += n
          }
        }
        parts[name] = data
      }
    }
  }
  func xml(_ path: String) throws -> XMLDocument {
    guard let data = parts[path], let text = String(data: data, encoding: .utf8),
      !text.contains("<!DOCTYPE"), !text.contains("\0")
    else { throw Issue("缺少或不支持的 XML 部件 " + path) }
    return try XMLDocument(
      xmlString: text, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace])
  }
  func relations(_ path: String) throws -> [String: String] {
    let dir = (path as NSString).deletingLastPathComponent
    let rel = dir + "/_rels/" + (path as NSString).lastPathComponent + ".rels"
    guard parts[rel] != nil else { return [:] }
    var links = [String: String]()
    for node in try xml(rel).nodes("Relationship") {
      guard node.attr("TargetMode") != "External", let id = node.attr("Id"),
        let to = node.attr("Target"), !to.contains("://")
      else { continue }
      let full = (to.hasPrefix("/") ? to : "/" + dir + "/" + to)
      links[id] = String(
        URL(fileURLWithPath: full.removingPercentEncoding ?? full).standardizedFileURL.path
          .dropFirst())
    }
    return links
  }
  func pictures(_ node: XMLNode, _ links: [String: String], _ loc: String, _ d: inout Document) {
    for b in node.nodes("blip imagedata") {
      guard let id = b.attr("r:embed") ?? b.attr("r:id"), let path = links[id],
        let data = parts[path]
      else {
        d.warnings.append(loc + " 图片外链或缺失")
        continue
      }
      let alt =
        (try? b.nodes(
          forXPath:
            "ancestor::*[local-name()='pic' or local-name()='drawing'][1]//*[local-name()='cNvPr' or local-name()='docPr']"
        ).first?.attr("descr")) ?? node.nodes("docPr cNvPr").first?.attr("descr") ?? ""
      d.image(data, name: (path as NSString).lastPathComponent, loc: loc, alt: alt)
    }
    if !node.nodes("chart").isEmpty { d.warnings.append(loc + " 图表尚未解析") }
  }
  func parse(_ ext: String) throws -> Document {
    var d = Document()
    for path in ["docProps/core.xml", "docProps/app.xml"] where parts[path] != nil {
      if let meta = try? xml(path) {
        for (key, field) in [
          "title": "title", "creator": "author", "revision": "revision", "Application": "software",
          "Company": "organization", "created": "created", "modified": "modified",
          "subject": "subject", "keywords": "keywords",
        ] {
          if let value = meta.nodes(key).first?.stringValue, !value.isEmpty {
            d.properties[field] = value
          }
        }
      }
    }
    if ext == "docx" {
      let path = "word/document.xml"
      let doc = try xml(path)
      let links = try relations(path)
      var p = 0
      var t = 0
      for node in doc.nodes("body").first?.children ?? [] {
        try Task.checkCancellation()
        if node.localName == "p" {
          p += 1
          let loc = "paragraph:\(p)"
          let style = node.nodes("pStyle").first?.attr("w:val") ?? ""
          let heading =
            style.lowercased().hasPrefix("heading")
            ? String(repeating: "#", count: min(6, max(1, Int(style.suffix(1)) ?? 1))) + " " : ""
          d.add(heading + node.text, loc)
          pictures(node, links, loc, &d)
        } else if node.localName == "tbl" {
          t += 1
          let loc = "table:\(t)"
          d.add(table(node.nodes("tr").map { $0.nodes("tc").map(\.text) }), loc)
          pictures(node, links, loc, &d)
        } else if node.kind == .element && node.localName != "sectPr" {
          d.warnings.append("正文含未处理结构 " + (node.localName ?? ""))
        }
      }
    } else {
      let slide = ext == "pptx"
      let path = slide ? "ppt/presentation.xml" : "xl/workbook.xml"
      let doc = try xml(path)
      let links = try relations(path)
      let strings =
        parts["xl/sharedStrings.xml"] != nil
        ? try xml("xl/sharedStrings.xml").nodes("si").map(\.text) : []
      for (i, ref) in doc.nodes(slide ? "sldId" : "sheet").enumerated() {
        try Task.checkCancellation()
        let loc = (slide ? "slide:" : "sheet:") + String(i + 1)
        if !slide { d.sheets.append(ref.attr("name") ?? loc) }
        if ["hidden", "veryHidden"].contains(ref.attr("state") ?? "") {
          d.warnings.append(loc + " 已跳过隐藏工作表")
          continue
        }
        guard let target = links[ref.attr("r:id") ?? ""] else {
          d.warnings.append(loc + " 关系缺失")
          continue
        }
        let part = try xml(target)
        let rels = try relations(target)
        if slide {
          let body = try part.nodes(
            forXPath: ".//*[local-name()='p' and not(ancestor::*[local-name()='tbl'])]")
          d.add(body.map(\.text).joined(separator: "\n\n"), loc)
          for tbl in part.nodes("tbl") {
            d.add(table(tbl.nodes("tr").map { $0.nodes("tc").map(\.text) }), loc)
          }
          pictures(part, rels, loc, &d)
          if let notes = rels.values.first(where: { $0.contains("/notesSlides/") }) {
            if let page = try? xml(notes) {
              let entries = page.nodes("sp").filter {
                !["sldImg", "sldNum", "dt", "ftr", "hdr"].contains(
                  $0.nodes("ph").first?.attr("type") ?? "")
              }.flatMap { $0.nodes("p").map(\.text) }
              if !entries.isEmpty { d.notes.append(loc + "\n" + entries.joined(separator: "\n")) }
            } else {
              d.warnings.append(loc + " 备注读取失败")
            }
          }
        } else {
          for row in part.nodes("row") {
            let cells = row.nodes("c")
            var values = [[String]]()
            for c in cells {
              var v = c.nodes("v").first?.stringValue ?? ""
              if c.attr("t") == "s" {
                if let j = Int(v), strings.indices.contains(j) {
                  v = strings[j]
                } else {
                  d.warnings.append(loc + " 字符串索引缺失")
                  v = ""
                }
              } else if c.attr("t") == "inlineStr" {
                v = c.text
              }
              let address = c.attr("r") ?? "?"
              values.append([address, v, c.nodes("f").first?.stringValue ?? ""])
            }
            if let first = values.first, let last = values.last {
              let range = first[0] + ":" + last[0]
              d.add(
                table([["单元格", "值或缓存值", "公式"]] + values),
                loc + "!" + range.filter { $0.isLetter || $0.isNumber || $0 == ":" })
            }
          }
          for drawing in part.nodes("drawing") {
            if let name = rels[drawing.attr("r:id") ?? ""] {
              pictures(try xml(name), try relations(name), loc, &d)
            } else {
              d.warnings.append(loc + " 绘图关系缺失")
            }
          }
        }
      }
    }
    return d
  }
}
