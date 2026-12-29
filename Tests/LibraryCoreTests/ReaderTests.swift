import XCTest

@testable import LibraryCore

final class ReaderTests: XCTestCase {
  func testCatalogAndSelection() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: base) }
    for path in ["A/笔记.md.md", "B/笔记.md.md", "C/方案.docx/index.md", ".stage-old/index.md"] {
      let url = base.appendingPathComponent(path)
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("# 资料".utf8).write(to: url)
    }
    let docs = try Draft.catalog(base)
    XCTAssertEqual(docs.map(\.path), ["A/笔记.md", "B/笔记.md", "C/方案.docx"])
    XCTAssertEqual(docs.first { $0.path == "C/方案.docx" }?.url.lastPathComponent, "index.md")
    XCTAssertEqual(docs.filter { $0.matches("笔记") }.count, 2)
  }
  func testRendering() {
    let md =
      "---\nschema_version: 1\n---\n<!-- kumio:block id=b1 -->\n# 方案\n| A | B |\n| --- | --- |\n| 1 | 2 |\n![图](assets/a.png)"
    let blocks = Reading.parse(md)
    XCTAssertEqual(
      blocks,
      [.heading("方案", 1), .table([["A", "B"], ["1", "2"]]), .picture("图", "assets/a.png")])
  }
  func testUnsafeImages() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: base) }
    let dir = base.appendingPathComponent("assets")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let img = dir.appendingPathComponent("ok.png")
    try Data([1]).write(to: img)
    try fm.createSymbolicLink(
      at: dir.appendingPathComponent("link.png"),
      withDestinationURL: base.deletingLastPathComponent())
    XCTAssertEqual(Reading.imageURL("assets/ok.png", base)?.path, img.path)
    for path in ["assets/link.png", "assets/../../a", "https://example.com/a.png", "/etc/hosts"] {
      XCTAssertNil(Reading.imageURL(path, base))
    }
  }
}

extension ReaderTests {
  func testDisplayNamesPreserveSelection() {
    for ext in ["docx", "pdf", "pptx", "xlsx", "txt", "md"] {
      let path = "研究/方案.v2." + ext
      let item = Draft(url: URL(fileURLWithPath: "/test/index.md"), path: path)
      XCTAssertEqual(item.displayName, "方案.v2.md")
      XCTAssertEqual(item.originalName, "方案.v2." + ext)
      XCTAssertTrue(item.matches("方案.v2.md"))
      XCTAssertTrue(item.matches(path))
      XCTAssertEqual(item.id, path)
    }
  }
}
