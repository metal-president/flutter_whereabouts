// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "whereabouts_geocoding",
  platforms: [
    .iOS("15.0")
  ],
  products: [
    .library(name: "whereabouts-geocoding", targets: ["whereabouts_geocoding"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "whereabouts_geocoding",
      dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework")
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy")
      ]
    )
  ]
)
