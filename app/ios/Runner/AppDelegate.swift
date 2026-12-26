import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "dev.gnm.rdbg/platform",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "openUrl":
        guard let text = call.arguments as? String, let url = URL(string: text) else {
          result(FlutterError(code: "url", message: "This is not an address.", details: nil))
          return
        }
        UIApplication.shared.open(url) { _ in result(nil) }
      case "openAppSettings":
        UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) { _ in result(nil) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
