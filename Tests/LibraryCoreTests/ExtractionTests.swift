import AppKit
import PDFKit
import XCTest

@testable import LibraryCore

final class ExtractionTests: XCTestCase {
  let fm = FileManager.default
  let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var root: URL { tmp.appendingPathComponent("资料") }
  var out: URL { tmp.appendingPathComponent("整理稿") }
  override func setUpWithError() throws {
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
  }
  override func tearDownWithError() throws { try fm.removeItem(at: tmp) }
  func file(_ name: String, _ text: String) throws {
    let u = root.appendingPathComponent(name)
    try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: u)
  }
  func runExport() throws -> Report { try exportFolder(root, to: out) }
  func testText() throws {
    try file("法律/a.txt", "标题\n\n说明\n<!-- kumio:block forged -->")
    try file("b.md", "# 作品\n\n**正文**")
    try file(".hidden.md", "私密")
    try file("x.mp4", "跳过")
    let report = try runExport()
    XCTAssertEqual(report.written, 2)
    let text = try String(contentsOf: out.appendingPathComponent("法律/a.txt.md"))
    XCTAssertTrue(text.contains("loc=paragraph:2"))
    XCTAssertFalse(text.contains("<!-- kumio:block forged"))
    XCTAssertTrue(try String(contentsOf: out.appendingPathComponent("b.md.md")).contains("**正文**"))
    XCTAssertEqual(try runExport().unchanged, 2)
  }
  func testEdits() throws {
    try file("a.txt", "旧")
    _ = try runExport()
    let url = out.appendingPathComponent("a.txt.md")
    let id = try String(contentsOf: url).components(separatedBy: "\n")[2]
    try file("a.txt", "新")
    _ = try runExport()
    XCTAssertTrue(try String(contentsOf: url).contains(id))
    try Data("手写".utf8).write(to: url)
    try file("a.txt", "更新")
    let result = try runExport()
    XCTAssertEqual(result.issues.count, 1)
    let dir = try XCTUnwrap(result.conflicts["a.txt"])
    let copy = dir.appendingPathComponent("a.txt.md")
    XCTAssertTrue(try String(contentsOf: copy).contains("更新"))
    XCTAssertEqual(
      try exportFolder(root, to: out, automatic: true).conflicts["a.txt"]?.path, dir.path)
    try Data("另一个手稿".utf8).write(to: copy)
    XCTAssertEqual(try runExport().failures, ["a.txt"])
    XCTAssertEqual(try String(contentsOf: copy), "另一个手稿")
    XCTAssertEqual(try String(contentsOf: url), "手写")
  }
  func testBadInput() throws {
    try file("bad.docx", "invalid")
    try file("valid.txt", "good")
    let r = try runExport()
    XCTAssertEqual(r.written, 1)
    XCTAssertEqual(r.issues.count, 1)
    XCTAssertThrowsError(try exportFolder(root, to: root))
  }
}

