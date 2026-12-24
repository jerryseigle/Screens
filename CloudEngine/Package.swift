// swift-tools-version:6.0
import PackageDescription

// The commands of Screens, built for Screens Cloud. The code is the app's own, linked from Apple. Beside it are small
// stand-ins for the Apple frameworks it uses that don't exist in the cloud.
let standIns = ["AVFoundation", "Combine", "CoreText", "CryptoKit", "ImageIO", "UIKit", "UniformTypeIdentifiers"]
let package = Package(
    name: "CloudEngine",
    targets: standIns.map { .target(name: $0, dependencies: $0 == "CoreText" ? ["UIKit"] : [], swiftSettings: [.swiftLanguageMode(.v5)]) } + [
        .executableTarget(name: "CloudEngine", dependencies: standIns.map { .init(stringLiteral: $0) },
                          swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-Osize"], .when(configuration: .release))],
                          linkerSettings: [.unsafeFlags(["-Xclang-linker", "-mexec-model=reactor"])])
    ]
)
