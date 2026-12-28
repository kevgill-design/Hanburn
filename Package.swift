// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LaserGRBLMac",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "LaserGRBLMac", targets: ["LaserGRBLMac"])],
    dependencies: [.package(url: "https://github.com/armadsen/ORSSerialPort.git", from: "2.1.0")],
    targets: [.executableTarget(name: "LaserGRBLMac", dependencies: [.product(name: "ORSSerial", package: "ORSSerialPort")], path: "Sources/LaserGRBLMac")]
)
