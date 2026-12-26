// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CrowCore",
    platforms: [.macOS(.v15)],
    products: [.library(name: "CrowCore", targets: ["CrowCore"])],
    targets: [
        .target(
            name: "CYara", path: "Vendor/CYara", exclude: ["COPYING", "modules/module_list"], publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("."),
                .define("HASH_MODULE"), .define("HAVE_COMMONCRYPTO_COMMONCRYPTO_H"), .define("USE_NO_PROC"), .define("NDEBUG"),
                .define("HAVE_MEMMEM"), .define("HAVE_TIMEGM"), .define("HAVE_CLOCK_GETTIME"), .define("HAVE_STDBOOL_H"), .define("HAVE_STRLCPY"), .define("HAVE_STRLCAT"),
                .unsafeFlags(["-w"]),
            ]),
        .systemLibrary(name: "CArchive", path: "Sources/CArchive"),
        .target(name: "CrowCore", dependencies: ["CArchive", "CYara"]),
        .executableTarget(name: "crow-feed", dependencies: ["CrowCore"]),
        .testTarget(name: "CrowCoreTests", dependencies: ["CrowCore"]),
    ]
)
