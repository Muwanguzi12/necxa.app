import Flutter
import UIKit
import GoogleMaps

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GMSServices.provideAPIKey("YOUR_API_KEY")
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let wakeChannel = FlutterMethodChannel(
        name: "com.necxa/keep_screen_on",
        binaryMessenger: controller.binaryMessenger
      )
      wakeChannel.setMethodCallHandler { call, result in
        if call.method == "setKeepScreenOn" {
          let args = call.arguments as? [String: Any]
          let enabled = (args?["enabled"] as? Bool) ?? false
          DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = enabled
          }
          result(enabled)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
