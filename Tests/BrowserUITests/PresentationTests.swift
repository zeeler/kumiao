import XCTest

@testable import BrowserUI

final class PresentationTests: XCTestCase {
  func testCleanExcerpt() {
    XCTAssertEqual(
      ResultPresentation.clean("## **安全**\n| 隐私 | 保护 |\n| --- | --- |\n\n  条款   内容"),
      "安全 · 隐私 · 保护 · 条款 内容")
    XCTAssertEqual(ResultPresentation.clean("![结构图](assets/img-5.png)"), "结构图")
    XCTAssertEqual(ResultPresentation.clean("C# 预算 10% 和 A_B"), "C# 预算 10% 和 A_B")
  }
  func testHighlights() {
    let value = "隐私保护与隐私、PDF和pdf"
    let matches = ResultPresentation.ranges(value, ["隐私", "隐私保护", "pdf", ""])
    XCTAssertEqual(matches.map { String(value[$0]) }, ["隐私保护", "隐私", "PDF", "pdf"])
  }
  func testParentDoesNotRepeatName() {
    XCTAssertEqual(ResultPresentation.folder("资料", "项目/合同.pdf"), "资料  ›  项目")
    XCTAssertEqual(ResultPresentation.folder("资料", "合同.pdf"), "资料")
  }
}
