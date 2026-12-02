// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "whereabouts_tracking",
  platforms: [
    .iOS("15.0")
  ],
  products: [
    .library(name: "whereabouts-tracking", targets: ["whereabouts_tracking"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "whereabouts_tracking",
      dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework")
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy")
      ]
    )
  ]
)
