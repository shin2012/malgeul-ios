// swift-tools-version:5.9
import PackageDescription

// tinyasr (https://github.com/dkaraush/tinyasr, Apache-2.0) — 기기 안 음성 인식.
// CTinyASR 바이너리는 .github/workflows/tinyasr.yml이 빌드해 릴리스에 올리고 아래 주소·체크섬을 갱신한다.
let package = Package(
    name: "TinyASR",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "TinyASR", targets: ["TinyASR"])],
    targets: [
        .binaryTarget(
            name: "CTinyASR",
            url: "https://github.com/shin2012/malgeul-ios/releases/download/tinyasr-82df8aaa266b/CTinyASR.xcframework.zip",
            checksum: "866f89a93aaaa30a5590f686e475cd9af4db9a48a56288977983e7bef61c3476"
        ),
        .target(name: "TinyASR", dependencies: ["CTinyASR"]),
    ]
)