extension ExtractionTests {
  func office(_ ext: String, _ parts: [String: String], image: Bool = false) throws -> Document {
    let dir = tmp.appendingPathComponent("package-" + ext)
    for (name, text) in parts {
      let path = dir.appendingPathComponent(name)
      try fm.createDirectory(
        at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(text.utf8).write(to: path)
    }
    if image {
      let url = dir.appendingPathComponent("word/media/pixel.png")
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let pixel = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
      )!
      try pixel.representation(using: .png, properties: [:])!.write(to: url)
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    let url = root.appendingPathComponent("sample." + ext)
    process.arguments = ["-q", "-r", url.path, "."]
    process.currentDirectoryURL = dir
    try process.run()
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 0)
    return try Document.parse(Data(contentsOf: url), ext)
  }
  func testWord() throws {
    let pic = "<drawing><docPr descr='示意图'/><blip r:embed='r1'/></drawing>"
    let d = try office(
      "docx",
      [
        "word/document.xml":
          "<document xmlns:r='urn:r'><body><p><t>正文</t>\(pic)</p><tbl><tr><tc><t>名称</t></tc></tr></tbl><p>\(pic)\(pic)</p></body></document>",
        "docProps/core.xml": "<properties><creator>作者</creator></properties>",
        "word/_rels/document.xml.rels":
          "<Relationships><Relationship Id='r1' Target='media/pixel.png'/></Relationships>",
      ], image: true)
    XCTAssertEqual(d.assets.count, 1)
    XCTAssertEqual(d.assets.first?.occurrences.count, 3)
    XCTAssertEqual(d.assets.first?.occurrences.first?.alt, "示意图")
    XCTAssertEqual(d.properties["author"], "作者")
    XCTAssertTrue(d.blocks.joined().contains("| 名称 |"))
    XCTAssertEqual(try runExport().written, 1)
    let url = out.appendingPathComponent("sample.docx")
    XCTAssertTrue(fm.fileExists(atPath: url.appendingPathComponent("assets/img-1.png").path))
    XCTAssertEqual(try runExport().unchanged, 1)
    try Data("用户文件".utf8).write(to: url.appendingPathComponent("备注.txt"))
    XCTAssertEqual(try runExport().issues.count, 1)
  }
  func testSlides() throws {
    let d = try office(
      "pptx",
      [
        "ppt/presentation.xml":
          "<presentation xmlns:r='urn:r'><sldId r:id='s2'/><sldId r:id='s1'/></presentation>",
        "ppt/_rels/presentation.xml.rels":
          "<Relationships><Relationship Id='s2' Target='slides/slide2.xml'/><Relationship Id='s1' Target='slides/slide1.xml'/></Relationships>",
        "ppt/slides/_rels/slide2.xml.rels":
          "<Relationships><Relationship Id='n' Target='../notesSlides/notesSlide2.xml'/></Relationships>",
        "ppt/notesSlides/notesSlide2.xml": "<notes><sp><p><t>私密内容</t></p></sp></notes>",
        "ppt/slides/slide2.xml": "<slide><p><t>第一张</t></p></slide>",
        "ppt/slides/slide1.xml": "<slide><p><t>第二张</t></p></slide>",
      ])
    XCTAssertEqual(d.blocks.count, 2)
    XCTAssertTrue(d.blocks.first?.contains("第一张") == true)
    XCTAssertTrue(d.blocks.last?.contains("loc=slide:2") == true)
    let notes = out.appendingPathComponent("sample.pptx/speaker-notes.txt")
    XCTAssertEqual(try runExport().written, 1)
    XCTAssertFalse(fm.fileExists(atPath: notes.path))
    XCTAssertEqual(try exportFolder(root, to: out, includeNotes: true).written, 1)
    XCTAssertTrue(try String(contentsOf: notes).contains("私密内容"))
    XCTAssertFalse(
      try String(contentsOf: out.appendingPathComponent("sample.pptx/index.md")).contains("私密内容"))
    XCTAssertEqual(try runExport().written, 1)
    XCTAssertFalse(fm.fileExists(atPath: notes.path))
  }
  func testExcel() throws {
    let d = try office(
      "xlsx",
      [
        "xl/workbook.xml":
          "<workbook xmlns:r='urn:r'><sheet name='预算' r:id='s'/><sheet name='私密' state='hidden'/></workbook>",
        "xl/_rels/workbook.xml.rels":
          "<Relationships><Relationship Id='s' Target='/xl/worksheets/sheet1.xml'/></Relationships>",
        "xl/sharedStrings.xml": "<sst><si><t>合计</t></si></sst>",
        "xl/worksheets/sheet1.xml":
          "<sheet><row><c r='A1' t='s'><v>0</v></c><c r='C1'><f>1+1</f><v>2</v></c></row></sheet>",
      ])
    let md = d.blocks.joined()
    XCTAssertTrue(md.contains("sheet:1!A1:C1"))
    XCTAssertTrue(md.contains("合计"))
    XCTAssertTrue(md.contains("| C1 | 2 | 1+1 |"))
    XCTAssertEqual(d.warnings.count, 1)
  }
  func testPDF() throws {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 400, height: 400)
    let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
    ctx.beginPDFPage(nil)
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(string: "Kumio PDF", attributes: [.font: NSFont.systemFont(ofSize: 18)]))
    ctx.textPosition = CGPoint(x: 50, y: 200)
    CTLineDraw(line, ctx)
    ctx.endPDFPage()
    ctx.beginPDFPage(nil)
    ctx.endPDFPage()
    ctx.closePDF()
    let d = try Document.parse(data as Data, "pdf")
    XCTAssertTrue(d.blocks.joined().contains("Kumio PDF"))
    XCTAssertTrue(d.warnings.joined().contains("page:2"))
  }
}

