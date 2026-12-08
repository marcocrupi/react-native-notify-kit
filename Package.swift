// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "NotifyKit",
  platforms: [.iOS("15.1")],
  products: [
    .library(name: "NotifeeCore", targets: ["NotifeeCore"]),
    .library(name: "RNNotifeeCore", targets: ["RNNotifeeCore"]),
  ],
  targets: [
    .target(
      name: "NotifeeCore",
      path: "ios",
      exclude: [
        "NotifeeCore/Info.plist",
        "NotifeeCore.podspec",
        "NotifeeCore.xcodeproj",
        "NotifeeCoreTests",
        "CLAUDE.md",
        ".editorconfig",
      ],
      sources: ["NotifeeCore"],
      // A hand-written module map keeps the internal core headers out of the module's umbrella.
      publicHeadersPath: "NotifeeCoreSPM",
      linkerSettings: [
        .linkedFramework("UIKit"),
        .linkedFramework("UserNotifications"),
        .linkedFramework("Intents"),
      ]
    ),
    // Only the extension helper: the TurboModule in ios/RNNotifee needs React headers and stays on CocoaPods.
    .target(
      name: "RNNotifeeCore",
      dependencies: ["NotifeeCore"],
      path: "packages/react-native/ios",
      exclude: [
        "RNNotifee/NotifeeApiModule.h",
        "RNNotifee/NotifeeApiModule.mm",
        "RNNotifee.xcodeproj",
      ],
      sources: ["RNNotifee/NotifeeExtensionHelper.m"],
      publicHeadersPath: "RNNotifeeCoreSPM"
    ),
  ]
)
