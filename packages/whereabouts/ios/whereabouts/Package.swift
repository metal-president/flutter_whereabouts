// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "whereabouts",
  platforms: [
    .iOS("15.0")
  ],
  products: [
    .library(name: "whereabouts", targets: ["whereabouts"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "whereabouts",
      dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework")
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy")
      ]
    )
  ]
)
