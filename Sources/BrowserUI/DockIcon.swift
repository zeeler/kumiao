import AppKit

@MainActor public enum DockIcon {
  public static func install(_ image: NSImage, on application: NSApplication) {
    application.applicationIconImage = image
    let tile = application.dockTile
    let view = NSImageView(frame: NSRect(origin: .zero, size: tile.size))
    view.imageScaling = .scaleProportionallyUpOrDown
    view.autoresizingMask = [.width, .height]
    view.image = image
    tile.contentView = view
    tile.display()
  }
}
