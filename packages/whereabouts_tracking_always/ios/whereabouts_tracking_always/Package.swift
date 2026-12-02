// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "whereabouts_tracking_always",
  platforms: [
    .iOS("15.0")
  ],
  products: [
    .library(name: "whereabouts-tracking-always", targets: ["whereabouts_tracking_always"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "whereabouts_tracking_always",
      dependencies: [
        "whereabouts_tracking_always_launch",
        .product(name: "FlutterFramework", package: "FlutterFramework"),
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy")
      ]
    ),
    // Objective-C: +load resumes the tracking when iOS launches the app in
    // the background for a significant location change, before any Flutter
    // engine runs.
    .target(name: "whereabouts_tracking_always_launch"),
  ]
)
