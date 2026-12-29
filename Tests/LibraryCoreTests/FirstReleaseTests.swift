import AppKit
import PDFKit
import XCTest

@testable import LibraryCore

extension ExtractionTests {
  func testFirstReleaseTwoFoldersSixFormats() async throws {
    let second = tmp.appendingPathComponent("项目二")
    let output2 = tmp.appendingPathComponent("整理稿二")
    try fm.createDirectory(at: second, withIntermediateDirectories: true)
    let pic = "<drawing><docPr descr='示例图'/><blip r:embed='r1'/></drawing>"
    _ = try office(
      "docx",
      [
        "word/document.xml":
          "<document xmlns:r='urn:r'><body><p><t>用户资料</t>\(pic)</p><tbl><tr><tc><t>条款</t></tc></tr></tbl><p>\(pic)\(pic)</p></body></document>",
        "word/_rels/document.xml.rels":
          "<Relationships><Relationship Id='r1' Target='media/pixel.png'/></Relationships>",
      ], image: true)
    _ = try office(
      "pptx",
      [
        "ppt/presentation.xml": "<presentation xmlns:r='urn:r'><sldId r:id='s1'/></presentation>",
        "ppt/_rels/presentation.xml.rels":
          "<Relationships><Relationship Id='s1' Target='slides/slide1.xml'/></Relationships>",
        "ppt/slides/slide1.xml": "<slide><p><t>会议安排</t></p></slide>",
      ])
    _ = try office(
      "xlsx",
      [
        "xl/workbook.xml": "<workbook xmlns:r='urn:r'><sheet name='会议计划' r:id='s'/></workbook>",
        "xl/_rels/workbook.xml.rels":
          "<Relationships><Relationship Id='s' Target='/xl/worksheets/sheet1.xml'/></Relationships>",
        "xl/worksheets/sheet1.xml": "<sheet><row><c r='A1'><v>2026</v></c></row></sheet>",
      ])
    let data = NSMutableData()
    var size = CGRect(x: 0, y: 0, width: 400, height: 400)
    let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &size, nil)!
    ctx.beginPDFPage(nil)
    ctx.textPosition = CGPoint(x: 40, y: 120)
    CTLineDraw(
      CTLineCreateWithAttributedString(
        NSAttributedString(string: "Agreement", attributes: [.font: NSFont.systemFont(ofSize: 18)])),
      ctx)
    ctx.endPDFPage()
    ctx.closePDF()
    try (data as Data).write(to: second.appendingPathComponent("协议.pdf"))
    for i in 0..<26 {
      let text =
        "材料 \(i)\n\n" + (i < 12 ? "隐私条款" : "其他条款") + "\n\n" + ((8..<18).contains(i) ? "安全事项" : "事项")
      let folder = i % 2 == 0 ? root : second
      let sub = folder.appendingPathComponent("年份")
      try fm.createDirectory(at: sub, withIntermediateDirectories: true)
      try Data(text.utf8).write(
        to: sub.appendingPathComponent(String(i / 2) + (i < 20 ? ".txt" : ".md")))
    }
    let db = SearchIndex(directory: tmp.appendingPathComponent("索引"))
    let sources = [
      SearchScope(id: "A", root: root, output: out),
      SearchScope(id: "B", root: second, output: output2),
    ]
    func originals() throws -> [String] {
      try sources.flatMap { scope in
        try Inventory(scope.root).paths.map {
          try digest(Data(contentsOf: scope.root.appendingPathComponent($0)))
        }
      }
    }
    let initial = try originals()
    XCTAssertEqual(initial.count, 30)
    for source in sources {
      _ = try exportFolder(source.root, to: source.output, automatic: true)
      XCTAssertFalse(try exportFolder(source.root, to: source.output, automatic: true).changed)
    }
    XCTAssertEqual(initial, try originals())
    let coverage = try db.sync(sources)
    XCTAssertEqual(coverage.indexed, 30)
    XCTAssertEqual(
      Set(try db.search("").files.map { ($0.path as NSString).pathExtension }),
      Set(QueryPlan.formats))
    let copy = tmp.appendingPathComponent("离线副本")
    try fm.copyItem(at: out.appendingPathComponent("sample.docx"), to: copy)
    let md = try String(contentsOf: copy.appendingPathComponent("index.md"))
    XCTAssertTrue(md.contains("| 条款 |"))
    XCTAssertEqual(md.components(separatedBy: "assets/img-1.png").count - 1, 3)
    XCTAssertNotNil(Reading.imageURL("assets/img-1.png", copy))
    XCTAssertEqual(
      try fm.contentsOfDirectory(atPath: copy.appendingPathComponent("assets").path).count, 1)
    let client = Planner(
      config: try ModelEndpoint(address: "https://example.invalid/v1", model: "mock"), token: ""
    ) { req in
      let content = String(decoding: req.httpBody!, as: UTF8.self)
      XCTAssertFalse(content.contains("用户资料"))
      XCTAssertFalse(content.contains("年份/"))
      var plan = QueryPlan()
      plan.topics = [["隐私"], ["安全"]]
      let body = try XCTUnwrap(
        try JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
      let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
      let question = try XCTUnwrap(messages.last?["content"])
      XCTAssertEqual(messages.last?["role"], "user")
      if question.contains("同时涉及") { plan.match = "all" }
      let raw = String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
      return (
        try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": raw]]]]),
        200
      )
    }
    let initialPlan = try await client.plan("隐私或安全")
    let either = try db.search(plan: initialPlan, scope: nil, sources: sources)
    XCTAssertEqual(either.files.prefix(5).count, 5)
    XCTAssertEqual(either.files.count, 18)
    let bothPlan = try await client.plan("同时涉及", previous: initialPlan)
    let both = try db.search(plan: bothPlan, scope: nil, sources: sources)
    XCTAssertEqual(both.files.count, 4)
    XCTAssertEqual(try db.search("隐私").files.count, 12)
    XCTAssertEqual(try db.search("安全").files.count, 10)
    let report = both.markdown(
      question: "同时涉及", conditions: bothPlan.summary, coverage: coverage, missing: 0,
      sources: sources)
    XCTAssertTrue(report.contains("命中 4 份"))
    for file in both.files {
      XCTAssertTrue(report.contains(file.path))
      XCTAssertFalse(file.position.isEmpty)
    }
    XCTAssertEqual(try db.sync(sources, force: true).indexed, 30)
    XCTAssertEqual(try db.search("隐私 安全", all: true).files.count, 4)
    try file("年份/4.txt", "替换内容")
    _ = try exportFolder(root, to: out, automatic: true)
    _ = try db.sync(sources)
    XCTAssertEqual(try db.search("隐私 安全", all: true).files.count, 3)
  }
}
