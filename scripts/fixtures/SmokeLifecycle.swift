// The runner compiles AppDelegate.swift with these UIKit and RN boundary doubles.
// NotificationCenter dispatch and the app and scene delegate bodies are real.
import Foundation

typealias UIResponder = NSObject
protocol UIApplicationDelegate {}
protocol UIWindowSceneDelegate {}
class UIApplication {
  static let shared = UIApplication()
  weak var delegate: AnyObject?
  enum State { case active, background }
  var applicationState = State.background
  enum LaunchOptionsKey { case url }
  enum OpenURLOptionsKey: Hashable {}
}
class UIScene {
  class ConnectionOptions {
    var urlContexts: Set<UIOpenURLContext> = []
  }
}
class UIWindowScene: UIScene {}
class UIOpenURLContext: NSObject {
  let url: URL
  init(_ value: String) { url = URL(string: value)! }
}
class UISceneSession { let role = "owner" }
class UISceneConfiguration {
  var delegateClass: AnyClass?
  init(name: String, sessionRole: String) {}
}
class UIViewController {}
class UIWindow {
  static var count = 0
  var windowScene: UIWindowScene
  var rootViewController: UIViewController?
  init(windowScene: UIWindowScene) { self.windowScene = windowScene; Self.count += 1 }
  func makeKeyAndVisible() {}
}
enum FirebaseApp {
  static var calls = 0
  static func configure() { calls += 1 }
}
class RCTBridge {}
class RCTAppDependencyProvider {}
class RCTDefaultReactNativeFactoryDelegate {
  var dependencyProvider: RCTAppDependencyProvider?
  func sourceURL(for bridge: RCTBridge) -> URL? { nil }
  func bundleURL() -> URL? { nil }
}
class RCTDevMenuConfiguration {}
class RCTReactNativeFactory {
  var rootViewFactory: RCTReactNativeFactory { self }
  let bundleConfiguration = 1
  var devMenuConfiguration: RCTDevMenuConfiguration?
  var reactHost: NSObject?
  var starts = 0, roots = 0
  var initialURL: String?
  init(delegate: RCTDefaultReactNativeFactoryDelegate) {}
  func initializeReactHost(launchOptions options: [UIApplication.LaunchOptionsKey: Any]?,
                           bundleConfiguration: Int, devMenuConfiguration: RCTDevMenuConfiguration) {
    starts += 1
    if reactHost == nil {
      reactHost = NSObject()
      initialURL = (options?[.url] as? URL)?.absoluteString
    }
  }
  func startReactNative(withModuleName: String, in window: UIWindow,
                        initialProperties: [String: Any]? = nil,
                        launchOptions: [UIApplication.LaunchOptionsKey: Any]) {
    if reactHost == nil {
      initializeReactHost(launchOptions: launchOptions, bundleConfiguration: 1,
                          devMenuConfiguration: RCTDevMenuConfiguration())
    }
    roots += 1
    window.rootViewController = UIViewController()
    if let url = initialProperties?["initialSceneURL"] as? String ?? initialURL {
      RCTLinkingManager.urls.append(url)
    }
  }
}
enum RCTLinkingManager {
  static var urls: [String] = []
  static func application(_ app: UIApplication, open url: URL,
                          options: [UIApplication.OpenURLOptionsKey: Any]) -> Bool {
    urls.append(url.absoluteString)
    return true
  }
}
enum UIBackgroundFetchResult { case newData, noData, failed }
class Messaging {
  static let shared = Messaging()
  static func messaging() -> Messaging { shared }
  enum TokenType { case sandbox, prod }
  var apnsToken: Data?
  var writes = 0
  var sandbox = false
  func setAPNSToken(_ token: Data, type: TokenType) {
    writes += 1
    sandbox = type == .sandbox
    apnsToken = token
  }
  func appDidReceiveMessage(_ info: [AnyHashable: Any]) {}
}
