import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var privacy: FlutterMethodChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "noct/privacy", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    privacy = channel
    channel.setMethodCallHandler { call, result in
      guard call.method == "icon", let alternate = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.main.async {
        guard UIApplication.shared.supportsAlternateIcons else {
          result(FlutterError(code: "ICON", message: "Unavailable", details: nil))
          return
        }
        UIApplication.shared.setAlternateIconName(alternate ? "Calculator" : nil) { error in
          DispatchQueue.main.async {
            if error == nil {
              result(nil)
            } else {
              result(FlutterError(code: "ICON", message: "Icon unchanged", details: nil))
            }
          }
        }
      }
    }
  }
}
