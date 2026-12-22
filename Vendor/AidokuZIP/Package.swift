// swift-tools-version: 5.9
import PackageDescription

// Unmodified ZIPFoundation 0.9.20 sources (weichsel/ZIPFoundation, 22787ff).
// A local identity keeps the original synchronous API separate from Readium's fork.
let package = Package(
    name: "AidokuZIP",
    platforms: [.iOS(.v15)],
    products: [.library(name: "ZIPFoundation", targets: ["ZIPFoundation"])],
    targets: [.target(name: "ZIPFoundation", resources: [.copy("Resources/PrivacyInfo.xcprivacy")])]
)