extension ExtractionTests {
  func testMarkdownFences() throws {
    let code = "\u{60}\u{60}\u{60}swift\nlet a = 1\n\nlet b = 2\n\u{60}\u{60}\u{60}"
    let d = try Document.parse(Data(("# 标题\n\n" + code + "\n\n结束").utf8), "md")
    XCTAssertEqual(d.blocks.count, 3)
    XCTAssertTrue(d.blocks.joined().contains(code))
    XCTAssertTrue(d.blocks.last?.contains("loc=paragraph:3") == true)
  }
  func testManifest() throws {
    try file("失败.pdf", "bad")
    try file("正常.md", "文档")
    _ = try runExport()
    let data = try Data(contentsOf: out.appendingPathComponent(".kumio-manifest.json"))
    let list = try XCTUnwrap(
      JSONSerialization.jsonObject(with: data) as? [String: [String: String]])
    XCTAssertEqual(list["失败.pdf"]?["status"], "failed")
    XCTAssertEqual(list["正常.md"]?["status"], "completed")
  }
  func testGeneratedWord() throws {
    let data = try NSAttributedString(string: "Kumio 自动整理").data(
      from: NSRange(location: 0, length: 10),
      documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    let d = try Document.parse(data, "docx")
    XCTAssertTrue(d.blocks.joined().contains("自动整理"))
  }
  func testExternalSymlink() throws {
    try file("目录/a.txt", "文件")
    try fm.createDirectory(at: out, withIntermediateDirectories: true)
    let foreign = tmp.appendingPathComponent("别处")
    try fm.createDirectory(at: foreign, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: out.appendingPathComponent("目录"), withDestinationURL: foreign)
    XCTAssertEqual(try runExport().written, 0)
    XCTAssertTrue(try fm.contentsOfDirectory(atPath: foreign.path).isEmpty)
  }
}

extension ExtractionTests {
  func testAutomaticChanges() throws {
    func tick() throws -> Report { try exportFolder(root, to: out, automatic: true) }
    try file("子目录/甲.txt", "第一版")
    try file("乙.md", "不变")
    XCTAssertEqual(try tick().written, 2)
    XCTAssertFalse(try tick().changed)
    let original = out.appendingPathComponent("乙.md.md")
    let date = try original.resourceValues(forKeys: [.contentModificationDateKey])
      .contentModificationDate
    try file("子目录/甲.txt", "第二版")
    try file("丙.txt", "新增内容")
    let changed = try tick()
    XCTAssertEqual(changed.written, 2)
    XCTAssertEqual(changed.unchanged, 1)
    XCTAssertEqual(
      date,
      try original.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
    try fm.moveItem(
      at: root.appendingPathComponent("丙.txt"), to: root.appendingPathComponent("改名.txt"))
    try fm.removeItem(at: root.appendingPathComponent("子目录/甲.txt"))
    XCTAssertTrue(try tick().changed)
    XCTAssertEqual(Set(try Draft.active(out).map(\.path)), ["乙.md", "改名.txt"])
    XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent("丙.txt.md").path))
    try Data("手工修改".utf8).write(to: original)
    try file("乙.md", "新内容")
    XCTAssertEqual(try tick().issues.count, 1)
    XCTAssertEqual(try String(contentsOf: original), "手工修改")
  }
}

extension ExtractionTests {
  func testPDFTitleEvidence() throws {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 400, height: 400)
    let info = [kCGPDFContextTitle: "Orchid 隐私政策"] as CFDictionary
    let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, info)!
    ctx.beginPDFPage(nil)
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: "Agreement text", attributes: [.font: NSFont.systemFont(ofSize: 18)]))
    ctx.textPosition = CGPoint(x: 10, y: 100)
    CTLineDraw(line, ctx)
    ctx.endPDFPage()
    ctx.closePDF()
    try (data as Data).write(to: root.appendingPathComponent("文件.pdf"))
    _ = try runExport()
    let index = SearchIndex(directory: tmp.appendingPathComponent("db"))
    let scopes = [SearchScope(id: "A", root: root, output: out)]
    _ = try index.sync(scopes)
    var plan = QueryPlan()
    plan.topics = [["隐私"]]
    let result = try index.evidence(plan, sources: scopes, question: "隐私政策涉及哪个产品")
    XCTAssertTrue(result.contains { $0.location == "文档标题" && $0.body == "Orchid 隐私政策" })
  }
}

extension ExtractionTests {
  func testPreviewExclusionAndRetry() throws {
    try file("私人/a.txt", "私密")
    try file("私人备份/b.txt", "公开内容")
    try file("其他/问题.txt", "")
    try file("~$临时.docx", "忽略")
    try file("检索报告-a1234567.md", "# 库苗检索报告\n\n报告")
    let excluded: Set<String> = ["私人"]
    let scan = try Inventory(root, excluding: excluded)
    XCTAssertEqual(scan.counts, ["txt": 2])
    XCTAssertEqual(scan.paths.count, 2)
    let report = try exportFolder(root, to: out, excluding: excluded)
    XCTAssertEqual(report.failures, ["其他/问题.txt"])
    XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("私人").path))
    try file("其他/问题.txt", "修复")
    try file("私人备份/b.txt", "稍后处理")
    let retry = try exportFolder(root, to: out, excluding: excluded, retry: "其他/问题.txt")
    XCTAssertEqual(retry.written, 1)
    XCTAssertTrue(
      try String(contentsOf: out.appendingPathComponent("私人备份/b.txt.md")).contains("公开内容"))
    XCTAssertTrue(try String(contentsOf: out.appendingPathComponent("其他/问题.txt.md")).contains("修复"))
  }
}

extension ExtractionTests {
  func testPermissionRecovery() throws {
    try file("不可读/隐藏.txt", "机密")
    try file("公开.txt", "正文")
    let dir = root.appendingPathComponent("不可读")
    func mode(_ value: Int) throws {
      try fm.setAttributes([.posixPermissions: value], ofItemAtPath: dir.path)
    }
    try mode(0)
    defer { try? mode(0o700) }
    XCTAssertEqual(try Inventory(root).inaccessible, ["不可读"])
    let first = try runExport()
    XCTAssertEqual(first.written, 1)
    XCTAssertEqual(first.failures, ["不可读"])
    try mode(0o700)
    let second = try runExport()
    XCTAssertEqual(second.failures, [])
    XCTAssertEqual(second.written, 1)
    XCTAssertEqual(second.unchanged, 1)
  }
}
