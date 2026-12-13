// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "Notchburn", platforms: [.macOS(.v14)],
  products: [
    .executable(name: "Notchburn", targets: ["Notchburn"]),
    .executable(name: "nb", targets: ["nb"]),
  ],
  dependencies: [.package(url: "https://github.com/thesysdev/openui", exact: "1.3.0")],
  targets: [
    .target(name: "Bridge"),
    .executableTarget(name: "nb", dependencies: ["Bridge"]),
    .executableTarget(
      name: "Notchburn",
      dependencies: [
        "Bridge", .product(name: "OpenUI", package: "openui"),
        .product(name: "OpenUILang", package: "openui"),
      ]),
    .testTarget(
      name: "NotchburnTests",
      dependencies: ["Notchburn", "Bridge", .product(name: "OpenUILang", package: "openui")]),
  ]
)
