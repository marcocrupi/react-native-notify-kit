let app = UIApplication.shared, delegate = AppDelegate()
app.delegate = delegate
var failed = false
func check(_ value: Bool, _ label: String) {
  print(value ? "PASS" : "FAIL", label)
  failed = failed || !value
}
func receive(_ info: [String: Any]) {
  NotificationCenter.default.post(name: .init("RNFBMessagingDidReceiveRemoteNotification"), object: info)
}
let background = CommandLine.arguments.contains("background")
let icon = CommandLine.arguments.contains("icon")
let payload: [String: Any] = ["gcm.message_id": "test", "aps": ["content-available": 1]]
check(delegate.application(app, didFinishLaunchingWithOptions: nil), "launch")
let factory = delegate.reactNativeFactory!
check(factory.starts == 0, "lazy host")
receive(["aps": ["content-available": 1]])
app.applicationState = .active
receive(payload)
check(factory.starts == 0, "non-FCM and foreground")
app.applicationState = .background
if background {
  receive(payload)
  receive(payload)
  check(factory.starts == 1 && factory.reactHost != nil, "one host before scene")
}
check(factory.roots == 0 && UIWindow.count == 0 && delegate.window == nil, "no early UI")
let scene = SceneDelegate(), session = UISceneSession(), windowScene = UIWindowScene()
let cold = "notifykit://smoke/run/fcm-token"
let warm = "notifykit://smoke/run/displayed"
let options = UIScene.ConnectionOptions()
if !icon { options.urlContexts = [UIOpenURLContext(cold)] }
scene.scene(windowScene, willConnectTo: session, options: options)
check(RCTLinkingManager.urls == (icon ? [] : [cold]), "initial URL or icon")
let root = scene.window?.rootViewController
scene.sceneDidDisconnect(windowScene)
receive(payload)
options.urlContexts = [UIOpenURLContext(warm)]
scene.scene(windowScene, willConnectTo: session, options: options)
check(scene.window?.rootViewController === root && root != nil, "same root after reconnect")
check(RCTLinkingManager.urls == (icon ? [warm] : [cold, warm]), "URLs exactly once")
check(factory.starts == 1 && factory.roots == 1 && FirebaseApp.calls == 1, "single host root Firebase")
exit(failed ? 1 : 0)
