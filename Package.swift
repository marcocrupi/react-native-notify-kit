// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "NotifyKit",
  platforms: [.iOS("15.1")],
  // Notification Service Extensions only. NotifeeCore is an internal target: the
  // app target gets the core from the RNNotifee pod, and one process must not
  // load two copies of it.
  products: [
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
    // Only the extension helper: apps get the TurboModule in ios/RNNotifee through React Native autolinking.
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
      publicHeadersPath: "RNNotifeeCoreSPM",
      // Selects `@import NotifeeCore;` in the helper. Not SWIFT_PACKAGE: React
      // Native's scaffolded package also defines it but compiles the core in the
      // same target, where only the relative import works.
      cSettings: [.define("NOTIFYKIT_SPM_NSE")]
    ),
  ]
)
