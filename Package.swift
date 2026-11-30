// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OozooHTML",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "OozooHTML", targets: ["OozooHTML"])],
    targets: [
        .target(name: "OozooHTML"),
        .testTarget(
            name: "OozooHTMLTests",
            dependencies: ["OozooHTML"],
            resources: [
                .copy("html5lib-tokenizer"), .copy("wpt-tree-construction"), .copy("readability-test-pages")
            ]
        )
    ]
)
