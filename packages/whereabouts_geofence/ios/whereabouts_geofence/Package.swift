// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "whereabouts_geofence",
  platforms: [
    .iOS("15.0")
  ],
  products: [
    .library(name: "whereabouts-geofence", targets: ["whereabouts_geofence"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "whereabouts_geofence",
      dependencies: [
        "whereabouts_geofence_launch",
        .product(name: "FlutterFramework", package: "FlutterFramework"),
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy")
      ]
    ),
    // Objective-C: +load sets up the delegate when iOS launches the app in
    // the background for a region event, before any Flutter engine runs.
    .target(name: "whereabouts_geofence_launch"),
  ]
)
