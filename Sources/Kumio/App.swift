import BrowserUI
import LibraryCore
import QuickLook
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    guard let url = Bundle.main.url(forResource: "DockLeaf", withExtension: "png"),
      let image = NSImage(contentsOf: url), image.isValid
    else { return }
    DockIcon.install(image, on: NSApplication.shared)
  }
}

@main struct KumioApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  var body: some Scene {
    Window("库苗", id: "library") { LibraryView().frame(minWidth: 780, minHeight: 490) }
      .defaultSize(width: 1040, height: 665)
    Settings { KumioSettings() }
  }
}
