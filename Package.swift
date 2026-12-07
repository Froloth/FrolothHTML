// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FrolothHTML",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "FrolothHTML", targets: ["FrolothHTML"])],
    targets: [
        .target(name: "FrolothHTML"),
        .testTarget(
            name: "FrolothHTMLTests",
            dependencies: ["FrolothHTML"],
            resources: [
                .copy("html5lib-tokenizer"), .copy("wpt-tree-construction"), .copy("readability-test-pages")
            ]
        )
    ]
)
