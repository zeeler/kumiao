import XCTest

@testable import LibraryCore

final class LibraryTests: XCTestCase {
  let fm = FileManager.default
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  override func setUpWithError() throws {
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try fm.createDirectory(at: root.appendingPathComponent("资料"), withIntermediateDirectories: true)
    for name in ["a10.txt", "a2.PDF", ".secret", "photo.jpg"] {
      try Data("测试".utf8).write(to: root.appendingPathComponent(name))
    }
    try fm.createSymbolicLink(
      at: root.appendingPathComponent("link"), withDestinationURL: root.deletingLastPathComponent())
  }
  override func tearDownWithError() throws { try fm.removeItem(at: root) }
  func testSortedVisible() throws {
    XCTAssertEqual(
      try listing(root, root).map { $0.url.lastPathComponent },
      ["资料", "a2.PDF", "a10.txt", "photo.jpg"])
  }
  func testFilter() throws {
    XCTAssertEqual(try listing(root, root).filter { $0.matches("pdf") }.count, 1)
  }
  func testFormats() throws {
    XCTAssertEqual(try listing(root, root).filter { $0.supported }.count, 2)
  }
  func testEmpty() throws {
    XCTAssertTrue(try listing(root, root.appendingPathComponent("资料")).isEmpty)
  }
  func testEscape() { XCTAssertThrowsError(try listing(root, root.appendingPathComponent("link"))) }
  func testOverlap() {
    XCTAssertTrue(overlap(root, root.appendingPathComponent("资料")))
    XCTAssertFalse(overlap(root, root.appendingPathExtension("2")))
  }
  func testPersistence() throws {
    let key = UUID().uuidString
    let store = UserDefaults(suiteName: key)!
    defer { store.removePersistentDomain(forName: key) }
    let source = try Source(root)
    try save([source], store)
    let item = try XCTUnwrap(LibraryCore.load(store).first)
    XCTAssertEqual(try item.resolve().url.standardizedFileURL.path, root.standardizedFileURL.path)
    try save([], store)
    XCTAssertTrue(try LibraryCore.load(store).isEmpty)
  }
}
