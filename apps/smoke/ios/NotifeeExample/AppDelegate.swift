import UIKit
import React
import React_RCTAppDelegate
import ReactAppDependencyProvider
import FirebaseCore

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
  // RNFirebase reads this alias. The scene owns the window.
  weak var window: UIWindow?
  fileprivate var detachedRoot: UIViewController?
  fileprivate private(set) var startedForBackground = false

  var reactNativeDelegate: ReactNativeDelegate?
  var reactNativeFactory: RCTReactNativeFactory?

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    FirebaseApp.configure()

    let delegate = ReactNativeDelegate()
    let factory = RCTReactNativeFactory(delegate: delegate)
    delegate.dependencyProvider = RCTAppDependencyProvider()

    reactNativeDelegate = delegate
    reactNativeFactory = factory

    // RNFirebase 21 posts this before waiting for setBackgroundMessageHandler.
    // A background delivery need not connect a UIWindowScene.
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(startBackgroundHostIfNeeded(_:)),
      name: Notification.Name("RNFBMessagingDidReceiveRemoteNotification"),
      object: nil
    )

    return true
  }

  @objc private func startBackgroundHostIfNeeded(_ notification: Notification) {
    guard UIApplication.shared.applicationState == .background,
          let info = notification.object as? [String: Any],
          info["gcm.message_id"] != nil,
          !startedForBackground, window == nil, detachedRoot == nil,
          let factory = reactNativeFactory else { return }

    startedForBackground = true
    factory.rootViewFactory.initializeReactHost(
      launchOptions: nil,
      bundleConfiguration: factory.bundleConfiguration,
      devMenuConfiguration: factory.devMenuConfiguration ?? RCTDevMenuConfiguration()
    )
  }

  func application(
    _ application: UIApplication,
    configurationForConnecting connectingSceneSession: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    let configuration = UISceneConfiguration(
      name: "Default Configuration",
      sessionRole: connectingSceneSession.role
    )
    configuration.delegateClass = SceneDelegate.self
    return configuration
  }

  func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    return RCTLinkingManager.application(app, open: url, options: options)
  }
}

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene,
          let appDelegate = UIApplication.shared.delegate as? AppDelegate,
          let factory = appDelegate.reactNativeFactory else {
      preconditionFailure("The smoke scene requires a window scene and a React Native factory")
    }

    let window = UIWindow(windowScene: windowScene)
    self.window = window
    appDelegate.window = window

    // The existing RN host still has its original launch options. Reattach
    // the mounted root so a reconnect cannot replay the cold URL on mount.
    if let root = appDelegate.detachedRoot {
      appDelegate.detachedRoot = nil
      window.rootViewController = root
      window.makeKeyAndVisible()
      self.scene(scene, openURLContexts: connectionOptions.urlContexts)
      return
    }

    var launchOptions: [UIApplication.LaunchOptionsKey: Any] = [:]
    var initialProperties: [String: Any]?
    if let url = connectionOptions.urlContexts.first?.url {
      if !appDelegate.startedForBackground {
        launchOptions[.url] = url
      } else {
        initialProperties = ["initialSceneURL": url.absoluteString]
      }
    }

    factory.startReactNative(
      withModuleName: "NotifeeExample",
      in: window,
      initialProperties: initialProperties,
      launchOptions: launchOptions
    )
  }

  func sceneDidDisconnect(_ scene: UIScene) {
    guard let window, window.windowScene === scene else { return }
    if let appDelegate = UIApplication.shared.delegate as? AppDelegate,
       appDelegate.window === window {
      appDelegate.detachedRoot = window.rootViewController
      appDelegate.window = nil
    }
    window.rootViewController = nil
    self.window = nil
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    for context in URLContexts {
      _ = RCTLinkingManager.application(UIApplication.shared, open: context.url, options: [:])
    }
  }
}

class ReactNativeDelegate: RCTDefaultReactNativeFactoryDelegate {
  override func sourceURL(for bridge: RCTBridge) -> URL? {
    self.bundleURL()
  }

  override func bundleURL() -> URL? {
#if DEBUG
    RCTBundleURLProvider.sharedSettings().jsBundleURL(forBundleRoot: "index")
#else
    Bundle.main.url(forResource: "main", withExtension: "jsbundle")
#endif
  }
}
