// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "Kumio", platforms: [.macOS(.v14)],
  targets: [
    .systemLibrary(name: "CArchive"),
    .target(name: "LibraryCore", dependencies: ["CArchive"]),
    .target(name: "BrowserUI", dependencies: ["LibraryCore"]),
    .executableTarget(name: "Kumio", dependencies: ["BrowserUI"]),
    .testTarget(name: "BrowserUITests", dependencies: ["BrowserUI", "LibraryCore"]),
    .testTarget(name: "LibraryCoreTests", dependencies: ["LibraryCore"]),
  ])
