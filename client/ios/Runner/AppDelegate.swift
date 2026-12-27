import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var privacy: FlutterMethodChannel?

  private var audio: FlutterMethodChannel?
  private var inVoice = false

  @objc private func routeVoice() {
    guard inVoice else { return }
    let session = AVAudioSession.sharedInstance()
    let builtIn = session.currentRoute.outputs.allSatisfy {
      $0.portType == .builtInSpeaker || $0.portType == .builtInReceiver
    }
    try? session.overrideOutputAudioPort(
      builtIn && !UIDevice.current.proximityState ? .speaker : .none)
  }

  private func voice(_ enabled: Bool) throws {
    guard enabled != inVoice else { return }
    let session = AVAudioSession.sharedInstance()
    let device = UIDevice.current
    if enabled {
      try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
      try session.setActive(true)
      inVoice = true
      NotificationCenter.default.addObserver(self, selector: #selector(routeVoice),
        name: UIDevice.proximityStateDidChangeNotification, object: device)
      device.isProximityMonitoringEnabled = true
      routeVoice()
    } else {
      inVoice = false
      NotificationCenter.default.removeObserver(self,
        name: UIDevice.proximityStateDidChangeNotification, object: device)
      device.isProximityMonitoringEnabled = false
      try? session.overrideOutputAudioPort(.none)
      try session.setCategory(.ambient, mode: .default)
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    audio = FlutterMethodChannel(
      name: "noct/audio", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    audio?.setMethodCallHandler { [weak self] call, result in
      do {
        switch call.method {
        case "uiAllowed":
          // Ambient lets iOS enforce Ring/Silent. Never change a voice session
          // to play a notification, even briefly.
          guard self?.inVoice == false else { result(false); return }
          let session = AVAudioSession.sharedInstance()
          if call.arguments as? Bool == true && session.category != .ambient {
            try session.setCategory(.ambient, mode: .default)
            try session.setActive(true)
          }
          result(session.outputVolume > 0)
        case "voice":
          try self?.voice(call.arguments as? Bool == true)
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      } catch {
        result(FlutterError(code: "AUDIO", message: "Audio route unavailable", details: nil))
      }
    }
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
