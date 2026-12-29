import AppKit
import XCTest

@testable import BrowserUI

final class DockIconTests: XCTestCase {
  @MainActor func testDockUsesExplicitImageAndKeepsTransparency() throws {
    let app = NSApplication.shared
    let tile = app.dockTile
    let old = tile.contentView
    let icon = app.applicationIconImage
    defer {
      tile.contentView = old
      app.applicationIconImage = icon
      tile.display()
    }
    let image = try XCTUnwrap(NSImage(systemSymbolName: "leaf.fill", accessibilityDescription: nil))
    DockIcon.install(image, on: app)
    let view = try XCTUnwrap(tile.contentView as? NSImageView)
    XCTAssertTrue(view.image === image)
    XCTAssertEqual(view.imageScaling, .scaleProportionallyUpOrDown)
    XCTAssertFalse(view.isOpaque)
  }
}
