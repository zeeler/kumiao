import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Issue: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
func digest(_ bytes: Data) -> String {
  SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}
func quote(_ value: String) -> String {
  String(decoding: (try? JSONEncoder().encode(value)) ?? Data("\"\"".utf8), as: UTF8.self)
}
func clean(_ s: String) -> String {
  s.replacingOccurrences(of: "<!--", with: "&lt;!--").replacingOccurrences(of: "\0", with: "")
}
struct Occurrence: Codable { let blockId, loc, alt: String }
struct Asset: Codable {
  let path, sha256, mime, originalName: String
  let width, height: Int
  let capture: [String: String]
  var occurrences: [Occurrence]
}
struct Metadata: Codable {
  let schemaVersion: String
  let documentId: String
  let assets: [Asset]
  let properties: [String: String]
  let sheets: [String]
}
struct Document {
  var blocks = [String]()
  var notes = [String]()
  var warnings = [String]()
  var properties = [String: String]()
  var sheets = [String]()
  var assets = [Asset]()
  var images = [String: Data]()
  func marker(_ loc: String, _ origin: String) -> String {
    "<!-- kumio:block id=b\(blocks.count+1) origin=\(origin) loc=\(loc) -->"
  }
  mutating func add(_ text: String, _ loc: String, _ origin: String = "extracted_text") {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    blocks.append(marker(loc, origin) + "\n" + clean(text))
  }
  mutating func image(_ bytes: Data, name: String, loc: String, alt: String = "") {
    let hash = digest(bytes)
    let label = alt.isEmpty ? "插图 \(blocks.count+1)" : alt
    let occurrence = Occurrence(blockId: "b\(blocks.count+1)", loc: loc, alt: label)
    let path: String
    if let i = assets.firstIndex(where: { $0.sha256 == hash }) {
      assets[i].occurrences.append(occurrence)
      path = assets[i].path
    } else {
      guard let src = CGImageSourceCreateWithData(bytes as CFData, nil),
        let type = CGImageSourceGetType(src), let uti = UTType(type as String),
        let ext = uti.preferredFilenameExtension,
        ["png", "jpg", "jpeg", "tif", "tiff", "gif", "bmp", "heic", "webp"].contains(ext),
        let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
        let w = info[kCGImagePropertyPixelWidth as String] as? Int,
        let h = info[kCGImagePropertyPixelHeight as String] as? Int
      else {
        warnings.append(loc + " 图片无法提取")
        return
      }
      var camera = [String: String]()
      for section in ["{TIFF}", "{Exif}", "{PNG}"] {
        if let attrs = info[section] as? [String: Any] {
          for k in [
            "Make", "Model", "Software", "DateTimeOriginal", "LensModel", "FNumber", "ExposureTime",
            "FocalLength", "ISOSpeedRatings",
          ] {
            if let v = attrs[k] { camera[k] = String(describing: v) }
          }
        }
      }
      path = "assets/img-\(assets.count+1)." + ext
      images[path] = bytes
      assets.append(
        Asset(
          path: path, sha256: hash, mime: uti.preferredMIMEType ?? "image/" + ext,
          originalName: name, width: w, height: h, capture: camera, occurrences: [occurrence]))
    }
    let safe = label.components(separatedBy: CharacterSet(charactersIn: "[]\\\n\r")).joined(
      separator: " ")
    add("![\(safe)](\(path))", loc, "metadata")
  }
  static func parse(_ bytes: Data, _ ext: String) throws -> Document {
    switch ext {
    case "txt", "md":
      var value = String(data: bytes, encoding: .utf8)
      if bytes.starts(with: [0xff, 0xfe]) || bytes.starts(with: [0xfe, 0xff]) {
        value = String(data: bytes, encoding: .utf16)
      }
      if value == nil {
        value = String(
          data: bytes,
          encoding: String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
              CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))))
      }
      guard let s = value, !s.contains("\0") else { throw Issue("无法识别文本编码") }
      var doc = Document()
      let text = s.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
        .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
      if ext == "md" {
        var fence: (Character, Int)?
        var paragraph = [String]()
        for line in text.components(separatedBy: "\n") {
          let trimmed = line.trimmingCharacters(in: .whitespaces)
          if trimmed.isEmpty && fence == nil {
            doc.add(paragraph.joined(separator: "\n"), "paragraph:\(doc.blocks.count+1)")
            paragraph.removeAll(keepingCapacity: true)
            continue
          }
          if let ch = trimmed.first, ch == "~" || ch.asciiValue == 96 {
            let count = trimmed.prefix(while: { $0 == ch }).count
            if let current = fence {
              if current.0 == ch && count >= current.1 && count == trimmed.count { fence = nil }
            } else if count >= 3 {
              fence = (ch, count)
            }
          }
          paragraph.append(line)
        }
        doc.add(paragraph.joined(separator: "\n"), "paragraph:\(doc.blocks.count+1)")
      } else {
        for p in text.components(separatedBy: "\n") {
          doc.add(p, "paragraph:\(doc.blocks.count+1)")
        }
      }
      return doc
    case "pdf": return try readPDF(bytes)
    default: return try Office(bytes).parse(ext)
    }
  }
}
