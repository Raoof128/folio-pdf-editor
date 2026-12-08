// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Folio",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Folio", targets: ["Folio"])],
    targets: [
        .target(name: "CFolioPDF", path: "Vendor/PDFium/Bridge"),
        .target(name: "FolioObjects", dependencies: ["CFolioPDF"]),
        .target(name: "FolioCore", dependencies: ["FolioObjects"]),
        .target(name: "FolioIO"),
        .executableTarget(name: "Folio", dependencies: ["FolioCore", "FolioIO", "FolioObjects"]),
        .testTarget(name: "FolioObjectsTests", dependencies: ["FolioObjects"]),
        .testTarget(name: "FolioCoreTests", dependencies: ["FolioCore"]),
        .testTarget(name: "FolioIOTests", dependencies: ["FolioIO", "FolioCore"])
    ]
)
